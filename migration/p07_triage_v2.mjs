// Offline interactive review of the redacted, private triage model.
import {readFileSync,writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {analyzeP07} from './p07_triage.mjs';

const [source,sql,out]=process.argv.slice(2);
const fail=x=>{throw Error(x)};
function render(report){
 const data=JSON.stringify(report).replaceAll('<','\\u003c').replaceAll('>','\\u003e').replaceAll('&','\\u0026');
 return `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'none'; img-src 'none'; form-action 'none'"><title>P07 — مراجعة القرارات</title><style>
 body{font:15px system-ui,Segoe UI,Tahoma,sans-serif;background:#f4f6f5;color:#142922;margin:0}header{background:#173a32;color:white;padding:22px 5%}h1{margin:0 0 6px;font-size:24px}main{max-width:1100px;margin:auto;padding:18px}button,input,select{font:inherit;padding:8px;border:1px solid #aebdb6;border-radius:6px;background:white}button{cursor:pointer}.nav{display:flex;gap:8px;flex-wrap:wrap;margin:15px 0}.card{background:white;border:1px solid #d4dfd9;border-radius:9px;padding:14px;margin:10px 0}.muted{color:#53695f}.tag{display:inline-block;background:#e5f1ea;border-radius:12px;padding:3px 9px;margin:2px}.warn{background:#fff2d8;padding:12px;border-radius:8px}button.active{background:#155e4b;color:white}.row{display:flex;gap:10px;align-items:center;flex-wrap:wrap}input[type=text]{min-width:230px}.bar{display:flex;gap:8px;flex-wrap:wrap}#list{max-height:70vh;overflow:auto}small{color:#53695f}
 </style></head><body><header><h1>P07 — مراجعة القرارات</h1><div>محلي وخاص · لا اتصال بالشبكة ولا تعديل لـDEV أو Legacy</div></header><main><p class="warn">صفر مطابقة مؤكدة مع وظائف DEV. اعتماد تجميع التسميات لا يفعّل سجلاً. تصدير القرارات ينشئ ملف JSON محلياً فقط.</p><div id="summary" class="bar"></div><div class="nav"><button data-tab="jobs" class="active">12 عائلة وظيفية</button><button data-tab="excel">41 حالة Excel</button><button data-tab="files">9 ملفات معزولة</button><button id="batch" hidden>اعتماد العزل التاريخي لـ37 حالة متشابهة</button><button id="download">تنزيل القرارات</button></div><div id="filters" class="bar"></div><div id="list"></div></main><script id="data" type="application/json">${data}</script><script>
 const report=JSON.parse(document.getElementById('data').textContent);
 const decisions={version:1,sourceSha256:report.sourceSha256,manifestSha256:report.manifestSha256,catalogSha256:report.catalogSha256,jobFamilies:{},excel:{},blocked:{}};
 let tab='jobs',filter='all';const list=document.getElementById('list');
 const el=(tag,text,cls)=>{const x=document.createElement(tag);if(text!==null)x.textContent=text;if(cls)x.className=cls;return x};
 const select=(parent,options,current,onchange)=>{const x=el('select',null);for(const [value,label] of options){const o=el('option',label);o.value=value;x.append(o)}x.value=current;x.onchange=()=>onchange(x.value);parent.append(x)};
 for(const [k,v] of Object.entries(report.summary))if(typeof v==='number')document.getElementById('summary').append(el('span',k+': '+v,'tag'));
 document.querySelectorAll('[data-tab]').forEach(b=>b.onclick=()=>{tab=b.dataset.tab;filter='all';document.querySelectorAll('[data-tab]').forEach(x=>x.classList.toggle('active',x===b));draw()});
 const focused=x=>x.suggestion==='REVIEW_SINGLE_IDENTITY_WITH_DEPARTMENT_CONFLICT'||x.candidateCount>1&&x.matchTypes.includes('name_and_phone');
 document.getElementById('batch').onclick=()=>{for(const x of report.excel)if(!focused(x))decisions.excel[x.reviewId]='historical_only';draw()};
 document.getElementById('download').onclick=()=>{const url=URL.createObjectURL(new Blob([JSON.stringify(decisions,null,2)],{type:'application/json'})),a=el('a',null);a.href=url;a.download='P07_Owner_Reviewed_Decisions.json';a.click();setTimeout(()=>URL.revokeObjectURL(url),1000)};
 function draw(){list.replaceChildren();const filters=document.getElementById('filters');filters.replaceChildren();document.getElementById('batch').hidden=tab!=='excel';const rows=tab==='jobs'?report.jobs:tab==='excel'?report.excel:report.blocked;
  const group=x=>tab==='jobs'?(x.caveat?'يحتاج قراراً بشأن الاسم':'تسميات مصدر واضحة'):tab==='excel'?x.reason:x.recovery;
  for(const k of ['all',...new Set(rows.map(group))]){const b=el('button',k==='all'?'الكل':k);b.classList.toggle('active',filter===k);b.onclick=()=>{filter=k;draw()};filters.append(b)}
  for(const x of rows){if(filter!=='all'&&filter!==group(x))continue;const c=el('section',null,'card');if(tab==='jobs'){
    c.append(el('h3',x.family+' · '+x.records+' سجل'),el('p',x.caveat||'توافق في تسمية المصدر؛ لا توجد وظيفة DEV مطابقة.','muted'));
    for(const s of x.sourceGroups)c.append(el('span',s.label+' ('+s.records+')','tag'));
    const row=el('div',null,'row'),choices=x.family==='other'?[['','قرار المالك مطلوب'],['split','فصل السجلات'],['historical_only','عزل تاريخي']]:[['','قرار المالك مطلوب'],['approve_alias','اعتماد تجميع التسميات'],['split','فصل المجموعة'],['historical_only','عزل تاريخي']];
    select(row,choices,decisions.jobFamilies[x.family]?.action||'',v=>{if(v)decisions.jobFamilies[x.family]={action:v,jobId:null};else delete decisions.jobFamilies[x.family]});
    row.append(el('small','ربط وظيفة DEV ينتظر إنشاء كتالوج فعلي موثّق.'));c.append(row);
  }else if(tab==='excel'){
    c.append(el('h3','Excel — السطر '+x.row+' · '+x.reason),el('p','مرشحون: '+x.candidateCount+' · '+(x.matchTypes.join('، ')||'لا يوجد')+' · '+x.suggestion,'muted'));
    if(x.candidateIds.length)c.append(el('small','معرّفات مرشحة: '+x.candidateIds.map(v=>v.slice(0,12)).join('، ')));
    select(c,[['','معزول بانتظار القرار'],['historical_only','اعتماد العزل التاريخي'],['review_link','مراجعة الربط فردياً']],decisions.excel[x.reviewId]||'',v=>{if(v)decisions.excel[x.reviewId]=v;else delete decisions.excel[x.reviewId]});
  }else{
    c.append(el('h3',x.mimeType+' · '+x.key.slice(0,12)),el('p','صف المصدر: '+x.sourceFormRows.join('، ')+' · ارتباط المصدر بسجل واحد مؤكد · '+x.recovery,'muted'));
    const choices=x.recovery==='PDF_EXPORT_POSSIBLE_PENDING_ACCESS_CONTENT_AND_HASH'?[['','يبقى معزولاً'],['archive_only','اعتماد الحفظ التاريخي'],['review_export','مراجعة تصدير نسخة مشتقة']]:[['','يبقى معزولاً'],['archive_only','اعتماد الحفظ التاريخي']];
    select(c,choices,decisions.blocked[x.key]||'',v=>{if(v)decisions.blocked[x.key]=v;else delete decisions.blocked[x.key]});
  }list.append(c)}
 }draw();
 </script></body></html>`;
}
try{if(!source||!sql||!out)fail('USAGE');const r=analyzeP07(source,sql),focused=r.excel.filter(x=>x.suggestion==='REVIEW_SINGLE_IDENTITY_WITH_DEPARTMENT_CONFLICT'||x.candidateCount>1&&x.matchTypes.includes('name_and_phone'));if(focused.length!==4)fail('FOCUSED_REVIEW_COUNT_DRIFT');r.summary.excelFocusedOwnerReview=focused.length;r.summary.excelBatchHistoricalProposal=r.excel.length-focused.length;r.summary.certainSourceAliasRecords=r.jobs.filter(x=>['warehouse','events'].includes(x.family)).reduce((n,x)=>n+x.records,0);writeFileSync(join(out,'P07_Triage_Private_v4.json'),JSON.stringify(r,null,2)+'\n',{flag:'wx'});writeFileSync(join(out,'P07_Triage_Private_v4.html'),render(r),{flag:'wx'});console.log(JSON.stringify(r.summary))}catch(e){console.error('P07_TRIAGE_V2_STOP: '+(/^[A-Z0-9_]+$/.test(e.message)?e.message:'PRIVATE_ANALYSIS_ERROR'));process.exitCode=2}
