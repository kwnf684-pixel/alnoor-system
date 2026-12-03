import {parseReadingWorkbook} from './excel-readings-parser.js';
self.onmessage=({data})=>{try{const result=parseReadingWorkbook(data.buffer,data.date);self.postMessage({result});}catch(error){self.postMessage({error:error?.message||'تعذر قراءة ملف Excel'});}};
