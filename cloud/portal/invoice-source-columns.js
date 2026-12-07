import {displayIssueDate} from './issue-date.js';
export const invoiceSourceHeaders=['تاريخ الإصدار','القراءة السابقة','القراءة الحالية','الديون السابقة','الرصيد الحالي','المبلغ الكلي'];
export const invoiceSourceCells=(x={})=>[displayIssueDate(x.issue_date),x.previous_reading??'',x.later_reading??'',x.prior_debt??'',x.current_amount??'',x.billed_amount??''];
// Read only the authorised invoices for IDs already returned by a scoped server query.
export async function invoiceSourceMap(client,rows,key='legacy_id',asOf=null){
 const result=new Map(),ids=[...new Set(rows.map(x=>x[key]).filter(v=>v!=null))];
 for(let i=0;i<ids.length;i+=100){
  let query=client.from('alnoor_invoices').select('legacy_id,subscription_id,issue_date,previous_reading,later_reading,prior_debt,current_amount,billed_amount',{count:'exact'}).in(key,ids.slice(i,i+100));if(asOf)query=query.lte('issue_date',asOf);const r=await query;
  if(r.error||r.count!==r.data?.length)continue;
  const groups=new Map();for(const x of r.data){const k=String(x[key]);if(!groups.has(k))groups.set(k,[]);groups.get(k).push(x);}
  for(const [k,items] of groups){const sorted=items.filter(x=>x.issue_date).sort((a,b)=>b.issue_date.localeCompare(a.issue_date));if(sorted.length&&(!sorted[1]||sorted[0].issue_date!==sorted[1].issue_date||key==='legacy_id'))result.set(k,sorted[0]);}
 }
 return result;
}
export const latestInvoiceHeaders=invoiceSourceHeaders.map(x=>x+' (آخر قائمة)');
export async function latestInvoiceMap(client,rows,accountKey='subscription_number',asOf=null){
 const map=new Map(),numbers=[...new Set(rows.map(x=>x[accountKey]).filter(v=>v!=null))];
 for(let i=0;i<numbers.length;i+=100){
  const r=await client.from('alnoor_account_overview').select('subscription_id,subscription_number',{count:'exact'}).in('subscription_number',numbers.slice(i,i+100));
  if(r.error||r.count!==r.data?.length)continue;
  const ids=await invoiceSourceMap(client,r.data,'subscription_id',asOf),counts=new Map();
  for(const x of r.data)counts.set(String(x.subscription_number),1+(counts.get(String(x.subscription_number))||0));
  for(const x of r.data)if(counts.get(String(x.subscription_number))===1&&ids.has(String(x.subscription_id)))map.set(String(x.subscription_number),ids.get(String(x.subscription_id)));
 }
 return map;
}
