import './demo-payment.css';
import {downloadReportPdf} from './manager-tools.js';

const warning='تجريبي — لا يمثل تسديداً مالياً حقيقياً';
const gatewayName='بوابة الشركة التجريبية';
const statuses={succeeded:'ناجحة',failed:'فاشلة',pending:'معلقة',cancelled:'ملغاة',expired:'انتهت المهلة',interrupted:'انقطع الاتصال',refunded:'مستردة'};
const money=v=>v==null?'—':Number(v).toLocaleString('ar-IQ')+' د.ع';
const date=v=>v?new Intl.DateTimeFormat('ar-IQ',{dateStyle:'medium',timeStyle:'short',timeZone:'Asia/Baghdad'}).format(new Date(v)):'—';
const errors={disabled:'الدفع الإلكتروني معطل حالياً.',invalid:'تحقق من البيانات المدخلة.',amount:'لا يوجد مبلغ قابل للتسديد بهذا الخيار، أو يتجاوز المبلغ الرصيد التجريبي.',balance:'لا يتوفر رصيد تجريبي لهذه العملية.',changed:'تغير الرصيد التجريبي. راجع المبلغ مرة أخرى.',duplicate:'استُخدم الرقم المرجعي لطلب مختلف.',transition:'حالة العملية لا تسمح بهذا الإجراء.',unavailable:'السجل غير متاح.'};
const el=(tag,text='',className='')=>{const e=document.createElement(tag);e.textContent=text;e.className=className;return e;};
const button=(text,onclick,secondary=false)=>{const b=el('button',text,secondary?'secondary':'');b.type='button';b.onclick=onclick;return b;};
function label(text,input){const l=el('label',text);input.setAttribute('aria-label',text);l.append(input);return l;}
function select(entries,empty){const s=el('select');if(empty)s.append(new Option(empty,''));for(const [key,value] of Object.entries(entries))s.append(new Option(value,key));return s;}
export function demoPaymentGateway(client){
 // All persistence, amount calculations and simulations run behind this adapter.
 return {async request(action,data={}){
  const r=await client.rpc('alnoor_demo_payment',{p_action:action,p_data:data});
  if(r.error)throw Error(r.error.code==='42501'?'هذا الإجراء غير متاح لحسابك.':'تعذر الاتصال بخدمة الدفع التجريبي.');
  if(r.data?.error){const e=Error(errors[r.data.error]||errors.invalid);e.business=true;throw e;}
  return r.data;
 }};
}
function shell(parent,title){
 const root=el('section','','demo-payment scope-section'),status=el('p','','demo-feedback');
 status.setAttribute('role','status');
 root.append(el('h3',title),el('p','خدمة الدفع الإلكتروني متاحة حالياً بالوضع التجريبي لحين استكمال الربط مع بوابات الدفع المعتمدة.','demo-warning'),status);
 parent.append(root);return {root,status};
}
function metrics(data){
 const grid=el('div','','demo-metrics');
 for(const [name,value] of data){const card=el('div','','demo-metric');card.append(el('span',name),el('strong',String(value)));grid.append(card);}
 return grid;
}
const columns=['رقم العملية','الحساب','التاريخ والوقت','الوسيلة','المبلغ التجريبي','المتبقي التجريبي','الحالة'];
const rowValues=r=>[r.id,r.account,date(r.created_at),gatewayName,money(r.amount),money(r.remaining),statuses[r.status]];
function report(root,title,headers,rows,status,summary){
 return downloadReportPdf({title,headers,rows,description:warning,watermark:warning,summary},{shouldContinue:()=>root.isConnected}).catch(e=>{status.textContent=e.message;});
}
function list(rows,actions){
 const wrap=el('div','','tablewrap'),table=el('table'),head=el('thead'),body=el('tbody'),top=el('tr');
 for(const key of [...columns,'الإجراء'])top.append(el('th',key));
 head.append(top);
 for(const r of rows){const tr=el('tr');for(const field of rowValues(r))tr.append(el('td',field));const cell=el('td');cell.append(...actions(r));tr.append(cell);body.append(tr);}
 if(!rows.length){const tr=el('tr'),td=el('td','لا توجد عمليات تجريبية.');td.colSpan=columns.length+1;tr.append(td);body.append(tr);}
 table.append(head,body);wrap.append(table);return wrap;
}
function receipt(root,status,r){
 return button('وصل PDF تجريبي',()=>report(root,'وصل تسديد تجريبي',['البيان','القيمة'],['رقم الوصل',...columns].map((title,i)=>[title,[r.receipt,...rowValues(r)][i]]),status),true);
}

