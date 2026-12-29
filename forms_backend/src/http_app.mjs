import { createHmac, timingSafeEqual } from 'node:crypto';
import { HttpError } from './domain.mjs';

const BODY_LIMIT = 15 * 1024 * 1024, WINDOW = 60_000, MAX_HITS = 12;
const responseHeaders = { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store, private', 'x-content-type-options': 'nosniff', 'referrer-policy': 'no-referrer', 'x-frame-options': 'DENY', 'content-security-policy': "default-src 'none'; frame-ancestors 'none'; base-uri 'none'" };
const json = (status, value) => new Response(JSON.stringify(value), { status, headers: responseHeaders });

async function body(request) {
  if (!request.body) throw new HttpError(400, 'INVALID_JSON');
  const reader = request.body.getReader(), chunks = []; let size = 0;
  try {
    while (true) {
      const { done, value } = await reader.read(); if (done) break;
      size += value.byteLength; if (size > BODY_LIMIT) { await reader.cancel(); throw new HttpError(413, 'BODY_TOO_LARGE'); }
      chunks.push(value);
    }
  } finally { reader.releaseLock(); }
  const bytes = new Uint8Array(size); let offset = 0; for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.byteLength; }
  try { return JSON.parse(new TextDecoder().decode(bytes)); } catch { throw new HttpError(400, 'INVALID_JSON'); }
}

function equalHex(a, b) {
  if (!/^[0-9a-f]{64}$/i.test(a) || !/^[0-9a-f]{64}$/i.test(b)) return false;
  return timingSafeEqual(Buffer.from(a, 'hex'), Buffer.from(b, 'hex'));
}
function signedPrincipal(request, raw, secret, now) {
  const time = request.headers.get('x-hr-timestamp'), principal = request.headers.get('x-hr-principal'), signature = request.headers.get('x-hr-signature');
  if (!secret || !/^\d{10}$/.test(time ?? '') || Math.abs(now() - Number(time)) > 60 || !/^[\w.@ -]{1,180}$/.test(principal ?? '') || !signature) throw new HttpError(401, 'STAFF_AUTH_REQUIRED');
  const pathname = new URL(request.url).pathname;
  const expected = createHmac('sha256', secret).update(`${time}\n${request.method}\n${pathname}\n${principal}\n${raw}`).digest('hex');
  if (!equalHex(signature, expected)) throw new HttpError(401, 'STAFF_AUTH_REQUIRED');
  return principal;
}

