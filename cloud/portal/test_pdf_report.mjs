import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {createReportPdf} from './pdf-report.js';
const font=readFileSync(new URL('./fonts/Amiri-Regular.ttf',import.meta.url));
const headings=['اسم المشترك','رقم الحساب','المنطقة / المحلة','تاريخ أقدم دين موثق','إلى تاريخ','مدة الدين','الدين السابق المتبقي','إجمالي الرصيد'];
const total=Number(process.argv[3]||45),rows=Array.from({length:total},(_,i)=>['مشترك اختباري رقم '+(i+1),String(17040000000+i),'الغدير / 704','2026-10-22','2026-12-05','44 يوم','6,920,250 د.ع','7,000,000 د.ع']);
let finalProgress=0;const start=Date.now(),result=createReportPdf({title:'ديون الأشهر السابقة',description:'المنطقة: الغدير / المحلة 704',headers:headings,rows},font,(done)=>{finalProgress=done;});
assert.equal(result.rowCount,total);assert.equal(finalProgress,total);assert.ok(result.pageCount>=Math.ceil(total/40));assert.equal(Buffer.from(result.buffer).subarray(0,5).toString(),'%PDF-');if(process.argv[2])writeFileSync(process.argv[2],Buffer.from(result.buffer));
console.log(JSON.stringify({rows:total,pages:result.pageCount,bytes:result.buffer.byteLength,elapsedMs:Date.now()-start}));
