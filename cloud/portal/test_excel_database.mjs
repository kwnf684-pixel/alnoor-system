import assert from 'node:assert/strict';import * as XLSX from 'xlsx';import {parseDatabaseWorkbook} from './excel-database-parser.js';
const values=[['الحساب','الاسم','الكلي','ت الاصدار','المدفوع','المتبقي'],['17040000001','اسم اختباري',1000,'2026-12-01',200,800],['17040000002'],['17040000003','اختبار',200,'2026-12-01','نص',''],['17040000004','اختبار',100,'2026-12-01','',null],['17040000005','اختبار',100,'2026-12-01',20,30]];
for(const bookType of ['xlsx','xls']){const w=XLSX.utils.book_new();XLSX.utils.book_append_sheet(w,XLSX.utils.aoa_to_sheet(values),'All');const b=XLSX.write(w,{type:'array',bookType});const res=parseDatabaseWorkbook(b,false);assert.equal(res.rows.length,5);assert.equal(res.rows[0].status,'ready');assert.equal(res.rows[0].remaining,800);assert.equal(res.rows[1].name,'لا توجد بيانات');assert.equal(res.rows[1].noData,true);assert.equal(res.rows[2].status,'ambiguous');assert.equal(res.rows[3].status,'ambiguous');assert.equal(res.rows[4].status,'conflict');assert.equal(parseDatabaseWorkbook(b,true).rows[3].status,'ready');}
console.log('PASS: XLS/XLSX database preview, no-data rows, blank payment handling and reconciliation.');
const missingBook=XLSX.utils.book_new();
XLSX.utils.book_append_sheet(missingBook,XLSX.utils.aoa_to_sheet([['الحساب','الاسم','الكلي','ت الاصدار','المدفوع','المتبقي','القراءة اللاحقة','الرصيد الدائن'],['17040000101','اختبار',100,'2026-12-01',0,100,0,0],['17040000102','اختبار',100,'2026-12-01','',100,'',''],['17040000103','اختبار',100,'2026-12-01',10,90,120,'']]),'All');
const flagged=parseDatabaseWorkbook(XLSX.write(missingBook,{type:'array',bookType:'xlsx'})).rows;
assert.deepEqual(flagged[0].missingFields,[]);
assert.deepEqual(flagged[1].missingFields,['later','credit','paid']);
assert.deepEqual(flagged[2].missingFields,['credit']);
assert.equal(flagged[1].status,'ready');
console.log('PASS: missing later reading, credit and payment cells are distinct from explicit zero.');
