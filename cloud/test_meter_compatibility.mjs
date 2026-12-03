import {PGlite} from '@electric-sql/pglite';
import {readFile} from 'node:fs/promises';
import assert from 'node:assert/strict';
const db=new PGlite();
try {
  await db.exec(`create role anon nologin;create role authenticated nologin;create schema alnoor_private;
   create table public.electricity_subscriptions(id bigint generated always as identity primary key,subscription_number text not null,subscriber_name text not null,area text,mahala text,alley text,house_number text,created_by uuid,legacy_account_id text,is_demo boolean not null default false);
   create table public.electricity_meters(subscription_id bigint not null references public.electricity_subscriptions(id));
   create table alnoor_private.legacy_record_details(source_kind text,legacy_id text,payload jsonb,primary key(source_kind,legacy_id));
   grant insert,select on public.electricity_subscriptions to authenticated;
   create function alnoor_private.require_meter_for_new_subscription() returns trigger language plpgsql security definer set search_path='' as $$begin return new;end;$$;
   create constraint trigger v57_require_meter_on_new_subscription after insert on public.electricity_subscriptions deferrable initially deferred for each row execute function alnoor_private.require_meter_for_new_subscription();`);
  await db.exec(await readFile(new URL('./legacy_meter_compatibility.sql',import.meta.url),'utf8'));
  await db.exec(`begin;insert into public.electricity_subscriptions(subscription_number,subscriber_name,legacy_account_id) values('fixture-one','Fixture imported','legacy-fixture');insert into alnoor_private.legacy_record_details values('subscriber','legacy-fixture','{"id":"legacy-fixture","account":"fixture-one","name":"Fixture imported"}');commit;`);
  await assert.rejects(db.exec(`begin;insert into public.electricity_subscriptions(subscription_number,subscriber_name) values('fixture-two','Fixture new');commit;`),e=>e.code==='23514');
  await db.exec('rollback');
  await assert.rejects(db.exec(`begin;insert into public.electricity_subscriptions(subscription_number,subscriber_name,legacy_account_id) values('fixture-three','Fixture unproven','unproven');commit;`),e=>e.code==='23514');
  await db.exec('rollback');
  await db.exec(`begin;with s as (insert into public.electricity_subscriptions(subscription_number,subscriber_name) values('fixture-four','Fixture metered') returning id) insert into public.electricity_meters select id from s;commit;`);
  const priv=(await db.query(`select has_column_privilege('authenticated','public.electricity_subscriptions','legacy_account_id','INSERT') as can_fake_legacy,has_column_privilege('authenticated','public.electricity_subscriptions','is_demo','INSERT') as can_fake_demo,has_column_privilege('authenticated','public.electricity_subscriptions','subscription_number','INSERT') as can_register`)).rows[0];
  assert.deepEqual(priv,{can_fake_legacy:false,can_fake_demo:false,can_register:true});
  assert.equal(Number((await db.query('select count(*) as n from public.electricity_subscriptions')).rows[0].n),2);
  console.log('PASS: proven legacy records only; ordinary accounts require a meter; client cannot forge provenance.');
} finally {await db.close();}
