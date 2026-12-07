// Native PostgreSQL, two independent authenticated sessions and synthetic rows only.
import assert from 'node:assert/strict';
import {readFile,mkdtemp} from 'node:fs/promises';
import {randomBytes} from 'node:crypto';
import {fileURLToPath} from 'node:url';
const {default:EmbeddedPostgres}=await import('embedded-postgres').catch(()=>import('../../pg-concurrency/node_modules/embedded-postgres/dist/index.js'));
const dir=await mkdtemp(fileURLToPath(new URL('../../pg-concurrency/fixture-',import.meta.url)));
const server=new EmbeddedPostgres({databaseDir:dir,user:'postgres',password:randomBytes(24).toString('hex'),port:55432,persistent:true,autoRehydrateSymlinks:true,initdbFlags:['--encoding=UTF8','--locale=C'],postgresFlags:['-c','listen_addresses=127.0.0.1']});
const a='00000000-0000-0000-0000-000000000001',b='00000000-0000-0000-0000-000000000002';
let admin,first,second,started=false;
try{
 await server.initialise();await server.start();started=true;
 admin=server.getPgClient();first=server.getPgClient();second=server.getPgClient();await Promise.all([admin.connect(),first.connect(),second.connect()]);
 await admin.query(`create role anon nologin;create role authenticated nologin;create schema auth;create schema alnoor_private;grant usage on schema auth,alnoor_private to authenticated;
 create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
 create function auth.jwt() returns jsonb language sql stable as $$select coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb$$;
 create table auth.users(id uuid primary key);insert into auth.users values('${a}'),('${b}');
 create table public.electricity_subscriptions(id bigint primary key);insert into public.electricity_subscriptions values(1),(2),(3);
 create table public.citizen_subscription_links(subscription_id bigint primary key,user_id uuid not null);
 create table public.alnoor_account_overview(subscription_id bigint primary key,subscriber_name text,subscription_number text,meter_reference text,area text,mahala text,debt_amount numeric,credit_amount numeric);
 create table public.alnoor_invoices(id bigint primary key,subscription_id bigint,amount numeric);
 alter table public.citizen_subscription_links enable row level security;alter table public.alnoor_account_overview enable row level security;alter table public.alnoor_invoices enable row level security;
 grant select on public.citizen_subscription_links,public.alnoor_account_overview,public.alnoor_invoices to authenticated;
 create policy own_link on public.citizen_subscription_links for select to authenticated using(user_id=auth.uid());
 create policy own_overview on public.alnoor_account_overview for select to authenticated using(subscription_id in(select subscription_id from public.citizen_subscription_links where user_id=auth.uid()));
 create policy own_invoice on public.alnoor_invoices for select to authenticated using(subscription_id in(select subscription_id from public.citizen_subscription_links where user_id=auth.uid()));
 insert into public.alnoor_account_overview values(1,'مشترك وهمي أول','00000000001','TEST-M1','وهمي','0',100,0),(2,'مشترك وهمي ثان','00000000002','TEST-M2','وهمي','0',200,0),(3,'مشترك وهمي ثالث','00000000003','TEST-M3','وهمي','0',300,0);
 insert into public.alnoor_invoices values(1,1,100),(2,2,200),(3,3,300);
 insert into public.citizen_subscription_links values(3,'${b}');`);
 for(const file of ['citizen_owned_lookup.sql','citizen_authorized_link.sql'])await admin.query(await readFile(new URL('./'+file,import.meta.url),'utf8'));
 await admin.query('update alnoor_private.citizen_link_settings set enabled=true');
 await admin.query("insert into alnoor_private.citizen_link_authorizations(user_id,subscription_id,expires_at) values($1,1,now()+interval '10 minutes'),($2,1,now()+interval '10 minutes'),($1,2,now()+interval '10 minutes'),($1,3,now()+interval '10 minutes')",[a,b]);
 for(const [client,id] of [[first,a],[second,b]]){await client.query("select set_config('request.jwt.claim.sub',$1,false),set_config('request.jwt.claims',$2,false)",[id,JSON.stringify({app_metadata:{registration_mode:'self_service'}})]);await client.query('set role authenticated');}
 const link=(c,n,acc,m)=>c.query('select public.alnoor_citizen_authorized_link($1,$2,$3) as result',[n,acc,m]).then(r=>r.rows[0].result);
 const claim1=c=>link(c,'مشترك وهمي أول','00000000001','TEST-M1');
 await first.query('begin');assert.equal(await claim1(first),true);
 const pending=claim1(second);let blocked=false;
 try{
  for(let i=0;i<80;i++){const r=await admin.query('select wait_event_type from pg_stat_activity where pid=$1',[second.processID]);if(r.rows[0]?.wait_event_type==='Lock'){blocked=true;break;}await new Promise(resolve=>setTimeout(resolve,25));}
  assert.equal(blocked,true,'second independent transaction must wait on the uncommitted ownership claim');
 }finally{await first.query('commit');}
 assert.equal(await pending,false);
 const owners=await admin.query('select subscription_id,user_id from public.citizen_subscription_links order by subscription_id');assert.deepEqual(owners.rows.map(x=>[Number(x.subscription_id),x.user_id]),[[1,a],[3,b]]);
 assert.equal(await link(first,'مشترك وهمي ثان','00000000002','TEST-M2'),true);
 assert.equal(await link(first,'مشترك وهمي ثالث','00000000003','TEST-M3'),false);
 assert.equal(await claim1(first),false);
 await assert.rejects(first.query('insert into public.citizen_subscription_links values(3,$1)',[a]),e=>e.code==='42501');
 await assert.rejects(first.query('update public.citizen_subscription_links set user_id=$1 where subscription_id=3',[a]),e=>e.code==='42501');
 await assert.rejects(admin.query('insert into public.citizen_subscription_links values(1,$1)',[b]),e=>e.code==='23505');
 const own=async c=>(await c.query('select id from public.alnoor_invoices order by id')).rows.map(r=>Number(r.id));
 assert.deepEqual(await own(first),[1,2]);assert.deepEqual(await own(second),[3]);
 await admin.query('insert into public.alnoor_invoices values(4,2,400),(5,3,500)');
 assert.deepEqual(await own(first),[1,2,4]);assert.deepEqual(await own(second),[3,5]);
 const audit=await admin.query('select event_type,count(*)::int as n from alnoor_private.citizen_link_events group by event_type');assert.equal(audit.rows.find(x=>x.event_type==='conflict').n,2);
 assert.equal((await admin.query('select user_id from public.citizen_subscription_links where subscription_id=3')).rows[0].user_id,b);
 console.log('PASS: two native PostgreSQL connections overlap; second waits on UNIQUE and loses; multiple owned subscriptions, prior link unchanged, API-role write denial, immutable owner, existing/future invoice isolation, conflict audit.');
}finally{
 for(const c of [first,second,admin])if(c)await c.end().catch(()=>{});
 if(started)await server.stop();
}
