import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {createReportPdf} from './pdf-report.js';
const font=readFileSync(new URL('./fonts/Amiri-Regular.ttf',import.meta.url));
const logo=readFileSync(new URL('./public/company-logo.jpg',import.meta.url));
const rows=['منزلي','تجاري','معامل','حكومي','صناعي'].map((category,i)=>{
 const factor=i===1?2:1,energy=factor===2?67500:15000,fees=[3000,10000,25000,25000,25000][i],prior=12000,current=energy+fees,paid=5000;
 const fmt=n=>n.toLocaleString('en-US');
 return ['TEST-'+(i+1),category,'2026-12',fmt(1000),fmt(2500),fmt(1500),fmt(factor),fmt(1500*factor),fmt(energy),fmt(fees),fmt(prior),fmt(current),fmt(prior+current),fmt(paid),fmt(current-paid)];
});
const result=createReportPdf({title:'كشف مالي اختباري - المحرك الشهري RC3',description:'بيانات وهمية فقط - تسعيرة مقترحة وغير معتمدة - المبالغ بالدينار العراقي',headers:['الحساب','الصنف','الفترة','ق سابقة','ق لاحقة','فرق القراءة','معامل الضرب','الاستهلاك الفعلي','أجور الكهرباء','أجور أخرى','الدين السابق','الحالي','الكلي','التسديد','متبقي الحالي'],rows},font,()=>{},logo);
assert.equal(result.rowCount,5);assert.equal(Buffer.from(result.buffer).subarray(0,5).toString(),'%PDF-');
writeFileSync(process.argv[2],Buffer.from(result.buffer));
console.log('PASS: RC2 sample PDF, 5 classes, current and carried debt separated.');
