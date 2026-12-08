export const isManager=()=>document.querySelector('#dashboard')?.dataset.role==='general_manager';
export const isReportManager=()=>['general_manager','district_manager'].includes(document.querySelector('#dashboard')?.dataset.role);
const printLoaders=new WeakMap();
export function registerFullReport(panel,loader){printLoaders.set(panel,loader);}
const snapshotReports=new Set(['alnoor_aged_report','alnoor_credit_report','alnoor_unpaid_report','alnoor_director_report','alnoor_outage_review_list','alnoor_manager_overdue_review_list','alnoor_imported_records_export']);
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));let snapshotQueue=Promise.resolve();
function ensureActive(options){if(options.shouldContinue&&!options.shouldContinue())throw Error('أُلغي التصدير عند تغيير القسم.');}
function transient(result){const code=String(result?.error?.code||''),status=Number(result?.status||0),message=String(result?.error?.message||'');return result?.status===0||[408,429,500,502,503,504].includes(status)||code==='57014'||/network|timeout|fetch failed|failed to fetch|connection/i.test(message);}
async function rpcAttempt(client,name,args,options={},timeout=35000){const controller=new AbortController();let timer,monitor;try{let query=client.rpc(name,args);if(typeof query.abortSignal==='function')query=query.abortSignal(controller.signal);const abort=new Promise(resolve=>{timer=setTimeout(()=>{controller.abort();resolve({status:408,error:{message:'Report request timeout'}});},timeout);if(options.shouldContinue)monitor=setInterval(()=>{if(!options.shouldContinue()){controller.abort();resolve({status:499,error:{message:'Cancelled'}});}},250);});return await Promise.race([Promise.resolve(query),abort]);}finally{clearTimeout(timer);clearInterval(monitor);}}
async function reportRpc(client,name,args,options){for(let i=0;;i++){ensureActive(options);let result;try{result=await rpcAttempt(client,name,args,options);}catch(error){result={error};}ensureActive(options);if(!result.error)return result.data;if(i>=2||!transient(result))throw Error('تعذر تحميل التقرير الكامل. تحقق من الاتصال والصلاحية ثم أعد المحاولة.');await delay(350*(2**i));}}
async function readPages(client,rpc,args,options){let job=null;try{const snap=snapshotReports.has(rpc);const first=await reportRpc(client,snap?'alnoor_report_export_begin':rpc,snap?{p_kind:rpc,p_args:args}:{...args,p_page:1},options);if(snap)job=first?.job;if(!first||!Array.isArray(first.rows)||(snap&&!job))throw Error('تعذر تجهيز التقرير');const count=Number(first.count),pages=Number(first.pages||1);if(!Number.isSafeInteger(count)||count<0||!Number.isSafeInteger(pages)||pages<1)throw Error('نتيجة التقرير غير صالحة');const rows=[...first.rows];options.onProgress?.(rows.length,count);for(let p=2;p<=pages;p++){ensureActive(options);const result=await reportRpc(client,snap?'alnoor_report_export_page':rpc,snap?{p_job:job,p_page:p}:{...args,p_page:p},options);if(!result||!Array.isArray(result.rows)||Number(result.page)!==p||Number(result.count)!==count)throw Error('تغيرت نتائج التقرير أثناء التحميل. أعد المحاولة.');rows.push(...result.rows);options.onProgress?.(rows.length,count);if(snap)await delay(10);}if(rows.length!==count)throw Error('تعذر مطابقة عدد سجلات التقرير الكامل');return rows;}finally{if(job)try{await rpcAttempt(client,'alnoor_report_export_finish',{p_job:job},{},5000);}catch{/* Snapshot expires and is purged on the next export. */}}}
export function fetchAllReportPages(client,rpc,args,options={}){if(!snapshotReports.has(rpc))return readPages(client,rpc,args,options);const result=snapshotQueue.then(()=>readPages(client,rpc,args,options));snapshotQueue=result.catch(()=>{});return result;}
export const requestPage=(page,serverSize,manager=isManager())=>manager?Math.floor((page-1)*50/serverSize)+1:page;
export function displayPage(result,page,serverSize,manager=isManager()){
 if(!manager)return {page:result.page,pages:result.pages,rows:result.rows,offset:(result.page-1)*serverSize};
 const pages=Math.max(1,Math.ceil(Number(result.count)/50)),current=Math.min(Math.max(1,page),pages),offset=(current-1)*50,start=offset-(result.page-1)*serverSize;
 return {page:current,pages,rows:result.rows.slice(Math.max(0,start),Math.max(0,start)+50),offset};
}
export function configureCollapse(toggle,content,manager=isManager(),reset=false){if(!toggle||!content)return;toggle.classList.toggle('hidden',!manager);content.classList.toggle('manager-report-content',manager);if(!manager){content.classList.remove('report-collapsed');return;}if(reset)content.classList.add('report-collapsed');function sync(){const closed=content.classList.contains('report-collapsed');toggle.textContent=closed?'إظهار الجدول':'إخفاء الجدول';toggle.setAttribute('aria-expanded',String(!closed));}toggle.onclick=()=>{content.classList.toggle('report-collapsed');sync();};sync();}
export function sequenceTables(root,manager=isReportManager()){
 for(const t of root.querySelectorAll('table')){const header=t.tHead?.rows[0];if(!header)continue;if(!manager){for(const c of t.querySelectorAll('[data-sequence]'))c.remove();for(const cell of t.querySelectorAll('[data-base-colspan]')){cell.colSpan=Number(cell.dataset.baseColspan);delete cell.dataset.baseColspan;}continue;}
 if(!header.querySelector('[data-sequence]')){const th=document.createElement('th');th.dataset.sequence='1';th.textContent='ت';th.className='seq-cell';header.prepend(th);}let index=Number(t.dataset.rowOffset||0);for(const row of Array.from(t.tBodies).flatMap(b=>Array.from(b.rows))){if(row.cells.length===1&&row.cells[0].colSpan>1){const cell=row.cells[0];if(!cell.dataset.baseColspan){cell.dataset.baseColspan=String(cell.colSpan);cell.colSpan+=1;}continue;}let cell=row.querySelector('[data-sequence]');if(!cell){cell=document.createElement('td');cell.dataset.sequence='1';cell.className='seq-cell';row.prepend(cell);}const label=String(++index);if(cell.textContent!==label)cell.textContent=label;}}
}
function reportFromVisiblePanel(panel){if(!panel)return null;const table=[...panel.querySelectorAll('table')].find(t=>!t.closest('.hidden'));if(table?.tHead?.rows[0]){const cells=[...table.tHead.rows[0].cells],included=cells.flatMap((c,i)=>c.dataset.sequence||['تحديد','الإجراء'].includes(c.textContent.trim())?[]:[i]);return {headers:included.map(i=>cells[i].textContent.trim()),rows:[...table.tBodies].flatMap(b=>[...b.rows]).filter(r=>r.cells.length===cells.length).map(r=>included.map(i=>r.cells[i].textContent.trim()))};}const metrics=[...panel.querySelectorAll('.metric')];if(metrics.length)return {headers:['البيان','القيمة'],rows:metrics.map(m=>[m.querySelector('span,div')?.textContent||m.firstChild?.textContent||'البيان',m.querySelector('b')?.textContent||m.textContent])};return null;}
function buildPdfInWorker(data,options){return new Promise((resolve,reject)=>{let worker;try{worker=new Worker(new URL('./pdf-report-worker.js',import.meta.url),{type:'module'});}catch{reject(Error('تعذر تشغيل أداة PDF في هذا المتصفح.'));return;}let finished=false;const monitor=setInterval(()=>{if(options.shouldContinue&&!options.shouldContinue())complete(Error('أُلغي التصدير عند تغيير القسم.'));},200);function complete(error,result){if(finished)return;finished=true;clearInterval(monitor);worker.terminate();error?reject(error):resolve(result);}worker.onmessage=({data})=>{if(data.type==='progress')options.onProgress?.(data.done,data.total);else if(data.type==='done')complete(null,data);else if(data.type==='error')complete(Error(data.message));};worker.onerror=()=>complete(Error('تعذر إنشاء PDF محلياً، أعد المحاولة.'));worker.postMessage(data);});}
let closePdfActions;
function presentPdf(buffer,label,options){
 const day=new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Baghdad',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const name='النور-الثاقب-'+label.replace(/[<>:"/\\|?*\u0000-\u001f]/g,'-').slice(0,70)+'-'+day+'.pdf';
 const file=new File([buffer],name,{type:'application/pdf'});
 if(!file.size)throw Error('تعذر إنشاء ملف PDF قابل للحفظ.');
 closePdfActions?.();
 const url=URL.createObjectURL(file),dialog=document.createElement('dialog'),heading=document.createElement('h2'),actions=document.createElement('div'),status=document.createElement('p');
 dialog.className='card';
 dialog.dir='rtl';
 dialog.setAttribute('aria-label','حفظ ملف PDF');
 dialog.style.maxWidth='min(28rem, calc(100% - 2rem))';
 heading.textContent='ملف PDF جاهز';
 actions.style.cssText='display:flex;flex-wrap:wrap;align-items:center;gap:.75rem';
 status.setAttribute('role','status');
 status.hidden=true;
 const download=document.createElement('a');
 download.href=url;
 download.download=name;
 download.textContent='تنزيل PDF';
 const preview=document.createElement('a');
 preview.href=url;
 preview.target='_blank';
 preview.rel='noopener noreferrer';
 preview.textContent='فتح PDF';
 const share=document.createElement('button');
 share.type='button';
 share.textContent='مشاركة الملف / حفظ في الملفات';
 const shareData={files:[file]};
 share.hidden=typeof navigator.share!=='function'||!navigator.canShare?.(shareData);
 const close=document.createElement('button');
 close.type='button';
 close.textContent='إغلاق';
 close.className='secondary';
 const active=()=>!options.shouldContinue||options.shouldContinue();
 const cleanup=()=>{
  if(closePdfActions!==cleanup)return;
  closePdfActions=null;
  clearInterval(monitor);
  window.removeEventListener('pagehide',cleanup);
  dialog.close();
  dialog.remove();
  // Give an in-progress browser download time to consume the object URL.
  if(active())setTimeout(()=>URL.revokeObjectURL(url),60000);
  else URL.revokeObjectURL(url);
 };
 for(const link of [download,preview])link.addEventListener('click',event=>{if(!active()){event.preventDefault();cleanup();}});
 share.onclick=async()=>{
  if(!active()){cleanup();return;}
  share.disabled=true;
  try{await navigator.share(shareData);}
  catch(error){
   if(error.name!=='AbortError'){
    status.textContent='تعذرت المشاركة. استخدم تنزيل PDF أو فتحه للحفظ من عارض الملفات.';
    status.hidden=false;
   }
  }finally{share.disabled=false;}
 };
 close.onclick=cleanup;
 dialog.addEventListener('cancel',event=>{event.preventDefault();cleanup();});
 actions.append(download,preview,share,close);
 dialog.append(heading,actions,status);
 const monitor=setInterval(()=>{if(!active())cleanup();},500);
 closePdfActions=cleanup;
 window.addEventListener('pagehide',cleanup,{once:true});
 document.body.append(dialog);
 try{dialog.showModal();}catch(error){cleanup();throw error;}
}
export async function downloadReportPdf(data,options={}){ensureActive(options);const result=await buildPdfInWorker(data,options);ensureActive(options);presentPdf(result.buffer,data.title||'كشف',options);return result;}
export function installManagerPrint(dashboard,button,getTitle){let frame=0;const observer=new MutationObserver(()=>{if(!frame)frame=requestAnimationFrame(()=>{frame=0;sequenceTables(dashboard);});});observer.observe(dashboard,{childList:true,subtree:true,attributes:true,attributeFilter:['data-role','data-row-offset']});button.onclick=async()=>{if(button.disabled||button.classList.contains('hidden'))return;const role=dashboard.dataset.role;if(!['general_manager','district_manager','collector','outages'].includes(role))return;button.disabled=true;const label=getTitle(),panel=[...dashboard.querySelectorAll('#rolePanel,#managementPanel,#agedPanel,#creditPanel,#unpaidPanel')].find(x=>!x.classList.contains('hidden')),shouldContinue=()=>dashboard.dataset.role===role&&!dashboard.classList.contains('hidden')&&!!panel&&!panel.classList.contains('hidden')&&getTitle()===label;try{const candidates=panel&&[panel,...panel.querySelectorAll('div,section')],loader=candidates?.map(x=>printLoaders.get(x)).find(Boolean);button.textContent='جاري تجهيز التقرير…';const data=loader?await loader({shouldContinue,onProgress:(n,total)=>{button.textContent=`تحميل ${n.toLocaleString('en-US')} / ${total.toLocaleString('en-US')}`;}}):reportFromVisiblePanel(panel);if(!shouldContinue())return;if(!data||!data.headers?.length)throw Error('لا توجد بيانات جاهزة للتصدير. حدّث القسم أولاً.');button.textContent='جاري إنشاء PDF على جهازك…';const result=await buildPdfInWorker({...data,title:label},{shouldContinue,onProgress:(n,total)=>{button.textContent=`إنشاء PDF: ${n.toLocaleString('en-US')} / ${total.toLocaleString('en-US')}`;}});if(!shouldContinue())return;presentPdf(result.buffer,label,{shouldContinue});document.getElementById('message').textContent=`تم تجهيز PDF: ${result.rowCount.toLocaleString('en-US')} سجل — ${result.pageCount.toLocaleString('en-US')} صفحة.`;}catch(e){if(shouldContinue())document.getElementById('message').textContent=e.message;}finally{button.disabled=false;button.textContent='تصدير القسم PDF';}};}
