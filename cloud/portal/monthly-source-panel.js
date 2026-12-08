import {displayIssueDate} from './issue-date.js';
import {node,table} from './content.js';
import {compareMonthlySources,comparisonDetails,buildMonthlyWorkbook,canonicalExport,sourceTotals} from './monthly-source-intake.js';
import {archiveRpc} from './monthly-archive-client.js';
const importColumns=[
 ['serial','ت'],['account','الحساب'],['name','الاسم'],['category','الصنف'],
 ['meter','المقياس'],['alley','الزقاق'],['house','الدار'],['previous','ق سابقة'],
 ['previousDate','ت السابقة'],['later','ق لاحقة'],['laterDate','ت اللاحقة'],
 ['duration','المدة'],['multiplier','معامل الضرب'],['issue','ت الاصدار'],
 ['current','الحالي'],['prior','الديون'],['gross','الكلي'],['approvedIssue','تاريخ الإصدار المعتمد']
];
const fmt=n=>Number(n).toLocaleString('en-US',{maximumFractionDigits:2});
function button(title,fn){const b=node('button',title);b.type='button';b.onclick=fn;return b;}
function field(title,input){const l=node('label',title);l.append(input);return l;}
function parse(file,issueDate){return file.arrayBuffer().then(buffer=>new Promise((resolve,reject)=>{const w=new Worker(new URL('./monthly-source-worker.js',import.meta.url),{type:'module'});w.onmessage=({data})=>{w.terminate();data.error?reject(Error(data.error)):resolve(data);};w.onerror=()=>{w.terminate();reject(Error('تعذر قراءة الملف'));};w.postMessage({buffer,issueDate,name:file.name},[buffer]);}));}
async function download(parsed,canonical){const XLSX=await import('xlsx');XLSX.writeFile(buildMonthlyWorkbook(parsed,canonical),'alnoor-'+parsed.month+(canonical?'-accounts':'-source')+'.xlsx');}
function pagedTable(headers,rows,accountColumn){const section=node('div','','monthly-source-preview'),search=node('input'),body=node('div'),status=node('p','','note');search.type='search';search.placeholder='البحث برقم الحساب';let page=1;const prev=button('السابق',()=>{page--;draw();}),next=button('التالي',()=>{page++;draw();});function draw(){const filtered=search.value.trim()?rows.filter(r=>String(r[accountColumn]??'').includes(search.value.trim())):rows;const pages=Math.max(1,Math.ceil(filtered.length/50));page=Math.max(1,Math.min(page,pages));const visible=filtered.slice((page-1)*50,page*50).map(row=>row.map(v=>v==null||(typeof v==='string'&&!v.trim())?'-':v));const cards=node('div','','rc2-mobile-cards');for(const row of visible){const card=node('article','','rc2-card');for(let i=0;i<headers.length;i++){const line=node('div','','rc2-card-line');line.append(node('span',headers[i]),node('b',String(row[i]??'')));card.append(line);}cards.append(card);}body.replaceChildren(table(headers,visible),cards);status.textContent='الصفحة '+page+' من '+pages+' — '+fmt(filtered.length)+' سجل';prev.disabled=page===1;next.disabled=page>=pages;}search.oninput=()=>{page=1;draw();};section.append(search,body,status,prev,next);draw();return section;}
export function monthlySourcePanel(client,parent){
 const root=node('section','','excel-readings-box'),status=node('p','','role-assignment'),result=node('div'),grid=node('div','','grid role-grid');root.append(node('h3','تحديث قاعدة البيانات من Excel'));
 const inputs=[];function addInput(){const i=inputs.length;const f=node('input'),m=node('input');f.type='file';f.accept='.xls,.xlsx';m.type='date';grid.append(field(i?'الملف اللاحق (اختياري)':'الملف الأول',f),field('تاريخ إصدار الملف',m));for(const input of [f,m])input.addEventListener('change',()=>{parsed=[];result.replaceChildren();status.textContent='';controls();});inputs.push({f,m});}addInput();addInput();let parsed=[],busy=false;const add=button('إضافة ملف شهر آخر',()=>{if(!busy)addInput();});root.append(grid,add);
 const preview=button('معاينة ومطابقة',async()=>{if(busy)return;busy=true;controls();try{parsed=[];result.replaceChildren();for(const {f,m} of inputs){if(!f.files[0])continue;if(!m.value)throw Error('حدد تاريخ إصدار كل ملف');if(!/\.xlsx?$/i.test(f.files[0].name))throw Error('اختر ملف XLS أو XLSX');status.textContent='جاري قراءة '+f.files[0].name;parsed.push(await parse(f.files[0],m.value));}if(!parsed.length)throw Error('اختر الملف');parsed.sort((a,b)=>a.result.month.localeCompare(b.result.month));if(new Set(parsed.map(x=>x.result.month)).size!==parsed.length)throw Error('اختر شهراً مختلفاً لكل ملف');draw();status.textContent='الصفوف المؤهلة للاعتماد: '+fmt(parsed.reduce((n,x)=>n+x.operational.filter(eligible).length,0))+' من '+fmt(parsed.reduce((n,x)=>n+x.result.summary.rows,0))+'.';}catch(e){status.textContent=e.message;parsed=[];}finally{busy=false;controls();}});
 const eligible=row=>row.status==='ready'&&(row.noData||row.pendingPayment||row.paid===0||Boolean(row.paymentDate));
 const save=button('اعتماد قاعدة البيانات',async()=>{
  if(busy||!parsed.length)return;
  const count=parsed.reduce((sum,file)=>sum+file.operational.filter(eligible).length,0);
  if(!count){status.textContent='لا توجد صفوف صالحة للاعتماد. تحقق من مبلغ التسديد وتاريخه والحقول المطلوبة.';return;}
  if(!confirm('اعتماد '+fmt(count)+' صف مؤهل في قاعدة النظام العامة؟'))return;
  busy=true;controls();
  let registered=0,pending=0,staged=0,rejected=0;
  try{
   for(const file of parsed){
    file.importId??=crypto.randomUUID();
    const rows=file.operational.filter(eligible);
    for(let i=0;i<rows.length;i+=100){
     const batch=rows.slice(i,i+100).map(({status,row,sourceValues,issueOriginal,issueStatus,missingFields,...payload})=>payload);
     const response=await archiveRpc(client,'alnoor_auditor_excel_persist',{p_import_id:file.importId,p_rows:batch,p_commit:true});
     if(response.error||response.data?.rows?.length!==batch.length)throw Error('تعذر تأكيد إحدى الدفعات. أعد الاعتماد لاستئناف التسجيل.');
     for(const row of response.data.rows){
      if(row.status==='registered'){registered++;if(batch[Number(row.row_index)-1]?.pendingPayment)pending++;}
      else if(row.status==='staged_existing')staged++;
      else rejected++;
     }
     status.textContent='تم تسجيل '+fmt(registered)+' في قاعدة النظام العامة.';
    }
   }
  }catch(error){status.textContent=error.message+' المؤكد تسجيله: '+fmt(registered)+'.';return;}
  finally{busy=false;controls();}
  const excluded=parsed.reduce((sum,file)=>sum+file.result.summary.rows-file.operational.filter(eligible).length,0);
  status.textContent='سُجّل في قاعدة النظام: '+fmt(registered)+'؛ منها تسديد غير معروف: '+fmt(pending)+'؛ حسابات موجودة للمطابقة: '+fmt(staged)+'؛ صفوف غير معتمدة: '+fmt(excluded+rejected)+'.';
 });
 function controls(){for(const {f,m} of inputs){f.disabled=m.disabled=busy;}preview.disabled=add.disabled=busy;save.disabled=busy||!parsed.length;}
 function draw(){result.replaceChildren();for(const {result:p} of parsed){const s=p.summary,box=node('div','','metrics');result.append(node('h3',p.name+' — '+displayIssueDate(p.sheets[0].selectedIssueDate)));for(const [label,value] of [['صفوف All',s.rows],['الحسابات الفريدة',s.unique],['غير مكتملة',s.incomplete],['صفوف مكررة',s.duplicates],['صفوف بدون حساب',s.unmatched],['تعارضات حساب مكرر',s.conflicts],['فرق الكلي عن الديون والحالي',s.financialConflicts],['ملاحظات مرحّلة',s.notes]]){const m=node('div','','metric');m.append(node('span',label),node('b',fmt(value)));box.append(m);}const sourceRows=p.rows.filter(x=>x.primary),labels=importColumns.map(([,label])=>label);const seen=new Set(),main=[],duplicates=[];
 for(const row of sourceRows){if(row.account&&seen.has(row.account))duplicates.push(row);else{main.push(row);if(row.account)seen.add(row.account);}}
 const displayRows=rows=>rows.map(r=>importColumns.map(([key])=>{
  if(key==='approvedIssue')return displayIssueDate(r.fields?.issue);
  if(key==='issue')return displayIssueDate(r.fields?.issueOriginal);
  if(key==='account')return r.account??r.raw[p.sheets[0].columns?.account]?.v;
  const cell=r.raw[p.sheets[0].columns?.[key]];
  return cell?.w??cell?.v??null;
 }));
 result.append(box,button('تصدير جميع صفوف المصدر Excel',()=>void download(p,false)),button('تصدير الحسابات الفريدة Excel',()=>void download(p,true)),button('كشف الحسابات الفريدة PDF',async()=>{try{const {downloadReportPdf}=await import('./manager-tools.js');const data=canonicalExport(p),indices=[1,2,3,4,5,19,6,7,8,9,10,11,12,13,15,16];await downloadReportPdf({title:'كشف المصدر الشهري للمراجعة',preserveBlanks:true,description:p.month+' — القيم الأصلية، ليست أرصدة مالية معتمدة',headers:indices.map(i=>data[0][i]),rows:data.slice(1).map(r=>indices.map(i=>r[i]==null||r[i]===''?'-':r[i]))},{shouldContinue:()=>root.isConnected});}catch(e){status.textContent=e.message;}}),pagedTable(labels,displayRows(main),1));
 if(duplicates.length){const duplicateTable=pagedTable(labels,displayRows(duplicates),1);
 duplicateTable.hidden=true;const toggle=button('إظهار الحسابات المكررة ('+fmt(duplicates.length)+')',()=>{duplicateTable.hidden=!duplicateTable.hidden;toggle.setAttribute('aria-expanded',String(!duplicateTable.hidden));toggle.textContent=(duplicateTable.hidden?'إظهار':'إخفاء')+' الحسابات المكررة ('+fmt(duplicates.length)+')';});toggle.setAttribute('aria-expanded','false');result.append(toggle,duplicateTable);}
 const sums=sourceTotals(p);result.append(node('h4','مجاميع المصدر دون مضاعفة الحسابات المكررة — ليست أرصدة معتمدة'),table(['الحقل','المجموع المعروف','حسابات بلا قيمة أو متعارضة'],[['الديون السابقة','prior'],['الحالي','current'],['الكلي','gross'],['التسديد','paid'],['المتبقي','remaining'],['الاستهلاك','units']].map(([label,k])=>[label,sums[k].missing===p.summary.unique?'-':fmt(sums[k].sum),fmt(sums[k].missing)])));}
 for(let i=1;i<parsed.length;i++){const a=parsed[i-1].result,b=parsed[i].result,c=compareMonthlySources(a,b),detail=comparisonDetails(a,b);result.append(node('h3','مطابقة '+a.month+' / '+b.month),table(['مطابق','جديد','غائب في اللاحق','اختلاف القراءات','مكرر غير محسوم'],[[c.matched,c.added,c.absent,c.readingConflict,c.unresolved]]),button('تصدير جميع نتائج المطابقة Excel',async()=>{const XLSX=await import('xlsx'),w=XLSX.utils.book_new();XLSX.utils.book_append_sheet(w,XLSX.utils.aoa_to_sheet([detail.headers,...detail.rows]),'Comparison');XLSX.writeFile(w,'alnoor-comparison-'+a.month+'-'+b.month+'.xlsx');}),pagedTable(detail.headers,detail.rows,0));}}
 root.append(preview,save,status,result);parent.append(root);controls();
}
