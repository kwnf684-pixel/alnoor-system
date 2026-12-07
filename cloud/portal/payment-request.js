const prefix='alnoor-pending-payment:';
const storageKey=(actor,invoice)=>prefix+actor+':'+invoice;
export function pendingPayment(storage,actor,invoice){
 const value=storage.getItem(storageKey(actor,invoice));
 if(!value)return null;
 const p=JSON.parse(value);
 if(!/^[0-9a-f-]{36}$/i.test(p.key)||!Number.isFinite(p.amount)||p.amount<=0)throw Error('طلب تسديد غير قابل للتحقق');
 return p;
}
export function preparePayment(storage,actor,invoice,amount,uuid=()=>crypto.randomUUID()){
 const existing=pendingPayment(storage,actor,invoice);
 if(existing)return existing;
 if(!actor||!invoice||!Number.isFinite(amount)||amount<=0)throw Error('طلب تسديد غير صالح');
 const p={key:uuid(),amount};
 storage.setItem(storageKey(actor,invoice),JSON.stringify(p));
 return p;
}
export function finishPayment(storage,actor,invoice,key){
 if(pendingPayment(storage,actor,invoice)?.key===key)storage.removeItem(storageKey(actor,invoice));
}
export function hasPendingPayment(storage){
 try{for(let i=0;i<storage.length;i++)if(storage.key(i)?.startsWith(prefix))return true;return false;}catch{return true;}
}
