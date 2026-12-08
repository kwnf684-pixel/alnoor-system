import {parseMonthlySource,monthlySourceHash} from './monthly-source-intake.js';
import {parseDatabaseWorkbook} from './excel-database-parser.js';

self.onmessage = async ({data}) => {
  try {
    const result = parseMonthlySource(data.buffer, data.issueDate.slice(0,7), data.name, data.issueDate);
    const operational = parseDatabaseWorkbook(data.buffer, false, data.issueDate, true, true).rows;
    const hash=await monthlySourceHash(result);
    const importId=hash.slice(0,8)+'-'+hash.slice(8,12)+'-5'+hash.slice(13,16)+'-8'+hash.slice(17,20)+'-'+hash.slice(20,32);
    self.postMessage({result, operational, importId});
  } catch (error) {
    self.postMessage({error: error.message || 'تعذر قراءة المصدر'});
  }
};
