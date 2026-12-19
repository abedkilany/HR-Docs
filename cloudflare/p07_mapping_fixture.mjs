import {createHash} from 'node:crypto';
const form=[
 ['Data Entry | ادخال بيانات',96],['موارد بشرية | Human Resources (HR)',18],
 ['Fresh Food (frifge, meats, vegetables) | الأغذية الطازجة(قسم البرادات-لحوم-خضار)',30],
 ['fresh',1],['Warehouse | المستودع',45],['warehouse',2],['Cashier | كاشير',61],['cash',8],
 ['Procurement/Purchasing | المشتريات',49],['buy',2],['Marketing | تسويق',17],['market',6],
 ['Manager/Supervisor | مدير',32],['manager',5],['other',1],['Accounting | محاسبة',18],
 ['Events | الفعاليات',38],['events',1],
];
const journal=[['data',1],['fresh',2],['warehouse',3],['cash',6],['other',27],['sales',5]];
const groups=[...form.map(([label,n])=>['form',label,n]),...journal.map(([label,n])=>['journal',label,n])];
export const digest=x=>createHash('sha256').update(x).digest('hex');
export function records(){
 const rows=[];
 // Interleave groups so the synthetic invalid records do not erase a whole family.
 for(let j=0;j<96;j++)for(const [kind,label,n] of groups)if(j<n)rows.push([kind,label]);
 const statuses=[...Array(406).fill('new'),...Array(31).fill('review'),...Array(18).fill('rejected'),...Array(7).fill('approved'),...Array(4).fill('hold'),...Array(3).fill('interview'),'hired','hired','noShow','noShow','noShow'];
 return rows.map(([kind,label],i)=>({id:digest('id-'+i),source_key:kind+':case-'+i,deleted:0,original_job:label,original_state_json:JSON.stringify(statuses[i]),full_name:'Synthetic '+i,phone:i<5?'1':'1234567',email:''}));
}
