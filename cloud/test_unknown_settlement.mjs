import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
const {PGlite}=await import('@electric-sql/pglite').catch(()=>import('../../pg-validation/node_modules/@electric-sql/pglite/dist/index.js'));
const db=new PGlite();
try{
 await db.exec(`
 create schema auth;
 create schema alnoor_private;
 create function auth.uid() returns uuid language sql as $$ select '00000000-0000-0000-0000-000000000001'::uuid $$;
 create function alnoor_private.staff_has_role(text[]) returns boolean language sql as $$select true$$;
 create function alnoor_private.staff_in_scope(text[],text,text) returns boolean language sql as $$select true$$;
 create function alnoor_private.auditor_statement_fields_valid(jsonb) returns boolean language sql as $$select true$$;
 create table public.staff_mahala_assignments(staff_user_id uuid,area text,mahala text);
 insert into public.staff_mahala_assignments values(auth.uid(),'زيونة','710');
 create table public.electricity_subscriptions(id bigint generated always as identity primary key,subscription_number text,subscriber_name text,area text,mahala text,legacy_account_id text,subscription_reference text,meter_reference text,legacy_category text,alley text,house_number text,data_status text,created_by uuid);
 create table public.alnoor_account_overview(subscription_id bigint,subscription_number text,subscriber_name text,area text,mahala text,meter_reference text,subscription_reference text,category text,alley text,house_number text,data_status text,invoice_count int,latest_invoice_date date,earliest_invoice_date date,latest_reading_date date,latest_reading numeric,billed_amount numeric,paid_amount numeric,debt_amount numeric,credit_amount numeric,meter_multiplier numeric);
 create table public.alnoor_import_details(subscription_id bigint,current_amount numeric,prior_debt numeric,source_total numeric,source_settlement text,all_invoice_total numeric,negative_invoice_total numeric,source_serial text,source_previous_reading numeric,source_previous_date date,source_later_reading numeric,source_later_date date,source_duration int,source_multiplier numeric,source_payment_date date,source_notes text);
 create table alnoor_private.auditor_excel_snapshot_rows(actor_id uuid,import_id uuid,account text,area text,mahala text,payload jsonb,before_snapshot jsonb, primary key(actor_id,import_id,account));
 create table alnoor_private.auditor_excel_registered(subscription_id bigint,actor_id uuid,import_id uuid);
 create table public.alnoor_invoices(legacy_id text);
 create table public.alnoor_payments(legacy_id text);
 `);
 await db.exec(await readFile(new URL('./auditor_unknown_settlement.sql',import.meta.url),'utf8'));
 const id='00000000-0000-0000-0000-000000000010';
 const base={account:'17100000001',name:'اختبار',issue:'2026-10-22',gross:125,prior:100,current:25,paid:null,remaining:null};
 const run=async row=>(await db.query('select alnoor_private.auditor_excel_persist($1,$2::jsonb,true) result',[id,JSON.stringify([row])])).rows[0].result.rows[0].status;
 assert.equal(await run(base),'invalid_amount');
 assert.equal(await run({...base,pendingPayment:true,paid:0}),'invalid_amount');
 assert.equal(await run({...base,pendingPayment:true}),'registered');
 assert.equal(await run({...base,pendingPayment:true}),'registered');
 const o=(await db.query('select * from public.alnoor_account_overview')).rows;
 assert.equal(o.length,1);assert.equal(o[0].data_status,'no_data');assert.equal(o[0].paid_amount,null);assert.equal(o[0].debt_amount,null);assert.equal(o[0].invoice_count,0);
 const d=(await db.query('select source_total,source_settlement from public.alnoor_import_details')).rows[0];
 assert.equal(Number(d.source_total),125);assert.equal(d.source_settlement,null);
 for(const table of ['alnoor_invoices','alnoor_payments']) assert.equal((await db.query('select count(*) n from public.'+table)).rows[0].n,0);
 console.log('PASS: unknown payment registers once, retains source amount, leaves settlement and debts null, and creates no ledger entries.');
}finally{await db.close();}
