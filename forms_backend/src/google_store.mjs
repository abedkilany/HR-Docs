import { HttpError, validateForm, validateAnswers } from './domain.mjs';
import { createHash } from 'node:crypto';

export class GoogleWorkspaceStore {
  constructor({ clientId, clientSecret, refreshToken, rootFolderId, spreadsheetId, fetchImpl = fetch, now = () => Date.now() }) {
    this.clientId = clientId; this.clientSecret = clientSecret; this.refreshToken = refreshToken; this.rootFolderId = rootFolderId; this.spreadsheetId = spreadsheetId; this.fetch = fetchImpl; this.now = now; this.token = null; this.tokenUntil = 0; this.refreshing = null; this.serial = Promise.resolve();
  }
  async encodeJsonCell(value) {
    const json = JSON.stringify(value);
    if (json.length < 48_000) return json;
    const bytes = new TextEncoder().encode(json);
    const stream = new Blob([bytes]).stream().pipeThrough(new CompressionStream('gzip'));
    const compressed = new Uint8Array(await new Response(stream).arrayBuffer());
    let binary = '';
    for (let offset = 0; offset < compressed.length; offset += 0x8000) binary += String.fromCharCode(...compressed.subarray(offset, offset + 0x8000));
    const encoded = `gzip:${btoa(binary)}`;
    if (encoded.length >= 50_000) throw new HttpError(413, 'FORM_RECORD_TOO_LARGE');
    return encoded;
  }
  async decodeJsonCell(value) {
    if (typeof value !== 'string' || !value.startsWith('gzip:')) return JSON.parse(value);
    const binary = atob(value.slice(5)), bytes = Uint8Array.from(binary, character => character.charCodeAt(0));
    const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('gzip'));
    return JSON.parse(await new Response(stream).text());
  }
  static async fromEnvironment() {
    const clientId = process.env.GOOGLE_OAUTH_CLIENT_ID, clientSecret = process.env.GOOGLE_OAUTH_CLIENT_SECRET, refreshToken = process.env.GOOGLE_OAUTH_REFRESH_TOKEN, rootFolderId = process.env.HR_FORMS_APPLICANTS_FOLDER_ID, spreadsheetId = process.env.HR_FORMS_DATABASE_SPREADSHEET_ID;
    if (![clientId, clientSecret, refreshToken, rootFolderId, spreadsheetId].every(Boolean)) throw new Error('GOOGLE_OAUTH_CONFIGURATION_REQUIRED');
    return new GoogleWorkspaceStore({ clientId, clientSecret, refreshToken, rootFolderId, spreadsheetId });
  }
  static fromBindings(env, { fetchImpl = (...args) => globalThis.fetch(...args) } = {}) {
    const clientId = env.GOOGLE_OAUTH_CLIENT_ID, clientSecret = env.GOOGLE_OAUTH_CLIENT_SECRET, refreshToken = env.GOOGLE_OAUTH_REFRESH_TOKEN, rootFolderId = env.HR_FORMS_APPLICANTS_FOLDER_ID, spreadsheetId = env.HR_FORMS_DATABASE_SPREADSHEET_ID;
    if (![clientId, clientSecret, refreshToken, rootFolderId, spreadsheetId].every(Boolean)) throw new Error('GOOGLE_OAUTH_CONFIGURATION_REQUIRED');
    return new GoogleWorkspaceStore({ clientId, clientSecret, refreshToken, rootFolderId, spreadsheetId, fetchImpl });
  }
  async accessToken() {
    if (this.token && this.tokenUntil > this.now() + 60_000) return this.token;
    if (!this.refreshing) this.refreshing = this.refreshAccessToken().finally(() => { this.refreshing = null; });
    return this.refreshing;
  }
  async refreshAccessToken() {
    let response;
    try { response = await this.fetch('https://oauth2.googleapis.com/token', { method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ grant_type: 'refresh_token', client_id: this.clientId, client_secret: this.clientSecret, refresh_token: this.refreshToken }), signal: AbortSignal.timeout(15_000), redirect: 'manual' }); }
    catch (error) { console.error('HR-TEST OAuth token request failed', error?.name ?? 'unknown', error?.cause?.code ?? 'no-cause-code', error?.message ?? 'no-message'); throw new HttpError(503, 'GOOGLE_AUTH_NETWORK_UNAVAILABLE'); }
    const value = await response.json().catch(() => ({}));
    if ([301, 302, 303, 307, 308].includes(response.status)) throw new HttpError(503, 'GOOGLE_AUTH_UNAVAILABLE');
    if (!response.ok) throw new HttpError(503, value.error === 'invalid_grant' ? 'GOOGLE_REAUTHORIZATION_REQUIRED' : ['invalid_client', 'unauthorized_client'].includes(value.error) ? 'GOOGLE_OAUTH_CLIENT_REJECTED' : value.error === 'invalid_scope' ? 'GOOGLE_OAUTH_SCOPE_REJECTED' : 'GOOGLE_AUTH_UNAVAILABLE');
    if (typeof value.access_token !== 'string' || !Number.isFinite(Number(value.expires_in))) throw new HttpError(503, 'GOOGLE_AUTH_RESPONSE_INVALID');
    this.token = value.access_token; this.tokenUntil = this.now() + Number(value.expires_in) * 1000; return this.token;
  }
  async call(url, { method = 'GET', body, contentType = 'application/json' } = {}) {
    let response;
    try { response = await this.fetch(url, { method, headers: { authorization: `Bearer ${await this.accessToken()}`, accept: 'application/json', ...(body ? { 'content-type': contentType } : {}) }, ...(body ? { body } : {}), signal: AbortSignal.timeout(30_000), redirect: 'manual' }); }
    catch (error) { console.error('HR-TEST Google API request failed', new URL(url).hostname, error?.name ?? 'unknown'); throw new HttpError(503, 'GOOGLE_STORAGE_UNAVAILABLE'); }
    if ([301, 302, 303, 307, 308].includes(response.status)) throw new HttpError(503, 'GOOGLE_STORAGE_UNAVAILABLE');
    if (!response.ok) { console.error('HR-TEST Google API response failed', new URL(url).hostname, response.status); if (response.status === 404) return null; throw new HttpError(503, 'GOOGLE_STORAGE_UNAVAILABLE'); }
    if (response.status === 204) return {};
    return response.json();
  }
  async validateSchema() {
    const expected = { Forms:['Form ID','Draft JSON'], Versions:['Form ID','Version ID','Active','Publication JSON'], Requests:['Request Key','Receipt JSON'], Submissions:['Submission ID','Reference','Form ID','Version ID','Submission JSON'] };
    for (const [tab, header] of Object.entries(expected)) { const rows=await this.rows(tab); if(JSON.stringify(rows[0] ?? [])!==JSON.stringify(header)) throw new HttpError(503, 'DATABASE_SCHEMA_INVALID'); }
    const [forms, versions, requests, submissions] = await Promise.all(['Forms','Versions','Requests','Submissions'].map(tab => this.rows(tab)));
    const drafts = new Map();
    for (const row of forms.slice(1).filter(r => r.some(value => value !== undefined && value !== ''))) {
      try { const form = await this.decodeJsonCell(row[1]); validateForm(form); if (row[0] !== form.id || drafts.has(form.id)) throw new Error(); drafts.set(form.id, form); }
      catch { throw new HttpError(503, 'DATABASE_FORM_RECORD_INVALID'); }
    }
    const active = new Map(), published = new Set();
    for (const row of versions.slice(1).filter(r => r.some(value => value !== undefined && value !== ''))) {
      try {
        const publication = await this.decodeJsonCell(row[3]);
        if (!row[0] || !row[1] || !['true','false'].includes(row[2]) || publication.form_id !== row[0] || publication.version_id !== row[1] || publication.active !== (row[2] === 'true') || !publication.form || publication.form.id !== row[0]) throw new Error();
        validateForm(publication.form);
        if (published.has(row[1])) throw new Error(); published.add(row[1]);
        if (publication.active) { if (active.has(row[0])) throw new Error(); active.set(row[0], row[1]); }
      } catch { throw new HttpError(503, 'DATABASE_PUBLICATION_RECORD_INVALID'); }
    }
    const requestMap = new Map();
    for (const row of requests.slice(1).filter(r => r[0])) {
      try {
        const value = JSON.parse(row[1]);
        if (requestMap.has(row[0]) || !/^[0-9a-f-]{36}$/i.test(row[0]) || !/^[0-9a-f-]{36}$/i.test(value.submission_id ?? '') || !/^[0-9a-f-]{64}$/i.test(value.fingerprint ?? '') || !['pending','complete'].includes(value.state) || typeof value.reference !== 'string' || !value.reference || typeof value.submitted_at !== 'string') throw new Error();
        if (value.state === 'complete' && (!value.result || value.result.id !== value.submission_id || value.result.reference !== value.reference)) throw new Error();
        requestMap.set(row[0], value);
      } catch { throw new HttpError(503, 'DATABASE_REQUEST_RECORD_INVALID'); }
    }
    const submissionMap = new Map();
    for (const row of submissions.slice(1).filter(r => r[0])) {
      try {
        const value = await this.decodeJsonCell(row[4]);
        if (submissionMap.has(row[0]) || value.id !== row[0] || value.reference !== row[1] || value.form_id !== row[2] || value.version_id !== row[3] || !Array.isArray(value.attachments) || typeof value.applicant_folder_id !== 'string' || !value.applicant_folder_id) throw new Error();
        const publication = versions.slice(1).find(v => v[0] === value.form_id && v[1] === value.version_id);
        const form = publication ? JSON.parse(publication[3]).form : value.form;
        if (!form || form.id !== value.form_id) throw new Error();
        validateStoredSubmission(form, value);
        if (requestMap.size) { const receipt = [...requestMap.values()].find(r => r.submission_id === value.id); if (!receipt || receipt.state !== 'complete' || receipt.fingerprint == null) throw new Error(); }
        submissionMap.set(value.id, value);
      } catch { throw new HttpError(503, 'DATABASE_SUBMISSION_RECORD_INVALID'); }
    }
    for (const value of requestMap.values()) if (value.state === 'complete' && !submissionMap.has(value.submission_id)) throw new HttpError(503, 'DATABASE_RECEIPT_SUBMISSION_MISSING');
    for (const value of requestMap.values()) if (value.state === 'pending' && submissionMap.has(value.submission_id)) throw new HttpError(503, 'DATABASE_PENDING_RECEIPT_HAS_SUBMISSION');
    return true;
  }
  range(tab) { return `'${tab.replaceAll("'", "''")}'!A:Z`; }
  async rows(tab) { const name = encodeURIComponent(this.range(tab)); const result = await this.call(`https://sheets.googleapis.com/v4/spreadsheets/${this.spreadsheetId}/values/${name}?valueRenderOption=UNFORMATTED_VALUE`); return result?.values ?? []; }
  async append(tab, values) { const name = encodeURIComponent(this.range(tab)); return this.call(`https://sheets.googleapis.com/v4/spreadsheets/${this.spreadsheetId}/values/${name}:append?valueInputOption=RAW&insertDataOption=INSERT_ROWS`, { method: 'POST', body: JSON.stringify({ majorDimension: 'ROWS', values: [values] }) }); }
  async replace(tab, index, values) { const name = encodeURIComponent(`'${tab}'!A${index}:Z${index}`); return this.call(`https://sheets.googleapis.com/v4/spreadsheets/${this.spreadsheetId}/values/${name}?valueInputOption=RAW`, { method: 'PUT', body: JSON.stringify({ majorDimension: 'ROWS', values: [values] }) }); }
  jsonRows(rows, keyIndex, valueIndex) { return rows.slice(1).filter(row => row[keyIndex]).map(row => ({ key: row[keyIndex], value: row[valueIndex], row })); }
  async getDraft(formId) { const rows = await this.rows('Forms'); const found = rows.slice(1).find(r => r[0] === formId); return found ? this.decodeJsonCell(found[1]) : null; }
  async saveDraft(form) { const rows = await this.rows('Forms'), i = rows.findIndex((r, n) => n > 0 && r[0] === form.id), encoded = await this.encodeJsonCell(form), row = [form.id, encoded]; if (i < 0) await this.append('Forms', row); else await this.replace('Forms', i + 1, row); const saved = await this.getDraft(form.id); if (!saved || JSON.stringify(saved) !== JSON.stringify(form)) throw new HttpError(503, 'FORM_DRAFT_WRITE_UNCONFIRMED'); return saved; }
  async permanentlyDeleteForm(formId) {
    const [forms, versions] = await Promise.all([this.rows('Forms'), this.rows('Versions')]);
    const ranges = [];
    for (const [tab, rows] of [['Forms', forms], ['Versions', versions]]) {
      for (let index = 1; index < rows.length; index++) {
        if (rows[index]?.[0] === formId) ranges.push(`'${tab}'!A${index + 1}:Z${index + 1}`);
      }
    }
    if (ranges.length) {
      await this.call(`https://sheets.googleapis.com/v4/spreadsheets/${this.spreadsheetId}/values:batchClear`, {
        method: 'POST', body: JSON.stringify({ ranges }),
      });
    }
    const [verifiedForms, verifiedVersions] = await Promise.all([this.rows('Forms'), this.rows('Versions')]);
    if ([...verifiedForms.slice(1), ...verifiedVersions.slice(1)].some(row => row[0] === formId)) {
      throw new HttpError(503, 'FORM_DELETE_UNCONFIRMED');
    }
  }
  async getVersion(formId, versionId) { const rows = await this.rows('Versions'); const row = rows.slice(1).find(r => r[0] === formId && r[1] === versionId); if (row?.[2] !== 'true') return null; try { const publication = await this.decodeJsonCell(row[3]); return publication.form_id === formId && publication.version_id === versionId && publication.active === true ? publication : null; } catch { throw new HttpError(503, 'PUBLICATION_RECORD_INVALID'); } }
  async getPublication(formId) { const rows = await this.rows('Versions'), candidates = rows.slice(1).filter(r => r[0] === formId && r[2] === 'true'); if (candidates.length > 1) throw new HttpError(503, 'MULTIPLE_ACTIVE_PUBLICATIONS'); const row = candidates[0]; if (!row) return null; try { const publication = await this.decodeJsonCell(row[3]); return publication.form_id === formId && publication.version_id === row[1] && publication.active === true ? publication : null; } catch { throw new HttpError(503, 'PUBLICATION_RECORD_INVALID'); } }
  async listForms() {
    const [drafts, versions, submissions] = await Promise.all(['Forms', 'Versions', 'Submissions'].map(tab => this.rows(tab)));
    const active = new Map(), latest = new Map(), counts = new Map();
    for (const row of versions.slice(1)) if (row[0] && row[1]) { const publication = await this.decodeJsonCell(row[3]); const prior = latest.get(row[0]); if (!prior || String(publication.published_at ?? '') > String(prior.published_at ?? '')) latest.set(row[0], publication); if (row[2] === 'true') active.set(row[0], publication); }
    for (const row of submissions.slice(1)) if (row[2]) counts.set(row[2], (counts.get(row[2]) ?? 0) + 1);
    return Promise.all(drafts.slice(1).filter(r => r[0]).map(async r => { const form = await this.decodeJsonCell(r[1]), publication = active.get(r[0]), last = latest.get(r[0]); return { form_id: r[0], form, active: !!publication, version_id: publication?.version_id ?? null, submission_count: counts.get(r[0]) ?? 0, latest_published_at: last?.published_at ?? null, has_unpublished_changes: !!last && JSON.stringify(form) !== JSON.stringify(last.form), archived: form.archived === true, deleted: form.deleted === true }; }));
  }
  async listVersions(formId) {
    const rows = await this.rows('Versions');
    return (await Promise.all(rows.slice(1).filter(row => row[0] === formId && row[1]).map(row => this.decodeJsonCell(row[3])))).sort((a,b) => String(b.published_at ?? '').localeCompare(String(a.published_at ?? '')));
  }
  async publish(pub) { await this.serialise(async () => {
    const rows = await this.rows('Versions'), active = rows.map((row,index)=>({row,index})).filter(x=>x.index>0&&x.row[0]===pub.form_id&&x.row[2]==='true');
    if (active.length>1) throw new HttpError(503,'MULTIPLE_ACTIVE_PUBLICATIONS');
    const data=[];
    if(active.length){const previous=await this.decodeJsonCell(active[0].row[3]);previous.active=false;const line=active[0].index+1;data.push({range:`'Versions'!A${line}:D${line}`,values:[[active[0].row[0],active[0].row[1],'false',await this.encodeJsonCell(previous)]]});}
    const nextLine=rows.length+1;data.push({range:`'Versions'!A${nextLine}:D${nextLine}`,values:[[pub.form_id,pub.version_id,String(pub.active),await this.encodeJsonCell(pub)]]});
    await this.call(`https://sheets.googleapis.com/v4/spreadsheets/${this.spreadsheetId}/values:batchUpdate`,{method:'POST',body:JSON.stringify({valueInputOption:'RAW',data})});
    const verify=await this.rows('Versions'),created=verify[nextLine-1],nowActive=verify.slice(1).filter(row=>row[0]===pub.form_id&&row[2]==='true');
    if(!created||created[0]!==pub.form_id||created[1]!==pub.version_id||created[2]!==String(pub.active)||JSON.stringify(nowActive.map(row=>row[1]))!==JSON.stringify(pub.active?[pub.version_id]:[]))throw new HttpError(503,'PUBLICATION_WRITE_UNCONFIRMED');
  }); }
  async setPublicationActive(formId, active, actor = '') {
    return this.serialise(async () => {
      const rows = await this.rows('Versions');
      const candidates = rows.map((row, index) => ({ row, index })).filter(item => item.index > 0 && item.row[0] === formId && item.row[1]);
      const activeRows = candidates.filter(item => item.row[2] === 'true');
      if (activeRows.length > 1) throw new HttpError(503, 'MULTIPLE_ACTIVE_PUBLICATIONS');
      let selected = active ? (await Promise.all(candidates.map(async item => ({ ...item, publication: await this.decodeJsonCell(item.row[3]) })))).sort((a, b) => String(b.publication.published_at ?? '').localeCompare(String(a.publication.published_at ?? '')))[0] : activeRows[0];
      if (!selected) return null;
      let publication;
      try { publication = selected.publication ?? await this.decodeJsonCell(selected.row[3]); } catch { throw new HttpError(503, 'PUBLICATION_RECORD_INVALID'); }
      if (publication.form_id !== formId || publication.version_id !== selected.row[1]) throw new HttpError(503, 'PUBLICATION_RECORD_INVALID');
      if (selected.row[2] === String(active)) return publication;
      publication.active = active;
      const rowNumber = selected.index + 1;
      const encoded = await this.encodeJsonCell(publication);
      await this.replace('Versions', rowNumber, [formId, selected.row[1], String(active), encoded]);
      const verified = await this.rows('Versions'), saved = verified[rowNumber - 1];
      if (!saved || saved[0] !== formId || saved[1] !== selected.row[1] || saved[2] !== String(active) || await this.decodeJsonCell(saved[3]).then(value => JSON.stringify(value) !== JSON.stringify(publication)).catch(() => true)) throw new HttpError(503, 'PUBLICATION_STATE_UNCONFIRMED');
      const nowActive = verified.slice(1).filter(row => row[0] === formId && row[2] === 'true');
      if (nowActive.length !== (active ? 1 : 0) || (active && nowActive[0][1] !== selected.row[1])) throw new HttpError(503, 'PUBLICATION_STATE_UNCONFIRMED');
      return publication;
    });
  }
  async findRequest(key) { const rows = await this.rows('Requests'), matches=rows.map((r,i)=>({r,i})).filter(x=>x.i>0&&x.r[0]===key); if (matches.length>1) throw new HttpError(503, 'DUPLICATE_REQUEST_ROWS'); if (!matches.length) return null; try { return { ...JSON.parse(matches[0].r[1]), _row: matches[0].i + 1 }; } catch { throw new HttpError(503, 'REQUEST_RECORD_INVALID'); } }
  async reserveRequest(key, value) { await this.serialise(async () => { const existing = await this.findRequest(key); if (existing) return; await this.append('Requests', [key, JSON.stringify(value)]); }); const stored = await this.findRequest(key); if (!stored) throw new HttpError(503, 'REQUEST_RESERVATION_UNCONFIRMED'); return stored; }
  async updatePendingRequest(key, value) { const row = await this.findRequest(key); if (!row || row.state !== 'pending' || row.fingerprint !== value.fingerprint || row.submission_id !== value.submission_id) throw new HttpError(503, 'REQUEST_RECORD_INVALID'); const { _row, ...clean } = value; await this.replace('Requests', row._row, [key, JSON.stringify(clean)]); const saved = await this.findRequest(key); if (!saved || saved.state !== 'pending' || saved.submitted_at !== clean.submitted_at) throw new HttpError(503, 'REQUEST_UPDATE_UNCONFIRMED'); }
  async completeRequest(key, value) { const row = await this.findRequest(key); if (!row) throw new HttpError(503, 'REQUEST_RECORD_MISSING'); const { _row, ...clean } = value; await this.replace('Requests', row._row, [key, JSON.stringify(clean)]); const saved = await this.findRequest(key); if (!saved || saved.state !== 'complete' || saved.submission_id !== clean.submission_id || saved.fingerprint !== clean.fingerprint || saved.result?.id !== clean.result?.id) throw new HttpError(503, 'REQUEST_COMPLETION_UNCONFIRMED'); }
  async findOrCreateApplicantFolder(submission, requestKey) {
    const escaped = value => String(value).replaceAll('\\', '\\\\').replaceAll("'", "\\'");
    const query = encodeURIComponent(`'${escaped(this.rootFolderId)}' in parents and appProperties has { key='requestKey' and value='${escaped(requestKey)}' } and mimeType='application/vnd.google-apps.folder' and trashed=false`);
    const url = `https://www.googleapis.com/drive/v3/files?q=${query}&fields=files(id,name,mimeType,parents,appProperties)&pageSize=2`;
    return this.serialise(async () => {
      const found = await this.call(url), matches = found?.files ?? [];
      if (matches.length > 1) throw new HttpError(503, 'DUPLICATE_APPLICANT_FOLDERS');
      if (matches.length === 1) { const folder = matches[0]; if (folder.mimeType !== 'application/vnd.google-apps.folder' || !folder.parents?.includes(this.rootFolderId) || folder.appProperties?.requestKey !== requestKey || (folder.appProperties?.submissionId && folder.appProperties.submissionId !== submission.id)) throw new HttpError(503, 'APPLICANT_FOLDER_INTEGRITY'); return folder; }
      const created = await this.call('https://www.googleapis.com/drive/v3/files?fields=id,name,mimeType,parents,appProperties', { method: 'POST', body: JSON.stringify({ name: submission.reference, mimeType: 'application/vnd.google-apps.folder', parents: [this.rootFolderId], appProperties: { requestKey, submissionId: submission.id } }) });
      if (!created?.id || created.mimeType !== 'application/vnd.google-apps.folder' || !created.parents?.includes(this.rootFolderId)) throw new HttpError(503, 'APPLICANT_FOLDER_CREATE_UNCONFIRMED');
      return created;
    });
  }
  async upload(folder, file, index) {
    const sha256 = (await import('node:crypto')).createHash('sha256').update(file.bytes).digest('hex');
    const q = encodeURIComponent(`'${folder.id}' in parents and appProperties has { key='contentKey' and value='${index}-${sha256}' } and trashed=false`);
    const existing = await this.call(`https://www.googleapis.com/drive/v3/files?q=${q}&fields=files(id,name,mimeType,size,parents,appProperties)&pageSize=2`);
    if (existing?.files?.length > 1) throw new HttpError(503, 'DUPLICATE_DRIVE_ATTACHMENTS');
    if (existing?.files?.[0]) { const saved = existing.files[0]; if (!saved.parents?.includes(folder.id) || saved.appProperties?.contentKey !== `${index}-${sha256}` || saved.mimeType !== file.mime) throw new HttpError(503, 'DRIVE_ATTACHMENT_INTEGRITY'); return saved; }
    const boundary = `hrforms-${crypto.randomUUID()}`, metadata = JSON.stringify({ name: file.name, mimeType: file.mime, parents: [folder.id], appProperties: { contentKey: `${index}-${sha256}` } });
    const prefix = Buffer.from(`--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${metadata}\r\n--${boundary}\r\nContent-Type: ${file.mime}\r\n\r\n`), suffix = Buffer.from(`\r\n--${boundary}--`);
    const created = await this.call('https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,name,mimeType,size,parents,appProperties', { method: 'POST', contentType: `multipart/related; boundary=${boundary}`, body: Buffer.concat([prefix, file.bytes, suffix]) });
    if (!created?.id || !created.parents?.includes(folder.id) || created.appProperties?.contentKey !== `${index}-${sha256}` || created.mimeType !== file.mime) throw new HttpError(503, 'DRIVE_ATTACHMENT_UPLOAD_UNCONFIRMED');
    return created;
  }
  async findFormAssetFolder(create = false) {
    const applicants = await this.call(`https://www.googleapis.com/drive/v3/files/${encodeURIComponent(this.rootFolderId)}?fields=id,name,parents,trashed`);
    if (!applicants?.id || applicants.trashed || String(applicants.name).toLowerCase() !== 'applicants' || !Array.isArray(applicants.parents) || applicants.parents.length !== 1) throw new HttpError(503, 'FORM_ASSET_PARENT_INVALID');
    const companyId = applicants.parents[0];
    const company = await this.call(`https://www.googleapis.com/drive/v3/files/${encodeURIComponent(companyId)}?fields=id,name,mimeType,parents,trashed`);
    if (!company?.id || company.trashed || String(company.name).toLowerCase() !== 'ali baba hr' || company.mimeType !== 'application/vnd.google-apps.folder') throw new HttpError(503, 'FORM_ASSET_PARENT_INVALID');
    const escaped = value => String(value).replaceAll('\\', '\\\\').replaceAll("'", "\\'");
    const query = encodeURIComponent(`'${escaped(companyId)}' in parents and name='HR Form Assets' and mimeType='application/vnd.google-apps.folder' and appProperties has { key='hrFormAssets' and value='v1' } and trashed=false`);
    const result = await this.call(`https://www.googleapis.com/drive/v3/files?q=${query}&fields=files(id,name,mimeType,parents,appProperties,trashed)&pageSize=2`);
    const matches = result?.files ?? [];
    if (matches.length > 1) throw new HttpError(503, 'DUPLICATE_FORM_ASSET_FOLDERS');
    if (matches.length === 1) {
      const folder = matches[0];
      if (folder.mimeType !== 'application/vnd.google-apps.folder' || folder.trashed || !folder.parents?.includes(companyId) || folder.appProperties?.hrFormAssets !== 'v1') throw new HttpError(503, 'FORM_ASSET_FOLDER_INTEGRITY');
      return folder;
    }
    if (!create) return null;
    const folder = await this.call('https://www.googleapis.com/drive/v3/files?fields=id,name,mimeType,parents,appProperties', {
      method: 'POST',
      body: JSON.stringify({ name: 'HR Form Assets', mimeType: 'application/vnd.google-apps.folder', parents: [companyId], appProperties: { hrFormAssets: 'v1' } }),
    });
    if (!folder?.id || folder.mimeType !== 'application/vnd.google-apps.folder' || !folder.parents?.includes(companyId)) throw new HttpError(503, 'FORM_ASSET_FOLDER_CREATE_UNCONFIRMED');
    return folder;
  }
  async uploadFormAsset(file) {
    const sha256 = createHash('sha256').update(file.bytes).digest('hex'), assetKey = `${file.id}-${sha256}`;
    return this.serialise(async () => {
      const folder = await this.findFormAssetFolder(true);
      const escaped = value => String(value).replaceAll('\\', '\\\\').replaceAll("'", "\\'");
      const query = encodeURIComponent(`'${escaped(folder.id)}' in parents and appProperties has { key='hrFormAssetKey' and value='${escaped(assetKey)}' } and trashed=false`);
      const existing = await this.call(`https://www.googleapis.com/drive/v3/files?q=${query}&fields=files(id,name,mimeType,size,parents,appProperties,trashed)&pageSize=2`);
      if ((existing?.files ?? []).length > 1) throw new HttpError(503, 'DUPLICATE_FORM_ASSET');
      const prior = existing?.files?.[0];
      if (prior) {
        if (!prior.parents?.includes(folder.id) || prior.appProperties?.hrFormAssetKey !== assetKey || prior.mimeType !== file.mime || prior.trashed) throw new HttpError(503, 'FORM_ASSET_INTEGRITY');
        return { id: prior.id, name: prior.name, mime: prior.mimeType };
      }
      const boundary = `hrformasset-${crypto.randomUUID()}`;
      const metadata = JSON.stringify({ name: file.name, mimeType: file.mime, parents: [folder.id], appProperties: { hrFormAssetKey: assetKey } });
      const prefix = Buffer.from(`--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${metadata}\r\n--${boundary}\r\nContent-Type: ${file.mime}\r\n\r\n`), suffix = Buffer.from(`\r\n--${boundary}--`);
      const created = await this.call('https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,name,mimeType,size,parents,appProperties', { method: 'POST', contentType: `multipart/related; boundary=${boundary}`, body: Buffer.concat([prefix, file.bytes, suffix]) });
      if (!created?.id || !created.parents?.includes(folder.id) || created.appProperties?.hrFormAssetKey !== assetKey || created.mimeType !== file.mime) throw new HttpError(503, 'FORM_ASSET_UPLOAD_UNCONFIRMED');
      return { id: created.id, name: created.name, mime: created.mimeType };
    });
  }
  async readFormAsset(assetId) {
    const folder = await this.findFormAssetFolder(false);
    if (!folder) throw new HttpError(404, 'ASSET_NOT_FOUND');
    const metadata = await this.call(`https://www.googleapis.com/drive/v3/files/${encodeURIComponent(assetId)}?fields=id,name,mimeType,size,parents,appProperties,trashed`);
    if (!metadata?.id || metadata.trashed || !metadata.parents?.includes(folder.id) || !metadata.appProperties?.hrFormAssetKey || !['image/png','image/jpeg','image/webp'].includes(metadata.mimeType) || Number(metadata.size) > 5 * 1024 * 1024) throw new HttpError(404, 'ASSET_NOT_FOUND');
    let response;
    try {
      response = await this.fetch(`https://www.googleapis.com/drive/v3/files/${encodeURIComponent(assetId)}?alt=media`, { headers: { authorization: `Bearer ${await this.accessToken()}` }, signal: AbortSignal.timeout(30_000), redirect: 'manual' });
    } catch { throw new HttpError(503, 'FORM_ASSET_READ_FAILED'); }
    if (!response.ok || [301,302,303,307,308].includes(response.status)) throw new HttpError(503, 'FORM_ASSET_READ_FAILED');
    const bytes = new Uint8Array(await response.arrayBuffer());
    if (!bytes.length || bytes.length > 5 * 1024 * 1024) throw new HttpError(503, 'FORM_ASSET_SIZE_INVALID');
    return { bytes, mime: metadata.mimeType };
  }
  async saveSubmission(submission) {
    const json = JSON.stringify(submission), cell = await this.encodeJsonCell(submission);
    const rows = await this.rows('Submissions'), matches = rows.slice(1).filter(r => r[0] === submission.id);
    if (matches.length > 1) throw new HttpError(503, 'DUPLICATE_SUBMISSION_ROWS');
    if (matches.length === 1) {
      let existing;
      try { existing = await this.decodeJsonCell(matches[0][4]); } catch { throw new HttpError(503, 'SUBMISSION_RECORD_INVALID'); }
      if (JSON.stringify(existing) !== json) throw new HttpError(503, 'SUBMISSION_REPLAY_MISMATCH');
      return;
    }
    await this.append('Submissions', [submission.id, submission.reference, submission.form_id, submission.version_id, cell]);
    const verify = await this.rows('Submissions'), saved = verify.slice(1).filter(r => r[0] === submission.id);
    let verified;
    try { verified = saved.length === 1 ? await this.decodeJsonCell(saved[0][4]) : null; } catch { verified = null; }
    if (saved.length !== 1 || saved[0][1] !== submission.reference || saved[0][2] !== submission.form_id || saved[0][3] !== submission.version_id || JSON.stringify(verified) !== json) throw new HttpError(503, 'SUBMISSION_WRITE_UNCONFIRMED');
  }
  async listSubmissions() { const rows = await this.rows('Submissions'), found=new Set(), items=[]; for(const row of rows.slice(1).filter(r=>r[0])) { if(found.has(row[0])) throw new HttpError(503,'DUPLICATE_SUBMISSION_ROWS'); found.add(row[0]); let item; try { item=await this.decodeJsonCell(row[4]); } catch { throw new HttpError(503,'SUBMISSION_RECORD_INVALID'); } if(item.id!==row[0]||item.reference!==row[1]||item.form_id!==row[2]||item.version_id!==row[3]) throw new HttpError(503,'SUBMISSION_RECORD_MISMATCH'); items.push(item); } return items; }
  async updateSubmission(submission) { const rows = await this.rows('Submissions'), matches=rows.map((r,i)=>({r,i})).filter(x=>x.i>0&&x.r[0]===submission.id); if (matches.length!==1) throw new HttpError(503, matches.length?'DUPLICATE_SUBMISSION_ROWS':'SUBMISSION_RECORD_MISSING'); const i=matches[0].i, json=JSON.stringify(submission), cell=await this.encodeJsonCell(submission); await this.replace('Submissions', i + 1, [submission.id, submission.reference, submission.form_id, submission.version_id, cell]); const saved=await this.rows('Submissions'); let verified; try { verified=await this.decodeJsonCell(saved[i]?.[4]); } catch { verified=null; } if(!saved[i]||saved[i][0]!==submission.id||saved[i][1]!==submission.reference||saved[i][2]!==submission.form_id||saved[i][3]!==submission.version_id||JSON.stringify(verified)!==json) throw new HttpError(503,'SUBMISSION_UPDATE_UNCONFIRMED'); }
  serialise(work) { const result = this.serial.then(work, work); this.serial = result.catch(() => {}); return result; }
}

