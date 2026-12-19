# استعادة P07 المحلية

1. احفظ نسخة SQL الحالية قبل أي تغيير جديد، ثم افحص هوية قاعدة DEV: `ali-baba-hr-v050-dev` ومعرّفها `0ef4df2e-ae62-471e-babf-8c2e651de930`.
2. افحص نسخة الاستعادة والملفات على C دون تغيير DEV:

   ```powershell
   node migration/local_recovery.mjs verify 'V:\Projects\HR_Docs\P07_Local_Recovery_20261218_174225\DEV_Before_Operational.sql' 'V:\Projects\HR_Docs\P07_Backup_20261218_003514' 'C:\Users\<local-user>\P07_Local_Recovery_20261218_174225'
   ```

3. النتيجة المقبولة `LOCAL_BACKUP_PASS` و`restore: PASS`، مع SHA-256 المذكور في checkpoint. أداة التحقق تستعيد SQL في ذاكرة SQLite وتفحص سلامة العلاقات والأرشيف؛ لا تمس DEV.
4. عند الحاجة إلى استعادة سحابية، أنشئ قاعدة D1 **فارغة ومعزولة على DEV**، واستورد ملف SQL الموثق إليها، ثم قارِن الجداول والعدد والبصمات قبل أي تحويل للتطبيق. لا تستورد فوق قاعدة DEV الحالية ولا تحذف البيانات القائمة. يتطلب تحويل التطبيق قراراً منفصلاً بعد التحقق.
5. النسخة C تحتوي `manifest.json` و`files`؛ لكل ملف بصمة SHA-256 في الـmanifest. اترك نسخ V القديمة كما هي.
