import {parseDatabaseWorkbook} from './excel-database-parser.js';
import {prepareDatabaseIntake} from './excel-database-intake.js';
self.onmessage=({data})=>{try{self.postMessage({result:prepareDatabaseIntake(parseDatabaseWorkbook(data.buffer,data.blankZero))});}catch(error){self.postMessage({error:error.message||'تعذر قراءة ملف Excel'});}};
