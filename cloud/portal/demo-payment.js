import './demo-payment.css';
import {downloadReportPdf} from './manager-tools.js';

const warning='تجريبي — لا يمثل تسديداً مالياً حقيقياً';
const providers={qi:'Qi Card',visa:'Visa',mastercard:'Mastercard',zaincash:'ZainCash',fib:'First Iraqi Bank (FIB)',fastpay:'FastPay'};
const statuses={succeeded:'ناجحة',failed:'فاشلة',pending:'معلقة',cancelled:'ملغاة',expired:'انتهت المهلة',interrupted:'انقطع الاتصال',refunded:'مستردة'};
const kinds={full:'التسديد الكامل',current:'تسديد الفاتورة الحالية',partial:'تسديد جزئي'};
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
const rowValues=r=>[r.id,r.account,date(r.created_at),providers[r.provider],money(r.amount),money(r.remaining),statuses[r.status]];
function report(root,title,headers,rows,status){
 return downloadReportPdf({title,headers,rows,description:warning,watermark:warning},{shouldContinue:()=>root.isConnected}).catch(e=>{status.textContent=e.message;});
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
 const account=select({},'اختر اشتراك الكهرباء'),kind=select(kinds),provider=select(providers,'اختر وسيلة الدفع'),value=el('input');
 account.required=provider.required=true;value.inputMode='decimal';value.maxLength=17;
 const partial=label('المبلغ الجزئي',value);partial.hidden=true;
 const preview=el('button','مراجعة الدفع');form.append(label('الاشتراك المرتبط',account),label('طريقة التسديد',kind),partial,label('وسيلة الدفع',provider),preview);
 const providerStrip=el('div','','demo-providers');for(const brand of Object.values(providers)){const mark=el('span',brand);mark.dir='ltr';providerStrip.append(mark);}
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
  preview.disabled=locked||data?.mode!=='DEMO'||!item;
  partial.hidden=kind.value!=='partial';
  value.required=!partial.hidden;
  summary.replaceChildren();
  if(!item){summary.append(el('p',data?.accounts.length?'اختر اشتراكاً لعرض المبالغ.':'لا توجد اشتراكات مرتبطة بحسابك.'));return;}
  summary.append(el('h4','بيانات الفاتورة للعرض'),metrics([
   ['الديون السابقة',money(item.debt)],['الرصيد الحالي',money(item.current)],['الطلب الكلي',money(item.gross)],['المبلغ المسدد',money(item.paid)],['الرصيد المتبقي',money(item.remaining)]
  ]),el('h4','أرصدة المحاكاة'),metrics([['كامل المستحق التجريبي',money(item.demo_full)],['الفاتورة الحالية التجريبية',money(item.demo_current)]]));
 }
 async function loadHistory(){
  const rows=await api.request('history',{offset});
  history.replaceChildren(list(rows,r=>r.receipt?[receipt(root,status,r)]:[]));
  const previous=button('السابق',()=>{offset-=50;void loadHistory().catch(e=>notice(e.message));},true);
  const next=button('التالي',()=>{offset+=50;void loadHistory().catch(e=>notice(e.message));},true);
  previous.disabled=offset===0;next.disabled=rows.length<50;history.append(previous,next);
 }
 function lock(on){locked=on;for(const input of [account,kind,provider,value])input.disabled=on;draw();}
 form.oninput=()=>{if(!locked){review.replaceChildren();draw();}};
 form.onsubmit=async e=>{
  e.preventDefault();if(locked||preview.disabled)return;lock(true);review.replaceChildren();
  const payload={subscription:account.value,provider:provider.value,kind:kind.value,amount:value.value.trim().replace(/[٠-٩۰-۹]/g,c=>'٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹'.indexOf(c)%10).replace('٫','.')};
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
   review.append(el('h4','مراجعة الدفع التجريبي'),metrics([['الحساب',q.account],['الوسيلة',providers[payload.provider]],['المبلغ',money(q.amount)]]),confirm,cancel);
   confirm.focus();
  }catch(error){notice(error.message);lock(false);}
 };
 try{await load();if(data.mode!=='DEMO')notice(errors.disabled);}catch(error){notice(error.message);preview.disabled=true;}
}

export async function adminDemoPayments(client,parent){
 const api=demoPaymentGateway(client),{root,status}=shell(parent,'إدارة الدفع الإلكتروني التجريبي');
 const controls=el('div'),summary=el('div'),filters=el('form','','demo-form'),results=el('div');
 const state=select(statuses,'كل الحالات'),provider=select(providers,'كل الوسائل'),search=el('input');
 filters.append(label('الحالة',state),label('الوسيلة',provider),label('بحث برقم العملية أو آخر أرقام الحساب',search),el('button','بحث'));
 root.append(controls,summary,filters,results);
 let offset=0,revision=0,controlBusy=false;
 async function change(action,body,notice){
  if(controlBusy)return;controlBusy=true;
  try{await api.request(action,body);await read();status.textContent=notice;}catch(error){status.textContent=error.message;}finally{controlBusy=false;}
 }
 async function read(){
  const token=++revision;const data=await api.request('report',{status:state.value,provider:provider.value,search:search.value,offset});
  if(token!==revision)return;
  controls.replaceChildren(el('h4','الوضع الحالي '+data.mode));
  if(data.can_manage){
   const mode=select({DEMO:'DEMO — تجريبي',DISABLED:'DISABLED — معطل'}),scenario=select(statuses);
   mode.value=data.mode;scenario.value=data.scenario;
   const box=el('div','','demo-form');box.append(label('وضع الدفع',mode),label('نتيجة المحاكاة للعمليات الجديدة',scenario),
    button('حفظ الإعدادات',()=>change('configure',{mode:mode.value,scenario:scenario.value},'حُفظت إعدادات المحاكاة.')),
    button('إعادة ضبط المحاكاة',()=>{if(confirm('تأكيد بدء دورة تجريبية جديدة؟'))void change('reset',{confirm:'RESET_DEMO'},'بدأت دورة تجريبية جديدة.');},true));
   controls.append(box);
  }
  const sum=(arr,key)=>arr.reduce((n,x)=>n+Number(x[key]),0);
  summary.replaceChildren(metrics([['إجمالي العمليات',sum(data.stats,'total')],['إجمالي المبالغ التجريبية',money(sum(data.stats,'amount'))],
   ...Object.entries(statuses).map(([key,title])=>[title,sum(data.stats.filter(x=>x.status===key),'total')])]),
   el('h4','إحصائيات وسائل الدفع'),metrics(Object.entries(providers).map(([key,name])=>{const rows=data.stats.filter(x=>x.provider===key);return [name,sum(rows,'total')+' عملية · '+money(sum(rows,'amount'))];})));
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
  results.append(prev,next,button('تصدير الصفحة PDF',()=>report(root,'تقرير عمليات الدفع التجريبي',columns,data.rows.map(rowValues),status),true));
 }
 const load=()=>read().catch(error=>{status.textContent=error.message;});
 filters.onsubmit=e=>{e.preventDefault();offset=0;void load();};
 await load();
}
