import {createClient} from 'npm:@supabase/supabase-js@2.57.0';
const origin='https://alnoor-citizens.chattyridge11.chatgpt.site';
const secret=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')??JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS')||'{}').default;
const admin=createClient(Deno.env.get('SUPABASE_URL')!,secret,{auth:{persistSession:false,autoRefreshToken:false}});
const headers={'Access-Control-Allow-Origin':origin,'Access-Control-Allow-Methods':'POST, OPTIONS','Access-Control-Allow-Headers':'authorization,apikey,content-type,x-client-info','Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store','Vary':'Origin'};
const reply=(status:number,body:Record<string,unknown>)=>new Response(JSON.stringify(body),{status,headers});
async function hash(s:string){const data=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(s+'|'+secret));return [...new Uint8Array(data)].map(x=>x.toString(16).padStart(2,'0')).join('');}
Deno.serve(async(req:Request)=>{
 if(req.headers.get('origin')!==origin)return reply(403,{error:'origin_not_allowed'});
 if(req.method==='OPTIONS')return new Response(null,{status:204,headers});
 if(req.method!=='POST')return reply(405,{error:'method_not_allowed'});
 try{
  if(Number(req.headers.get('content-length')||0)>2048)return reply(413,{error:'too_large'});
  const raw=await req.text();if(raw.length>2048)return reply(413,{error:'too_large'});
  const b=JSON.parse(raw),phone=String(b.phone??''),password=String(b.password??'');
  if(!/^\+9647\d{9}$/.test(phone)||password.length<12||password.length>128||/^\d+$/.test(password))return reply(400,{error:'invalid_input'});
  const network=req.headers.get('x-forwarded-for')?.split(',')[0]?.trim()||'unknown';
  const guard=await admin.rpc('alnoor_self_signup_guard',{p_phone_hash:await hash('phone:'+phone),p_network_hash:await hash('network:'+network)});
  if(guard.error||guard.data!==true)return reply(429,{error:'registration_unavailable'});
  // Separate namespace: an unverified declared phone never replaces a verified citizen or grants ownership of an electricity bill.
  const alias='guest-'+phone.slice(1)+'@alnoor.example';
  const created=await admin.auth.admin.createUser({email:alias,password,email_confirm:true,app_metadata:{alnoor_account_type:'citizen',registration_mode:'self_service'},user_metadata:{citizen_password_changed:true}});
  if(created.error||!created.data.user)return reply(409,{error:'registration_unavailable'});
  return reply(201,{ok:true});
 }catch{return reply(500,{error:'registration_unavailable'});}
});
