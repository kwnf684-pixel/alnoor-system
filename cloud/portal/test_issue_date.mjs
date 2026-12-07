import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import * as XLSX from 'xlsx';
import {parseMonthlySource,canonicalExport,buildMonthlyWorkbook} from './monthly-source-intake.js';
import {resolveIssueDate,displayIssueDate} from './issue-date.js';
import {invoiceSourceMap,invoiceSourceCells} from './invoice-source-columns.js';
assert.equal(resolveIssueDate(null,true,['2026-10-22'],'2026-10').issue,'2026-10-22');
assert.equal(resolveIssueDate(null,true,['2026-09-22','2026-10-22'],'2026-10').issue,'2026-10-22');
assert.equal(resolveIssueDate(null,true,['2026-10-22','2026-10-23'],'2026-10').issue,null);
assert.equal(resolveIssueDate(null,false,['2026-10-22'],'2026-10').issue,null);
assert.equal(displayIssueDate(null),'-');
const w=XLSX.utils.book_new();
XLSX.utils.book_append_sheet(w,XLSX.utils.aoa_to_sheet([['ت الاصدار','الحالي','الحساب','ق سابقة','الديون','ق لاحقة','الكلي'],['22-10-2026',20,'00100000001',5,10,7,30],[null,30,'00100000002',6,0,null,30]]),'All');
XLSX.utils.book_append_sheet(w,XLSX.utils.aoa_to_sheet([['ت الاصدار'],['22-11-2026']]),'Query1');
const p=parseMonthlySource(XLSX.write(w,{type:'array',bookType:'xlsx'}),'2026-10');
assert.equal(p.rows[1].fields.issue,'2026-10-22');assert.equal(p.rows[1].fields.issueOriginal,null);assert.equal(p.rows[1].raw[0],null);assert.equal(p.rows[1].fields.later,null);assert.equal(p.rows[1].fields.prior,0);
assert.equal(canonicalExport(p)[2][19],'22-10-2026');assert.equal(buildMonthlyWorkbook(p).Sheets.All.C3.v,'00100000002');
assert.equal(buildMonthlyWorkbook(p).Sheets.IssueDates.D3.v,'22-10-2026');
const invoices=[{legacy_id:'a',subscription_id:1,issue_date:'2026-10-22',previous_reading:4,later_reading:5,prior_debt:0,current_amount:10,billed_amount:10},{legacy_id:'b',subscription_id:1,issue_date:'2026-11-22',previous_reading:5,later_reading:6,prior_debt:null,current_amount:20,billed_amount:20}];
const fake={from:()=>({select:()=>({in:async(k,ids)=>{const data=invoices.filter(x=>ids.includes(x[k]));return {data,count:data.length};}})})};
assert.deepEqual(invoiceSourceCells((await invoiceSourceMap(fake,[{legacy_id:'a'}])).get('a')),['22-10-2026',4,5,0,10,10]);
assert.deepEqual(invoiceSourceCells((await invoiceSourceMap(fake,[{subscription_id:1}],'subscription_id')).get('1')),['22-11-2026',5,6,'',20,20]);
for(const [i,f] of process.argv.slice(2).entries()){
 const source=readFileSync(f),period=i?'2026-11':'2026-10',p=parseMonthlySource(source,period);
 const stats={original:0,inferred:0,unresolved:0},dates=new Set();
 for(const r of p.rows){const c=r.fields;stats[c.issueStatus]++;if(c.issueOriginal)dates.add(c.issueOriginal);if(c.issueStatus==='inferred')assert.equal(r.raw[p.sheets[0].columns.issue]?.v??null,null);
 for(const k of ['previous','later','prior','current','gross']){const raw=r.raw[p.sheets[0].columns[k]]?.v??null;if(typeof raw==='number')assert.equal(c[k],raw);if(raw===null)assert.equal(c[k],null);}}
 console.log(JSON.stringify({period,rows:p.rows.length,dates:[...dates].sort(),...stats}));
}
console.log('PASS: date only from All, dynamic columns, original and inferred separate, ambiguous/missing dates, unchanged readings and financial values.');