export function createFormsHandler({ service, secret = '', origin = '', now = () => Math.floor(Date.now() / 1000), clientAddress = '', hits = new Map(), maxHits = MAX_HITS } = {}) {
  if (!service) throw new Error('FORM_SERVICE_REQUIRED');
  return async (request, { trustedPrincipal = null } = {}) => {
    try {
      const url = new URL(request.url);
      if (request.method === 'OPTIONS') throw new HttpError(405, 'METHOD_NOT_ALLOWED');
      if (origin && request.headers.get('Origin') && request.headers.get('Origin') !== origin) throw new HttpError(403, 'INVALID_ORIGIN');
      if (url.pathname.startsWith('/api/public/') && !/^\/api\/public\/assets\/[-\w]{10,200}$/.test(url.pathname)) {
        const key = clientAddress || request.headers.get('cf-connecting-ip') || 'unknown', at = Date.now();
        if (hits.size > 5000) for (const [address, record] of hits) if (at - record.start >= WINDOW) hits.delete(address);
        const record = hits.get(key) ?? { start: at, count: 0 };
        if (at - record.start >= WINDOW) { record.start = at; record.count = 0; }
        if (++record.count > maxHits) throw new HttpError(429, 'RATE_LIMITED'); hits.set(key, record);
      }
      const imageAsset = /^\/api\/public\/assets\/([-\w]{10,200})$/.exec(url.pathname);
      if (request.method === 'GET' && imageAsset) {
        const asset = await service.readFormAsset(imageAsset[1]);
        return new Response(asset.bytes, { status: 200, headers: { 'content-type': asset.mime, 'cache-control': 'public, max-age=3600', 'x-content-type-options': 'nosniff', 'content-security-policy': "default-src 'none'; frame-ancestors 'none'; base-uri 'none'", 'x-frame-options': 'DENY', 'referrer-policy': 'no-referrer' } });
      }
      if (request.method === 'GET' && url.pathname === '/healthz') return json(200, { status: 'PASS' });
      if (request.method === 'GET' && url.pathname === '/api/public/forms') {
        const items = await service.list(); return json(200, { status: 'PASS', items: items.filter(x => x.active).map(x => ({ id: x.form_id, version_id: x.version_id, title_en: x.form.title_en, title_ar: x.form.title_ar })) });
      }
      const publicForm = /^\/api\/public\/forms\/([0-9a-f-]{36})$/.exec(url.pathname);
      if (request.method === 'GET' && publicForm) return json(200, { status: 'PASS', ...(await service.getPublic(publicForm[1])) });
      const publicSubmit = /^\/api\/public\/forms\/([0-9a-f-]{36})\/versions\/([0-9a-f-]{36})\/submit$/.exec(url.pathname);
      if (request.method === 'POST' && publicSubmit) {
        if (!/^application\/json(?:;|$)/i.test(request.headers.get('content-type') ?? '')) throw new HttpError(415, 'JSON_REQUIRED');
        const result = await service.submit(publicSubmit[1], publicSubmit[2], await body(request)); return json(201, { status: 'PASS', ...result });
      }
      if (!url.pathname.startsWith('/api/staff/')) throw new HttpError(404, 'NOT_FOUND');
      if (!['GET', 'POST', 'PUT', 'DELETE'].includes(request.method)) throw new HttpError(405, 'METHOD_NOT_ALLOWED');
      let raw = null, principal = trustedPrincipal;
      if (request.method !== 'GET') {
        if (!/^application\/json(?:;|$)/i.test(request.headers.get('content-type') ?? '')) throw new HttpError(415, 'JSON_REQUIRED');
        raw = await body(request);
      }
      if (!principal) principal = signedPrincipal(request, raw == null ? '' : JSON.stringify(raw), secret, now);
      const path = url.pathname;
      if (request.method === 'GET' && path === '/api/staff/forms') return json(200, { status: 'PASS', items: await service.list() });
      const versions = /^\/api\/staff\/forms\/([0-9a-f-]{36})\/versions$/.exec(path);
      if (request.method === 'GET' && versions) return json(200, { status: 'PASS', items: await service.versions(versions[1]) });
      if (request.method === 'POST' && path === '/api/staff/forms') return json(201, { status: 'PASS', form: await service.saveDraft(raw.form, principal) });
      if (request.method === 'POST' && path === '/api/staff/assets') return json(201, { status: 'PASS', asset: await service.uploadFormAsset(raw.file) });
      const updateForm = /^\/api\/staff\/forms\/([0-9a-f-]{36})$/.exec(path);
      if (request.method === 'POST' && updateForm) { if (raw.form?.id !== updateForm[1]) throw new HttpError(400, 'FORM_ID_MISMATCH'); return json(200, { status: 'PASS', form: await service.saveDraft(raw.form, principal) }); }
      const copy = /^\/api\/staff\/forms\/([0-9a-f-]{36})\/copy$/.exec(path);
      if (request.method === 'POST' && copy) return json(201, { status: 'PASS', form: await service.copyForm(copy[1], principal) });
      const restore = /^\/api\/staff\/forms\/([0-9a-f-]{36})\/restore$/.exec(path);
      if (request.method === 'POST' && restore) return json(200, { status: 'PASS', form: await service.restore(restore[1], principal) });
      const activation = /^\/api\/staff\/forms\/([0-9a-f-]{36})\/activation$/.exec(path);
      if (request.method === 'POST' && activation) return json(200, { status: 'PASS', publication: await service.setActive(activation[1], raw.active === true, principal) });
      const softDelete = /^\/api\/staff\/forms\/([0-9a-f-]{36})\/delete$/.exec(path);
      if (request.method === 'POST' && softDelete) return json(200, { status: 'PASS', form: await service.deleteForm(softDelete[1], principal) });
      const restoreDeleted = /^\/api\/staff\/forms\/([0-9a-f-]{36})\/restore-deleted$/.exec(path);
      if (request.method === 'POST' && restoreDeleted) return json(200, { status: 'PASS', form: await service.restoreDeleted(restoreDeleted[1], principal) });
      const permanentDelete = /^\/api\/staff\/forms\/([0-9a-f-]{36})\/permanent-delete$/.exec(path);
      if (request.method === 'POST' && permanentDelete) return json(200, { status: 'PASS', result: await service.permanentlyDeleteForm(permanentDelete[1]) });
      const archiveAction = /^\/api\/staff\/forms\/([0-9a-f-]{36})\/archive$/.exec(path);
      if (request.method === 'POST' && archiveAction) return json(200, { status: 'PASS', form: await service.archive(archiveAction[1], principal) });
      const archive = /^\/api\/staff\/forms\/([0-9a-f-]{36})$/.exec(path);
      if (request.method === 'DELETE' && archive) return json(200, { status: 'PASS', form: await service.archive(archive[1], principal) });
      const publish = /^\/api\/staff\/forms\/([0-9a-f-]{36})\/publish$/.exec(path);
      if (request.method === 'POST' && publish) return json(200, { status: 'PASS', publication: await service.publish(publish[1], raw.active === true, principal) });
      if (request.method === 'GET' && path === '/api/staff/inbox') return json(200, { status: 'PASS', items: await service.inbox() });
      const converted = /^\/api\/staff\/submissions\/([0-9a-f-]{36})\/converted$/.exec(path);
      if (request.method === 'POST' && converted) return json(200, { status: 'PASS', conversion: await service.markConverted(converted[1], raw.applicant_id) });
      throw new HttpError(404, 'NOT_FOUND');
    } catch (error) {
      const status = error instanceof HttpError ? error.status : 503, code = error instanceof HttpError ? error.code : 'STORAGE_UNAVAILABLE';
      return json(status, { status: 'FAIL', error: code });
    }
  };
}