export async function citizenDemoPayments(client,parent){
 const api=demoPaymentGateway(client),{root,status}=shell(parent,'الدفع الإلكتروني التجريبي');
 const summary=el('div'),form=el('form','','demo-form'),review=el('div','','demo-review'),history=el('div');
 const account=select({},'اختر اشتراك الكهرباء');
 account.required=true;
 const preview=el('button','مراجعة تسديد كامل القائمة');
 form.append(label('الاشتراك المرتبط',account),preview);
 const providerStrip=el('div','','demo-providers');
 providerStrip.append(el('span',gatewayName));
 root.append(summary,providerStrip,form,review,el('h3','سجل الدفع التجريبي'),history);
 let data,offset=0,locked=false;
 const notice=(text,type='')=>{status.className='demo-feedback '+type;status.textContent=text;};
 async function load(){
  data=await api.request('overview');const current=account.value;
  account.replaceChildren(new Option('اختر اشتراك الكهرباء',''),...data.accounts.map(x=>new Option(x.name+' — '+x.account,String(x.subscription))));
  account.value=data.accounts.some(x=>String(x.subscription)===current)?current:data.accounts.length===1?String(data.accounts[0].subscription):'';
  draw();await loadHistory();
 }
 function draw(){
  const item=data?.accounts.find(x=>String(x.subscription)===account.value);
  preview.disabled=locked||data?.mode!=='DEMO'||Number(item?.demo_full)<=0||item?.demo_full==null;
  summary.replaceChildren();
  if(!item){summary.append(el('p',data?.accounts.length?'اختر اشتراكاً لعرض المبالغ.':'لا توجد اشتراكات مرتبطة بحسابك.'));return;}
  summary.append(el('h4','بيانات الفاتورة للعرض'),metrics([
   ['الديون السابقة',money(item.debt)],['الرصيد الحالي',money(item.current)],['الطلب الكلي',money(item.gross)],['المبلغ المسدد',money(item.paid)],['الرصيد المتبقي',money(item.remaining)]
  ]),el('h4','أرصدة المحاكاة'),metrics([['كامل المستحق التجريبي',money(item.demo_full)],['يشمل','الديون السابقة والشهر الحالي']]));
 }
 async function loadHistory(){
  const rows=await api.request('history',{offset});
  history.replaceChildren(list(rows,r=>r.receipt?[receipt(root,status,r)]:[]));
  const previous=button('السابق',()=>{offset-=50;void loadHistory().catch(e=>notice(e.message));},true);
  const next=button('التالي',()=>{offset+=50;void loadHistory().catch(e=>notice(e.message));},true);
  previous.disabled=offset===0;next.disabled=rows.length<50;history.append(previous,next);
 }
 function lock(on){locked=on;account.disabled=on;draw();}
 form.oninput=()=>{if(!locked){review.replaceChildren();draw();}};
 form.onsubmit=async e=>{
  e.preventDefault();if(locked||preview.disabled)return;lock(true);review.replaceChildren();
  const payload={subscription:account.value};
  notice('جاري تجهيز المراجعة…');
  try{
   const q=await api.request('quote',payload);
   const request={...payload,expected:q.amount,generation:q.generation,key:crypto.randomUUID()};
   notice('');
   const cancel=button('العودة',()=>{review.replaceChildren();lock(false);},true);
   const confirm=button('تأكيد الدفع التجريبي',async()=>{
    confirm.disabled=cancel.disabled=true;
    review.setAttribute('aria-busy','true');notice('جاري معالجة الدفع التجريبي…','demo-processing');
    try{
     await new Promise(resolve=>setTimeout(resolve,450));
     if(!root.isConnected){lock(false);return;}
     const r=await api.request('confirm',request);
     review.replaceChildren(el('strong','الحالة: '+statuses[r.status]),el('p','رقم العملية '+r.id));
     if(r.receipt)review.append(receipt(root,status,r));
     notice(r.status==='succeeded'?'تمت المحاكاة بنجاح.':'نتيجة المحاكاة: '+statuses[r.status],r.status==='succeeded'?'demo-success':'');
     offset=0;await load();
    }catch(error){
     if(error.business){review.replaceChildren();notice(error.message);}
     else if(review.contains(confirm)){confirm.textContent='إعادة المحاولة بنفس رقم الطلب';notice('تعذر تأكيد العملية. أعد المحاولة لاسترجاع نتيجتها.');confirm.disabled=false;return;}
     else notice('حُفظت نتيجة المحاكاة. تعذر تحديث العرض.');
    }finally{review.removeAttribute('aria-busy');if(!review.contains(confirm))lock(false);}
   });
   review.append(el('h4','مراجعة الدفع التجريبي'),metrics([['الحساب',q.account],['الوسيلة',gatewayName],['المبلغ',money(q.amount)]]),confirm,cancel);
   confirm.focus();
  }catch(error){notice(error.message);lock(false);}
 };
 try{await load();if(data.mode!=='DEMO')notice(errors.disabled);}catch(error){notice(error.message);preview.disabled=true;}
}