const STORED_ATTACHMENT_SENTINEL = '00000000-0000-4000-8000-000000000000';
function validateStoredSubmission(form, submission) {
  const answers = structuredClone(submission.answers), filesByQuestion = new Map(), fileIds = new Set();
  for (const file of submission.attachments) {
    const question = form.questions.find(item => item.id === file?.question_id && ['attachment', 'attachments'].includes(item.type));
    if (!question || (question.type === 'attachment' && filesByQuestion.has(question.id)) || fileIds.has(file.id) || !/^[-\w]{10,200}$/.test(file.id ?? '') || typeof file.name !== 'string' || typeof file.mime !== 'string') throw new Error();
    const prior = filesByQuestion.get(question.id) ?? []; prior.push(file); filesByQuestion.set(question.id, prior); fileIds.add(file.id);
  }
  for (const question of form.questions.filter(item => ['attachment', 'attachments'].includes(item.type))) {
    const answer = answers?.[question.id], files = filesByQuestion.get(question.id) ?? [], values = question.type === 'attachments' ? answer : answer == null ? [] : [answer];
    if (values == null || values === '') { if (files.length) throw new Error(); continue; }
    if (!Array.isArray(values) || values.length !== files.length || values.some(item => { const file = files.find(candidate => candidate.id === item?.id); return !file || item.name !== file.name || item.mime !== file.mime; })) throw new Error();
    answers[question.id] = question.type === 'attachments' ? values.map(() => ({ id: STORED_ATTACHMENT_SENTINEL })) : { id: STORED_ATTACHMENT_SENTINEL };
  }
  validateAnswers(form, answers);
}
