// Only abandoned, unverified TOTP enrollment attempts are replaced. A verified
// factor is never removed during this flow, even if a user requests a new QR.
export async function prepareAuthenticator(api){
  const current=await api.listFactors();
  if(current.error)throw new Error('تعذر قراءة إعدادات المصادقة. حاول مجدداً.');
  const all=current.data?.all||[];
  const verified=all.find(f=>f.factor_type==='totp'&&f.status==='verified')||current.data?.totp?.find(f=>f.status==='verified');
  if(verified)return {verified:true,id:verified.id};
  for(const factor of all.filter(f=>f.factor_type==='totp'&&f.status==='unverified')){
    const removed=await api.unenroll({factorId:factor.id});
    if(removed.error)throw new Error('تعذر إلغاء محاولة المصادقة غير المكتملة. أعد تسجيل الدخول وحاول مرة أخرى.');
  }
  const result=await api.enroll({factorType:'totp',friendlyName:'AlNoor '+Date.now()});
  if(result.error||!result.data?.totp?.secret)throw new Error('تعذر إنشاء رمز المصادقة. حاول مجدداً.');
  return {verified:false,id:result.data.id,qr:result.data.totp.qr_code,secret:result.data.totp.secret};
}
export function qrImageSource(value=''){
  const prefix='data:image/svg+xml;utf-8,';
  if(value.startsWith(prefix))return 'data:image/svg+xml;charset=utf-8,'+encodeURIComponent(value.slice(prefix.length));
  if(value.trimStart().startsWith('<svg'))return 'data:image/svg+xml;charset=utf-8,'+encodeURIComponent(value);
  return value.startsWith('data:image/svg+xml')?value:'';
}
export function normalizeCode(value=''){return value.trim().replace(/[٠-٩]/g,c=>String(c.charCodeAt(0)-1632)).replace(/[۰-۹]/g,c=>String(c.charCodeAt(0)-1776)).replace(/\s+/g,'');}
