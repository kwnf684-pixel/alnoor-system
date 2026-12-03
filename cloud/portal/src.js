import {createClient} from '@supabase/supabase-js';
import './style.css';
import {SUPABASE_URL,SUPABASE_KEY} from './config.js';
const supabase=createClient(SUPABASE_URL,SUPABASE_KEY,{auth:{persistSession:false,autoRefreshToken:true}});
const $=id=>document.getElementById(id),fmt=v=>v==null?'لا توجد بيانات':Number(v).toLocaleString('en-US')+' د.ع';
const show=id=>['login','mfa','dashboard'].forEach(x=>$(x).classList.toggle('hidden',x!==id));
const message=t=>{$('message').textContent=t};
let user=null,staff=null,factorId=null,page=0,creditOnly=false,busy=false;
async function signedIn(){
 const {data,error}=await supabase.auth.getUser();if(error||!data.user)throw Error('أعد تسجيل الدخول');user=data.user;
 const result=await supabase.from('staff_members').select('full_name,staff_role,active,staff_login').eq('user_id',user.id).maybeSingle();
 if(result.error||!result.data?.active)throw Error('الحساب غير مفعّل');staff=result.data;
 const level=await supabase.auth.mfa.getAuthenticatorAssuranceLevel();if(level.error)throw Error('تعذر التحقق من الجلسة');
 if(level.data.currentLevel!=='aal2'){
  show('mfa');const factors=await supabase.auth.mfa.listFactors();if(factors.error)throw Error('تعذر قراءة إعداد المصادقة');factorId=factors.data.totp.find(f=>f.status==='verified')?.id||null;
  $('enroll').classList.toggle('hidden',!!factorId);$('mfaHint').textContent=factorId?'أدخل الرمز من تطبيق المصادقة.':'أعدّ تطبيق المصادقة أولاً، ثم أدخل الرمز.';return;
 }
 $('staffName').textContent=staff.full_name+' — '+staff.staff_login;show('dashboard');message('');busy=false;await loadRows();
}
$('loginForm').onsubmit=async e=>{e.preventDefault();if(busy)return;busy=true;const password=$('password').value;try{message('جاري تسجيل الدخول...');const r=await supabase.functions.invoke('alnoor-identity',{body:{action:'staff_login',staff_login:$('loginNumber').value,password}});if(r.error||!r.data?.access_token)throw Error('رقم الدخول أو كلمة المرور غير صحيحة، أو تعذر الاتصال.');const s=await supabase.auth.setSession(r.data);if(s.error)throw Error('تعذر بدء الجلسة');await signedIn()}catch(err){await supabase.auth.signOut();show('login');message(err.message)}finally{$('password').value='';busy=false}};
$('enroll').onclick=async()=>{try{const r=await supabase.auth.mfa.enroll({factorType:'totp',friendlyName:'AlNoor'});if(r.error)throw Error('تعذر إعداد المصادقة');factorId=r.data.id;$('qr').src=r.data.totp.qr_code;$('qr').classList.remove('hidden');$('enroll').classList.add('hidden');$('mfaHint').textContent='امسح الرمز بتطبيق المصادقة ثم أدخل الرمز المكون من 6 أرقام.'}catch(e){message(e.message)}};
$('mfaForm').onsubmit=async e=>{e.preventDefault();if(!factorId||busy)return;busy=true;try{const code=$('mfaCode').value.trim();const r=await supabase.auth.mfa.challengeAndVerify({factorId,code});if(r.error)throw Error('رمز التحقق غير صحيح');$('qr').removeAttribute('src');$('qr').classList.add('hidden');await signedIn()}catch(e){message(e.message)}finally{$('mfaCode').value='';busy=false}};
$('logout').onclick=async()=>{await supabase.auth.signOut();staff=user=null;factorId=null;$('rows').replaceChildren();show('login');message('تم تسجيل الخروج')};
function addRow(values){const tr=document.createElement('tr');for(const v of values){const td=document.createElement('td');td.textContent=String(v??'—');tr.append(td)}$('rows').append(tr)}
async function loadRows(){if(!staff||busy)return;busy=true;try{const q=$('search').value.trim();let a=supabase.from('alnoor_balances').select('subscription_id,debt_amount,credit_amount').order('subscription_id');if(creditOnly)a=a.gt('credit_amount',0).order('credit_amount',{ascending:false});let subQuery=supabase.from('electricity_subscriptions').select('id,subscriber_name,subscription_number,area,mahala,data_status');if(q){subQuery=/^\d+$/.test(q)?subQuery.eq('subscription_number',q):subQuery.ilike('subscriber_name','%'+q+'%');const sr=await subQuery.limit(1000);if(sr.error)throw Error('تعذر البحث');if(!sr.data.length){$('rows').replaceChildren();addRow(['لا توجد نتائج']);return}a=a.in('subscription_id',sr.data.map(x=>x.id));}const b=await a.range(page*50,page*50+49);if(b.error)throw Error('تعذر قراءة الأرصدة');const ids=b.data.map(x=>x.subscription_id);$('rows').replaceChildren();if(!ids.length){addRow(['لا توجد نتائج ضمن صلاحياتك']);}else{const s=await supabase.from('electricity_subscriptions').select('id,subscriber_name,subscription_number,area,mahala,data_status').in('id',ids);if(s.error)throw Error('تعذر قراءة المشتركين');const map=new Map(s.data.map(x=>[x.id,x]));for(const x of b.data){const r=map.get(x.subscription_id);if(r)addRow([r.subscriber_name,r.subscription_number,`${r.area??'—'} / ${r.mahala??'—'}`,fmt(x.debt_amount),fmt(x.credit_amount)])}}$('page').textContent='الصفحة '+(page+1);$('prev').disabled=page===0;$('next').disabled=b.data.length<50;message('')}catch(e){message(e.message)}finally{busy=false}}
for(const [id,fn] of [['all',()=>{creditOnly=false;page=0}],['credit',()=>{creditOnly=true;page=0}],['searchBtn',()=>{page=0}],['prev',()=>{page=Math.max(0,page-1)}],['next',()=>{page++}]])$(id).onclick=()=>{fn();loadRows()};
