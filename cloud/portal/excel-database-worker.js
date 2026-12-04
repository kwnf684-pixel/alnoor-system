import {parseDatabaseWorkbook} from './excel-database-parser.js';
self.onmessage=({data})=>{try{self.postMessage({result:parseDatabaseWorkbook(data.buffer,data.blankZero)});}catch(error){self.postMessage({error:error.message||'تعذر قراءة ملف Excel'});}};
