import { createHash, randomUUID } from 'node:crypto';

export const QUESTION_TYPES = new Set(['text', 'long_text', 'number', 'phone', 'email', 'date', 'time', 'choice', 'multi_choice', 'select', 'yes_no', 'rating', 'attachment', 'attachments']);
export const FIELD_KEYS = new Set(['custom', 'full_name', 'arabic_name', 'birth_date', 'position', 'education', 'department', 'phone', 'email', 'residence', 'experience', 'employment_status', 'expected_salary', 'cv', 'documents']);
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const text = (v, max = 500) => typeof v === 'string' && v.trim().length <= max;
const safeImageUrl = value => {
  if (value == null || value === '') return true;
  if (!text(value, 2000)) return false;
  try { const url = new URL(value); return url.protocol === 'https:' && !url.username && !url.password; } catch { return false; }
};
export const id = () => randomUUID();
export const digest = value => createHash('sha256').update(JSON.stringify(value)).digest('hex');
export class HttpError extends Error { constructor(status, code) { super(code); this.status = status; this.code = code; } }

export function validateQuestion(q, language = 'both', { strict = false } = {}) {
  if (!q || typeof q !== 'object' || !UUID.test(q.id ?? '') || !QUESTION_TYPES.has(q.type) ||
      !text(q.label_en ?? '', 600) || (strict && language !== 'ar' && (typeof q.label_en !== 'string' || !q.label_en.trim())) || !text(q.label_ar ?? '', 600) || (strict && language !== 'en' && (typeof q.label_ar !== 'string' || !q.label_ar.trim())) || typeof q.required !== 'boolean' || (q.description != null && !text(q.description, 1000)) || !safeImageUrl(q.image_url)) throw new HttpError(400, 'INVALID_QUESTION');
  if (['choice', 'multi_choice', 'select', 'yes_no'].includes(q.type)) {
    if (!Array.isArray(q.options)) {
      if (strict) throw new HttpError(400, 'INVALID_OPTIONS');
      q.options = [];
    }
    if ((strict && q.options.length < 1) || q.options.length > 40 || q.options.some(o => !o || !UUID.test(o.id ?? '') || !text(o.en ?? '', 240) || (strict && language !== 'ar' && (typeof o.en !== 'string' || !o.en.trim())) || !text(o.ar ?? '', 240) || (strict && language !== 'en' && (typeof o.ar !== 'string' || !o.ar.trim())))) throw new HttpError(400, 'INVALID_OPTIONS');
  } else if (q.options != null && (!Array.isArray(q.options) || q.options.length)) throw new HttpError(400, 'UNEXPECTED_OPTIONS');
  if (['number', 'rating'].includes(q.type)) {
    const min = q.min ?? (q.type === 'rating' ? 1 : null), max = q.max ?? (q.type === 'rating' ? 5 : null);
    if ((min != null && (typeof min !== 'number' || !Number.isFinite(min))) || (max != null && (typeof max !== 'number' || !Number.isFinite(max))) || (min != null && max != null && min > max) || (q.type === 'rating' && (min < 1 || max > 10 || !Number.isInteger(min) || !Number.isInteger(max)))) throw new HttpError(400, 'INVALID_QUESTION_RANGE');
  } else if (q.min != null || q.max != null) throw new HttpError(400, 'UNEXPECTED_QUESTION_RANGE');
  if (q.condition != null && (!q.condition || !UUID.test(q.condition.question_id ?? '') || !text(q.condition.equals, 160))) throw new HttpError(400, 'INVALID_CONDITION');
  if (q.conditions != null && (!Array.isArray(q.conditions) || q.conditions.length > 8 || q.conditions.some(rule => !rule || !UUID.test(rule.question_id ?? '') || !text(rule.equals, 160)))) throw new HttpError(400, 'INVALID_CONDITIONS');
  if (q.condition_operator != null && !['all', 'any'].includes(q.condition_operator)) throw new HttpError(400, 'INVALID_CONDITION_OPERATOR');
  if (q.field_key != null && !FIELD_KEYS.has(q.field_key)) throw new HttpError(400, 'INVALID_FIELD_KEY');
  return q;
}
export function validateForm(form, { strict = false } = {}) {
  if (!form || typeof form !== 'object' || !UUID.test(form.id ?? '') || !['ar', 'en', 'both', undefined].includes(form.language) || !text(form.title_en ?? '', 240) || (strict && form.language !== 'ar' && (typeof form.title_en !== 'string' || !form.title_en.trim())) || !text(form.title_ar ?? '', 240) || (strict && form.language !== 'en' && (typeof form.title_ar !== 'string' || !form.title_ar.trim())) || !text(form.description_en ?? '', 4000) || !text(form.description_ar ?? '', 4000) || !text(form.privacy_en ?? '', 4000) || !text(form.privacy_ar ?? '', 4000) || !safeImageUrl(form.image_url) || (form.expires_at != null && (!text(form.expires_at, 64) || !Number.isFinite(Date.parse(form.expires_at)))) || !Array.isArray(form.questions) || form.questions.length > 150 || (form.sections != null && (!Array.isArray(form.sections) || form.sections.length > 30))) throw new HttpError(400, 'INVALID_FORM');
  const sections = new Set();
  if (form.branding != null && (!form.branding || typeof form.branding !== 'object' || Array.isArray(form.branding) || !safeImageUrl(form.branding.logo_url) || (form.branding.primary_color != null && !/^#[0-9a-f]{6}$/i.test(form.branding.primary_color)) || (form.branding.background_color != null && !/^#[0-9a-f]{6}$/i.test(form.branding.background_color)) || (form.branding.font_family != null && !['default', 'Arial', 'Georgia', 'Segoe UI'].includes(form.branding.font_family)))) throw new HttpError(400, 'INVALID_BRANDING');
  for (const section of form.sections ?? []) { if (!section || !UUID.test(section.id ?? '') || sections.has(section.id) || !text(section.title_en ?? '', 240) || !text(section.title_ar ?? '', 240) || (strict && form.language !== 'ar' && !section.title_en?.trim()) || (strict && form.language !== 'en' && !section.title_ar?.trim()) || !text(section.description_en ?? '', 2000) || !text(section.description_ar ?? '', 2000) || !safeImageUrl(section.image_url) || (section.terminal != null && typeof section.terminal !== 'boolean')) throw new HttpError(400, 'INVALID_SECTION'); sections.add(section.id); }
  const ids = new Set(), optionIds = new Set(), fieldKeys = new Set();
  for (const q of form.questions) {
    validateQuestion(q, form.language ?? 'both', { strict });
    if (q.section_id != null && !sections.has(q.section_id)) throw new HttpError(400, 'UNKNOWN_SECTION');
    if (ids.has(q.id)) throw new HttpError(400, 'DUPLICATE_QUESTION_ID'); ids.add(q.id);
    for (const option of q.options ?? []) { if (optionIds.has(option.id)) throw new HttpError(400, 'DUPLICATE_OPTION_ID'); optionIds.add(option.id); }
    if (q.field_key && q.field_key !== 'custom') { if (fieldKeys.has(q.field_key)) throw new HttpError(400, 'DUPLICATE_FIELD_KEY'); fieldKeys.add(q.field_key); }
  }
  const byId = new Map(form.questions.map(q => [q.id, q]));
  const sectionOrder = new Map((form.sections ?? []).map((section, index) => [section.id, index]));
  for (const section of form.sections ?? []) {
    const transitions = section.transitions ?? [];
    if (!Array.isArray(transitions) || transitions.length > 12) throw new HttpError(400, 'INVALID_SECTION_TRANSITIONS');
    const keys = new Set();
    for (const transition of transitions) {
      const source = byId.get(transition?.question_id), targetIndex = sectionOrder.get(transition?.target_section_id);
      const sourceIsInSection = source && (source.section_id === section.id || (sectionOrder.get(section.id) === 0 && source.section_id == null));
      if (!sourceIsInSection || !['choice', 'multi_choice', 'select', 'yes_no'].includes(source.type) || !source.options?.some(option => option.id === transition.equals) || targetIndex == null || targetIndex <= sectionOrder.get(section.id)) throw new HttpError(400, 'INVALID_SECTION_TRANSITION');
      const key = `${transition.question_id}:${transition.equals}`;
      if (keys.has(key)) throw new HttpError(400, 'DUPLICATE_SECTION_TRANSITION');
      keys.add(key);
    }
  }
  const indegree = new Map(form.questions.map(q => [q.id, 0])), children = new Map(form.questions.map(q => [q.id, []]));
  for (const q of form.questions) {
    const rules = [...(q.condition ? [q.condition] : []), ...(q.conditions ?? [])], parents = new Set();
    for (const rule of rules) {
      if (rule.question_id === q.id) throw new HttpError(400, 'SELF_CONDITION');
      const source = byId.get(rule.question_id); if (!source) throw new HttpError(400, 'UNKNOWN_CONDITION_QUESTION');
      if (parents.has(source.id) || !['choice', 'multi_choice', 'select', 'yes_no'].includes(source.type) || !source.options.some(o => o.id === rule.equals)) throw new HttpError(400, 'INVALID_CONDITION_VALUE');
      parents.add(source.id); indegree.set(q.id, indegree.get(q.id) + 1); children.get(source.id).push(q.id);
    }
  }
  const order = new Map(form.questions.map((q, i) => [q.id, i])), ready = form.questions.filter(q => indegree.get(q.id) === 0), sorted = [];
  while (ready.length) { ready.sort((a, b) => order.get(a.id) - order.get(b.id)); const q = ready.shift(); sorted.push(q); for (const child of children.get(q.id)) { indegree.set(child, indegree.get(child) - 1); if (indegree.get(child) === 0) ready.push(byId.get(child)); } }
  if (sorted.length !== form.questions.length) throw new HttpError(400, 'CONDITION_CYCLE');
  form.questions = sorted;
  return form;
}
export function validateAnswers(form, answers) {
  if (!answers || typeof answers !== 'object' || Array.isArray(answers) || Object.keys(answers).length > form.questions.length) throw new HttpError(400, 'INVALID_ANSWERS');
  const known = new Set(form.questions.map(q => q.id));
  for (const key of Object.keys(answers)) if (!known.has(key)) throw new HttpError(400, 'UNKNOWN_ANSWER');
  const sections = form.sections ?? [], visitedSections = new Set();
  if (sections.length) {
    const sectionIndexes = new Map(sections.map((section, index) => [section.id, index]));
    let index = 0;
    while (index < sections.length) {
      const section = sections[index]; visitedSections.add(section.id);
      const route = (section.transitions ?? []).find(item => { const value = answers[item.question_id]; return Array.isArray(value) ? value.includes(item.equals) : value === item.equals; });
      if (route) index = sectionIndexes.get(route.target_section_id);
      else if (section.terminal === true) break;
      else index++;
    }
  }
  const visible = new Set();
  for (const q of form.questions) {
    if (q.section_id && visitedSections.size && !visitedSections.has(q.section_id)) {
      if (Object.hasOwn(answers, q.id)) throw new HttpError(400, 'HIDDEN_ANSWER');
      continue;
    }
    const rules = [...(q.condition ? [q.condition] : []), ...(q.conditions ?? [])];
    const matches = rules.map(rule => { const source = answers[rule.question_id]; return visible.has(rule.question_id) && (Array.isArray(source) ? source.includes(rule.equals) : source === rule.equals); });
    const show = rules.length === 0 || (q.condition_operator === 'any' ? matches.some(Boolean) : matches.every(Boolean));
    if (!show) { if (Object.hasOwn(answers, q.id)) throw new HttpError(400, 'HIDDEN_ANSWER'); continue; }
    visible.add(q.id);
    const value = answers[q.id];
    if (value == null || value === '' || (Array.isArray(value) && value.length === 0)) { if (q.required) throw new HttpError(400, 'REQUIRED_ANSWER'); continue; }
    const scalar = typeof value === 'string' || typeof value === 'number';
    if (['text', 'long_text'].includes(q.type) && (!text(value, q.type === 'long_text' ? 20_000 : 4000))) throw new HttpError(400, 'INVALID_TEXT_ANSWER');
    if (q.type === 'phone' && (typeof value !== 'string' || !/^\+?[0-9 ()-]{6,30}$/.test(value))) throw new HttpError(400, 'INVALID_PHONE_ANSWER');
    if (q.type === 'email' && (typeof value !== 'string' || value.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value))) throw new HttpError(400, 'INVALID_EMAIL_ANSWER');
    if (q.type === 'number' && (typeof value !== 'number' || !Number.isFinite(value) || (q.min != null && value < q.min) || (q.max != null && value > q.max))) throw new HttpError(400, 'INVALID_NUMBER_ANSWER');
    if (q.type === 'date' && (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value) || Number.isNaN(Date.parse(`${value}T00:00:00Z`)) || new Date(`${value}T00:00:00Z`).toISOString().slice(0, 10) !== value)) throw new HttpError(400, 'INVALID_DATE_ANSWER');
    if (q.type === 'time' && (typeof value !== 'string' || !/^([01]\d|2[0-3]):[0-5]\d$/.test(value))) throw new HttpError(400, 'INVALID_TIME_ANSWER');
    if (['choice', 'select', 'yes_no'].includes(q.type) && (!scalar || !q.options.some(o => o.id === value))) throw new HttpError(400, 'INVALID_OPTION_ANSWER');
    if (q.type === 'multi_choice' && (!Array.isArray(value) || value.length < 1 || value.some(item => !q.options.some(o => o.id === item)))) throw new HttpError(400, 'INVALID_OPTION_ANSWER');
    if (q.type === 'rating' && (!Number.isInteger(value) || value < (q.min ?? 1) || value > (q.max ?? 5))) throw new HttpError(400, 'INVALID_RATING_ANSWER');
    if (['attachment', 'attachments'].includes(q.type) && (!Array.isArray(q.type === 'attachments' ? value : [value]) || (q.type === 'attachment' ? !value || typeof value !== 'object' || !UUID.test(value.id ?? '') : !value.length || value.length > 12 || value.some(file => !file || !UUID.test(file.id ?? ''))))) throw new HttpError(400, 'INVALID_ATTACHMENT_ANSWER');
  }
}
export function decodeUpload(file) {
  if (!file || typeof file !== 'object' || !UUID.test(file.id ?? '') || !UUID.test(file.question_id ?? '') || !text(file.name, 180) || !text(file.mime, 80) || typeof file.data !== 'string') throw new HttpError(400, 'INVALID_UPLOAD');
  const allowed = new Map([['application/pdf', ['.pdf', '%PDF-']], ['image/jpeg', ['.jpg', '.jpeg', '\xff\xd8\xff']], ['image/png', ['.png', '\x89PNG\r\n\x1a\n']]]);
  const spec = allowed.get(file.mime), lower = file.name.toLowerCase();
  if (!spec || !spec.slice(0, -1).some(ext => lower.endsWith(ext))) throw new HttpError(415, 'UNSUPPORTED_FILE');
  const bytes = Buffer.from(file.data, 'base64');
  if (!bytes.length || bytes.length > 10 * 1024 * 1024 || bytes.toString('base64') !== file.data) throw new HttpError(413, 'INVALID_FILE_SIZE');
  const magic = Buffer.from(spec.at(-1), 'binary');
  if (!bytes.subarray(0, magic.length).equals(magic)) throw new HttpError(415, 'FILE_CONTENT_MISMATCH');
  return { id: file.id, question_id: file.question_id, name: file.name, mime: file.mime, bytes };
}

export function decodeFormImage(file) {
  if (!file || typeof file !== 'object' || !UUID.test(file.id ?? '') || !text(file.name, 180) || !text(file.mime, 80) || typeof file.data !== 'string') throw new HttpError(400, 'INVALID_IMAGE');
  const allowed = new Map([['image/png', '.png'], ['image/jpeg', null], ['image/webp', '.webp']]);
  const ext = file.name.toLowerCase();
  if (!allowed.has(file.mime) || (file.mime === 'image/png' && !ext.endsWith('.png')) || (file.mime === 'image/jpeg' && !/\.(?:jpg|jpeg)$/.test(ext)) || (file.mime === 'image/webp' && !ext.endsWith('.webp'))) throw new HttpError(415, 'UNSUPPORTED_IMAGE');
  const bytes = Buffer.from(file.data, 'base64');
  if (!bytes.length || bytes.length > 5 * 1024 * 1024 || bytes.toString('base64') !== file.data) throw new HttpError(413, 'INVALID_IMAGE_SIZE');
  const valid = file.mime === 'image/png'
    ? bytes.subarray(0, 8).equals(Buffer.from('\x89PNG\r\n\x1a\n', 'binary'))
    : file.mime === 'image/jpeg'
      ? bytes.subarray(0, 3).equals(Buffer.from('\xff\xd8\xff', 'binary'))
      : bytes.length >= 12 && bytes.subarray(0, 4).toString('ascii') === 'RIFF' && bytes.subarray(8, 12).toString('ascii') === 'WEBP';
  if (!valid) throw new HttpError(415, 'IMAGE_CONTENT_MISMATCH');
  return { id: file.id, name: file.name, mime: file.mime, bytes };
}

export class FormService {
  constructor(store, { requestCoordinator = null, afterUpload = null } = {}) { this.store = store; this.requestCoordinator = requestCoordinator; this.afterUpload = afterUpload; this.submitLock = Promise.resolve(); }
  serial(work) { const run = this.submitLock.then(work, work); this.submitLock = run.catch(() => {}); return run; }
  async list() { return this.store.listForms(); }
  async uploadFormAsset(raw) { return this.store.uploadFormAsset(decodeFormImage(raw)); }
  async readFormAsset(assetId) { if (!/^[-\w]{10,200}$/.test(assetId ?? '')) throw new HttpError(404, 'ASSET_NOT_FOUND'); return this.store.readFormAsset(assetId); }
  async versions(formId) { return this.store.listVersions(formId); }
  async getPublic(formId) { const draft = await this.store.getDraft(formId); if (draft?.archived || draft?.deleted) throw new HttpError(404, 'FORM_NOT_FOUND'); const publication = await this.store.getPublication(formId); if (!publication?.active) throw new HttpError(404, 'FORM_NOT_FOUND'); const expiry = Date.parse(publication.form.expires_at ?? ''); if (Number.isFinite(expiry) && expiry <= Date.now()) throw new HttpError(410, 'FORM_CLOSED'); return publication; }
  async saveDraft(form, actor) { validateForm(form); const current = await this.store.getDraft(form.id); if (current?.deleted) throw new HttpError(404, 'FORM_NOT_FOUND'); const at = new Date().toISOString(); const next = { ...form, created_at: current?.created_at ?? form.created_at ?? at, updated_at: at, updated_by: actor }; await this.store.saveDraft(next); return next; }
  async copyForm(formId, actor) {
    const source = await this.store.getDraft(formId); if (!source) throw new HttpError(404, 'FORM_NOT_FOUND');
    const copy = structuredClone(source), questionIds = new Map(copy.questions.map(q => [q.id, id()])), optionIds = new Map(copy.questions.flatMap(q => (q.options ?? []).map(o => [o.id, id()]))), sectionIds = new Map((copy.sections ?? []).map(section => [section.id, id()]));
    copy.id = id(); copy.title_en = copy.title_en ? `${copy.title_en} (Copy)` : ''; copy.title_ar = copy.title_ar ? `${copy.title_ar} (نسخة)` : '';
    copy.sections = (copy.sections ?? []).map(section => ({ ...section, id: sectionIds.get(section.id), ...(section.transitions ? { transitions: section.transitions.map(rule => ({ ...rule, question_id: questionIds.get(rule.question_id), equals: optionIds.get(rule.equals) ?? rule.equals, target_section_id: sectionIds.get(rule.target_section_id) })) } : {}) }));
    copy.questions = copy.questions.map(q => ({ ...q, id: questionIds.get(q.id), ...(q.section_id ? { section_id: sectionIds.get(q.section_id) } : {}), options: q.options?.map(o => ({ ...o, id: optionIds.get(o.id) })), ...(q.condition ? { condition: { ...q.condition, question_id: questionIds.get(q.condition.question_id), equals: optionIds.get(q.condition.equals) ?? q.condition.equals } } : {}), ...(q.conditions ? { conditions: q.conditions.map(rule => ({ ...rule, question_id: questionIds.get(rule.question_id), equals: optionIds.get(rule.equals) ?? rule.equals })) } : {}) }));
    for (const q of copy.questions) if (q.field_key && q.field_key !== 'custom') q.field_key = 'custom';
    copy.updated_by = actor; delete copy.archived; delete copy.archived_at; delete copy.deleted; delete copy.deleted_at; await this.store.saveDraft(copy); return copy;
  }
  publish(formId, active, actor) {
    if (!active) return this.setActive(formId, false, actor);
    return this.serial(async () => {
      const draft = await this.store.getDraft(formId);
      if (!draft || draft.archived || draft.deleted) throw new HttpError(404, 'FORM_NOT_FOUND');
      validateForm(draft, { strict: true });
      const publication = { form_id: formId, version_id: id(), active: true, form: structuredClone(draft), published_at: new Date().toISOString(), published_by: actor };
      await this.store.publish(publication);
      return publication;
    });
  }
  async setActive(formId, active, actor) {
    return this.serial(async () => {
      const draft = await this.store.getDraft(formId);
      if (!draft || draft.archived || draft.deleted) throw new HttpError(404, 'FORM_NOT_FOUND');
      if (!active) {
        const current = await this.store.getPublication(formId);
        if (!current?.active) return current;
        return this.store.setPublicationActive(formId, false, actor);
      }
      const current = await this.store.getPublication(formId);
      if (current?.active) return current;
      const versions = await this.store.listVersions(formId);
      if (!versions.length) {
        validateForm(draft, { strict: true });
        const publication = { form_id: formId, version_id: id(), active: true, form: structuredClone(draft), published_at: new Date().toISOString(), published_by: actor };
        await this.store.publish(publication);
        return publication;
      }
      return this.store.setPublicationActive(formId, true, actor);
    });
  }
  async archive(formId, actor) {
    const draft = await this.store.getDraft(formId); if (!draft) throw new HttpError(404, 'FORM_NOT_FOUND');
    const current = await this.store.getPublication(formId);
    if (current?.active) await this.store.setPublicationActive(formId, false, actor);
    const next = { ...draft, archived: true, archived_at: new Date().toISOString(), updated_at: new Date().toISOString(), updated_by: actor };
    await this.store.saveDraft(next); return next;
  }
  async restore(formId, actor) {
    const draft = await this.store.getDraft(formId); if (!draft) throw new HttpError(404, 'FORM_NOT_FOUND');
    const next = { ...draft, archived: false, restored_at: new Date().toISOString(), updated_at: new Date().toISOString(), updated_by: actor };
    delete next.archived_at; await this.store.saveDraft(next); return next;
  }
  async deleteForm(formId, actor) {
    return this.serial(async () => {
      const draft = await this.store.getDraft(formId);
      if (!draft) throw new HttpError(404, 'FORM_NOT_FOUND');
      if (draft.deleted) return draft;
      if ((await this.store.getPublication(formId))?.active) await this.store.setPublicationActive(formId, false, actor);
      const at = new Date().toISOString(), next = { ...draft, deleted: true, deleted_at: at, updated_at: at, updated_by: actor };
      await this.store.saveDraft(next);
      return next;
    });
  }
  async restoreDeleted(formId, actor) {
    const draft = await this.store.getDraft(formId);
    if (!draft) throw new HttpError(404, 'FORM_NOT_FOUND');
    if (!draft.deleted) return draft;
    const at = new Date().toISOString(), next = { ...draft, deleted: false, restored_at: at, updated_at: at, updated_by: actor };
    delete next.deleted_at;
    await this.store.saveDraft(next);
    return next;
  }
  async permanentlyDeleteForm(formId) {
    return this.serial(async () => {
      const draft = await this.store.getDraft(formId);
      if (draft && draft.deleted !== true) throw new HttpError(409, 'FORM_MUST_BE_DELETED_FIRST');
      if ((await this.store.getPublication(formId))?.active) throw new HttpError(409, 'FORM_STILL_ACTIVE');
      await this.store.permanentlyDeleteForm(formId);
      return { id: formId, permanently_deleted: true, submissions_preserved: true };
    });
  }
  submit(formId, versionId, payload) {
    if (!this.requestCoordinator) return this.serial(() => this.submitOnce(formId, versionId, payload));
    return this.submitOnce(formId, versionId, payload);
  }
  async submitOnce(formId, versionId, { request_key, language, answers, files = [] }) {
    if (!UUID.test(request_key ?? '') || !['ar', 'en'].includes(language) || !Array.isArray(files) || files.length > 12) throw new HttpError(400, 'INVALID_SUBMISSION');
    const decoded = files.map(decodeUpload), fingerprint = digest({ formId, versionId, language, answers, files: decoded.map(f => ({ id: f.id, question_id: f.question_id, name: f.name, mime: f.mime, sha256: createHash('sha256').update(f.bytes).digest('hex') })) });
    if (this.requestCoordinator) return this.requestCoordinator.run(request_key, fingerprint, () => ({ fingerprint, state: 'pending', submission_id: id(), reference: `HR-${new Date().getUTCFullYear()}-${randomUUID().slice(0, 8).toUpperCase()}`, submitted_at: new Date().toISOString() }), request => this.submitReserved(formId, versionId, { request_key, language, answers }, decoded, fingerprint, request));
    const prior = await this.store.findRequest(request_key);
    if (prior && prior.fingerprint !== fingerprint) throw new HttpError(409, 'REQUEST_KEY_CONFLICT');
    if (prior?.state === 'complete') return prior.result;
    return this.submitReserved(formId, versionId, { request_key, language, answers }, decoded, fingerprint, prior);
  }
  async submitReserved(formId, versionId, { request_key, language, answers }, decoded, fingerprint, reserved) {
    let prior = await this.store.findRequest(request_key);
    if (prior && prior.fingerprint !== fingerprint) throw new HttpError(409, 'REQUEST_KEY_CONFLICT');
    if (prior?.state === 'complete') return prior.result;
    if (prior && (prior.state !== 'pending' || !UUID.test(prior.submission_id ?? '') || typeof prior.reference !== 'string')) throw new HttpError(503, 'REQUEST_RECORD_INVALID');
    const publication = await this.store.getVersion(formId, versionId); if (!publication?.active) throw new HttpError(404, 'FORM_NOT_FOUND');
    validateAnswers(publication.form, answers);
    const attachmentsByQuestion = new Map();
    for (const file of decoded) {
      const question = publication.form.questions.find(q => q.id === file.question_id && ['attachment', 'attachments'].includes(q.type));
      if (!question) throw new HttpError(400, 'INVALID_ATTACHMENT_QUESTION');
      const saved = attachmentsByQuestion.get(question.id) ?? [];
      if (question.type === 'attachment' && saved.length) throw new HttpError(400, 'INVALID_ATTACHMENT_QUESTION');
      saved.push(file); attachmentsByQuestion.set(question.id, saved);
      const answerIds = question.type === 'attachments' ? (answers[question.id] ?? []).map(item => item?.id) : [answers[question.id]?.id];
      if (!answerIds.includes(file.id)) throw new HttpError(400, 'ATTACHMENT_ANSWER_MISMATCH');
    }
    for (const q of publication.form.questions) if (['attachment', 'attachments'].includes(q.type) && answers[q.id] != null && answers[q.id] !== '' && !attachmentsByQuestion.has(q.id)) throw new HttpError(400, 'ATTACHMENT_MISSING');
    let request = prior ?? reserved;
    if (!request) {
      const candidate = { fingerprint, state: 'pending', submission_id: id(), reference: `HR-${new Date().getUTCFullYear()}-${randomUUID().slice(0, 8).toUpperCase()}`, submitted_at: new Date().toISOString() };
      await this.store.reserveRequest(request_key, candidate);
      prior = await this.store.findRequest(request_key);
      if (!prior || prior.fingerprint !== fingerprint || prior.state !== 'pending' || !UUID.test(prior.submission_id ?? '') || typeof prior.reference !== 'string') throw new HttpError(503, 'REQUEST_RESERVATION_UNCONFIRMED');
      request = prior;
    }
    if (!prior) await this.store.reserveRequest(request_key, request);
    prior = await this.store.findRequest(request_key);
    if (!prior || prior.fingerprint !== fingerprint || !UUID.test(prior.submission_id ?? '') || typeof prior.reference !== 'string') throw new HttpError(503, 'REQUEST_RESERVATION_UNCONFIRMED');
    request = prior;
    if (!request.submitted_at) { request = { ...request, submitted_at: new Date().toISOString() }; await this.store.updatePendingRequest(request_key, request); }
    const submission = { id: request.submission_id, reference: request.reference, form_id: formId, version_id: versionId, language, form: structuredClone(publication.form), answers, submitted_at: request.submitted_at };
    const folder = await this.store.findOrCreateApplicantFolder(submission, request_key);
    submission.applicant_folder_id = folder.id;
    const attachments = [];
    for (let i = 0; i < decoded.length; i++) attachments.push({ question_id: decoded[i].question_id, name: decoded[i].name, mime: decoded[i].mime, ...(await this.store.upload(folder, decoded[i], i)) });
    const driveByClientId = new Map(decoded.map((file, i) => [file.id, attachments[i]]));
    const storedAnswers = structuredClone(answers);
    for (const q of publication.form.questions) if (q.type === 'attachment' && storedAnswers[q.id]?.id) storedAnswers[q.id] = driveByClientId.get(storedAnswers[q.id].id); else if (q.type === 'attachments' && Array.isArray(storedAnswers[q.id])) storedAnswers[q.id] = storedAnswers[q.id].map(file => driveByClientId.get(file.id)).filter(Boolean);
    submission.answers = storedAnswers;
    submission.attachments = attachments;
    await this.afterUpload?.({ request_key, submission_id: submission.id });
    const stillActive = await this.store.getVersion(formId, versionId);
    if (!stillActive?.active) throw new HttpError(404, 'FORM_NOT_FOUND');
    await this.store.saveSubmission(submission);
    const result = { id: submission.id, reference: submission.reference, submitted_at: submission.submitted_at };
    await this.store.completeRequest(request_key, { ...request, state: 'complete', result });
    return result;
  }
  async inbox() { return this.store.listSubmissions(); }
  async markConverted(submissionId, applicantId) {
    if (!UUID.test(submissionId ?? '') || !/^M-[0-9a-f-]{36}$/i.test(applicantId ?? '')) throw new HttpError(400, 'INVALID_CONVERSION');
    const item = (await this.store.listSubmissions()).find(x => x.id === submissionId);
    if (!item) throw new HttpError(404, 'SUBMISSION_NOT_FOUND');
    if (item.converted_application_id && item.converted_application_id !== applicantId) throw new HttpError(409, 'SUBMISSION_ALREADY_CONVERTED');
    if (!item.converted_application_id) { item.converted_application_id = applicantId; item.converted_at = new Date().toISOString(); await this.store.updateSubmission(item); }
    return { submission_id: item.id, applicant_id: item.converted_application_id, converted_at: item.converted_at };
  }
}
