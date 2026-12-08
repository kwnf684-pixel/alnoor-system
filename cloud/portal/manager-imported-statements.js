import {node,table} from './content.js';
import {displayIssueDate} from './issue-date.js';
import {downloadReportPdf} from './manager-tools.js';

const headers=['اسم المشترك','رقم الحساب','المقياس','المنطقة / المحلة','تاريخ الإصدار','القراءة السابقة','القراءة الحالية','الديون السابقة في الملف','الحالي في الملف','الكلي في الملف','التسديد','الرصيد المتبقي','المصدر'];
const totalHeaders=['الفترة','عدد القوائم','الديون السابقة في الملف','الحالي في الملف','الكلي في الملف','التسديد','الرصيد المتبقي'];
const cells=row=>[
 row.subscriber_name,row.subscription_number,row.meter_reference,
 [row.area,row.mahala].filter(Boolean).join(' / '),displayIssueDate(row.issue_date),
 row.previous_reading,row.later_reading,row.prior_debt,row.current_amount,row.billed_amount,'-','-',row.source_status==='sealed_archive'?'أرشيف Excel':'السجل المركزي'
].map(value=>value==null||value===''?'-':value);

export function addManagerImportedStatements(client,parent,{open=false}={}){
 const section=node('details','','scope-section');
 const content=node('div');
 let filter;
 section.append(node('summary','القوائم المستوردة — تسديد غير مؤكد'),content);
 section.addEventListener('toggle',()=>{
  if(section.open&&!filter)filter=managerImportedStatementsPanel(client,content);
 });
 parent.append(section);
  if(open)section.open=true;
 return query=>{
  section.open=true;
  if(!filter)filter=managerImportedStatementsPanel(client,content,query);
  else filter(query);
 };
}

function managerImportedStatementsPanel(client,panel,initialQuery=''){
 const form=node('form'),search=node('input'),month=node('input'),status=node('p','','note'),results=node('div'),totals=node('div');
 const queryLabel=node('label','الاسم أو رقم الحساب أو المقياس'),monthLabel=node('label','شهر الإصدار');
 search.type='search';search.maxLength=180;search.value=initialQuery;month.type='month';queryLabel.append(search);monthLabel.append(month);
 const submit=node('button','بحث'),previous=node('button','السابق'),next=node('button','التالي'),pdf=node('button','تصدير الصفحة PDF'),excel=node('button','تصدير الصفحة Excel');
 previous.type=next.type=pdf.type=excel.type='button';
 form.append(queryLabel,monthLabel,submit);
 panel.append(form,status,totals,results,previous,next,pdf,excel);
 let page=1,pages=1,version=0,rows=[],totalRows=[],queryText=initialQuery;
 async function load(background=false){
  const active=++version;
  if(!background){
   rows=[];totalRows=[];previous.disabled=next.disabled=pdf.disabled=excel.disabled=true;
   status.textContent='جاري تحميل القوائم المستوردة…';
   results.replaceChildren();totals.replaceChildren();
  }
  try{
   const r=await client.rpc('alnoor_manager_imported_statements',{p_query:queryText,p_month:month.value,p_page:page});
   if(active!==version||!panel.isConnected)return;
   if(r.error||!Array.isArray(r.data?.rows))throw Error('تعذر قراءة القوائم المستوردة.');
   ({page,pages}=r.data);rows=r.data.rows.map(cells);
   totalRows=(r.data.source_totals||[]).map(x=>[x.period,x.records,x.prior_debt??'-',x.current_amount??'-',x.billed_amount??'-','-','-']);
   totals.replaceChildren(...(totalRows.length?[table(totalHeaders,totalRows)]:[]));
   status.textContent='القوائم: '+Number(r.data.count).toLocaleString('en-US')+' · الصفحة '+page+' من '+pages;
   results.replaceChildren(table(headers,rows));
   previous.disabled=page<=1;next.disabled=page>=pages;pdf.disabled=excel.disabled=!rows.length;
  }catch(error){if(!background&&active===version&&panel.isConnected)status.textContent=error.message;}
 }
 form.onsubmit=event=>{event.preventDefault();queryText=search.value.trim();page=1;void load();};
 month.onchange=()=>{page=1;void load();};
 previous.onclick=()=>{if(page>1){page--;void load();}};
 next.onclick=()=>{if(page<pages){page++;void load();}};
 pdf.onclick=async()=>{
  pdf.disabled=true;
  try{await downloadReportPdf({title:'القوائم المستوردة — تسديد غير مؤكد',headers,rows},{shouldContinue:()=>panel.isConnected});}
  catch(error){if(panel.isConnected)status.textContent=error.message;}
  finally{pdf.disabled=!rows.length;}
 };
 excel.onclick=async()=>{
  const XLSX=await import('xlsx');
  const book=XLSX.utils.book_new();
  XLSX.utils.book_append_sheet(book,XLSX.utils.aoa_to_sheet([headers,...rows]),'Statements');
  XLSX.utils.book_append_sheet(book,XLSX.utils.aoa_to_sheet([totalHeaders,...totalRows]),'Monthly totals');
  XLSX.writeFile(book,'alnoor-imported-statements.xlsx');
 };
 const refresh=setInterval(()=>{
  if(!panel.isConnected){clearInterval(refresh);return;}
  if(!document.hidden&&panel.closest('details')?.open&&!panel.closest('.hidden'))void load(true);
 },60000);
 void load();
 return query=>{search.value=query;queryText=query.trim();page=1;void load();};
}