export async function adminDemoPayments(client,parent){
 const api=demoPaymentGateway(client),{root,status}=shell(parent,'إدارة الدفع الإلكتروني التجريبي');
 const controls=el('div'),summary=el('div'),results=el('div'),exportTools=el('div');
 results.id='demo-payment-table';
 const toggle=button('إخفاء الجدول',()=>{
  results.hidden=!results.hidden;
  toggle.textContent=results.hidden?'إظهار الجدول':'إخفاء الجدول';
  toggle.setAttribute('aria-expanded',String(!results.hidden));
 },true);
 toggle.setAttribute('aria-controls',results.id);
 toggle.setAttribute('aria-expanded','true');
 root.append(controls,summary,toggle,exportTools,results);
 let offset=0,revision=0,controlBusy=false,refreshing=false,lastReport='';
 async function change(action,body,notice){
  if(controlBusy)return;controlBusy=true;
  try{await api.request(action,body);if(action==='reset')offset=0;await read();status.textContent=notice;}catch(error){status.textContent=error.message;}finally{controlBusy=false;}
 }
 async function read(renderControls=true){
  const token=++revision;const data=await api.request('report',{offset});
  if(token!==revision)return;
  if(renderControls){
  controls.replaceChildren(el('h4',(data.mode==='DEMO'?'الدفع فعال':'الدفع معطل')));
  if(data.district_scope)controls.append(el('p','يعرض التقرير العمليات التجريبية للمحلات المكلّف بها حسابك.','note'));
  if(data.can_manage){
   const mode=select({DEMO:'الدفع فعال',DISABLED:'الدفع معطل'}),scenario=select({...statuses,all:'كل الحالات — بالتناوب'});
   mode.value=data.mode;scenario.value=data.scenario;
   const save=button('حفظ الإعدادات',()=>change('configure',{mode:mode.value,scenario:scenario.value},'حُفظت إعدادات المحاكاة.'));
   const reset=button('إعادة ضبط المحاكاة',()=>{if(confirm('تأكيد بدء دورة تجريبية جديدة؟'))void change('reset',{confirm:'RESET_DEMO'},'بدأت دورة تجريبية جديدة.');},true);
   let savedScenario=data.scenario;
   scenario.onchange=async()=>{
    if(controlBusy){scenario.value=savedScenario;return;}
    controlBusy=true;
    scenario.disabled=save.disabled=reset.disabled=true;
    status.textContent='جاري حفظ نتيجة المحاكاة…';
    try{
     await api.request('configure_scenario',{scenario:scenario.value});
     savedScenario=scenario.value;
     status.textContent='حُفظت نتيجة المحاكاة للعمليات الجديدة.';
     await refreshReport();
    }catch(error){scenario.value=savedScenario;status.textContent=error.message;}
    finally{controlBusy=false;scenario.disabled=save.disabled=reset.disabled=false;}
   };
   const box=el('div','','demo-form');
   box.append(label('وضع الدفع',mode),label('نتيجة المحاكاة للعمليات الجديدة',scenario),save,reset);
   controls.append(box);
  }
  }
  const signature=JSON.stringify([offset,data.can_manage,data.rows,data.stats,data.total]);
  if(signature===lastReport)return;
  lastReport=signature;
  const byStatus=new Map();
  for(const row of data.stats){
   const totals=byStatus.get(row.status)??{count:0,amount:0};
   totals.count+=Number(row.total);
   totals.amount+=Number(row.amount);
   byStatus.set(row.status,totals);
  }
  const successful=byStatus.get('succeeded'),failed=byStatus.get('failed');
  const otherStatuses=Object.entries(statuses).filter(([key])=>key!=='succeeded'&&key!=='failed');
  summary.replaceChildren(metrics([
   ['عدد العمليات الناجحة',successful?.count??0],['مبلغ العمليات الناجحة',money(successful?.amount??0)],
   ['عدد العمليات الفاشلة',failed?.count??0],['مبلغ المحاولات الفاشلة',money(failed?.amount??0)]
  ]),metrics(otherStatuses.map(([key,title])=>[title,byStatus.get(key)?.count??0])));
  results.replaceChildren(list(data.rows,r=>{
   const actions=r.receipt?[receipt(root,status,r)]:[];
   if(data.can_manage&&r.status==='succeeded')actions.push(button('استرداد تجريبي',()=>{if(confirm('تأكيد الاسترداد التجريبي؟'))void change('refund',{id:r.id},'تم الاسترداد في الرصيد التجريبي.');},true));
   if(data.can_manage&&r.status==='pending'){
    const resolution=select({succeeded:'نجاح',failed:'فشل',cancelled:'إلغاء',expired:'انتهاء المهلة'});
    actions.push(resolution,button('حسم العملية',()=>change('resolve',{id:r.id,status:resolution.value},'تم تحديث حالة العملية.'),true));
   }
   return actions;
  }));
  const prev=button('السابق',()=>{offset-=50;void load();},true),next=button('التالي',()=>{offset+=50;void load();},true);
  prev.disabled=offset===0;next.disabled=offset+50>=data.total;
  const reportSummary={
   title:'ملخص الحالات — جميع العمليات ضمن صلاحيات الحساب',
   cards:Object.entries(statuses).map(([key,title])=>{
    const totals=byStatus.get(key);
    return {title,count:String(totals?.count??0),amount:money(totals?.amount??0)};
   })
  };
  results.append(prev,next);
  exportTools.replaceChildren(button('تصدير الصفحة PDF',()=>report(root,'تقرير عمليات الدفع التجريبي',columns,data.rows.map(rowValues),status,reportSummary),true));
 }
 async function refreshReport(){
  if(refreshing)return;
  refreshing=true;
  try{await read(false);}catch{/* Keep the last report visible until the next refresh. */}
  finally{refreshing=false;}
 }
 function scheduleRefresh(){
  if(!root.isConnected)return;
  setTimeout(async()=>{
   if(!root.isConnected)return;
   if(!document.hidden&&!controlBusy&&!results.contains(document.activeElement))await refreshReport();
   scheduleRefresh();
  },3000);
 }
 const load=()=>read().catch(error=>{status.textContent=error.message;});
 await load();
 scheduleRefresh();
}
