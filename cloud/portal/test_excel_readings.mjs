import assert from 'node:assert/strict';
import * as XLSX from 'xlsx';
import {parseReadingWorkbook} from './excel-readings-parser.js';
function workbook(rows,kind='xlsx',formula=false){const wb=XLSX.utils.book_new(),ws=XLSX.utils.aoa_to_sheet(rows);if(formula)ws.B2={t:'n',v:123,f:'100+23'};XLSX.utils.book_append_sheet(wb,ws,'All');return XLSX.write(wb,{type:'array',bookType:kind});}
for(const kind of ['xlsx','xls']){const result=parseReadingWorkbook(workbook([['الحساب','ق لاحقة','ت اللاحقة'],['١٢٣٤٥٦٧٨٩٠١',1234,'03/12/2026'],['12345678902','1,500','2026-12-03'],['12345678903','bad','']],kind),'2026-12-03');assert.equal(result.rows[0].account,'12345678901');assert.equal(result.rows[0].reading,'1234');assert.equal(result.rows[0].date,'2026-12-03');assert.equal(result.rows[1].reading,'1500');assert.equal(result.rows[2].status,'invalid_reading');}
const duplicate=parseReadingWorkbook(workbook([['رقم الحساب','القراءة الحالية'],['12345678901',10],['12345678901',20]]),'2026-12-03');assert.deepEqual(duplicate.rows.map(x=>x.status),['duplicate_file','duplicate_file']);assert.equal(duplicate.rows[0].date,'2026-12-03');
const formula=parseReadingWorkbook(workbook([['رقم الحساب','القراءة'],['12345678901',123]],'xlsx',true),'2026-12-03');assert.equal(formula.rows[0].status,'formula_cell');
assert.throws(()=>parseReadingWorkbook(workbook([['الاسم','الفاتورة'],['Fixture',100]]),'2026-12-03'),/أعمدة/);
const large=[['رقم الحساب','القراءة']];for(let i=0;i<20501;i++)large.push([String(99000000000+i),i]);const largeResult=parseReadingWorkbook(workbook(large),'2026-12-03');assert.equal(largeResult.rows.length,20501);assert.equal(largeResult.rows.at(-1).status,'ready');assert.equal(largeResult.rows.at(-1).row,20502);
console.log('PASS: 20,501 rows processed without truncation.');
console.log('PASS: XLS and XLSX; V53 headers; Arabic numbers; date fallback; duplicate rejection; formula rejection.');
const mixed=parseReadingWorkbook(workbook([['رقم الحساب','القراءة اللاحقة','تاريخ القراءة'],['12345678901',10,'2026-09-30'],['12345678901',20,'2026-10-31'],['12345678902',30,''],['12345678903',40,'2026-02-31']]),'2026-11-30');
assert.deepEqual(mixed.rows.map(x=>x.status),['ready','ready','invalid_date','invalid_date']);
assert.equal(mixed.rows[2].date,'');
const duplicateMonth=parseReadingWorkbook(workbook([['رقم الحساب','القراءة اللاحقة','تاريخ القراءة'],['12345678901',10,'2026-10-01'],['12345678901',20,'2026-10-31']]),'2026-10-31');
assert.deepEqual(duplicateMonth.rows.map(x=>x.status),['duplicate_file','duplicate_file']);
console.log('PASS: multi-month workbook, one reading per account/month, missing and invalid dates preserved for review.');
