-- Read-only diagnostics for the configured DEV database only. Not run remotely.
-- Catalog IDs and aggregate counts only; no applicant names, emails, phone numbers or tokens.
SELECT name,type,sql FROM sqlite_schema WHERE name LIKE 'hr_%' AND type IN ('table','index') ORDER BY type,name;
SELECT version,digest,applied_at_ms FROM hr_schema_migrations ORDER BY version;
SELECT id,code,name_ar,name_en,enabled FROM hr_departments ORDER BY code,id;
SELECT j.id,j.department_id,j.title_ar,j.title_en,j.enabled,d.enabled AS department_enabled FROM hr_jobs j JOIN hr_departments d ON d.id=j.department_id ORDER BY j.department_id,j.id;
SELECT status,COUNT(*) AS count FROM hr_applications GROUP BY status ORDER BY status;
SELECT COUNT(*) AS workflow_rows FROM hr_application_workflow;
SELECT COUNT(*) AS attachment_rows,COALESCE(SUM(size_bytes),0) AS declared_attachment_bytes FROM hr_attachments;
