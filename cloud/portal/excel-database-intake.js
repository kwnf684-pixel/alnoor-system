// Keep the source statement intact for review while avoiding duplicate accounts
// and invalid consumption calculations in the financial register.
export function prepareDatabaseIntake(parsed){
 const groups=new Map();
 for(const row of parsed.rows){
  const key=/^\d{11}$/.test(row.account)?row.account:`row:${row.row}`;
  if(!groups.has(key))groups.set(key,[]);groups.get(key).push(row);
 }
 const rows=[];let omitted=0,readingReview=0;
 for(const entries of groups.values()){
  const populated=entries.filter(x=>!x.noData),candidates=populated.length?populated:entries;
  const row={...candidates[0]};
  const same=candidates.every(x=>JSON.stringify(x.sourceValues)===JSON.stringify(row.sourceValues));
  if(candidates.length>1&&!same){rows.push(...entries.map(x=>({...x,status:'duplicate_file'})));continue;}
  omitted+=entries.length-1;
  if(row.status==='duplicate_file')row.status='ready';
  if(row.status==='invalid_statement'&&Number.isFinite(row.previous)&&Number.isFinite(row.later)&&row.later<row.previous){
   const original=row.later,notice=`مراجعة القراءة: اللاحقة في المصدر ${original} أقل من السابقة ${row.previous}. لم تعتمد القراءة اللاحقة.`;
   row.later=null;row.laterDate=null;row.duration=null;
   row.notes=[notice,row.notes].filter(Boolean).join(' — ').slice(0,500);
   row.missingFields=[...new Set([...(row.missingFields||[]),'later'])];
   row.status='ready';row.reviewRequired=true;row.reviewReason='invalid_statement';readingReview++;
  }
  // Register identity only. No invoice or debt may be inferred from an unclear payment.
  if(row.status==='ambiguous'&&/^\d{11}$/.test(row.account)){
   row.reviewRequired=true;row.reviewReason='ambiguous';row.noData=true;
   row.notes=['مراجعة التسديد: لم تعتمد الأرصدة حتى تصحيح بيانات التسديد.',row.notes].filter(Boolean).join(' — ').slice(0,500);
   row.missingFields=[...new Set([...(row.missingFields||[]),'paid'])];
   for(const key of ['gross','paid','remaining','issue','current','prior','credit','previous','later','previousDate','laterDate','duration','multiplier','paymentDate'])row[key]=null;
   row.status='ready';
  }
  rows.push(row);
 }
 return {...parsed,rows,omitted,readingReview};
}
