// Only dates from the issue-date column are candidates. No other field is a fallback.
export function resolveIssueDate(original,isBlank,candidates,period,hasAccount=true){
 if(original)return {issue:original,issueOriginal:original,issueStatus:'original'};
 if(!isBlank||!hasAccount)return {issue:null,issueOriginal:null,issueStatus:'unresolved'};
 const all=[...new Set(candidates.filter(Boolean))];
 const same=period?all.filter(d=>d.startsWith(period+'-')):[];
 const confirmed=all.length===1?all[0]:same.length===1?same[0]:null;
 return {issue:confirmed,issueOriginal:null,issueStatus:confirmed?'inferred':'unresolved'};
}
export const displayIssueDate=value=>{
 const m=/^(\d{4})-(\d{2})-(\d{2})$/.exec(String(value??''));
 return m?m[3]+'-'+m[2]+'-'+m[1]:'-';
};
export const displayIssueStatus=status=>({original:'أصلي',inferred:'مستكمل من الملف',unresolved:'غير مؤكد'})[status]??'غير مؤكد';
