import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
const {PGlite}=await import('@electric-sql/pglite').catch(()=>import('../../pg-validation/node_modules/@electric-sql/pglite/dist/index.js'));
const db=new PGlite();
try{
 await db.exec(`
 create role anon; create role authenticated;
 create schema auth; create schema alnoor_private;
 create function auth.uid() returns uuid language sql as $$select '00000000-0000-0000-0000-000000000001'::uuid$$;
 create function alnoor_private.staff_has_role(text[]) returns boolean language sql as $$select current_setting('test.role',true)=any($1)$$;
 create table public.alnoor_account_overview(subscription_number text,subscriber_name text,area text,mahala text,meter_reference text);
 create table public.staff_mahala_assignments(staff_user_id uuid,area text,mahala text);
 create table alnoor_private.auditor_excel_snapshot_rows(actor_id uuid,import_id uuid,account text,area text,mahala text,payload jsonb,created_at timestamptz);
 insert into public.staff_mahala_assignments values(auth.uid(),'A','1');
 insert into public.alnoor_account_overview values('17100000001','First','A','1','M1'),('17100000002','Second','B','2','M2');
 insert into alnoor_private.auditor_excel_snapshot_rows
 select auth.uid(),gen_random_uuid(),o.subscription_number,o.area,o.mahala,
  jsonb_build_object('pendingPayment',true,'issue',d,'gross',42,'later',15),now()
 from public.alnoor_account_overview o cross join (values ('2026-10-22'),('2026-11-22')) dates(d);
 insert into alnoor_private.auditor_excel_snapshot_rows
 select actor_id,gen_random_uuid(),account,area,mahala,payload,created_at
 from alnoor_private.auditor_excel_snapshot_rows limit 1;
 `);
 await db.exec(await readFile(new URL('./manager_imported_statements.sql',import.meta.url),'utf8'));
 const role=value=>db.query("select set_config('test.role',$1,false)",[value]);
 const report=async(q='',m='',p=1)=>(await db.query('select public.alnoor_manager_imported_statements($1,$2,$3) result',[q,m,p])).rows[0].result;
 await role('district_manager');
 assert.equal((await report()).count,2);
 assert.equal((await report('M2')).count,0);
 assert.equal((await report('١٧١٠٠٠٠٠٠٠١','2026-11')).rows[0].billed_amount,'42');
 await role('general_manager');
 assert.equal((await report()).count,4);
 assert.equal((await report('m2','2026-10')).count,1);
 await role('auditor');
 await assert.rejects(report(),/Not authorized/);
 const rights=(await db.query("select has_function_privilege('anon','public.alnoor_manager_imported_statements(text,text,integer)','execute') as allowed")).rows[0];
 assert.equal(rights.allowed,false);
 console.log('PASS: source report searches, deduplicates and filters months; director scope and anonymous denial verified.');
}finally{await db.close();}
