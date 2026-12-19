SELECT 'schema' AS kind, json_object('name',name,'type',type,'sql',sql) AS payload FROM sqlite_schema WHERE name GLOB 'hr_*' AND sql IS NOT NULL
UNION ALL SELECT 'ledger',json_object('version',version,'digest',digest) FROM hr_schema_migrations
UNION ALL SELECT 'department',json_object('id',id,'code',code,'name_ar',name_ar,'name_en',name_en,'enabled',enabled) FROM hr_departments
UNION ALL SELECT 'job',json_object('id',j.id,'department_id',j.department_id,'title_ar',j.title_ar,'title_en',j.title_en,'enabled',j.enabled) FROM hr_jobs j
UNION ALL SELECT 'counts',json_object('applications',(SELECT COUNT(*) FROM hr_applications),'workflow',(SELECT COUNT(*) FROM hr_application_workflow),'attachments',(SELECT COUNT(*) FROM hr_attachments),'attachment_bytes',(SELECT COALESCE(SUM(size_bytes),0) FROM hr_attachments),'portal_submissions',(SELECT COUNT(*) FROM hr_portal_submissions));
