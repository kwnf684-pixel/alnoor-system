import {displayIssueDate} from './issue-date.js';
// Canonical statement layout shared by the auditor's account and import tables.
export const statementHeaders=['ت','الحساب','الاسم','الصنف','المقياس','الزقاق','الدار','ق سابقة','ت السابقة','ق لاحقة','ت اللاحقة','المدة','معامل الضرب','ت الاصدار','الحالي','الديون','الكلي','التسديد','ت التسديد','الملاحظات'];
const keys=['account','name','category','meter','alley','house','previous','previousDate','later','laterDate','duration','multiplier','issue','current','prior','gross','paid','paymentDate'];
const present=v=>v!==null&&v!==undefined&&!['','-','—','–','مفقود'].includes(String(v).trim());
const display=v=>present(v)?String(v):'لا توجد بيانات';
export function statementCells(row,sequence,status=''){
 const value=key=>['previousDate','laterDate','issue','paymentDate'].includes(key)&&present(row[key])?row[key]:present(row.sourceValues?.[key])?row.sourceValues[key]:row[key];
 const note=[row.notes||value('notes'),status].filter(present).join(' — ');
 return [display(present(value('serial'))?value('serial'):sequence),...keys.map(key=>key==='issue'?displayIssueDate(row.issue):(['paid','paymentDate'].includes(key)&&!present(value(key))?'-':display(value(key)))),display(note)];
}
