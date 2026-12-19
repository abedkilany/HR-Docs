// Offline in-memory rehearsal only. No accepting a DB path/remote client and no release of remote writes.
import {DatabaseSync} from 'node:sqlite';
import {schema as quarantineSchema,prepareRemote} from './remote_d1.mjs';
import {prepareActivation} from './activation.mjs';
import {digest} from './source_snapshot.mjs';
import {schema,schemaDigest,version} from '../cloudflare/historical_schema.mjs';
export async function runtimeReview(input,review,{failAfter=null}={}){
 const remote=prepareRemote(input),plan=prepareActivation(input,review),db=new DatabaseSync(':memory:');
 try{
 db.exec('PRAGMA foreign_keys=ON');for(const sql of quarantineSchema)db.exec(sql);for(const sql of schema)db.exec(sql);
 db.prepare('INSERT INTO p07_remote_run VALUES(1,?,?,?,?,?,?,?,?)').run(remote.identity.accountId,remote.identity.databaseId,remote.planSha256,remote.sourceSha256,remote.targetSha256,remote.units.length,remote.units.length,'QUARANTINE_ONLY');
 const active=new Map(plan.projections.map(x=>[x.sourceKey,x])),hist=new Map(plan.history.map(x=>[x.unitKey,x])),ids=new Map();
 for(const [i,u] of remote.units.entries()){
  db.prepare('INSERT INTO p07_remote_units VALUES(?,?,?,?,?)').run(i,u.unit_key,u.kind,u.payload_sha256,JSON.stringify(u.payload));
  if(u.kind==='record'){const r=u.payload.remote;db.prepare('INSERT INTO p07_remote_records VALUES(?,?,?,?,?,?,?,?)').run(r.sourceKey,u.unit_key,u.payload.source.sourceSha256,r.sourceKind,JSON.stringify(r.originalStatus),r.disposition,r.candidateId,JSON.stringify(r));}
 }
 const sh=await schemaDigest();let count=0,writes=0;const tick=()=>{if(++writes===failAfter)throw Error('INJECTED_REVIEW_FAILURE');};
 db.exec('BEGIN IMMEDIATE');try{
  for(const u of remote.units.filter(x=>x.kind==='record')){const r=u.payload.remote,a=active.get(r.sourceKey),h=hist.get(u.unit_key);if(!!a===!!h)throw Error('REVIEW_COVERAGE');const disposition=a?'activation_proposed':h.action;if(r.disposition==='tombstone'&&disposition!=='preserve_tombstone')throw Error('TOMBSTONE');const id=digest(['runtime-review-v1',r.sourceKey]);ids.set(r.sourceKey,id);const t=u.payload.timestamp;
  db.prepare('INSERT INTO p07_runtime_records VALUES(?,?,?,?,?,?,?,?,?,?)').run(id,u.unit_key,r.sourceKey,u.payload_sha256,disposition,JSON.stringify(r.originalStatus),r.sourceLabel,a?.status??null,t?.createdAtMs??null,t?.updatedAtMs??null);count++;tick();}
  for(const link of plan.links){const id=ids.get(link.sourceKey);if(!active.has(link.sourceKey)||!id)throw Error('LINK_WITHOUT_CANDIDATE');db.prepare('INSERT INTO p07_runtime_links VALUES(?,?,?,?)').run(link.fileKey,id,link.occurrenceSha256,link.status);tick();}
  db.prepare('INSERT INTO p07_runtime_release VALUES(1,?,?,?,?,?,?,?)').run(version,sh,remote.planSha256,plan.planSha256,count,plan.links.length,'REVIEW_ONLY');tick();db.exec('COMMIT');
 }catch(e){db.exec('ROLLBACK');if(e.message!=='INJECTED_REVIEW_FAILURE')throw e;const n=db.prepare('SELECT (SELECT COUNT(*) FROM p07_runtime_records)+(SELECT COUNT(*) FROM p07_runtime_links)+(SELECT COUNT(*) FROM p07_runtime_release) AS n').get().n;if(n!==0)throw Error('ROLLBACK_FAILED');return {rolledBack:true,db};}
 return {db,rolledBack:false,records:count,links:plan.links.length,remoteWrites:0,operationalWrites:0};
 }catch(e){db.close();throw e;}
}
