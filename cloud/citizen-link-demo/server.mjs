// Isolated demonstration. This module deliberately has no Supabase dependency,
// production account identifiers, access token, database URL or deployment entry.
import {createServer} from 'node:http';
import {randomBytes,createHmac} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';

const FAILURE='تعذر إكمال الربط. تحقق من البيانات وأعد المحاولة لاحقاً.';
const normalizeName=v=>String(v??'').normalize('NFKC').replace(/[\u0640\u064B-\u065F\u0670]/g,'').replace(/[أإآٱ]/g,'ا').replace(/ى/g,'ي').trim().replace(/\s+/g,' ');
export function makeCaptchaVerifier({secret,hostname,request=fetch}){
 return async token=>{
  if(!secret||!hostname||typeof token!=='string'||token.length<1||token.length>4096)return false;
  try{const response=await request('https://www.google.com/recaptcha/api/siteverify',{method:'POST',body:new URLSearchParams({secret,response:token}),signal:AbortSignal.timeout(5000)});
   if(!response.ok)return false;
   const result=await response.json();const age=Date.now()-Date.parse(result.challenge_ts);
   return result.success===true&&result.hostname===hostname&&Number.isFinite(age)&&age>=-10000&&age<=120000;
  }catch{return false;}
 };
}
export function createDemoService({verifyCaptcha,clock=Date.now,attemptLimit=5,networkLimit=20,globalLimit=100,windowMs=60000}={}){
 const records=new Map([['DEMO-A7C4',{name:'مشترك تجريبي أول',meter:'DEMO-M100',invoices:[{date:'2026-01-01',amount:12000}]}],['DEMO-B9D2',{name:'مشترك تجريبي ثان',meter:'DEMO-M200',invoices:[{date:'2026-01-01',amount:8000}]}]]);
 const links=new Map(),attempts=new Map(),audit=[],key=randomBytes(32);
 const digest=v=>createHmac('sha256',key).update(String(v)).digest('hex');
 const record=(session,outcome)=>{audit.push({at:clock(),session:digest(session),outcome});if(audit.length>1000)audit.shift();};
 function limited(session,network){const now=clock();for(const [id,times] of attempts)if(times.at(-1)<=now-windowMs)attempts.delete(id);const buckets=[[digest('session:'+session),attemptLimit],[digest('network:'+network),networkLimit],[digest('global'),globalLimit]];const current=buckets.map(([key,limit])=>({key,limit,times:(attempts.get(key)||[]).filter(t=>t>now-windowMs)}));if(current.some(x=>x.times.length>=x.limit))return true;for(const x of current){x.times.push(now);attempts.set(x.key,x.times);}return false;}
 const fail=()=>({ok:false,message:FAILURE});
 return {
  async link(session,{name,account,meter,token}={},network='local'){
   if(!session||limited(session,network)){record(session||'missing','limited');return fail();}
   if(typeof verifyCaptcha!=='function'||!(await verifyCaptcha(token))){record(session,'captcha');return fail();}
   // Demo IDs cannot overlap the application's real numeric subscription identifiers.
   const item=typeof account==='string'&&/^DEMO-[A-Z0-9]{4}$/.test(account)?records.get(account):null;
   if(!item||typeof name!=='string'||name.length>180||normalizeName(name)!==normalizeName(item.name)||typeof meter!=='string'||meter.trim()!==item.meter){record(session,'mismatch');return fail();}
   if(links.has(account)&&links.get(account)!==session){record(session,'conflict');return fail();}
   links.set(account,session);record(session,'linked');return {ok:true,message:'تم ربط الاشتراك الوهمي بنجاح.'};
  },
  invoices(session){return [...links].filter(([,owner])=>owner===session).flatMap(([id])=>records.get(id).invoices.map(x=>({...x,account:id})));},
  addDemoInvoice(account,invoice){if(records.has(account))records.get(account).invoices.push({...invoice});},
  audit(){return audit.map(x=>({...x}));}
 };
}

export function startDemo({port=4189,siteKey=process.env.DEMO_RECAPTCHA_SITE_KEY||'',secret=process.env.DEMO_RECAPTCHA_SECRET||'',hostname=process.env.DEMO_RECAPTCHA_HOSTNAME||'localhost'}={}){
 const sessions=new Map(),service=createDemoService({verifyCaptcha:makeCaptchaVerifier({secret,hostname})});
 const html=readFileSync(new URL('./index.html',import.meta.url),'utf8'),js=readFileSync(new URL('./ui.js',import.meta.url),'utf8');
 const reply=(res,code,body,type='application/json; charset=utf-8')=>{res.writeHead(code,{'Content-Type':type,'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer','Content-Security-Policy':"default-src 'self'; script-src 'self' https://www.google.com https://www.gstatic.com; frame-src https://www.google.com https://recaptcha.google.com; connect-src 'self' https://www.google.com; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'"});res.end(typeof body==='string'?body:JSON.stringify(body));};
 const server=createServer(async(req,res)=>{
  const url=new URL(req.url,'http://localhost');
  const existing=/(?:^|;\s*)demo_session=([a-f0-9]{64})(?:;|$)/.exec(req.headers.cookie||'')?.[1];
  if(req.method==='GET'&&url.pathname==='/'){
   for(const [id,expiry] of sessions)if(expiry<Date.now())sessions.delete(id);
   const session=existing&&sessions.has(existing)?existing:randomBytes(32).toString('hex');sessions.set(session,Date.now()+3600000);res.setHeader('Set-Cookie',`demo_session=${session}; HttpOnly; SameSite=Strict; Path=/; Max-Age=3600`);return reply(res,200,html,'text/html; charset=utf-8');
  }
  if(req.method==='GET'&&url.pathname==='/ui.js')return reply(res,200,js,'text/javascript; charset=utf-8');
  if(req.method==='GET'&&url.pathname==='/config')return reply(res,200,{siteKey,enabled:Boolean(siteKey&&secret)});
  const session=/(?:^|;\s*)demo_session=([a-f0-9]{64})(?:;|$)/.exec(req.headers.cookie||'')?.[1];
  if(!session||!sessions.has(session)||sessions.get(session)<Date.now())return reply(res,401,{ok:false,message:FAILURE});
  if(req.method==='GET'&&url.pathname==='/invoices')return reply(res,200,{invoices:service.invoices(session)});
  if(req.method==='POST'&&url.pathname==='/link'){
   // A local same-origin demo, not an internet-facing authentication service.
   if(req.headers.origin!==`http://localhost:${port}`||!req.headers['content-type']?.startsWith('application/json'))return reply(res,400,{ok:false,message:FAILURE});
   try{let body='';for await(const chunk of req){body+=chunk;if(body.length>8192)return reply(res,413,{ok:false,message:FAILURE});}const data=JSON.parse(body);return reply(res,200,await service.link(session,data,req.socket.remoteAddress));}catch{return reply(res,400,{ok:false,message:FAILURE});}
  }
  return reply(res,404,{ok:false,message:FAILURE});
 });
 return server.listen(port,'127.0.0.1');
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href)startDemo();
