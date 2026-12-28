import { HttpError } from './domain.mjs';

const LEASE_MS = 180_000;

// D1 stores only an idempotency receipt and lease metadata. Applicant payloads,
// answers, and file bytes remain in Google Sheets and Google Drive.
export class D1RequestCoordinator {
  constructor(database, { now = () => Date.now(), leaseMs = LEASE_MS, newToken = () => crypto.randomUUID() } = {}) {
    if (!database?.prepare) throw new Error('FORMS_D1_REQUIRED');
    this.db = database;
    this.now = now;
    this.leaseMs = leaseMs;
    this.newToken = newToken;
  }

  async run(key, fingerprint, candidateFactory, work) {
    const candidate = candidateFactory();
    const at = this.now();
    await this.db.prepare(`INSERT OR IGNORE INTO form_request_coordination
      (request_key, fingerprint, submission_id, reference, submitted_at, state, lease_token, lease_until, updated_at)
      VALUES (?, ?, ?, ?, ?, 'pending', NULL, 0, ?)`)
      .bind(key, fingerprint, candidate.submission_id, candidate.reference, candidate.submitted_at, at).run();

    let record = await this.get(key);
    if (!record || record.fingerprint !== fingerprint) throw new HttpError(409, 'REQUEST_KEY_CONFLICT');
    if (record.state === 'complete') return record.result;

    const leaseToken = this.newToken(), leaseUntil = this.now() + this.leaseMs;
    const claimed = await this.db.prepare(`UPDATE form_request_coordination
      SET lease_token = ?, lease_until = ?, updated_at = ?
      WHERE request_key = ? AND fingerprint = ? AND state = 'pending'
      AND (lease_token IS NULL OR lease_until <= ?)
      RETURNING request_key`)
      .bind(leaseToken, leaseUntil, this.now(), key, fingerprint, this.now()).first();
    if (!claimed) {
      record = await this.get(key);
      if (record?.fingerprint !== fingerprint) throw new HttpError(409, 'REQUEST_KEY_CONFLICT');
      if (record?.state === 'complete') return record.result;
      throw new HttpError(503, 'SUBMISSION_IN_PROGRESS');
    }

    const heartbeat = setInterval(() => {
      this.db.prepare(`UPDATE form_request_coordination SET lease_until = ?, updated_at = ?
        WHERE request_key = ? AND state = 'pending' AND lease_token = ?`)
        .bind(this.now() + this.leaseMs, this.now(), key, leaseToken).run().catch(() => {});
    }, Math.max(1_000, Math.floor(this.leaseMs / 3)));
    try {
      const result = await work(record);
      const saved = await this.db.prepare(`UPDATE form_request_coordination
        SET state = 'complete', result_json = ?, lease_token = NULL, lease_until = 0, updated_at = ?
        WHERE request_key = ? AND fingerprint = ? AND state = 'pending' AND lease_token = ?
        RETURNING request_key`)
        .bind(JSON.stringify(result), this.now(), key, fingerprint, leaseToken).first();
      if (!saved) throw new HttpError(503, 'REQUEST_COMPLETION_UNCONFIRMED');
      return result;
    } catch (error) {
      await this.db.prepare(`UPDATE form_request_coordination
        SET lease_token = NULL, lease_until = 0, updated_at = ?
        WHERE request_key = ? AND state = 'pending' AND lease_token = ?`)
        .bind(this.now(), key, leaseToken).run().catch(() => {});
      throw error;
    } finally {
      clearInterval(heartbeat);
    }
  }

  async get(key) {
    const row = await this.db.prepare(`SELECT request_key, fingerprint, submission_id, reference, submitted_at, state, result_json
      FROM form_request_coordination WHERE request_key = ?`).bind(key).first();
    if (!row) return null;
    let result = null;
    if (row.state === 'complete') {
      try { result = JSON.parse(row.result_json); } catch { throw new HttpError(503, 'REQUEST_RECORD_INVALID'); }
      if (!result || result.id !== row.submission_id || result.reference !== row.reference) throw new HttpError(503, 'REQUEST_RECORD_INVALID');
    }
    return { fingerprint: row.fingerprint, submission_id: row.submission_id, reference: row.reference, submitted_at: row.submitted_at, state: row.state, result };
  }
}
