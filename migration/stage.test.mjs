import test from 'node:test';import assert from 'node:assert/strict';import {stage} from './stage.mjs';
const row=['2024-01-01','Dept','Name','12345','x@example.invalid','','','','','','https://drive.google.com/open?id=abc'];
const s=()=>({version:1,headers:[['Timestamp','Department','Name','Phone','Email','Residence','DOB','Marital','Nationality','Employment','CV Link']],formRows:[row],dateSerialRows:[[45292]],databaseRows:[row],databaseKeyRows:[['key']],journalRows:[],legacyRows:[],files:[{id:'abc',mime_type:'application/msword',size:100,can_download:true}]});
test('preserves unsupported original reference and answers',()=>{let a=s(),r=stage(a,structuredClone(a));assert.equal(r.records.length,1);assert.equal(r.records[0].raw.answers.length,11);assert.equal(r.attachments[0].policy,'preserve_original_reference');assert.equal(r.attachments[0].contentVerified,false);assert.equal(r.gate,'BLOCKED_NO_IMPORT')});
test('deterministic staging',()=>{let a=s();assert.deepEqual(stage(a,a),stage(a,a))});
test('rejects drift',()=>{let a=s(),b=structuredClone(a);b.files[0].size++;assert.throws(()=>stage(a,b),/SOURCE_CHANGED/)});
test('supported files still require byte verification',()=>{let a=s();a.files[0].mime_type='application/pdf';assert.equal(stage(a,a).attachments[0].policy,'verify_bytes_before_copy')});
