import {node,table} from './content.js';
export const missingFieldLabels={later:'القراءة اللاحقة',credit:'الرصيد الدائن',paid:'التسديد'};
export function missingFieldText(row){return (row.missingFields||[]).map(k=>missingFieldLabels[k]).filter(Boolean).join('، ')||'—';}
export function classifyImportRow(row){if(row.noData||!/^\d{11}$/.test(row.account||'')||!row.name||row.name==='لا توجد بيانات'||!row.issue||[row.gross,row.paid,row.remaining].some(v=>v==null||!Number.isFinite(v)))return 'missing';if([row.gross,row.paid,row.remaining].every(v=>v===0))return 'zero';return null;}
export function isUnregisteredImportRow(row){return !row.reviewSaved&&['missing','zero','invalid_account','duplicate_file','formula_cell','invalid_amount','ambiguous','conflict','not_in_scope','review_saved'].includes(row.status);}
const rejectionLabels={missing:'بيانات مفقودة',zero:'بيانات صفرية غير مسجلة',invalid_account:'رقم حساب غير صالح',duplicate_file:'رقم حساب مكرر في الملف',formula_cell:'خلية محسوبة تحتاج مراجعة',invalid_amount:'بيانات مالية أو تاريخ غير صالح',ambiguous:'تسديد غير واضح',conflict:'المبالغ غير متطابقة',not_in_scope:'خارج تكليف المدقق'};
export async function importReviewPanel(client,panel){
 const status=node('p','','note'),items=node('div'),pager=node('div','','bar'),prev=node('button','السابق'),next=node('button','التالي'),pageLabel=node('span');
 const heading=node('h3','بيانات مفقودة');panel.append(status,heading,items,pager);pager.append(prev,pageLabel,next);
 prev.type=next.type='button';let page=0,seq=0;
 const cols=['account','name','meter','subscription','issue','gross','later','credit','paid','remaining','category','alley','house'];
 const hdr=['رقم الحساب','الاسم','رقم المقياس','رقم الاشتراك','التاريخ','الكلي','القراءة اللاحقة','الرصيد الدائن','المسدد','المتبقي','الصنف','الزقاق','الدار'];
 const val=(x,k)=>{const raw=x.sourceValues?.[k]??x[k];return raw==null||raw===''||raw==='لا توجد بيانات'?'لا توجد بيانات':String(raw);};
 const fmt=n=>Number(n||0).toLocaleString('en-US');
 async function load(){const id=++seq;status.textContent='جاري تحميل البيانات المفقودة…';prev.disabled=next.disabled=true;
  const [r,total]=await Promise.all([client.from('alnoor_auditor_unregistered_rows').select('row_number,payload,created_at,import_id',{count:'exact'}).order('created_at',{ascending:false}).order('import_id').order('row_number').range(page*50,page*50+49),client.from('alnoor_account_overview').select('subscription_id',{head:true,count:'exact'})]);
  if(id!==seq||!panel.isConnected)return;
  if(r.error||total.error){status.textContent='تعذر قراءة البيانات المفقودة.';return;}
  const count=r.count??0;status.textContent='المشتركون المسجلون: '+fmt(total.count)+' | البيانات المفقودة غير المسجلة: '+fmt(count);
  heading.textContent='بيانات مفقودة — '+fmt(count)+' سجل';
  items.replaceChildren(count?table(['تسلسل','صف الملف',...hdr,'سبب عدم التسجيل'],r.data.map((x,i)=>[page*50+i+1,x.row_number,...cols.map(k=>val(x.payload,k)),rejectionLabels[x.payload.status]||'بيانات مفقودة'])):node('p','لا توجد سجلات غير مسجلة.','note'));
  pageLabel.textContent='صفحة '+(page+1)+' من '+Math.max(1,Math.ceil(count/50));prev.disabled=page===0;next.disabled=(page+1)*50>=count;
 }
 prev.onclick=()=>{page=Math.max(0,page-1);void load();};next.onclick=()=>{page++;void load();};await load();
}
