import { createClient } from 'npm:@supabase/supabase-js@2.57.0';

const PROJECT=Deno.env.get('SUPABASE_URL')!;
const secret=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS')||'{}').default;
const publishable=Deno.env.get('SUPABASE_ANON_KEY') ?? JSON.parse(Deno.env.get('SUPABASE_PUBLISHABLE_KEYS')||'{}').default;
const allowed=new Set(['https://alnoor-system-cloud.onrender.com','https://alnoor-electricity-portal.chattyridge11.chatgpt.site','http://localhost:4173','http://127.0.0.1:4173','http://localhost:8765','http://127.0.0.1:8765']);
const admin=createClient(PROJECT,secret,{auth:{autoRefreshToken:false,persistSession:false}});
const client=()=>createClient(PROJECT,publishable,{auth:{autoRefreshToken:false,persistSession:false}});
const roles=new Set(['it_admin','district_manager','auditor','collector','media','outages','custom']);
function headers(origin:string|null){return {'Access-Control-Allow-Origin':origin&&allowed.has(origin)?origin:'https://alnoor-system-cloud.onrender.com','Access-Control-Allow-Methods':'POST, OPTIONS','Access-Control-Allow-Headers':'authorization,apikey,content-type,x-client-info','Vary':'Origin','Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store','X-Content-Type-Options':'nosniff'};}
function response(status:number,body:Record<string,unknown>,origin:string|null){return new Response(JSON.stringify(body),{status,headers:headers(origin)});}
async function hash(value:string){const d=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(value));return [...new Uint8Array(d)].map(x=>x.toString(16).padStart(2,'0')).join('');}
async function limited(key:string,max:number,minutes:number){const end=new Date(Date.now()-minutes*60_000).toISOString();const {count,error}=await admin.from('identity_attempts').select('id',{count:'exact',head:true}).eq('key_hash',key).eq('action','staff_login').gte('attempted_at',end);if(error)throw error;if((count??0)>=max)return true;const {error:writeError}=await admin.from('identity_attempts').insert({key_hash:key,action:'staff_login'});if(writeError)throw writeError;return false;}
function normalizeLogin(value:unknown){return String(value??'').trim().replace(/[٠-٩]/g,c=>String(c.charCodeAt(0)-1632)).replace(/[۰-۹]/g,c=>String(c.charCodeAt(0)-1776));}
// Only used AFTER Auth has independently verified this exact token with getUser.
function verifiedAal2(token:string){try{const fields=token.split('.');if(fields.length!==3)return false;const segment=fields[1].replace(/-/g,'+').replace(/_/g,'/');const claims=JSON.parse(atob(segment.padEnd(Math.ceil(segment.length/4)*4,'=')));return claims.aal==='aal2'&&typeof claims.session_id==='string';}catch{return false;}}

