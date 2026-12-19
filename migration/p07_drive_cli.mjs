import {uploadLocalDrive,googleUploadDriver} from './p07_drive_local.mjs';
const [sourceRoot,mirrorRoot,output,flag]=process.argv.slice(2);
try{
 if(!sourceRoot||!mirrorRoot||!output||(flag&&flag!=='--resume'))throw Error('USAGE');
 const token=process.env.HR_P07_DRIVE_ACCESS_TOKEN,folder=process.env.HR_P07_DRIVE_FOLDER_ID,expectedAccount=process.env.HR_P07_RUNTIME_DRIVE_ACCOUNT_ID;
 if(!token||!folder||!expectedAccount)throw Error('DRIVE_CREDENTIAL_FOLDER_OR_RUNTIME_ID_REQUIRED');
 console.log(JSON.stringify(await uploadLocalDrive({sourceRoot,mirrorRoot,output,folder,expectedAccount,driver:googleUploadDriver(token),resume:flag==='--resume'})));
}catch(e){console.error('DRIVE_UPLOAD_STOP: '+(/^[A-Z0-9_]+$/.test(e.message)?e.message:'PRIVATE_UPLOAD_ERROR'));process.exitCode=2}
