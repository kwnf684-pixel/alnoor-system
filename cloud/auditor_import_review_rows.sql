create table public.alnoor_auditor_import_review_rows (
 actor_id uuid not null default auth.uid() references auth.users(id),
 import_id uuid not null, row_number integer not null check(row_number>0),
 category text not null check(category in ('missing','zero')),
 payload jsonb not null check(jsonb_typeof(payload)='object' and octet_length(payload::text)<=10000),
 created_at timestamptz not null default now(),
 primary key(actor_id,import_id,row_number)
);
alter table public.alnoor_auditor_import_review_rows enable row level security;
revoke all on public.alnoor_auditor_import_review_rows from public,anon,authenticated;
grant select on public.alnoor_auditor_import_review_rows to authenticated;
grant insert(import_id,row_number,category,payload) on public.alnoor_auditor_import_review_rows to authenticated;
create policy auditor_review_read_own on public.alnoor_auditor_import_review_rows for select to authenticated using (actor_id=(select auth.uid()) and (select alnoor_private.staff_has_role(array['auditor'])));
create policy auditor_review_insert_own on public.alnoor_auditor_import_review_rows for insert to authenticated with check(actor_id=(select auth.uid()) and (select alnoor_private.staff_has_role(array['auditor'])));
create index auditor_import_review_actor_category_created on public.alnoor_auditor_import_review_rows(actor_id,category,created_at desc);
