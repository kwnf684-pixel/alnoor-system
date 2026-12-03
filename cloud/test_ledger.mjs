import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';

// Every row and identity in this test is synthetic, held in a disposable database.
const db = new PGlite();
const ids = {
  manager:'00000000-0000-4000-8000-000000000001', director:'00000000-0000-4000-8000-000000000002',
  citizen:'00000000-0000-4000-8000-000000000003', stranger:'00000000-0000-4000-8000-000000000004',
  disabled:'00000000-0000-4000-8000-000000000005',
};

try {
  await db.exec(`
    create role anon nologin;
    create role authenticated nologin;
    create schema auth;
    create schema alnoor_private;
    create function auth.jwt() returns jsonb language sql stable as $$
      select coalesce(nullif(current_setting('request.jwt.claims',true),'')::jsonb,'{}'::jsonb);
    $$;
    create function auth.uid() returns uuid language sql stable as $$select (auth.jwt()->>'sub')::uuid$$;
    grant usage on schema auth, alnoor_private to authenticated;
    grant execute on all functions in schema auth to authenticated;
    create table public.staff_members(user_id uuid primary key,staff_role text not null,active boolean not null,
      constraint staff_members_staff_role_check check(staff_role in ('general_manager','it_admin','district_manager','auditor','collector','media')));
    create table public.staff_mahala_assignments(staff_user_id uuid,area text,mahala text);
    create table public.electricity_subscriptions(id bigint primary key,subscription_number text unique,subscriber_name text,area text,mahala text);
    create table public.citizen_subscription_links(subscription_id bigint primary key,user_id uuid not null);
    create function alnoor_private.staff_has_role(allowed_roles text[]) returns boolean language sql stable security definer set search_path='' as $$
      select exists(select 1 from public.staff_members s where s.user_id=auth.uid() and s.active and s.staff_role=any(allowed_roles));
    $$;
    create function alnoor_private.staff_in_scope(allowed_roles text[],p_area text,p_mahala text) returns boolean language sql stable security definer set search_path='' as $$
      select exists(select 1 from public.staff_members s where s.user_id=auth.uid() and s.active and s.staff_role=any(allowed_roles)
        and (s.staff_role='general_manager' or exists(select 1 from public.staff_mahala_assignments a where a.staff_user_id=s.user_id and a.area=p_area and a.mahala=p_mahala)));
    $$;
    create function public.claim_electricity_subscription(text,text) returns boolean language sql as $$select false$$;
    grant execute on function public.claim_electricity_subscription(text,text) to authenticated;
    alter table public.electricity_subscriptions enable row level security;
    alter table public.citizen_subscription_links enable row level security;
    grant select on public.electricity_subscriptions,public.citizen_subscription_links to authenticated;
    create policy authorized_staff_read_subscriptions on public.electricity_subscriptions for select to authenticated
      using (alnoor_private.staff_in_scope(array['general_manager','auditor','district_manager','collector'],area,mahala));
    create policy citizen_can_read_linked_subscriptions on public.electricity_subscriptions for select to authenticated using
      (exists(select 1 from public.citizen_subscription_links l where l.subscription_id=electricity_subscriptions.id and l.user_id=(select auth.uid())));
    create policy citizen_can_read_own_links on public.citizen_subscription_links for select to authenticated using(user_id=(select auth.uid()));
  `);

  await db.exec(await readFile(new URL('./ledger_schema.sql', import.meta.url),'utf8'));
  await db.exec(`
    insert into public.staff_members values ('${ids.manager}','general_manager',true),('${ids.director}','district_manager',true),('${ids.disabled}','general_manager',false);
    insert into public.staff_mahala_assignments values ('${ids.director}','zone-a','101');
    insert into public.electricity_subscriptions(id,subscription_number,subscriber_name,area,mahala,data_status) values
      (1,'00000000001','Fixture A','zone-a','101','complete'),(2,'00000000002','Fixture B','zone-b','102','complete'),(3,'00000000003','Fixture C','zone-a','101','no_data'),(4,'00000000004','Fixture D','zone-b','102','complete');
    insert into public.citizen_subscription_links values (2,'${ids.citizen}');
    insert into public.alnoor_invoices(legacy_id,subscription_id,issue_date,billed_amount) values
      ('fixture-i1',1,'2026-10-22',-100),('fixture-i2',2,'2026-10-22',200),('fixture-i4',4,'2026-10-22',100);
    insert into public.alnoor_payments(legacy_id,subscription_id,payment_date,amount,payment_method) values
      ('fixture-p1',1,'2026-11-01',30,'cash'),('fixture-p2',2,'2026-11-01',50,'cash'),('fixture-p4',4,'2026-11-01',180,'cash');
    insert into public.alnoor_readings(legacy_id,subscription_id,reading_date,reading_value) values
      ('fixture-r1',1,'2026-10-22',100),('fixture-r2',2,'2026-10-22',300);
    insert into alnoor_private.legacy_record_details(source_kind,legacy_id,payload) values ('invoice','fixture-i1','{"fixture":true}');
  `);

  async function asUser(user, aal, query) {
    await db.query('select set_config(\'request.jwt.claims\',$1,false)',[JSON.stringify({sub:user,aal,role:'authenticated'})]);
    await db.exec('set role authenticated');
    try { return (await db.query(query)).rows; }
    finally { await db.exec('reset role'); }
  }
  const balances='select subscription_id,debt_amount,credit_amount from public.alnoor_balances order by subscription_id';
  await db.exec(`alter table alnoor_private.legacy_record_details drop constraint legacy_record_details_source_kind_check;
    alter table alnoor_private.legacy_record_details add constraint legacy_record_details_source_kind_check check(source_kind in ('subscriber','invoice','reading','payment','outage','audit','import','staff','settings','citizen','post','branch','ticket','receipt','cash_request'));
    insert into alnoor_private.legacy_record_details(source_kind,legacy_id,payload) values
    ('staff','1000','{"name":"Fixture Manager","role":"manager","enabled":true}'),
    ('staff','1001','{"name":"Fixture Director","role":"director","enabled":true,"scope":"fixture"}'),
    ('settings','assignments','{"fixture":{"scopeKeys":["zone-a/101"]}}'),
    ('settings','importReview','{"financialOperationsBlocked":true}'),
    ('post','fixture-post','{"title":"Fixture news","body":"Example","date":"2026-10-22","published":true}')`);
  await db.exec(await readFile(new URL('./management_parity.sql', import.meta.url),'utf8'));
  assert.equal((await asUser(ids.manager,'aal2','select * from public.alnoor_staff_registry')).length,2);
  assert.equal((await asUser(ids.manager,'aal1','select * from public.alnoor_staff_registry')).length,0);
  assert.equal((await asUser(ids.director,'aal2','select * from public.alnoor_staff_registry')).length,0);
  assert.equal((await asUser(ids.stranger,'aal2','select * from public.alnoor_operational_settings')).length,0);
  assert.equal((await asUser(ids.manager,'aal2','select * from public.alnoor_operational_settings'))[0].financial_operations_blocked,true);
  assert.equal((await asUser(ids.manager,'aal2','select * from public.alnoor_news')).length,1);
  await db.exec(await readFile(new URL('./role_content.sql',import.meta.url),'utf8'));
  const media='00000000-0000-4000-8000-000000000006',it='00000000-0000-4000-8000-000000000007';
  await db.exec(`insert into public.staff_members values ('${media}','media',true),('${it}','it_admin',true)`);
  const post="insert into public.alnoor_news(id,title,body,published) values ('fixture-new','Fixture title','Fixture body',true) returning id";
  await assert.rejects(()=>asUser(ids.director,'aal2',post));
  await assert.rejects(()=>asUser(media,'aal1',post));
  assert.equal((await asUser(media,'aal2',post))[0].id,'fixture-new');
  await asUser(media,'aal2',"update public.alnoor_news set archived=true,published=false where id='fixture-new'");
  assert.equal((await asUser(ids.citizen,'aal1',"select * from public.alnoor_news where id='fixture-new'")).length,0);
  const branch="insert into public.alnoor_branches(id,name,address,latitude,longitude) values ('fixture-branch','Fixture','Fixture address',33,44) returning id";
  await assert.rejects(()=>asUser(media,'aal2',branch));
  assert.equal((await asUser(it,'aal2',branch))[0].id,'fixture-branch');
  const norm=rows=>rows.map(r=>[Number(r.subscription_id),r.debt_amount===null?null:Number(r.debt_amount),r.credit_amount===null?null:Number(r.credit_amount)]);
  assert.deepEqual(norm(await asUser(ids.manager,'aal2',balances)),[[1,0,130],[2,150,0],[3,null,null],[4,0,80]]);
  assert.deepEqual(norm(await asUser(ids.director,'aal2',balances)),[[1,0,130],[3,null,null]]);
  assert.deepEqual(norm(await asUser(ids.manager,'aal1',balances)),[]);
  assert.deepEqual(norm(await asUser(ids.disabled,'aal2',balances)),[]);
  assert.deepEqual(norm(await asUser(ids.citizen,'aal1',balances)),[[2,150,0]]);
  assert.deepEqual(norm(await asUser(ids.stranger,'aal2',balances)),[]);
  // Even if a future broader base-subscription policy is added by mistake,
  // the ledger independently enforces account ownership and staff scope.
  await db.exec('create policy fixture_broad_base_read on public.electricity_subscriptions for select to authenticated using (true)');
  assert.deepEqual(norm(await asUser(ids.stranger,'aal2',balances)),[]);
  assert.deepEqual(norm(await asUser(ids.director,'aal2',balances)),[[1,0,130],[3,null,null]]);
  assert.deepEqual(norm(await asUser(ids.citizen,'aal1',balances)),[[2,150,0]]);
  await db.exec('drop policy fixture_broad_base_read on public.electricity_subscriptions');
  assert.equal((await asUser(ids.director,'aal2','select * from public.alnoor_invoices')).length,1);
  assert.equal((await asUser(ids.citizen,'aal1','select * from public.alnoor_readings')).length,1);
  assert.equal((await asUser(ids.stranger,'aal2','select * from public.alnoor_payments')).length,0);
  const checks=(await db.query(`select
    has_table_privilege('anon','public.alnoor_balances','SELECT') as anon_read,
    has_table_privilege('anon','public.alnoor_invoices','SELECT') as anon_invoice_read,
    has_table_privilege('authenticated','public.alnoor_payments','INSERT') as client_write,
    has_table_privilege('authenticated','alnoor_private.legacy_record_details','SELECT') as private_data_read,
    has_function_privilege('authenticated','public.claim_electricity_subscription(text,text)','EXECUTE') as self_claim`)).rows[0];
  assert.deepEqual(checks,{anon_read:false,anon_invoice_read:false,client_write:false,private_data_read:false,self_claim:false});
  assert.deepEqual((await db.query(`select relrowsecurity from pg_class where oid in ('public.alnoor_invoices'::regclass,'public.alnoor_readings'::regclass,'public.alnoor_payments'::regclass,'alnoor_private.legacy_record_details'::regclass)`)).rows.map(x=>x.relrowsecurity),[true,true,true,true]);
  await db.exec(`alter table public.electricity_subscriptions add column alley text,add column house_number text;update public.electricity_subscriptions set legacy_account_id='fixture-'||id;grant select on public.staff_mahala_assignments to authenticated;alter table public.staff_mahala_assignments enable row level security;create policy fixture_own_scope on public.staff_mahala_assignments for select to authenticated using(staff_user_id=(select auth.uid()));`);
  await db.exec(await readFile(new URL('./fast_account_overview.sql',import.meta.url),'utf8'));
  const overview='select subscription_id,debt_amount,credit_amount from public.alnoor_account_overview order by subscription_id';
  assert.deepEqual(norm(await asUser(ids.manager,'aal2',overview)),[[1,0,130],[2,150,0],[3,null,null],[4,0,80]]);
  assert.deepEqual(norm(await asUser(ids.director,'aal2',overview)),[[1,0,130],[3,null,null]]);
  assert.deepEqual(norm(await asUser(ids.manager,'aal1',overview)),[]);
  assert.deepEqual(norm(await asUser(ids.citizen,'aal1',overview)),[[2,150,0]]);
  assert.deepEqual(norm(await asUser(ids.stranger,'aal2',overview)),[]);
  const summary=(await asUser(ids.manager,'aal2','select account_count,credit_total,debt_total from public.alnoor_account_summary'))[0];
  assert.deepEqual([Number(summary.account_count),Number(summary.credit_total),Number(summary.debt_total)],[4,210,150]);
  assert.equal((await db.query("select has_table_privilege('anon','public.alnoor_account_overview','SELECT') as p")).rows[0].p,false);
  await db.exec(await readFile(new URL('./aged_debt.sql',import.meta.url),'utf8'));
  const report=(await asUser(ids.manager,'aal2',"select public.alnoor_aged_report('2026-11-30') report"))[0].report;
  assert.equal(report.count,1);assert.equal(report.total,150);assert.equal(report.rows[0].oldest,'2026-10-22');assert.equal(report.rows[0].months,1);assert.equal(report.rows[0].remainderDays,8);
  assert.equal((await asUser(ids.director,'aal2',"select public.alnoor_aged_report('2026-11-30') report"))[0].report.count,0);
  await assert.rejects(()=>asUser(ids.manager,'aal1',"select public.alnoor_aged_report('2026-11-30')"),/Not authorized/);
  await assert.rejects(()=>asUser(ids.citizen,'aal2',"select public.alnoor_aged_report('2026-11-30')"),/Not authorized/);
  assert.equal((await asUser(ids.stranger,'aal2','select * from public.alnoor_aged_entries')).length,0);
  await db.exec(await readFile(new URL('./collector_search.sql',import.meta.url),'utf8'));
  const collector='00000000-0000-4000-8000-000000000008';await db.exec(`insert into public.staff_members values ('${collector}','collector',true)`);
  assert.equal((await asUser(collector,'aal2',"select * from public.alnoor_collector_search(p_account=>'00000000001')")).length,1);
  assert.equal((await asUser(collector,'aal2',"select * from public.alnoor_collector_search()")).length,0);
  assert.equal((await asUser(collector,'aal1',"select * from public.alnoor_collector_search(p_account=>'00000000001')")).length,0);
  assert.equal((await asUser(ids.stranger,'aal2',"select * from public.alnoor_collector_search(p_account=>'00000000001')")).length,0);
  await db.exec(await readFile(new URL('./credit_report.sql',import.meta.url),'utf8'));
  const credit=(await asUser(ids.manager,'aal2','select public.alnoor_credit_report() r'))[0].r;
  assert.equal(credit.scopeCount,2);assert.equal(credit.scopeTotal,210);assert.equal(credit.rows[0].credit_amount,130);
  const scopedCredit=(await asUser(ids.director,'aal2','select public.alnoor_credit_report() r'))[0].r;
  assert.equal(scopedCredit.scopeCount,1);assert.equal(scopedCredit.scopeTotal,130);
  await assert.rejects(()=>asUser(ids.citizen,'aal2','select public.alnoor_credit_report()'),/Not authorized/);
  await db.exec(await readFile(new URL('./unpaid_report.sql',import.meta.url),'utf8'));
  const unpaid=(await asUser(ids.manager,'aal2','select public.alnoor_unpaid_report() r'))[0].r;assert.equal(unpaid.count,1);assert.equal(unpaid.total,150);
  await assert.rejects(()=>asUser(ids.director,'aal2','select public.alnoor_unpaid_report()'),/Not authorized/);
  await db.exec(await readFile(new URL('./finance_report.sql',import.meta.url),'utf8'));
  const finance=(await asUser(ids.manager,'aal2',"select public.alnoor_finance_report('2026-10-22') r"))[0].r;assert.equal(finance.monthDue,200);assert.equal(finance.debt,150);
  const financeDirector=(await asUser(ids.director,'aal2',"select public.alnoor_finance_report('2026-10-22') r"))[0].r;assert.equal(financeDirector.monthDue,-100);assert.equal(financeDirector.debt,0);
  await assert.rejects(()=>asUser(ids.stranger,'aal2','select public.alnoor_finance_report()'),/Not authorized/);
  await db.exec(await readFile(new URL('./imported_records.sql',import.meta.url),'utf8'));
  const imported=(await asUser(ids.manager,'aal2',"select public.alnoor_imported_records('00000000003') r"))[0].r;
  assert.equal(imported.accountCount,4);assert.equal(imported.billed,200);assert.equal(imported.signedCredits,-100);assert.equal(imported.count,1);assert.equal(imported.rows[0].source_total,null);assert.equal(imported.rows[0].data_status,'no_data');
  assert.equal((await asUser(ids.manager,'aal2','select public.alnoor_imported_records() r'))[0].r.rows.length,0);
  await assert.rejects(()=>asUser(ids.director,'aal2','select public.alnoor_imported_records()'),/Not authorized/);
  assert.equal((await asUser(ids.citizen,'aal2','select * from public.alnoor_import_details')).length,0);
  await db.exec(`alter table public.staff_members add column staff_login text;update public.staff_members set staff_login='1001' where user_id='${ids.director}'`);
  await db.exec(await readFile(new URL('./staff_scope.sql',import.meta.url),'utf8'));
  await assert.rejects(()=>asUser(ids.manager,'aal2',"select public.alnoor_replace_staff_scope('1001',array['زيونة:710'])"),/Not authorized/);
  await assert.rejects(()=>asUser(it,'aal1',"select public.alnoor_replace_staff_scope('1001',array['زيونة:710'])"),/Not authorized/);
  await assert.rejects(()=>asUser(it,'aal2',"select public.alnoor_replace_staff_scope('1001',array['unknown:999'])"),/Invalid scope/);
  assert.equal((await asUser(it,'aal2',"select public.alnoor_replace_staff_scope('1001',array['زيونة:710']) ok"))[0].ok,true);
  assert.equal((await db.query(`select count(*) n from public.staff_mahala_assignments where staff_user_id='${ids.director}' and area='زيونة' and mahala='710'`)).rows[0].n,1);
  assert.equal((await db.query('select count(*) n from alnoor_private.scope_change_history')).rows[0].n,1);
  await db.exec(await readFile(new URL('./outage_review.sql',import.meta.url),'utf8'));
  const outageOfficer='00000000-0000-4000-8000-000000000009',otherOfficer='00000000-0000-4000-8000-000000000010';
  await db.exec(`alter table public.staff_members add column full_name text;insert into public.staff_members(user_id,staff_role,active,staff_login,full_name) values ('${outageOfficer}','outages',true,'1005','Fixture Officer'),('${otherOfficer}','outages',true,'1006','Other Fixture')`);
  const referral=`select public.alnoor_outage_review_change('assign',array[2]::bigint[],'${outageOfficer}','all') r`;
  await assert.rejects(()=>asUser(ids.manager,'aal1',referral),/Not authorized/);
  await assert.rejects(()=>asUser(ids.director,'aal2',referral),/Not authorized/);
  assert.equal((await asUser(ids.manager,'aal2',referral))[0].r.changed,1);
  assert.equal((await asUser(outageOfficer,'aal2','select public.alnoor_outage_review_list() r'))[0].r.count,1);
  assert.equal((await asUser(otherOfficer,'aal2','select public.alnoor_outage_review_list() r'))[0].r.count,0);
  await assert.rejects(()=>asUser(outageOfficer,'aal2',"select public.alnoor_outage_review_change('status',array[2]::bigint[],p_status=>'cut')"),/Invalid status/);
  assert.equal((await asUser(outageOfficer,'aal2',"select public.alnoor_outage_review_change('status',array[2]::bigint[],p_status=>'paid_reported') r"))[0].r.changed,1);
  assert.equal((await asUser(ids.manager,'aal2',"select public.alnoor_outage_review_change('return',array[2]::bigint[]) r"))[0].r.changed,1);
  assert.equal((await asUser(outageOfficer,'aal2',"select public.alnoor_outage_review_list('returned') r"))[0].r.count,1);
  assert.equal((await db.query('select count(*) n from alnoor_private.outage_review_events')).rows[0].n,3);
  assert.equal((await db.query('select count(*) n from public.alnoor_payments')).rows[0].n,3);
  await db.exec(`alter table public.electricity_subscriptions add column created_by uuid;alter table public.electricity_subscriptions alter column id add generated always as identity (start with 100);create table public.electricity_meters(id bigint generated always as identity primary key,subscription_id bigint unique,meter_number text unique,consumer_type text,founding_reading bigint,created_by uuid);`);
  const auditor='00000000-0000-4000-8000-000000000011';await db.exec(`insert into public.staff_members(user_id,staff_role,active,staff_login,full_name) values ('${auditor}','auditor',true,'1002','Fixture Auditor');insert into public.staff_mahala_assignments values ('${auditor}','زيونة','710')`);
  await db.exec(await readFile(new URL('./auditor_registration.sql',import.meta.url),'utf8'));
  const register="select public.alnoor_register_subscriber('Fixture New','subscription-fixture','99000000001','meter-fixture','زيونة','710','1','2','منزل',123) r";
  await assert.rejects(()=>asUser(ids.manager,'aal2',register),/Not authorized/);
  await assert.rejects(()=>asUser(auditor,'aal1',register),/Not authorized/);
  assert.equal((await asUser(auditor,'aal2',register))[0].r.ok,true);
  await assert.rejects(()=>asUser(auditor,'aal2',register),/Duplicate identifier/);
  assert.equal((await db.query('select count(*) n from public.electricity_meters')).rows[0].n,1);
  assert.equal((await db.query('select count(*) n from public.alnoor_invoices')).rows[0].n,3);
  assert.equal((await db.query("select latest_reading from public.alnoor_account_overview where subscription_number='99000000001'")).rows[0].latest_reading,'123.000');
  await db.exec(await readFile(new URL('./citizen_tickets.sql',import.meta.url),'utf8'));
  const ticket="insert into public.alnoor_citizen_tickets(subscription_id,type,description) values (2,'Fixture request','Fixture description') returning id";
  await assert.rejects(()=>asUser(ids.stranger,'aal1',ticket));
  assert.equal((await asUser(ids.citizen,'aal1',ticket)).length,1);
  assert.equal((await asUser(ids.director,'aal2','select * from public.alnoor_citizen_tickets')).length,0);
  assert.equal((await asUser(ids.manager,'aal2','select * from public.alnoor_citizen_tickets')).length,1);
  assert.equal((await asUser(ids.citizen,'aal1',"update public.alnoor_citizen_tickets set status='مكتمل' returning id")).length,0);
  assert.equal((await asUser(ids.manager,'aal2',"update public.alnoor_citizen_tickets set status='مكتمل' returning id")).length,1);
  await db.exec(await readFile(new URL('./auditor_list.sql',import.meta.url),'utf8'));
  assert.equal((await asUser(auditor,'aal2','select public.alnoor_auditor_register_list(true) r'))[0].r.count,1);
  assert.equal((await asUser(ids.manager,'aal2','select public.alnoor_auditor_register_list() r'))[0].r.count,0);
  await db.exec(await readFile(new URL('./monthly_reading_import.sql',import.meta.url),'utf8'));
  const batch="jsonb_build_array(jsonb_build_object('account','99000000001','reading','150','date',(now() at time zone 'Asia/Baghdad')::date::text))";
  const preview=`select public.alnoor_import_current_month_readings(${batch},false) r`,save=`select public.alnoor_import_current_month_readings(${batch},true) r`;
  await assert.rejects(()=>asUser(ids.manager,'aal2',preview),/Not authorized/);
  await assert.rejects(()=>asUser(auditor,'aal1',preview),/Not authorized/);
  assert.equal((await asUser(auditor,'aal2',preview))[0].r.accepted,1);
  assert.equal((await db.query('select count(*) n from alnoor_private.monthly_reading_uploads')).rows[0].n,0);
  assert.equal((await asUser(auditor,'aal2',`select public.alnoor_import_current_month_readings(${batch}||${batch},false) r`))[0].r.rejected,2);
  assert.equal((await asUser(auditor,'aal2',"select public.alnoor_import_current_month_readings('[{\"account\":\"99000000001\",\"reading\":\"150\",\"date\":\"2020-01-01\"}]'::jsonb) r"))[0].r.rows[0].status,'invalid_date');
  assert.equal((await asUser(auditor,'aal2',save))[0].r.rows[0].status,'saved');
  assert.equal((await asUser(auditor,'aal2',save))[0].r.rows[0].status,'already_registered');
  assert.equal((await asUser(auditor,'aal2','select public.alnoor_auditor_register_list(true) r'))[0].r.count,0);
  assert.equal((await asUser(auditor,'aal2','select public.alnoor_auditor_register_list(false) r'))[0].r.rows[0].monthly_reading,150);
  assert.equal((await db.query('select count(*) n from public.alnoor_invoices')).rows[0].n,3);
  await db.exec(await readFile(new URL('./director_report.sql',import.meta.url),'utf8'));
  await db.exec(`insert into public.alnoor_invoices(legacy_id,subscription_id,invoice_number,issue_date,billed_amount) values ('director-fixture-1',100,'fixture-1','2026-10-01',100),('director-fixture-2',100,'fixture-2','2026-11-01',80);update public.alnoor_account_overview set invoice_count=2,billed_amount=180,paid_amount=120,debt_amount=60 where subscription_id=100;`);
  const directorPaid=(await asUser(ids.director,'aal2',"select public.alnoor_director_report('paid') r"))[0].r;assert.equal(directorPaid.count,1);assert.equal(directorPaid.total,100);
  const directorUnpaid=(await asUser(ids.director,'aal2',"select public.alnoor_director_report('unpaid') r"))[0].r;assert.equal(directorUnpaid.count,1);assert.equal(directorUnpaid.total,60);
  assert.equal((await asUser(ids.director,'aal2',"select public.alnoor_director_report('subscribers','99000000001') r"))[0].r.count,1);
  assert.equal((await asUser(ids.director,'aal2',"select public.alnoor_director_report('subscribers','00000000002') r"))[0].r.count,0);
  await assert.rejects(()=>asUser(ids.director,'aal1','select public.alnoor_director_report()'),/Not authorized/);
  await assert.rejects(()=>asUser(ids.citizen,'aal2','select public.alnoor_director_report()'),/Not authorized/);
  console.log('PASS: PostgreSQL schema; scope isolation; staff MFA; citizen isolation; read-only ledger; signed credit/debt; no-data; disabled self-claim.');
} finally { await db.close(); }
