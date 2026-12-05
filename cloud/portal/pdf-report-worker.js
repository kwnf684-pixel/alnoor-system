import {createReportPdf} from './pdf-report.js';
const fontUrl=new URL('./fonts/Amiri-Regular.ttf',import.meta.url).href;
self.onmessage=async({data})=>{try{const r=await fetch(fontUrl);if(!r.ok)throw Error('تعذر تحميل الخط العربي للتقرير');const font=await r.arrayBuffer();const result=createReportPdf(data,font,(done,total)=>self.postMessage({type:'progress',done,total}));self.postMessage({type:'done',...result},[result.buffer]);}catch(e){self.postMessage({type:'error',message:e instanceof Error?e.message:'تعذر تجهيز ملف PDF'});}};
