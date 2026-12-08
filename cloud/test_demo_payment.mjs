const {PGlite}=await import('@electric-sql/pglite').catch(()=>import('../../pg-validation/node_modules/@electric-sql/pglite/dist/index.js'));
import fs from 'node:fs/promises';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
const db=new PGlite();
const id=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
try{
await db.exec(`
 create role anon;create role authenticated;create schema auth;create schema alnoor_private;
 grant usage on schema auth,alnoor_private to authenticated;
 create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
 create function auth.jwt() returns jsonb language sql stable as $$select coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb$$;
 create table staff_members(user_id uuid primary key,staff_role text);
 insert into staff_members values('${id(3)}','general_manager'),('${id(4)}','it_admin'),('${id(5)}','collector');
 create function alnoor_private.staff_has_role(text[]) returns boolean language sql stable security definer set search_path='' as $$
 select coalesce(auth.jwt()->>'aal'='aal2',false) and exists(select 1 from public.staff_members where user_id=auth.uid() and staff_role=any($1))$$;
 create table citizen_subscription_links(subscription_id bigint primary key,user_id uuid);
 insert into citizen_subscription_links values(101,'${id(1)}'),(102,'${id(2)}');
 create table alnoor_account_overview(subscription_id bigint primary key,subscription_number text,subscriber_name text,debt_amount numeric);
 insert into alnoor_account_overview values(101,'17000000001','اشتراك تجريبي',3900),(102,'17000000002','اشتراك ثان',9500);
 create table alnoor_invoices(id int primary key,subscription_id bigint,amount numeric);
 insert into alnoor_invoices values(1,101,3900),(2,102,9500);
 create table alnoor_payments(id int primary key,amount numeric);
 insert into alnoor_payments values(1,1000);
 create function alnoor_private.citizen_current_excel_bills() returns table(subscription_id bigint,prior_debt numeric,current_amount numeric,billed_amount numeric,paid_amount numeric,remaining_amount numeric)
 language sql as $$values(101::bigint,1500::numeric,3400::numeric,4900::numeric,1000::numeric,2400::numeric),(102::bigint,0::numeric,9500::numeric,9500::numeric,0::numeric,9500::numeric)$$;
`);
await db.exec(await fs.readFile(new URL('./demo_payment.sql',import.meta.url),'utf8'));
const identity=async(n,aal='aal1')=>{await db.exec('reset role');await db.query("select set_config('request.jwt.claim.sub',$1,false),set_config('request.jwt.claims',$2,false)",[id(n),JSON.stringify({aal})]);await db.exec('set role authenticated');};
const rpc=async(action,data={})=>(await db.query('select public.alnoor_demo_payment($1,$2) as result',[action,data])).rows[0].result;
const native=async()=>(await db.query('select jsonb_build_array((select jsonb_agg(to_jsonb(o)) from alnoor_account_overview o),(select jsonb_agg(to_jsonb(i)) from alnoor_invoices i),(select jsonb_agg(to_jsonb(p)) from alnoor_payments p)) r')).rows[0].r;
const before=await native();
const pay=async(provider='qi',kind='partial',amount='100',key=randomUUID())=>{
 const data={subscription:'101',provider,kind,amount,key};
 const q=await rpc('quote',data);assert.ok(q.amount,q.error);
 const input={...data,expected:q.amount,generation:q.generation};
 return {input,r:await rpc('confirm',input)};
};
await identity(1);
assert.equal((await rpc('overview')).accounts.length,1);
assert.equal((await rpc('quote',{subscription:'102',provider:'qi',kind:'full'})).error,'unavailable');
await assert.rejects(rpc('report'),e=>e.code==='42501');
await assert.rejects(db.exec('select * from alnoor_private.demo_payment_operations'),e=>e.code==='42501');
await assert.rejects(rpc('configure',{mode:'LIVE',scenario:'succeeded'}),e=>e.code==='42501');
for(const provider of ['qi','visa','mastercard','zaincash','fib','fastpay']){
 const {input,r}=await pay(provider);assert.equal(r.status,'succeeded');assert.match(r.receipt,/^DEMO-/);assert.equal(r.account,'•••• 0001');
 const retry=await Promise.all([rpc('confirm',input),rpc('confirm',input)]);assert.deepEqual(retry.map(x=>x.id),[r.id,r.id]);
 assert.equal((await rpc('confirm',{...input,amount:'101'})).error,'duplicate');
}
assert.equal((await rpc('history')).length,6);
const quote=await rpc('quote',{subscription:'101',provider:'qi',kind:'full'});
const double=await Promise.all([1,2].map(()=>rpc('confirm',{subscription:'101',provider:'qi',kind:'full',expected:quote.amount,generation:quote.generation,key:randomUUID()})));
assert.equal(double.filter(x=>x.status==='succeeded').length,1);
assert.equal(double.filter(x=>x.error==='amount').length,1);
await identity(2);assert.equal((await rpc('history')).length,0);
await identity(3);await assert.rejects(rpc('configure',{mode:'DEMO',scenario:'succeeded'}),e=>e.code==='42501');
await identity(4,'aal2');assert.equal((await rpc('report')).can_manage,false);await assert.rejects(rpc('reset'),e=>e.code==='42501');
await identity(5,'aal2');await assert.rejects(rpc('report'),e=>e.code==='42501');
await identity(3,'aal2');assert.equal((await rpc('configure',{mode:'LIVE',scenario:'succeeded'})).error,'invalid');
assert.equal((await rpc('reset',{confirm:'RESET_DEMO'})).ok,true);
assert.equal((await rpc('configure',{mode:'DISABLED',scenario:'succeeded'})).ok,true);
await identity(1);assert.equal((await rpc('quote',{subscription:'101',provider:'qi',kind:'full'})).error,'disabled');
for(const status of ['failed','cancelled','expired','interrupted','refunded','pending','succeeded']){
 await identity(3,'aal2');assert.equal((await rpc('configure',{mode:'DEMO',scenario:status})).ok,true);
 await identity(1);
 const x=await pay('qi','current');assert.equal(x.r.status,status);assert.equal(x.r.amount,2400);
 if(status==='succeeded'){
  assert.equal(x.r.remaining,1500);
  await identity(3,'aal2');const refund=await rpc('refund',{id:x.r.id});assert.equal(refund.remaining,3900);assert.equal(refund.status,'refunded');
  assert.equal((await rpc('refund',{id:x.r.id})).error,'transition');
 }else if(status==='pending'){
  assert.equal(x.r.remaining,3900);await identity(3,'aal2');
  assert.equal((await rpc('resolve',{id:x.r.id,status:'cancelled'})).status,'cancelled');
 }else assert.equal(x.r.remaining,3900);
}
await identity(3,'aal2');assert.equal((await rpc('report',{provider:'qi'})).total,7);
await db.exec('reset role');assert.deepEqual(await native(),before);
assert.ok((await db.query('select count(*) n from alnoor_private.demo_payment_audit')).rows[0].n>15);
await db.exec('set role anon');await assert.rejects(rpc('overview'),e=>e.code==='42501');
console.log('PASS all six providers, all amounts and outcomes, idempotency, competing debits, role/ownership gates, refunds, reset, disabled/LIVE, unchanged official ledger');
}finally{await db.close();}


