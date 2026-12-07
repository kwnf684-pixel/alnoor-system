import {createClient} from 'npm:@supabase/supabase-js@2.57.0';
const origin='https://alnoor-electricity-portal.chattyridge11.chatgpt.site';
const secret=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')??JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS')||'{}').default;
const publishable=Deno.env.get('SUPABASE_ANON_KEY')??JSON.parse(Deno.env.get('SUPABASE_PUBLISHABLE_KEYS')||'{}').default;
const admin=createClient(Deno.env.get('SUPABASE_URL')!,secret,{auth:{persistSession:false,autoRefreshToken:false}});
const headers={'Access-Control-Allow-Origin':origin,'Access-Control-Allow-Methods':'POST, OPTIONS','Access-Control-Allow-Headers':'authorization,apikey,content-type,x-client-info','Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store','Vary':'Origin'};
const reply=(status:number,body:Record<string,unknown>)=>new Response(JSON.stringify(body),{status,headers});
function aal2(jwt:string){try{const body=jwt.split('.')[1].replace(/-/g,'+').replace(/_/g,'/');const c=JSON.parse(atob(body.padEnd(Math.ceil(body.length/4)*4,'=')));return c.aal==='aal2'&&typeof c.session_id==='string';}catch{return false;}}
Deno.serve(async(req:Request)=>{if(req.headers.get('origin')&&req.headers.get('origin')!==origin)return reply(403,{error:'origin_not_allowed'});if(req.method==='OPTIONS')return new Response(null,{status:204,headers});if(req.method!=='POST')return reply(405,{error:'method_not_allowed'});try{
 const jwt=req.headers.get('authorization')?.replace(/^Bearer\s+/i,'');if(!jwt)return reply(401,{error:'not_authenticated'});const verified=await admin.auth.getUser(jwt);if(verified.error||!verified.data.user||!aal2(jwt))return reply(403,{error:'not_authorized'});const operator=verified.data.user.id;const role=await admin.from('staff_members').select('staff_role,active').eq('user_id',operator).maybeSingle();if(role.error||!role.data?.active||!['general_manager','it_admin'].includes(role.data.staff_role))return reply(403,{error:'not_authorized'});
 const raw=await req.text();if(raw.length>8192)return reply(413,{error:'too_large'});const b=JSON.parse(raw),login=String(b.staff_login??'');
 if(['subscriber_reset_preview','subscriber_reset_confirm','subscriber_reset_full','subscriber_reset_history'].includes(b.action)){
  if(role.data.staff_role!=='it_admin')return reply(403,{error:'not_authorized'});
  if(b.action==='subscriber_reset_preview'||b.action==='subscriber_reset_history'){
   const r=await admin.rpc(b.action==='subscriber_reset_preview'?'alnoor_it_subscriber_reset_preview':'alnoor_it_subscriber_reset_history',{p_actor:operator});
   return r.error?reply(409,{error:'preview_failed'}):reply(200,{ok:true,data:r.data});
  }
  const password=typeof b.password==='string'?b.password:'';
  if(b.phrase!=='حذف جميع المشتركين'||!password||password.length>256||!b.expected||typeof b.expected!=='object'||Array.isArray(b.expected))return reply(400,{error:'invalid_confirmation'});
  const full=b.action==='subscriber_reset_full';
  if(full&&b.financial_phrase!=='حذف السجلات المالية')return reply(400,{error:'invalid_financial_confirmation'});
  const backupMode=b.backup_mode;
  if(full&&!['backup','test_without_backup'].includes(backupMode))return reply(400,{error:'invalid_confirmation'});
  if(!verified.data.user.email)return reply(403,{error:'not_authorized'});
  const verifier=createClient(Deno.env.get('SUPABASE_URL')!,publishable,{auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}});
  const check=await verifier.auth.signInWithPassword({email:verified.data.user.email,password});
  if(check.error||!check.data.session||check.data.user?.id!==operator)return reply(403,{error:'password_not_verified'});
  const closed=await verifier.auth.signOut({scope:'local'});
  if(closed.error)return reply(409,{error:'reauthentication_failed'});
  const r=await admin.rpc(full?'alnoor_it_subscriber_reset_full_v2':'alnoor_it_subscriber_reset_confirm',{p_actor:operator,p_expected:b.expected,p_phrase:b.phrase,...(full?{p_financial_phrase:b.financial_phrase,p_backup_mode:backupMode}:{})});
  if(r.error){const code=String(r.error.code||'');const error=r.error.message==='Preview changed'?'preview_changed':r.error.message==='Financial data protected'||r.error.message==='Existing outage operations protected'?'financial_protected':code==='57014'||code==='55P03'?'reset_timeout':code==='23503'?'related_records_blocked':'reset_database_error';return reply(409,{error,code});}
  return reply(200,{ok:true,data:r.data});
 }
 if(b.action==='create_role_profile'){const name=String(b.name??'').trim(),base_role=String(b.base_role??'');if(name.length<2||name.length>100||!['district_manager','auditor','collector','media','outages','custom'].includes(base_role))return reply(400,{error:'invalid_input'});const r=await admin.from('alnoor_staff_role_profiles').insert({name,base_role}).select('id,name,base_role').single();return r.error?reply(409,{error:'profile_create_failed'}):reply(201,{ok:true,profile:r.data});}
 if(!/^\d{4,12}$/.test(login)||!['set_active','reset_password','update_staff'].includes(b.action))return reply(400,{error:'invalid_input'});
 if(b.action==='update_staff'){const r=await admin.rpc('alnoor_admin_update_staff',{p_actor:operator,p_login:login,p_number:String(b.employee_number??''),p_username:String(b.username??'').trim().toLowerCase(),p_name:String(b.full_name??''),p_role:String(b.staff_role??''),p_profile:b.role_profile_id||null,p_scopes:b.scope_keys??[]});return r.error?reply(409,{error:'update_failed'}):reply(200,{ok:true});}
 const target=await admin.from('staff_members').select('user_id,staff_role,active').eq('staff_login',login).maybeSingle();if(target.error||!target.data||target.data.user_id===operator||target.data.staff_role==='general_manager'||(role.data.staff_role==='it_admin'&&target.data.staff_role==='it_admin'))return reply(403,{error:'target_not_permitted'});
 if(b.action==='set_active'){if(typeof b.active!=='boolean')return reply(400,{error:'invalid_input'});if(b.active&&['district_manager','auditor'].includes(target.data.staff_role)){const s=await admin.from('staff_mahala_assignments').select('staff_user_id',{count:'exact',head:true}).eq('staff_user_id',target.data.user_id);if(s.error||!s.count)return reply(409,{error:'missing_scope'});}const r=await admin.from('staff_members').update({active:b.active}).eq('user_id',target.data.user_id).select('user_id').maybeSingle();if(r.error||!r.data)return reply(409,{error:'update_failed'});return reply(200,{ok:true});}
 const password=String(b.password??'');if(password.length<12||password.length>128||/^\d+$/.test(password))return reply(400,{error:'invalid_password'});const r=await admin.auth.admin.updateUserById(target.data.user_id,{password});if(r.error)return reply(409,{error:'reset_failed'});return reply(200,{ok:true});
 }catch{return reply(500,{error:'internal_error'});}});
