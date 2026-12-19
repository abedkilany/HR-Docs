// Candidate for an explicitly isolated D1 binding. No endpoint or live deployment is registered.
import {rehearseRemoteAdapter} from './remote_d1.mjs';
// The caller must supply an independent verified binding identity; a binding itself cannot prove its UUID.
export async function rehearseQuarantineBinding({db,plan,verifyBindingIdentity,options={}}){
 if(typeof verifyBindingIdentity!=='function'||typeof db?.batch!=='function'||typeof db?.prepare!=='function')throw Error('BINDING_IDENTITY_PROOF_REQUIRED');
 const client={verifyIdentity:verifyBindingIdentity,async batch(statements){const ready=statements.map(s=>{const p=db.prepare(s.sql);return s.params.length?p.bind(...s.params):p;});const rows=await db.batch(ready);if(!Array.isArray(rows)||rows.length!==ready.length||rows.some(r=>r?.success!==true||!Array.isArray(r.results)))throw Error('BINDING_BATCH_UNKNOWN');return rows;}};
 return rehearseRemoteAdapter(client,plan,options);
}
