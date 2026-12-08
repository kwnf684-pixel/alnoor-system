import {parseMonthlySource} from './monthly-source-intake.js';
import {parseDatabaseWorkbook} from './excel-database-parser.js';

self.onmessage = ({data}) => {
  try {
    const result = parseMonthlySource(data.buffer, data.issueDate.slice(0,7), data.name, data.issueDate);
    const operational = parseDatabaseWorkbook(data.buffer, false, data.issueDate, true, true).rows;
    self.postMessage({result, operational});
  } catch (error) {
    self.postMessage({error: error.message || 'تعذر قراءة المصدر'});
  }
};
