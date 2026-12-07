import * as XLSX from 'xlsx';

export const monthlyFields=['serial','account','name','category','meter','alley','house','previous','previousDate','later','laterDate','duration','multiplier','issue','current','prior','gross','paid','paymentDate','notes'];
export const monthlyHeaders=['ت','الحساب','الاسم','الصنف','المقياس','الزقاق','الدار','ق سابقة','ت السابقة','ق لاحقة','ت اللاحقة','المدة','معامل الضرب','ت الاصدار','الحالي','الديون','الكلي','التسديد','ت التسديد','الملاحظات'];
const digits=x=>String(x??'').replace(/[٠-٩]/g,c=>String(c.charCodeAt(0)-1632)).replace(/[۰-۹]/g,c=>String(c.charCodeAt(0)-1776));
const blank=x=>x===null||x===undefined||x==='';
const norm=x=>digits(x).trim().replace(/[\u064b-\u065f\u0670\u0640]/g,'').replace(/[أإآ]/g,'ا').replace(/ة/g,'ه').replace(/[\s_\-/]+/g,'');
const cell=(ws,r,c)=>ws[XLSX.utils.encode_cell({r,c})];
function snapshot(c){if(!c||c.t==='z')return null;let v=c.v??null;if(v instanceof Date)v=v.toISOString();return {t:c.t??null,v,w:c.w??null,z:c.z??null,f:c.f??null,link:c.l?.Target??null,comments:c.c?.map(x=>({text:x.t??'',author:x.a??''}))??null};}
function identifier(c){if(!c||blank(c.v))return null;const raw=digits(c.v).trim(),written=digits(c.w).trim();if(c.t==='n'){if(!Number.isSafeInteger(c.v)||c.v<0)return null;if(/^\d+$/.test(written)&&Number(written)===c.v)return written;}return /^\d+$/.test(raw)?raw:null;}
function number(c){if(!c||blank(c.v)||c.f)return null;const value=digits(c.v).trim();if(!/^[+-]?\d+(?:\.\d+)?$/.test(value))return null;const n=Number(value);return Number.isFinite(n)&&Math.abs(n)<=1e12?n:null;}
function date(c,epoch){if(!c||blank(c.v)||c.f)return null;if(typeof c.v==='number'){if(!c.z||!XLSX.SSF.is_date(c.z)||c.v<=0)return null;const d=XLSX.SSF.parse_date_code(c.v,{date1904:epoch});if(d&&d.y>=1900&&d.y<=2100)return [d.y,d.m,d.d].map((x,i)=>i?String(x).padStart(2,'0'):String(x)).join('-');return null;}const s=digits(c.v).trim();let m=/^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})(?:[ T].*)?$/.exec(s);if(!m){const q=/^(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})$/.exec(s);if(q)m=[q[0],q[3],q[2],q[1]];}if(!m)return null;const d=m[1]+'-'+m[2].padStart(2,'0')+'-'+m[3].padStart(2,'0');try{return new Date(d+'T00:00:00Z').toISOString().slice(0,10)===d?d:null;}catch{return null;}}
const text=c=>c&&!blank(c.v)?String(c.v):null;
const financial=['prior','current','gross','paid'];
const required=['name','meter','category','previous','previousDate','later','laterDate','multiplier','current','prior','gross','paid'];
export async function sourceHash(buffer){const bytes=buffer instanceof ArrayBuffer?buffer:buffer.buffer.slice(buffer.byteOffset,buffer.byteOffset+buffer.byteLength);return Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes)),x=>x.toString(16).padStart(2,'0')).join('');}
export function parseMonthlySource(buffer,month,name=''){
 if(!/^\d{4}-(0[1-9]|1[0-2])$/.test(month))throw Error('اختر الشهر والسنة');
 const wb=XLSX.read(buffer,{type:'array',cellFormula:true,cellText:true,cellNF:true,cellDates:false});const epoch=wb.Workbook?.WBProps?.date1904===true;
 const primary=wb.SheetNames.find(n=>n.toLowerCase()==='all');if(!primary)throw Error('ورقة All غير موجودة. لا يمكن اعتماد ورقة أخرى تلقائياً.');
 const sheets=[],rows=[];for(const sheet of wb.SheetNames){const ws=wb.Sheets[sheet];if(!ws?.['!ref'])continue;const range=XLSX.utils.decode_range(ws['!ref']);if(range.e.c-range.s.c>200||range.e.r-range.s.r>1000000)throw Error('أبعاد الورقة تحتاج مراجعة');
  const headers=Array.from({length:range.e.c-range.s.c+1},(_,j)=>snapshot(cell(ws,range.s.r,range.s.c+j)));const primarySheet=sheet===primary;
  if(primarySheet&&monthlyHeaders.some((h,i)=>norm(headers[i]?.v)!==norm(h)))throw Error('ترتيب أعمدة All غير مطابق للأعمدة العشرين المعتمدة.');
  sheets.push({sheet,primary:primarySheet,headerRow:range.s.r+1,headers,count:range.e.r-range.s.r});
  for(let i=range.s.r+1;i<=range.e.r;i++){const raw=Array.from({length:headers.length},(_,j)=>snapshot(cell(ws,i,range.s.c+j)));const account=primarySheet?identifier(raw[1]):null;const f={};const issues=[],notes=[];
   if(primarySheet){for(const [j,k] of monthlyFields.entries()){const c=raw[j];f[k]=['previous','later','duration','multiplier','current','prior','gross','paid'].includes(k)?number(c):['previousDate','laterDate','issue','paymentDate'].includes(k)?date(c,epoch):k==='account'?account:text(c);}
    if(raw[17]?.t==='s'&&f.paid!==null){f.paid=null;issues.push('payment_text_review');}
    for(const k of ['paid','paymentDate']){const c=raw[monthlyFields.indexOf(k)];if(c&&!blank(c.v)&&f[k]===null){notes.push({field:k,value:text(c),month,row:i+1});issues.push('unclassified_'+k);}}
    f.notes1=[f.notes,...notes.map(n=>n.month+' / '+(n.field==='paid'?'التسديد':'تاريخ التسديد')+': '+n.value)].filter(v=>!blank(v)).join(' | ')||null;
    if(raw.some(c=>c?.f))issues.push('formula_source');
    if(!account)issues.push('invalid_account');if(required.some(k=>blank(f[k])))issues.push('incomplete');
    if(f.previous!==null&&f.later!==null&&f.later<f.previous)issues.push('reading_regression');
    if(f.multiplier!==null&&(f.multiplier<=0||f.multiplier>1000000))issues.push('invalid_multiplier');
    if(f.previous!==null&&f.later!==null&&(!f.previousDate||!f.laterDate))issues.push('reading_date_missing');
    f.source_total_difference=f.current!==null&&f.prior!==null&&f.gross!==null?Math.round((f.gross-f.current-f.prior)*100)/100:null;
    if(f.source_total_difference!==null&&Math.abs(f.source_total_difference)>.005)issues.push('financial_total_conflict');
    f.difference=f.previous!==null&&f.later!==null&&f.previousDate&&f.laterDate&&f.later>=f.previous?f.later-f.previous:null;
    // Historical factors may already be applied. Preserve factor and raw values; do not assert non-unit consumption without independent proof.
    f.units=f.difference!==null&&f.multiplier===1?f.difference:null;
    if(f.difference!==null&&f.multiplier!==null&&f.multiplier!==1)issues.push('multiplier_review');
    f.remaining=f.gross!==null&&f.paid!==null&&f.paid>=0&&f.gross>=f.paid?Math.round((f.gross-f.paid)*100)/100:null;
   }
   rows.push({sheet,row:i+1,primary:primarySheet,account,raw,fields:primarySheet?f:null,issues,notes});
  }}
 return assembleMonthlySource({month,name,primary,sheets,rows});
}
export function assembleMonthlySource({month,name,primary,sheets,rows}){
 const primaryRows=rows.filter(r=>r.primary),groups=new Map();for(const r of primaryRows)if(r.account){if(!groups.has(r.account))groups.set(r.account,[]);groups.get(r.account).push(r);}
 const canonical=[];for(const [account,group] of groups){const signature=r=>JSON.stringify(r.raw.slice(1));const conflict=group.some(r=>signature(r)!==signature(group[0]));if(group.length>1)for(const r of group)r.issues=[...new Set([...r.issues,conflict?'duplicate_conflict':'duplicate_identical'])];canonical.push({account,month,sourceRows:group.map(r=>r.row),record:conflict?null:group[0].fields,issues:[...new Set(group.flatMap(r=>r.issues))]});}
 const summary={month,name,rows:primaryRows.length,unique:groups.size,duplicates:primaryRows.filter(r=>r.account).length-groups.size,unmatched:primaryRows.filter(r=>!r.account).length,incomplete:canonical.filter(c=>c.issues.includes('incomplete')).length,conflicts:canonical.filter(c=>c.issues.includes('duplicate_conflict')).length,financialConflicts:primaryRows.filter(r=>r.issues.includes('financial_total_conflict')).length,notes:primaryRows.reduce((n,r)=>n+r.notes.length,0),attachments:rows.reduce((n,r)=>n+r.raw.filter(x=>x?.link).length,0),auxiliaryRows:rows.length-primaryRows.length};
 return {month,name,primary,sheets,rows,canonical,summary};
}
export function compareMonthlySources(older,newer){const a=new Map(older.canonical.map(x=>[x.account,x])),b=new Map(newer.canonical.map(x=>[x.account,x]));let matched=0,added=0,absent=0,readingConflict=0,unresolved=0;for(const [key,x] of b){if(!a.has(key)){added++;continue;}matched++;const y=a.get(key);if(!x.record||!y.record){unresolved++;continue;}if(x.record.previous!==null&&y.record.later!==null&&x.record.previous!==y.record.later)readingConflict++;}for(const k of a.keys())if(!b.has(k))absent++;return {matched,added,absent,readingConflict,unresolved};}
export function comparisonDetails(older,newer){const a=new Map(older.canonical.map(x=>[x.account,x])),b=new Map(newer.canonical.map(x=>[x.account,x]));const headers=['الحساب','حالة المطابقة',older.month+' القراءة الحالية',newer.month+' القراءة السابقة',newer.month+' القراءة الحالية',older.month+' الديون',older.month+' الحالي',older.month+' الكلي',newer.month+' الديون',newer.month+' الحالي',newer.month+' الكلي','فرق الكلي الجديد عن القديم (للمراجعة فقط)'];const rows=[];for(const key of new Set([...a.keys(),...b.keys()])){const x=a.get(key),y=b.get(key),o=x?.record,n=y?.record;let state=!x?'جديد':!y?'غير موجود في الشهر اللاحق':!o||!n?'تكرار غير محسوم':o.later!==null&&n.previous!==null&&o.later!==n.previous?'اختلاف قراءة':'مطابق';const delta=o?.gross!=null&&n?.gross!=null?Math.round((n.gross-o.gross)*100)/100:null;rows.push([key,state,o?.later??null,n?.previous??null,n?.later??null,o?.prior??null,o?.current??null,o?.gross??null,n?.prior??null,n?.current??null,n?.gross??null,delta]);}return {headers,rows};}
// Literal, typed values for source export. Never turn a text identifier into numeric or run an imported formula.
export function sourceExport(parsed,sheet=parsed.primary){const meta=parsed.sheets.find(x=>x.sheet===sheet);if(!meta)throw Error('ورقة غير موجودة');return [meta.headers,...parsed.rows.filter(x=>x.sheet===sheet).map(x=>x.raw)].map(row=>row.map(c=>c?.v??null));}
export function canonicalExport(parsed){const headers=['ت','الحساب','الاسم','الصنف','المقياس','الشهر','القراءة السابقة','القراءة الحالية','معامل الضرب','الاستهلاك الفعلي','الديون السابقة','الرصيد الحالي','المبلغ الكلي','التسديد','تاريخ التسديد','الرصيد المتبقي','الملاحظات 1','تاريخ القراءة السابقة','تاريخ القراءة الحالية','تاريخ الإصدار','الزقاق','الدار','المدة','فرق القراءة','فرق الكلي عن المصدر','صفوف المصدر','حالة المراجعة'];const keys=['name','category','meter','previous','later','multiplier','units','prior','current','gross','paid','paymentDate','remaining','notes1','previousDate','laterDate','issue','alley','house','duration','difference','source_total_difference'];return [headers,...parsed.canonical.map((c,i)=>[i+1,c.account,c.record?.name??null,c.record?.category??null,c.record?.meter??null,c.month,...keys.slice(3).map(k=>c.record?.[k]??null),c.sourceRows.join(', '),c.issues.join(' | ')])];}
export function approvedTotals(parsed){const totals={};for(const k of [...financial,'remaining','units']){let sum=0,missing=0;for(const c of parsed.canonical){const v=c.record?.[k];if(v===null||v===undefined||c.issues.includes('financial_total_conflict')||c.issues.includes('duplicate_conflict'))missing++;else sum+=v;}totals[k]={sum,missing};}return totals;}
export function sourceTotals(parsed){const totals={};for(const k of [...financial,'remaining','units']){let sum=0,missing=0;for(const c of parsed.canonical){const v=c.record?.[k];if(v===null||v===undefined||c.issues.includes('duplicate_conflict'))missing++;else sum+=v;}totals[k]={sum,missing};}return totals;}
export function buildMonthlyWorkbook(parsed,canonical=false){const w=XLSX.utils.book_new();if(canonical){XLSX.utils.book_append_sheet(w,XLSX.utils.aoa_to_sheet(canonicalExport(parsed)),'Accounts');return w;}for(const s of parsed.sheets){const values=sourceExport(parsed,s.sheet),ws=XLSX.utils.aoa_to_sheet(values),rawRows=parsed.rows.filter(r=>r.sheet===s.sheet);for(let i=0;i<rawRows.length;i++){const raw=rawRows[i];for(let j=0;j<raw.raw.length;j++){const input=raw.raw[j],cell=ws[XLSX.utils.encode_cell({r:i+1,c:j})];if(cell&&input?.z)cell.z=input.z;}if(raw.primary&&raw.account)ws[XLSX.utils.encode_cell({r:i+1,c:1})]={t:'s',v:raw.account,z:'@'};}ws['!ref']=XLSX.utils.encode_range({s:{r:0,c:0},e:{r:values.length-1,c:s.headers.length-1}});XLSX.utils.book_append_sheet(w,ws,s.sheet);}return w;}
