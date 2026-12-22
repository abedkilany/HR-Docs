import { createHmac, timingSafeEqual } from 'node:crypto';
import { isIP } from 'node:net';
import { createServer } from 'node:http';
import { pathToFileURL } from 'node:url';
import { FormService, HttpError } from './domain.mjs';
import { GoogleWorkspaceStore } from './google_store.mjs';

const BODY_LIMIT = 15 * 1024 * 1024, WINDOW = 60_000, MAX_HITS = 12;
function json(res, status, value) { res.writeHead(status, { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', 'x-content-type-options': 'nosniff', 'referrer-policy': 'no-referrer', 'content-security-policy': "default-src 'none'; frame-ancestors 'none'; base-uri 'none'" }); res.end(JSON.stringify(value)); }
async function body(req) { let size = 0, chunks = []; for await (const chunk of req) { size += chunk.length; if (size > BODY_LIMIT) throw new HttpError(413, 'BODY_TOO_LARGE'); chunks.push(chunk); } try { return JSON.parse(Buffer.concat(chunks).toString('utf8')); } catch { throw new HttpError(400, 'INVALID_JSON'); } }
function equalHex(a, b) { if (!/^[0-9a-f]{64}$/i.test(a) || !/^[0-9a-f]{64}$/i.test(b)) return false; return timingSafeEqual(Buffer.from(a, 'hex'), Buffer.from(b, 'hex')); }
function admin(req, raw, secret, now) {
  const time = req.headers['x-hr-timestamp'], principal = req.headers['x-hr-principal'], signature = req.headers['x-hr-signature'];
  if (!secret || typeof time !== 'string' || !/^\d{10}$/.test(time) || Math.abs(now() - Number(time)) > 60 || typeof principal !== 'string' || !/^[\w.@ -]{1,180}$/.test(principal) || typeof signature !== 'string') throw new HttpError(401, 'STAFF_AUTH_REQUIRED');
  const expected = createHmac('sha256', secret).update(`${time}\n${req.method}\n${new URL(req.url, 'http://local').pathname}\n${principal}\n${raw}`).digest('hex');
  if (!equalHex(signature, expected)) throw new HttpError(401, 'STAFF_AUTH_REQUIRED');
  return principal;
}
export function createApp({ store, secret = process.env.HR_FORMS_HMAC_SECRET, now = () => Math.floor(Date.now() / 1000), origin = process.env.HR_FORMS_PUBLIC_ORIGIN } = {}) {
  if (!store) throw new Error('STORE_REQUIRED');
  const service = new FormService(store), rate = new Map();
  return createServer(async (req, res) => {
    try {
      if (req.method === 'OPTIONS') return json(res, 405, { status: 'FAIL', error: 'METHOD_NOT_ALLOWED' });
      const url = new URL(req.url, 'http://local');
      if (origin && req.headers.origin && req.headers.origin !== origin) throw new HttpError(403, 'INVALID_ORIGIN');
      if (url.pathname.startsWith('/api/public/')) {
        if (rate.size > 5000) for (const [key, value] of rate) if (Date.now() - value.start >= WINDOW) rate.delete(key);
        const forwarded = String(req.headers['x-real-ip'] ?? ''), address = isIP(forwarded) ? forwarded : String(req.socket.remoteAddress ?? '').slice(0, 80), record = rate.get(address) ?? { start: Date.now(), count: 0 };
        if (Date.now() - record.start >= WINDOW) { record.start = Date.now(); record.count = 0; }
        if (++record.count > MAX_HITS) throw new HttpError(429, 'RATE_LIMITED'); rate.set(address, record);
      }
      if (req.method === 'GET' && url.pathname === '/healthz') return json(res, 200, { status: 'PASS' });
      if (req.method === 'GET' && url.pathname === '/api/public/forms') { const items = await service.list(); return json(res, 200, { status: 'PASS', items: items.filter(x => x.active).map(x => ({ id: x.form_id, version_id: x.version_id, title_en: x.form.title_en, title_ar: x.form.title_ar })) }); }
      const publicForm = /^\/api\/public\/forms\/([0-9a-f-]{36})$/.exec(url.pathname);
      if (req.method === 'GET' && publicForm) return json(res, 200, { status: 'PASS', ...(await service.getPublic(publicForm[1])) });
      const publicSubmit = /^\/api\/public\/forms\/([0-9a-f-]{36})\/versions\/([0-9a-f-]{36})\/submit$/.exec(url.pathname);
      if (req.method === 'POST' && publicSubmit) { if (!/^application\/json(?:;|$)/i.test(req.headers['content-type'] ?? '')) throw new HttpError(415, 'JSON_REQUIRED'); const result = await service.submit(publicSubmit[1], publicSubmit[2], await body(req)); return json(res, 201, { status: 'PASS', ...result }); }
      if (!url.pathname.startsWith('/api/staff/')) throw new HttpError(404, 'NOT_FOUND');
      if (!['GET', 'POST', 'PUT'].includes(req.method)) throw new HttpError(405, 'METHOD_NOT_ALLOWED');
      const raw = req.method === 'GET' ? '' : await body(req), principal = admin(req, req.method === 'GET' ? '' : JSON.stringify(raw), secret, now);
      if (req.method === 'GET' && url.pathname === '/api/staff/forms') return json(res, 200, { status: 'PASS', items: await service.list() });
      if (req.method === 'POST' && url.pathname === '/api/staff/forms') return json(res, 201, { status: 'PASS', form: await service.saveDraft(raw.form, principal) });
      const updateForm = /^\/api\/staff\/forms\/([0-9a-f-]{36})$/.exec(url.pathname);
      if (req.method === 'POST' && updateForm) { if (raw.form?.id !== updateForm[1]) throw new HttpError(400, 'FORM_ID_MISMATCH'); return json(res, 200, { status: 'PASS', form: await service.saveDraft(raw.form, principal) }); }
      if (req.method === 'POST' && /^\/api\/staff\/forms\/[0-9a-f-]{36}\/copy$/.test(url.pathname)) return json(res, 201, { status: 'PASS', form: await service.copyForm(url.pathname.split('/')[4], principal) });
      const publish = /^\/api\/staff\/forms\/([0-9a-f-]{36})\/publish$/.exec(url.pathname);
      if (req.method === 'POST' && publish) return json(res, 200, { status: 'PASS', publication: await service.publish(publish[1], raw.active === true, principal) });
      if (req.method === 'GET' && url.pathname === '/api/staff/inbox') return json(res, 200, { status: 'PASS', items: await service.inbox() });
      const converted = /^\/api\/staff\/submissions\/([0-9a-f-]{36})\/converted$/.exec(url.pathname);
      if (req.method === 'POST' && converted) return json(res, 200, { status: 'PASS', conversion: await service.markConverted(converted[1], raw.applicant_id) });
      throw new HttpError(404, 'NOT_FOUND');
    } catch (error) {
      const status = error instanceof HttpError ? error.status : 503, code = error instanceof HttpError ? error.code : 'STORAGE_UNAVAILABLE';
      json(res, status, { status: 'FAIL', error: code });
    }
  });
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const port = Number(process.env.PORT || 8080), store = await GoogleWorkspaceStore.fromEnvironment(); await store.validateSchema();
  createApp({ store }).listen(port, '127.0.0.1', () => process.stdout.write(`HR forms backend listening on 127.0.0.1:${port}\n`));
}
