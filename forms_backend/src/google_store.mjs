import { createSign } from 'node:crypto';
import { HttpError } from './domain.mjs';

const enc = x => Buffer.from(x).toString('base64url');
export class GoogleWorkspaceStore {
  constructor({ email, privateKey, rootFolderId, spreadsheetId, fetchImpl = fetch }) {
    this.email = email; this.privateKey = privateKey.replaceAll('\\n', '\n'); this.rootFolderId = rootFolderId; this.spreadsheetId = spreadsheetId; this.fetch = fetchImpl; this.token = null; this.tokenUntil = 0; this.serial = Promise.resolve();
  }
  static async fromEnvironment() {
    const email = process.env.GOOGLE_SERVICE_ACCOUNT_EMAIL, privateKey = process.env.GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY, rootFolderId = process.env.HR_FORMS_ROOT_FOLDER_ID, spreadsheetId = process.env.HR_FORMS_DATABASE_SPREADSHEET_ID;
    if (![email, privateKey, rootFolderId, spreadsheetId].every(Boolean)) throw new Error('GOOGLE_FORMS_CONFIGURATION_REQUIRED');
    return new GoogleWorkspaceStore({ email, privateKey, rootFolderId, spreadsheetId });
  }
  async accessToken() {
    if (this.token && this.tokenUntil > Date.now() + 60_000) return this.token;
    const now = Math.floor(Date.now() / 1000), header = enc(JSON.stringify({ alg: 'RS256', typ: 'JWT' })), claims = enc(JSON.stringify({ iss: this.email, scope: 'https://www.googleapis.com/auth/drive https://www.googleapis.com/auth/spreadsheets', aud: 'https://oauth2.googleapis.com/token', iat: now, exp: now + 3600 }));
    const signer = createSign('RSA-SHA256'); signer.update(`${header}.${claims}`); const assertion = `${header}.${claims}.${signer.sign(this.privateKey, 'base64url')}`;
    const response = await this.fetch('https://oauth2.googleapis.com/token', { method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }), signal: AbortSignal.timeout(15_000), redirect: 'error' });
    const value = await response.json().catch(() => ({})); if (!response.ok || typeof value.access_token !== 'string') throw new HttpError(503, 'GOOGLE_AUTH_UNAVAILABLE'); this.token = value.access_token; this.tokenUntil = Date.now() + Number(value.expires_in || 3600) * 1000; return this.token;
  }
  async call(url, { method = 'GET', body, contentType = 'application/json' } = {}) {
    const response = await this.fetch(url, { method, headers: { authorization: `Bearer ${await this.accessToken()}`, accept: 'application/json', ...(body ? { 'content-type': contentType } : {}) }, ...(body ? { body } : {}), signal: AbortSignal.timeout(30_000), redirect: 'error' });
    if (!response.ok) { if (response.status === 404) return null; throw new HttpError(503, 'GOOGLE_STORAGE_UNAVAILABLE'); }
    if (response.status === 204) return {};
    return response.json();
  }
  range(tab) { return `'${tab.replaceAll("'", "''")}'!A:Z`; }
  async rows(tab) { const name = encodeURIComponent(this.range(tab)); const result = await this.call(`https://sheets.googleapis.com/v4/spreadsheets/${this.spreadsheetId}/values/${name}?valueRenderOption=UNFORMATTED_VALUE`); return result?.values ?? []; }
  async append(tab, values) { const name = encodeURIComponent(this.range(tab)); return this.call(`https://sheets.googleapis.com/v4/spreadsheets/${this.spreadsheetId}/values/${name}:append?valueInputOption=RAW&insertDataOption=INSERT_ROWS`, { method: 'POST', body: JSON.stringify({ majorDimension: 'ROWS', values: [values] }) }); }
  async replace(tab, index, values) { const name = encodeURIComponent(`'${tab}'!A${index}:Z${index}`); return this.call(`https://sheets.googleapis.com/v4/spreadsheets/${this.spreadsheetId}/values/${name}?valueInputOption=RAW`, { method: 'PUT', body: JSON.stringify({ majorDimension: 'ROWS', values: [values] }) }); }
  jsonRows(rows, keyIndex, valueIndex) { return rows.slice(1).filter(row => row[keyIndex]).map(row => ({ key: row[keyIndex], value: row[valueIndex], row })); }
  async getDraft(formId) { const rows = await this.rows('Forms'); const found = rows.slice(1).find(r => r[0] === formId); return found ? JSON.parse(found[1]) : null; }
  async saveDraft(form) { const rows = await this.rows('Forms'), i = rows.findIndex((r, n) => n > 0 && r[0] === form.id); const row = [form.id, JSON.stringify(form)]; if (i < 0) await this.append('Forms', row); else await this.replace('Forms', i + 1, row); }
  async getVersion(formId, versionId) { const rows = await this.rows('Versions'); const row = rows.slice(1).find(r => r[0] === formId && r[1] === versionId); return row?.[2] === 'true' ? JSON.parse(row[3]) : null; }
  async getPublication(formId) { const rows = await this.rows('Versions'), candidates = rows.slice(1).filter(r => r[0] === formId && r[2] === 'true'); const row = candidates.at(-1); return row ? JSON.parse(row[3]) : null; }
  async listForms() { const drafts = await this.rows('Forms'), versions = await this.rows('Versions'), active = new Map(); for (const row of versions.slice(1)) if (row[0] && row[2] === 'true') active.set(row[0], JSON.parse(row[3])); return drafts.slice(1).filter(r => r[0]).map(r => { const v = active.get(r[0]); return { form_id: r[0], form: JSON.parse(r[1]), active: !!v, version_id: v?.version_id ?? null }; }); }
  async publish(pub) { await this.serialise(async () => { const rows = await this.rows('Versions'); for (let i = 1; i < rows.length; i++) if (rows[i][0] === pub.form_id && rows[i][2] === 'true') { const previous = JSON.parse(rows[i][3]); previous.active = false; await this.replace('Versions', i + 1, [rows[i][0], rows[i][1], 'false', JSON.stringify(previous)]); } await this.append('Versions', [pub.form_id, pub.version_id, String(pub.active), JSON.stringify(pub)]); }); }
  async findRequest(key) { const rows = await this.rows('Requests'); const i = rows.findIndex((r, n) => n > 0 && r[0] === key); if (i < 0) return null; try { return { ...JSON.parse(rows[i][1]), _row: i + 1 }; } catch { throw new HttpError(503, 'REQUEST_RECORD_INVALID'); } }
  async reserveRequest(key, value) { await this.serialise(async () => { const existing = await this.findRequest(key); if (existing) return; await this.append('Requests', [key, JSON.stringify(value)]); }); }
  async completeRequest(key, value) { const row = await this.findRequest(key); if (!row) throw new HttpError(503, 'REQUEST_RECORD_MISSING'); const { _row, ...clean } = value; await this.replace('Requests', row._row, [key, JSON.stringify(clean)]); }
  async findOrCreateApplicantFolder(submission, requestKey) {
    const safeKey = requestKey.replaceAll("'", "\\'");
    const query = encodeURIComponent(`'${this.rootFolderId}' in parents and appProperties has { key='requestKey' and value='${safeKey}' } and trashed=false`);
    const found = await this.call(`https://www.googleapis.com/drive/v3/files?q=${query}&fields=files(id,name)&pageSize=1`);
    if (found?.files?.[0]) return found.files[0];
    return this.call('https://www.googleapis.com/drive/v3/files?fields=id,name', { method: 'POST', body: JSON.stringify({ name: submission.reference, mimeType: 'application/vnd.google-apps.folder', parents: [this.rootFolderId], appProperties: { requestKey } }) });
  }
  async upload(folder, file, index) {
    const sha256 = (await import('node:crypto')).createHash('sha256').update(file.bytes).digest('hex');
    const q = encodeURIComponent(`'${folder.id}' in parents and appProperties has { key='contentKey' and value='${index}-${sha256}' } and trashed=false`);
    const existing = await this.call(`https://www.googleapis.com/drive/v3/files?q=${q}&fields=files(id,name,mimeType,size)&pageSize=1`);
    if (existing?.files?.[0]) return existing.files[0];
    const boundary = `hrforms-${crypto.randomUUID()}`, metadata = JSON.stringify({ name: file.name, mimeType: file.mime, parents: [folder.id], appProperties: { contentKey: `${index}-${sha256}` } });
    const prefix = Buffer.from(`--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${metadata}\r\n--${boundary}\r\nContent-Type: ${file.mime}\r\n\r\n`), suffix = Buffer.from(`\r\n--${boundary}--`);
    return this.call('https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,name,mimeType,size', { method: 'POST', contentType: `multipart/related; boundary=${boundary}`, body: Buffer.concat([prefix, file.bytes, suffix]) });
  }
  async saveSubmission(submission) { const rows = await this.rows('Submissions'); if (rows.slice(1).some(r => r[0] === submission.id)) return; await this.append('Submissions', [submission.id, submission.reference, submission.form_id, submission.version_id, JSON.stringify(submission)]); }
  async listSubmissions() { const rows = await this.rows('Submissions'); return rows.slice(1).filter(r => r[0]).map(r => JSON.parse(r[4])); }
  async updateSubmission(submission) { const rows = await this.rows('Submissions'), i = rows.findIndex((r, n) => n > 0 && r[0] === submission.id); if (i < 0) throw new HttpError(503, 'SUBMISSION_RECORD_MISSING'); await this.replace('Submissions', i + 1, [submission.id, submission.reference, submission.form_id, submission.version_id, JSON.stringify(submission)]); }
  serialise(work) { const result = this.serial.then(work, work); this.serial = result.catch(() => {}); return result; }
}
