import {parseMonthlySource,monthlySourceHash} from './monthly-source-intake.js';
self.onmessage=async({data})=>{try{const result=parseMonthlySource(data.buffer,data.month,data.name);const sha=await monthlySourceHash(result);self.postMessage({sha,result});}catch(e){self.postMessage({error:e.message||'تعذر قراءة المصدر'});}};
