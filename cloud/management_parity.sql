-- Restore the original employee directory and news without exposing private archives.
create table public.alnoor_staff_registry (
  staff_login text primary key check(staff_login ~ '^[0-9]{4,12}$'),
  full_name text not null, staff_role text not null,
  original_active boolean not null, scope_keys text[] not null default '{}', role_title text
);
alter table public.alnoor_staff_registry enable row level security;
revoke all on public.alnoor_staff_registry from public,anon,authenticated;
create policy alnoor_registry_manager_only on public.alnoor_staff_registry for select to authenticated
 using ((select auth.uid()) is not null and (select auth.jwt()->>'aal')='aal2' and (select alnoor_private.staff_has_role(array['general_manager','it_admin'])));
grant select on public.alnoor_staff_registry to authenticated;
insert into public.alnoor_staff_registry(staff_login,full_name,staff_role,original_active,scope_keys,role_title)
select d.legacy_id,d.payload->>'name',case d.payload->>'role' when 'manager' then 'general_manager' when 'director' then 'district_manager' when 'it' then 'it_admin' else d.payload->>'role' end,
 coalesce((d.payload->>'enabled')::boolean,true),
 coalesce(array(select jsonb_array_elements_text(coalesce(c.payload->(d.payload->>'scope')->'scopeKeys','[]'::jsonb))),'{}'::text[]),d.payload->>'roleTitle'
from alnoor_private.legacy_record_details d left join alnoor_private.legacy_record_details c on c.source_kind='settings' and c.legacy_id=case d.payload->>'role' when 'auditor' then 'auditors' when 'director' then 'assignments' else '' end
where d.source_kind='staff';

create table public.alnoor_news (
  id text primary key,title text not null,body text not null,category text,publication_date date,published boolean not null default false,media text,media_type text
);
alter table public.alnoor_news enable row level security;
revoke all on public.alnoor_news from public,anon,authenticated;
create policy alnoor_news_staff_read on public.alnoor_news for select to authenticated using(
 (select auth.uid()) is not null and (published or ((select auth.jwt()->>'aal')='aal2' and (select alnoor_private.staff_has_role(array['general_manager','media'])))));
grant select on public.alnoor_news to authenticated;
insert into public.alnoor_news(id,title,body,category,publication_date,published,media,media_type)
select legacy_id,coalesce(payload->>'title',''),coalesce(payload->>'body',''),payload->>'category',left(payload->>'date',10)::date,coalesce((payload->>'published')::boolean,false),nullif(payload->>'media',''),nullif(payload->>'mediaType','')
from alnoor_private.legacy_record_details where source_kind='post';

create table public.alnoor_operational_settings (id boolean primary key default true check(id),financial_operations_blocked boolean not null);
alter table public.alnoor_operational_settings enable row level security;
revoke all on public.alnoor_operational_settings from public,anon,authenticated;
create policy alnoor_settings_staff_read on public.alnoor_operational_settings for select to authenticated using ((select auth.uid()) is not null and (select auth.jwt()->>'aal')='aal2' and (select alnoor_private.staff_has_role(array['general_manager','district_manager','auditor','collector','it_admin','media','outages','custom'])));
grant select on public.alnoor_operational_settings to authenticated;
insert into public.alnoor_operational_settings(id,financial_operations_blocked) select true,coalesce((payload->>'financialOperationsBlocked')::boolean,true) from alnoor_private.legacy_record_details where source_kind='settings' and legacy_id='importReview';

alter table public.alnoor_payments add column collector_login text;
create index alnoor_payment_collector_day_idx on public.alnoor_payments(collector_login,payment_date) where payment_method='cash';
