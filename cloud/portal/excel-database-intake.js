// Restore the previous financial intake: reject unclear settlements and duplicates.
// Contradictory readings do not invalidate otherwise confirmed financial data.
export function prepareDatabaseIntake(parsed){
 const rows=parsed.rows.map(source=>{
  const row={...source};
  if(row.status==='invalid_statement'&&Number.isFinite(row.previous)&&Number.isFinite(row.later)&&row.later<row.previous){
   const notice=`القراءة اللاحقة ${row.later} أقل من السابقة ${row.previous}؛ لم تعتمد القراءة اللاحقة.`;
   row.later=null;row.laterDate=null;row.duration=null;
   row.notes=[notice,row.notes].filter(Boolean).join(' — ').slice(0,500);
   row.missingFields=[...new Set([...(row.missingFields||[]),'later'])];
   row.status='ready';
  }
  return row;
 });
 const readyCounts=new Map();
 for(const row of rows)if(row.status==='ready')readyCounts.set(row.account,(readyCounts.get(row.account)||0)+1);
 for(const row of rows)if(row.status==='ready'&&readyCounts.get(row.account)>1)row.status='duplicate_file';
 return {...parsed,rows};
}
