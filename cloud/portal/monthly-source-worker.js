import {parseMonthlySource,sourceHash} from './monthly-source-intake.js';
self.onmessage=async({data})=>{try{const sha=await sourceHash(data.buffer);const result=parseMonthlySource(data.buffer,data.month,data.name);self.postMessage({sha,result});}catch(e){self.postMessage({error:e.message||'تعذر قراءة المصدر'});}};
