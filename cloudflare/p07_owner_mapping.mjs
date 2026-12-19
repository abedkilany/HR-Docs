// P07-specific approved source-group census. No job IDs or applicant data.
// "other" is only a family classification, not an individual job assignment.
export const sourceGroups=Object.freeze([
 ['form','Data Entry | ادخال بيانات','data_entry',96],
 ['journal','data','data_entry',1],
 ['form','موارد بشرية | Human Resources (HR)','human_resources',18],
 ['form','Fresh Food (frifge, meats, vegetables) | الأغذية الطازجة(قسم البرادات-لحوم-خضار)','fresh_food',30],
 ['form','fresh','fresh_food',1],
 ['journal','fresh','fresh_food',2],
 ['form','Warehouse | المستودع','warehouse',45],
 ['form','warehouse','warehouse',2],
 ['journal','warehouse','warehouse',3],
 ['form','Cashier | كاشير','cashier',61],
 ['form','cash','cashier',8],
 ['journal','cash','cashier',6],
 ['form','Procurement/Purchasing | المشتريات','procurement',49],
 ['form','buy','procurement',2],
 ['form','Marketing | تسويق','marketing',17],
 ['form','market','marketing',6],
 ['form','Manager/Supervisor | مدير','management',32],
 ['form','manager','management',5],
 ['form','other','other',1],
 ['journal','other','other',27],
 ['form','Accounting | محاسبة','accounting',18],
 ['form','Events | الفعاليات','events',38],
 ['form','events','events',1],
 ['journal','sales','sales',5],
].map(Object.freeze));
const key=(type,label)=>JSON.stringify([type,label]);
const approved=new Map(sourceGroups.map(([type,label,family,count])=>[key(type,label),{family,count}]));

// Validate all active source records, including those that will remain historical.
export function verifyOwnerMapping(records,classify){
 const counts=new Map(),families=new Map();
 for(const record of records){
  const k=key(record.source_key.split(':')[0],record.original_job);
  const entry=approved.get(k);
  if(!entry||classify(record.original_job).key!==entry.family)throw Error('P07_OWNER_MAPPING_UNKNOWN_GROUP');
  counts.set(k,(counts.get(k)??0)+1);
  families.set(entry.family,(families.get(entry.family)??0)+1);
 }
 if(counts.size!==24||records.length!==474||families.size!==12||
    [...approved].some(([k,e])=>counts.get(k)!==e.count))throw Error('P07_OWNER_MAPPING_COUNT_DRIFT');
 return {groups:counts.size,records:records.length,families:families.size};
}
