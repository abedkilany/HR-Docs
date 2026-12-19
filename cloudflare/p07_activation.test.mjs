import test from 'node:test';
import assert from 'node:assert/strict';
import {records} from './p07_mapping_fixture.mjs';
import {prepareP07Applications} from './p07_activation.mjs';

test('only supported, valid records activate with preserved classification; exceptions stay historical',()=>{const result=prepareP07Applications(records());assert.equal(result.applications.length,464);assert.equal(result.historical,10);assert.deepEqual(result.historicalByReason,{unsupported_status:5,invalid_required_contact:5});assert.equal(new Set(result.applications.map(x=>x.family_key)).size,12);const original=result.applications.find(x=>x.original_job==='Data Entry | ادخال بيانات');assert.equal(original.original_job,'Data Entry | ادخال بيانات');assert.ok(['legacy:form','legacy:journal'].includes(original.source_label));assert.equal(result.applications.filter(x=>x.status==='hired'||x.status==='noShow').length,0)});
test('unknown labels, duplicate identities, and tombstones fail closed',()=>{const unknown=records();unknown[0].original_job='invented';assert.throws(()=>prepareP07Applications(unknown),/UNKNOWN_JOB_LABEL/);const duplicate=records();duplicate[1].id=duplicate[0].id;assert.throws(()=>prepareP07Applications(duplicate),/P07_SOURCE_IDENTITY_INVALID/);const tombstone=records();tombstone[0].deleted=1;assert.throws(()=>prepareP07Applications(tombstone),/P07_SOURCE_IDENTITY_INVALID/)});

test('owner census rejects source-kind and per-label drift even when total and families are unchanged',()=>{
 const wrongKind=records();const row=wrongKind.find(x=>x.original_job==='data');row.source_key='form:wrong-kind';
 assert.throws(()=>prepareP07Applications(wrongKind),/P07_OWNER_MAPPING_UNKNOWN_GROUP/);
 const wrongCount=records();const first=wrongCount.find(x=>x.original_job==='fresh'&&x.source_key.startsWith('form:'));
 first.original_job='Fresh Food (frifge, meats, vegetables) | الأغذية الطازجة(قسم البرادات-لحوم-خضار)';
 assert.throws(()=>prepareP07Applications(wrongCount),/P07_OWNER_MAPPING_COUNT_DRIFT/);
 const withinGroups=records();const original=withinGroups.find(x=>x.original_job==='Cashier | كاشير');
 original.original_job='cash';
 assert.throws(()=>prepareP07Applications(withinGroups),/P07_OWNER_MAPPING_COUNT_DRIFT/);
});
