import assert from 'node:assert/strict';
import vm from 'node:vm';
import {stripTypeScriptTypes} from 'node:module';
import {readFile} from 'node:fs/promises';
const source=(await readFile(new URL('./functions/alnoor-identity/index.ts',import.meta.url),'utf8')).replace(/^import .*?;\s*/,'');
const js=stripTypeScriptTypes(source,{mode:'strip'});
let handler,created=0,assigned=[];
const token=(aal)=>'x.'+Buffer.from(JSON.stringify({aal,session_id:'fixture-session'})).toString('base64url')+'.y';
const admin={
  from(table){return {
    select(){return this},eq(){return this},gte(){return Promise.resolve({count:0,error:null})},
    maybeSingle(){return Promise.resolve({data:table==='staff_members'?{user_id:'fixture-staff',active:true,staff_role:'general_manager'}:table==='alnoor_staff_registry'?{full_name:'Fixture Director',staff_role:'district_manager',original_active:true,scope_keys:['zone:101']}:null,error:null})},
    insert(rows){if(table==='staff_mahala_assignments')assigned.push(...rows);return Promise.resolve({error:null})},
    update(){return {eq:async()=>({error:null})}}
  }},
  auth:{getUser:async jwt=>({data:{user:jwt===token('aal1')||jwt===token('aal2')?{id:'fixture-manager'}:null},error:null}),admin:{
    getUserById:async()=>({data:{user:{email:'fixture-private@example.invalid'}},error:null}),
    createUser:async()=>{created++;return {data:{user:{id:'fixture-new-user'}},error:null}},deleteUser:async()=>({error:null})}}
};
const anon={auth:{signInWithPassword:async ({password})=>password==='fixture-valid'?{data:{user:{id:'fixture-staff'},session:{access_token:'fixture-access',refresh_token:'fixture-refresh'}},error:null}:{data:{session:null},error:{code:'invalid'}}}};
const context={Deno:{env:{get:k=>k==='SUPABASE_URL'?'https://fixture.invalid':k==='SUPABASE_SERVICE_ROLE_KEY'?'fixture-service':k==='SUPABASE_ANON_KEY'?'fixture-public':undefined},serve:fn=>{handler=fn}},createClient:(_url,key)=>key==='fixture-service'?admin:anon,Request,Response,TextEncoder,crypto,atob,console};
vm.runInNewContext(js,context);
async function call(body, {jwt,origin='http://localhost:4173'}={}){const headers={'Content-Type':'application/json',origin};if(jwt)headers.Authorization='Bearer '+jwt;const r=await handler(new Request('https://fixture.invalid/functions/v1/alnoor-identity',{method:'POST',headers,body:JSON.stringify(body)}));return {status:r.status,body:await r.json()};}
assert.equal((await call({action:'citizen_register'})).status,403);
assert.equal((await call({action:'legacy_attach_phone'})).status,403);
assert.equal((await call({action:'staff_login',staff_login:'1000',password:'fixture-valid'},{origin:'https://wrong.invalid'})).status,403);
const staff={action:'staff_create',staff_login:'1234',full_name:'Fixture Employee',staff_role:'outages',password:'fixture-strong-pass'};
assert.equal((await call(staff)).status,401);
assert.equal((await call(staff,{jwt:token('aal1')})).status,403);
assert.equal(created,0);
assert.equal((await call(staff,{jwt:token('aal2')})).status,201);
assert.equal(created,1);
const legacy={action:'staff_activate_legacy',staff_login:'1235',password:'fixture-strong-pass',staff_role:'general_manager'};
assert.equal((await call(legacy,{jwt:token('aal1')})).status,403);
assert.equal((await call(legacy,{jwt:token('aal2')})).status,201);
assert.equal(created,2);assert.equal(assigned[0].area,'zone');assert.equal(assigned[0].mahala,'101');
assert.equal((await call({action:'staff_login',staff_login:'1000',password:'wrong'})).status,401);
assert.deepEqual((await call({action:'staff_login',staff_login:'١٠٠٠',password:'fixture-valid'})).body,{access_token:'fixture-access',refresh_token:'fixture-refresh'});
console.log('PASS: verified MFA required for privileged account creation; public phone confirmation disabled; invalid logins are generic; private email not returned.');