Deno.serve(async(req:Request)=>{
 const origin=req.headers.get('origin');
 if(origin&&!allowed.has(origin))return response(403,{error:'origin_not_allowed'},origin);
 if(req.method==='OPTIONS')return new Response(null,{status:204,headers:headers(origin)});
 if(req.method!=='POST')return response(405,{error:'method_not_allowed'},origin);
 if(Number(req.headers.get('content-length')||0)>8192)return response(413,{error:'too_large'},origin);
 try{
  const raw=await req.text();if(raw.length>8192)return response(413,{error:'too_large'},origin);
  const body=JSON.parse(raw);if(!body||typeof body!=='object')return response(400,{error:'invalid_request'},origin);
  if(body.action==='staff_login'){
   const login=normalizeLogin(body.staff_login).toLowerCase();const password=String(body.password??'');
   if(!/^[a-z0-9_.-]{3,40}$/.test(login)||!password||password.length>256)return response(400,{error:'invalid_input'},origin);
   const ip=req.headers.get('x-forwarded-for')?.split(',')[0]?.trim()||'unknown';
   if(await limited(await hash('login|'+login),10,15)||await limited(await hash('ip|'+ip),50,15))return response(429,{error:'rate_limited'},origin);
   const {data:staff,error:staffError}=await admin.from('staff_members').select('user_id,active').eq('username',login).maybeSingle();
   if(staffError||!staff?.active)return response(401,{error:'invalid_login'},origin);
   const {data:authData,error:userError}=await admin.auth.admin.getUserById(staff.user_id);
   if(userError||!authData?.user?.email)return response(401,{error:'invalid_login'},origin);
   const {data,error}=await client().auth.signInWithPassword({email:authData.user.email,password});
   if(error||!data.session||data.user?.id!==staff.user_id)return response(401,{error:'invalid_login'},origin);
   return response(200,{access_token:data.session.access_token,refresh_token:data.session.refresh_token},origin);
  }
  if(body.action==='staff_create'||body.action==='staff_activate_legacy'){
   const jwt=req.headers.get('authorization')?.replace(/^Bearer\s+/i,'');if(!jwt)return response(401,{error:'not_authenticated'},origin);
   const {data:{user},error:authError}=await admin.auth.getUser(jwt);
   if(authError||!user)return response(401,{error:'not_authenticated'},origin);
   if(!verifiedAal2(jwt))return response(403,{error:'mfa_required'},origin);
   const {data:operator,error:roleError}=await admin.from('staff_members').select('staff_role,active').eq('user_id',user.id).maybeSingle();
   if(roleError||!operator?.active||!['general_manager','it_admin'].includes(operator.staff_role))return response(403,{error:'not_authorized'},origin);
   const login=normalizeLogin(body.staff_login);const password=String(body.password??'');
   let role=String(body.staff_role??''),name=String(body.full_name??'').trim();let scopes:{area:string,mahala:string}[]=[];
   let employeeNumber=normalizeLogin(body.employee_number??login),username=normalizeLogin(body.username??login).toLowerCase(),profileId=body.role_profile_id||null,profileTitle:null|string=null;
   if(body.action==='staff_activate_legacy'){
    if(!/^\d{4,12}$/.test(login))return response(400,{error:'invalid_input'},origin);
    const {data:legacy,error:legacyError}=await admin.from('alnoor_staff_registry').select('full_name,staff_role,original_active,scope_keys,employee_number,username,role_profile_id').eq('staff_login',login).maybeSingle();
    if(legacyError||!legacy||!legacy.original_active)return response(403,{error:'original_account_not_available'},origin);
    role=legacy.staff_role;name=legacy.full_name;employeeNumber=legacy.employee_number||login;username=legacy.username||login;profileId=legacy.role_profile_id;
    for(const key of legacy.scope_keys||[]){const match=/^([^:]+):([0-9]+)$/.exec(key);if(!match)return response(409,{error:'invalid_original_scope'},origin);scopes.push({area:match[1],mahala:match[2]});}
    if(['auditor','district_manager'].includes(role)&&!scopes.length)return response(409,{error:'missing_original_scope'},origin);
   }
   if(body.action==='staff_create'){
    const permittedAreas:Record<string,string[]>={'زيونة':['710','712','714','716','718'],'الغدير':['704','706'],'شارع فلسطين':['105','506','508','510','720','722','724']};
    const wanted=body.scope_keys??[];if(!Array.isArray(wanted)||wanted.length>20)return response(400,{error:'invalid_scope'},origin);
    if(['auditor','district_manager'].includes(role)){for(const key of new Set(wanted)){if(typeof key!=='string')return response(400,{error:'invalid_scope'},origin);const [area,mahala,...extra]=key.split(':');if(extra.length||!permittedAreas[area]?.includes(mahala))return response(400,{error:'invalid_scope'},origin);scopes.push({area,mahala});}if(!scopes.length)return response(400,{error:'missing_scope'},origin);}else if(wanted.length)return response(400,{error:'invalid_scope'},origin);
    const registry=await admin.from('alnoor_staff_registry').select('staff_login').eq('staff_login',login).maybeSingle();if(registry.error||registry.data)return response(409,{error:'login_not_available'},origin);
   }
   if(profileId){const profile=await admin.from('alnoor_staff_role_profiles').select('name,base_role').eq('id',profileId).maybeSingle();if(profile.error||!profile.data||profile.data.base_role!==role)return response(400,{error:'invalid_profile'},origin);profileTitle=profile.data.name;}
   if(!/^\d{4,12}$/.test(employeeNumber)||!/^[a-z0-9_.-]{3,40}$/.test(username))return response(400,{error:'invalid_identity'},origin);
   if(!roles.has(role)||(operator.staff_role==='it_admin'&&role==='it_admin'))return response(403,{error:'role_not_permitted'},origin);
   if(!/^\d{4,12}$/.test(login)||name.length<3||name.length>160||password.length<12||password.length>128||/^\d+$/.test(password))return response(400,{error:'invalid_input'},origin);
   const email='staff'+login+'@alnoor.example';
   const {data:created,error:createError}=await admin.auth.admin.createUser({email,email_confirm:true,password});
   if(createError||!created.user)return response(409,{error:'login_not_available'},origin);
   const {error:staffError}=await admin.from('staff_members').insert({user_id:created.user.id,full_name:name,staff_login:login,employee_number:employeeNumber,username,role_profile_id:profileId,staff_role:role,active:scopes.length===0});
   if(staffError){await admin.auth.admin.deleteUser(created.user.id);return response(409,{error:'staff_create_failed'},origin);}
   if(scopes.length){
    const {error:scopeError}=await admin.from('staff_mahala_assignments').insert(scopes.map(s=>({...s,staff_user_id:created.user.id})));
    const {error:enableError}=scopeError?{error:scopeError}:await admin.from('staff_members').update({active:true}).eq('user_id',created.user.id);
    if(enableError){await admin.from('staff_mahala_assignments').delete().eq('staff_user_id',created.user.id);await admin.from('staff_members').delete().eq('user_id',created.user.id);await admin.auth.admin.deleteUser(created.user.id);return response(409,{error:'scope_assignment_failed'},origin);}
   }
   if(body.action==='staff_create'){const reg=await admin.from('alnoor_staff_registry').insert({staff_login:login,employee_number:employeeNumber,username,role_profile_id:profileId,role_title:profileTitle,full_name:name,staff_role:role,original_active:true,scope_keys:scopes.map(s=>s.area+':'+s.mahala)});if(reg.error){await admin.from('staff_mahala_assignments').delete().eq('staff_user_id',created.user.id);await admin.from('staff_members').delete().eq('user_id',created.user.id);await admin.auth.admin.deleteUser(created.user.id);return response(409,{error:'registry_create_failed'},origin);}}
   return response(201,{ok:true,staff_login:login},origin);
  }
  // Public self-asserted phone ownership cannot activate an electricity account.
  if(body.action==='citizen_register'||body.action==='legacy_attach_phone')return response(403,{error:'verified_identity_required'},origin);
  return response(404,{error:'unknown_action'},origin);
 }catch{console.error('AlNoor identity request failed');return response(500,{error:'internal_error'},origin);}
});
