import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
const {PGlite}=await import('@electric-sql/pglite').catch(()=>import('../../pg-validation/node_modules/@electric-sql/pglite/dist/index.js'));
const db=new PGlite();
try{
 await db.exec(`
  create role anon; create role authenticated;
  create schema auth; create schema alnoor_private;
  create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('test.uid',true),'')::uuid$$;
  create table public.citizen_subscription_links(user_id uuid,subscription_id bigint);
  create table public.alnoor_account_overview(subscription_id bigint,subscription_number text,area text,mahala text,subscriber_name text,meter_reference text);
  create table alnoor_private.auditor_excel_snapshot_rows(account text,area text,mahala text,payload jsonb,created_at timestamptz,import_id uuid,actor_id uuid);
  create table public.alnoor_invoices(subscription_id bigint,issue_date date);
  create table alnoor_private.monthly_source_files(actor_id uuid,file_sha text,created_at timestamptz,sealed_at timestamptz);
  create table alnoor_private.monthly_source_rows(actor_id uuid,file_sha text,account text,is_primary boolean,review jsonb);
  insert into public.citizen_subscription_links values('00000000-0000-0000-0000-000000000001',1),('00000000-0000-0000-0000-000000000002',2);
  insert into public.alnoor_account_overview values(1,'100','A','1','One','M1'),(2,'200','A','1','Two','M2');
  insert into alnoor_private.auditor_excel_snapshot_rows
   select subscription_number,area,mahala,jsonb_build_object('pendingPayment',true,'issue','2026-11-22','gross',150,'name',subscriber_name),now(),gen_random_uuid(),gen_random_uuid()
   from public.alnoor_account_overview;
 `);
 await db.exec(await readFile(new URL('./citizen_imported_statements.sql',import.meta.url),'utf8'));
 const query=async id=>(await db.query('select public.alnoor_citizen_imported_statements($1) result',[id])).rows[0].result;
 assert.deepEqual(await query(1),[]);
 await db.query("select set_config('test.uid','00000000-0000-0000-0000-000000000001',false)");
 const [row]=await query(1);
 assert.equal(row.billed_amount,'150');
 assert.equal(row.issue_date,'2026-11-22');
 assert.equal('source_paid' in row,false);
 await db.exec(`
  insert into alnoor_private.monthly_source_files values(auth.uid(),'archive',now(),now());
  insert into alnoor_private.monthly_source_rows values
   (auth.uid(),'archive','100',true,'{"fields":{"issueOriginal":"2026-10-22","name":"One","meter":"M1","gross":7}}'),
   (auth.uid(),'archive','100',true,'{"fields":{"issueOriginal":"2026-09-22","name":"Other","meter":"M1","gross":9}}');
 `);
 assert.deepEqual((await query(1)).map(x=>x.billed_amount),['150','7']);
 assert.deepEqual(await query(2),[]);
 await db.query('delete from public.citizen_subscription_links where subscription_id=1');
 assert.deepEqual(await query(1),[]);
 assert.equal((await db.query("select has_function_privilege('anon','public.alnoor_citizen_imported_statements(bigint)','execute') as allowed")).rows[0].allowed,false);
 console.log('PASS: linked accounts only, unlinked and revoked accounts denied, anon grant absent.');
}finally{await db.close();}
