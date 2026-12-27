import { FormService, HttpError } from './domain.mjs';
import { D1RequestCoordinator } from './d1_coordinator.mjs';
import { createFormsHandler } from './http_app.mjs';
import { GoogleWorkspaceStore } from './google_store.mjs';

const runtimes = new WeakMap();

function runtime(env) {
  let value = runtimes.get(env);
  if (!value) {
    const store = GoogleWorkspaceStore.fromBindings(env);
    const requestCoordinator = new D1RequestCoordinator(env.FORMS_DB);
    const afterUpload = async ({ request_key }) => {
      if (!env.HR_FORMS_TEST_FAULT_REQUEST_KEY || env.HR_FORMS_TEST_FAULT_REQUEST_KEY !== request_key) return;
      const result = await env.FORMS_DB.prepare('INSERT OR IGNORE INTO form_test_faults (request_key, consumed_at) VALUES (?, ?)').bind(request_key, Date.now()).run();
      if (Number(result?.meta?.changes ?? 0) === 1) throw new HttpError(503, 'TEST_PARTIAL_FAILURE_INJECTED');
    };
    const service = new FormService(store, { requestCoordinator, afterUpload });
    const hits = new Map();
    value = {
      store,
      service,
      handler: createFormsHandler({ service, secret: env.HR_FORMS_HMAC_SECRET ?? '', origin: env.HR_APP_ORIGIN, hits, maxHits: Math.max(1, Math.min(120, Number(env.HR_FORMS_PUBLIC_MAX_HITS) || 12)) }),
    };
    runtimes.set(env, value);
  }
  return value;
}

export async function handleFormsRequest(request, env, trustedPrincipal = null) {
  const current = runtime(env);
  return current.handler(request, { trustedPrincipal });
}

export default { fetch(request, env) { return handleFormsRequest(request, env); } };
