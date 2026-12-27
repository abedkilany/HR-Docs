const hrApplicationTitle = String.fromEnvironment(
  'HR_APPLICATION_TITLE',
  defaultValue: 'Ali Baba Recruitment',
);
const recruitmentFormsEnabled = bool.fromEnvironment(
  'HR_FORMS_ENABLED',
  defaultValue: true,
);
const recruitmentFormsApiOrigin = String.fromEnvironment('HR_FORMS_API_ORIGIN');
const recruitmentFormsPublicOrigin = String.fromEnvironment(
  'HR_FORMS_PUBLIC_ORIGIN',
);
const recruitmentFormsWindowsDebug = bool.fromEnvironment(
  'HR_FORMS_WINDOWS_DEBUG',
  defaultValue: false,
);
const hrLocalProfile = String.fromEnvironment('HR_LOCAL_PROFILE');
const hrSourceSpreadsheetId = String.fromEnvironment(
  'HR_SOURCE_SPREADSHEET_ID',
);
const hrRecordsSpreadsheetId = String.fromEnvironment(
  'HR_RECORDS_SPREADSHEET_ID',
);
const hrWindowsCredentialTarget = String.fromEnvironment(
  'HR_WINDOWS_CREDENTIAL_TARGET',
  defaultValue: 'AliBabaRecruitment/GoogleOAuth/v1',
);
