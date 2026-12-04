import {createClient} from 'npm:@supabase/supabase-js@2.57.0';
const origin='https://alnoor-electricity-portal.chattyridge11.chatgpt.site';
const serverKey=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')??JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS')||'{}').default;
const admin=createClient(Deno.env.get('SUPABASE_URL')!,serverKey,{auth:{autoRefreshToken:false,persistSession:false}});
const headers={'Access-Control-Allow-Origin':origin,'Access-Control-Allow-Methods':'POST, OPTIONS','Access-Control-Allow-Headers':'authorization,apikey,content-type,x-client-info','Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store','Vary':'Origin'};
const reply=(status:number,body:Record<string,unknown>)=>new Response(JSON.stringify(body),{status,headers});
function verifiedAal2(jwt:string){try{const body=jwt.split('.')[1].replace(/-/g,'+').replace(/_/g,'/');const claims=JSON.parse(atob(body.padEnd(Math.ceil(body.length/4)*4,'=')));return claims.aal==='aal2'&&typeof claims.session_id==='string';}catch{return false;}}
const table='alnoor_phone_enrollment_requests';
Deno.serve(async(req:Request)=>{if(req.headers.get('origin')&&req.headers.get('origin')!==origin)return reply(403,{error:'origin_not_allowed'});if(req.method==='OPTIONS')return new Response(null,{status:204,headers});if(req.method!=='POST')return reply(405,{error:'method_not_allowed'});
 try{const jwt=req.headers.get('authorization')?.replace(/^Bearer\s+/i,'');if(!jwt)return reply(401,{error:'not_authenticated'});const verified=await admin.auth.getUser(jwt);if(verified.error||!verified.data.user||!verifiedAal2(jwt))return reply(403,{error:'not_authorized'});const operator=verified.data.user.id;const staff=await admin.from('staff_members').select('staff_role,active').eq('user_id',operator).maybeSingle();if(staff.error||staff.data?.staff_role!=='general_manager'||!staff.data.active)return reply(403,{error:'not_authorized'});
 const raw=await req.text();if(raw.length>2048)return reply(413,{error:'too_large'});const body=JSON.parse(raw);const id=String(body.request_id??'');if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id)||!['activate','reject'].includes(body.action))return reply(400,{error:'invalid_input'});
 if(body.action==='reject'){const r=await admin.from(table).update({status:'rejected',reviewed_by:operator,reviewed_at:new Date().toISOString()}).eq('id',id).eq('status','pending').select('id').maybeSingle();return r.error||!r.data?reply(409,{error:'request_unavailable'}):reply(200,{ok:true});}
 const password=String(body.temporary_password??'');if(body.verified!==true||password.length<18||password.length>128)return reply(400,{error:'verification_required'});
 const claimed=await admin.from(table).update({status:'processing',reviewed_by:operator,reviewed_at:new Date().toISOString()}).eq('id',id).eq('status','pending').select('phone').maybeSingle();if(claimed.error||!claimed.data||!/^\+9647\d{9}$/.test(claimed.data.phone))return reply(409,{error:'request_unavailable'});
 const phone=claimed.data.phone;const alias='citizen-'+phone.slice(1)+'@alnoor.example';
 // This address is an internal username, not an assertion that a real email or phone was verified by SMS.
 // A manager has separately verified ownership in person. Activation alone grants no invoice access.
 const created=await admin.auth.admin.createUser({email:alias,password,email_confirm:true,app_metadata:{alnoor_account_type:'citizen',registration_mode:'manual_verified'}});
 if(created.error||!created.data.user){await admin.from(table).update({status:'pending',reviewed_at:null,reviewed_by:null}).eq('id',id).eq('status','processing');return reply(409,{error:'activation_failed'});}
 const done=await admin.from(table).update({status:'activated',activated_user_id:created.data.user.id,reviewed_at:new Date().toISOString()}).eq('id',id).eq('status','processing').select('id').maybeSingle();if(done.error||!done.data)return reply(500,{error:'activation_review_required'});
 return reply(200,{ok:true});
 }catch{return reply(500,{error:'internal_error'});}
});
