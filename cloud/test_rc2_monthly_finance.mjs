import assert from 'node:assert/strict';
import {readFile,mkdtemp} from 'node:fs/promises';
import {fileURLToPath} from 'node:url';
import {randomBytes} from 'node:crypto';
let server,db;
if(process.argv.includes('--native')){
 const {default:EmbeddedPostgres}=await import('embedded-postgres').catch(()=>import('../../pg-concurrency/node_modules/embedded-postgres/dist/index.js'));
 const dir=await mkdtemp(fileURLToPath(new URL('../../pg-concurrency/rc2-fixture-',import.meta.url)));
 server=new EmbeddedPostgres({databaseDir:dir,user:'postgres',password:randomBytes(24).toString('hex'),port:55433,persistent:true,autoRehydrateSymlinks:true,initdbFlags:['--encoding=UTF8','--locale=C'],postgresFlags:['-c','listen_addresses=127.0.0.1']});
 await server.initialise();await server.start();const client=server.getPgClient();await client.connect();db={query:(...args)=>client.query(...args),exec:sql=>client.query(sql),close:async()=>{await client.end();await server.stop();}};
}else{const {PGlite}=await import('@electric-sql/pglite').catch(()=>import('../../pg-validation/node_modules/@electric-sql/pglite/dist/index.js'));db=new PGlite();}
const manager='00000000-0000-0000-0000-000000000001',auditor='00000000-0000-0000-0000-000000000002',collector='00000000-0000-0000-0000-000000000003',citizen='00000000-0000-0000-0000-000000000004',other='00000000-0000-0000-0000-000000000005';
try{
 await db.exec(`create role anon nologin;create role authenticated nologin;create schema auth;create schema alnoor_private;grant usage on schema auth,alnoor_private to authenticated;
 create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
 create table auth.users(id uuid primary key);insert into auth.users values('${manager}'),('${auditor}'),('${collector}'),('${citizen}'),('${other}');
 create table public.staff_members(user_id uuid primary key,staff_role text,staff_login text,active boolean);insert into public.staff_members values('${manager}','general_manager','TEST-M',true),('${auditor}','auditor','TEST-A',true),('${collector}','collector','TEST-C',true);
 create function alnoor_private.staff_has_role(roles text[]) returns boolean language sql stable security definer as $$select exists(select 1 from public.staff_members where user_id=auth.uid() and staff_role=any(roles) and active)$$;
 create function alnoor_private.staff_in_scope(roles text[],a text,m text) returns boolean language sql stable security definer as $$select alnoor_private.staff_has_role(roles) and a='TEST'$$;
 create function alnoor_private.can_read_ledger(s bigint) returns boolean language sql stable as $$select alnoor_private.staff_has_role(array['general_manager','auditor','collector']) or (auth.uid()='${citizen}'::uuid and s=1)$$;
 create table public.electricity_subscriptions(id bigint primary key);insert into public.electricity_subscriptions select generate_series(1,9);
 create table public.alnoor_account_overview(subscription_id bigint primary key,subscription_number text,subscriber_name text,meter_reference text,category text,area text,mahala text,data_status text,meter_multiplier numeric,latest_reading numeric,latest_reading_date date,invoice_count int,latest_invoice_date date,earliest_invoice_date date,billed_amount numeric(18,2),paid_amount numeric(18,2),debt_amount numeric(18,2),credit_amount numeric(18,2));
 create table public.alnoor_readings(legacy_id text primary key,subscription_id bigint,reading_date date,reading_value numeric,opening boolean);
 create table public.alnoor_invoices(legacy_id text primary key,subscription_id bigint,invoice_number text,issue_date date,billed_amount numeric(18,2),current_amount numeric(18,2),fees_amount numeric(18,2),prior_debt numeric(18,2),source_paid numeric(18,2),source_remaining numeric(18,2),previous_reading numeric,later_reading numeric,units numeric);
 create table public.alnoor_payments(legacy_id text primary key,subscription_id bigint,payment_date date,amount numeric(18,2),payment_method text,receipt_number text,collector_login text,allocated_invoice_id text references public.alnoor_invoices(legacy_id));create unique index alnoor_current_invoice_one_cash on public.alnoor_payments(allocated_invoice_id) where allocated_invoice_id is not null;
 create table public.alnoor_aged_entries(subscription_id bigint,source_id text,segment int,source_date date,debt_date date,amount numeric(18,2),area text,mahala text,allocated_to text,primary key(source_id,segment));
 create table alnoor_private.monthly_reading_uploads(subscription_id bigint,reading_month date,reading_date date,reading_value numeric,auditor_id uuid,primary key(subscription_id,reading_month));
 grant select on public.alnoor_invoices,public.alnoor_account_overview,public.alnoor_readings,public.alnoor_payments to authenticated;
 alter table public.alnoor_invoices enable row level security;create policy visible_invoice on public.alnoor_invoices for select to authenticated using(alnoor_private.can_read_ledger(subscription_id));
 insert into public.alnoor_account_overview select x,'0000000000'||x,'وهمي '||x,'TEST-M'||x,case x when 2 then 'تجاري' when 3 then 'معامل' when 4 then 'حكومي' when 5 then 'صناعي' when 8 then 'بدون صنف' else 'منزلي' end,'TEST','0','complete',case when x=7 then 2 else 1 end,10000,(date_trunc('month',now() at time zone 'Asia/Baghdad')::date-1),case when x=1 then 1 else 0 end,null,null,case when x=1 then 10000 else 0 end,case when x=2 then 2000 else 0 end,case when x=1 then 10000 else 0 end,case when x=2 then 2000 else 0 end from generate_series(1,9) x;
 insert into public.alnoor_readings select 'prior:'||x,x,date_trunc('month',now() at time zone 'Asia/Baghdad')::date-1,10000,false from generate_series(1,9) x where x<>6;
 insert into public.alnoor_invoices(legacy_id,subscription_id,invoice_number,issue_date,billed_amount,source_paid,source_remaining) values('legacy-invoice',1,'LEGACY',date_trunc('month',now() at time zone 'Asia/Baghdad')::date-1,10000,0,10000);
 insert into public.alnoor_aged_entries values(1,'i:legacy-invoice',1,date_trunc('month',now() at time zone 'Asia/Baghdad')::date-1,date_trunc('month',now() at time zone 'Asia/Baghdad')::date-1,10000,'TEST','0',null);
 insert into public.alnoor_payments values('legacy-credit',2,date_trunc('month',now() at time zone 'Asia/Baghdad')::date-1,2000,'imported','L',null,null);
 insert into alnoor_private.monthly_reading_uploads select x,date_trunc('month',now() at time zone 'Asia/Baghdad')::date,date_trunc('month',now() at time zone 'Asia/Baghdad')::date,case when x=9 then 9999 when x=5 then 10000 else 11500 end,'${auditor}' from generate_series(1,9) x;`);
 await db.exec(await readFile(new URL('./rc2_monthly_finance.sql',import.meta.url),'utf8'));
 const month=(await db.query("select date_trunc('month',now() at time zone 'Asia/Baghdad')::date::text as m")).rows[0].m;
 const q=async(sql,args=[])=> (await db.query(sql,args)).rows[0];
 const user=async id=>{await db.exec('reset role');await db.query("select set_config('request.jwt.claim.sub',$1,false)",[id]);await db.exec('set role authenticated');};
 const quote=async(id)=> (await q('select alnoor_private.rc2_quote_internal($1,$2::date) as q',[id,month])).q;
 const historical=(await q("select to_jsonb(i) value from public.alnoor_invoices i where legacy_id='legacy-invoice'")).value;
 const boundaries=[[0,0],[1,10],[1499,14990],[1500,15000],[1501,15035],[2999,67465],[3000,67500],[3001,67580],[3999,147420],[4000,147500],[4001,147620],[4500,207500],[10000,867500]];
 for(const [units,energy] of boundaries)for(const [category,fee] of [['منزلي',3000],['تجاري',10000],['معامل',25000],['حكومي',25000],['صناعي',25000]]){const t=(await q('select alnoor_private.rc2_tariff($1,$2) t',[units,category])).t;assert.equal(t.energy,energy);assert.equal(t.fees,fee);assert.equal(t.current,energy+fee);}
 assert.equal((await q("select alnoor_private.rc2_tariff(-1,'منزلي') t")).t,null);
 assert.equal((await quote(6)).status,'missing_previous_month');assert.equal((await quote(7)).status,'multiplier_review');assert.equal((await quote(8)).status,'category_review');assert.equal((await quote(9)).status,'lower_reading');assert.equal((await quote(5)).units,0);
 const issue=async(id,reading)=> (await q('select public.alnoor_rc2_issue($1,$2::date,$3) result',[id,month,reading])).result;
 await user(manager);await assert.rejects(issue(1,11500));await db.exec('reset role');await db.exec('update alnoor_private.rc2_finance_settings set enabled=true');
 await user(manager);assert.equal((await q('select public.alnoor_rc2_period($1::date,false) ok',[month])).ok,true);await assert.rejects(issue(1,11501));
 const opened=await issue(1,11500);assert.equal(opened.prior,10000);assert.equal(opened.current,18000);assert.equal(opened.total,28000);assert.equal((await issue(1,11500)).already,true);
 const commercial=await issue(2,11500);assert.equal(commercial.current,25000);assert.equal(commercial.remaining,23000);
 for(const id of [3,4,5])assert.equal((await issue(id,id===5?10000:11500)).ok,true);
 await assert.rejects(db.exec("update public.alnoor_invoices set billed_amount=1"));
 await user(citizen);await assert.rejects(issue(1,11500));await assert.rejects(db.exec("update public.alnoor_invoices set billed_amount=1"));assert.equal((await q('select public.alnoor_rc2_statements(null,null,1) result')).result.count,1);
 await user(other);assert.equal((await q('select public.alnoor_rc2_statements(null,null,1) result')).result.count,0);
 await user(collector);const req1='10000000-0000-0000-0000-000000000001',req2='10000000-0000-0000-0000-000000000002';const collect=(request,amount)=>q('select public.alnoor_rc2_collect($1,$2,$3) result',[opened.invoice,request,amount]).then(x=>x.result);
 assert.equal((await collect(req1,5000)).remaining,13000);assert.equal((await collect(req1,5000)).already,true);await assert.rejects(collect(req1,6000));await assert.rejects(collect(req2,14000));assert.equal((await collect(req2,13000)).remaining,0);
 await db.exec('reset role');assert.equal(Number((await q('select debt_amount from public.alnoor_account_overview where subscription_id=1')).debt_amount),10000);assert.deepEqual((await q("select to_jsonb(i) value from public.alnoor_invoices i where legacy_id='legacy-invoice'")).value,historical);
 assert.equal(Number((await q('select count(*) n from alnoor_private.rc2_payment_requests')).n),2);
 if(server){const first=server.getPgClient(),second=server.getPgClient();await Promise.all([first.connect(),second.connect()]);try{for(const c of [first,second]){await c.query("select set_config('request.jwt.claim.sub',$1,false)",[collector]);await c.query('set role authenticated');}const key='10000000-0000-0000-0000-000000000003',pay=c=>c.query('select public.alnoor_rc2_collect($1,$2,$3) result',[commercial.invoice,key,1000]).then(r=>r.rows[0].result);await first.query('begin');assert.equal((await pay(first)).ok,true);const pending=pay(second);await new Promise(resolve=>setTimeout(resolve,100));await first.query('commit');assert.equal((await pending).already,true);await db.exec('reset role');assert.equal(Number((await q('select count(*) n from alnoor_private.rc2_payment_requests where request_id=$1',[key])).n),1);assert.equal(Number((await q('select source_remaining n from public.alnoor_invoices where legacy_id=$1',[commercial.invoice])).n),22000);console.log('PASS: native concurrent payment retries settle once.');}finally{await first.end();await second.end();}}
 await user(manager);assert.equal((await q('select public.alnoor_rc2_period($1::date,true) ok',[month])).ok,true);await assert.rejects(issue(6,11500));assert.equal((await q('select public.alnoor_rc2_period($1::date,false) ok',[month])).ok,false);
 console.log('PASS: 65 tariff/category boundary cases; gaps, multiplier, negative and zero readings; current and carried debt; credit, partial/cash duplicate protection; scopes, historic immutability, close period.');
}finally{await db.close();}
