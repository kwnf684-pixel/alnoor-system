-- AlNoor V53 cloud ledger foundation. This migration contains no personal or financial data.
-- Existing subscriptions and trusted staff scopes remain authoritative for visibility.

alter table public.electricity_subscriptions
  add column legacy_account_id text,
  add column subscription_reference text,
  add column legacy_category text,
  add column meter_reference text,
  add column data_status text not null default 'complete' check (data_status in ('complete','no_data'));
create unique index electricity_subscriptions_legacy_account_id_idx
  on public.electricity_subscriptions(legacy_account_id) where legacy_account_id is not null;

-- Preserve the existing local outages role. New roles receive no extra rights by default.
alter table public.staff_members drop constraint staff_members_staff_role_check;
alter table public.staff_members add constraint staff_members_staff_role_check
  check (staff_role in ('general_manager','it_admin','district_manager','auditor','collector','media','outages','custom'));

-- Staff must have completed a second authentication factor before any scoped
-- financial or administrative access. Keep these existing helpers private.
create or replace function alnoor_private.staff_has_role(allowed_roles text[])
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select auth.jwt()->>'aal')='aal2',false) and exists(
    select 1 from public.staff_members s
    where s.user_id=(select auth.uid()) and s.active=true and s.staff_role=any(allowed_roles));
$$;
create or replace function alnoor_private.staff_in_scope(allowed_roles text[], p_area text, p_mahala text)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select auth.jwt()->>'aal')='aal2',false) and exists(
    select 1 from public.staff_members s
    where s.user_id=(select auth.uid()) and s.active=true and s.staff_role=any(allowed_roles)
      and (s.staff_role='general_manager' or exists(
        select 1 from public.staff_mahala_assignments a
        where a.staff_user_id=s.user_id and a.area=p_area and a.mahala=p_mahala)));
$$;

-- A name and account number alone do not prove ownership of financial records.
-- Until verified linking is implemented, only a trusted administrative flow may create links.
revoke execute on function public.claim_electricity_subscription(text,text) from public, anon, authenticated;

create table public.alnoor_invoices (
  legacy_id text primary key,
  subscription_id bigint not null references public.electricity_subscriptions(id) on delete restrict,
  invoice_number text,
  issue_date date not null,
  billed_amount numeric(18,2) not null,
  current_amount numeric(18,2),
  fees_amount numeric(18,2),
  prior_debt numeric(18,2),
  source_paid numeric(18,2),
  source_remaining numeric(18,2),
  previous_reading numeric(18,3),
  later_reading numeric(18,3),
  units numeric(18,3),
  created_at timestamptz not null default now()
);
create index alnoor_invoices_subscription_date_idx on public.alnoor_invoices(subscription_id,issue_date desc);

create table public.alnoor_readings (
  legacy_id text primary key,
  subscription_id bigint not null references public.electricity_subscriptions(id) on delete restrict,
  reading_date date not null,
  reading_value numeric(18,3) not null check (reading_value >= 0),
  opening boolean not null default false,
  created_at timestamptz not null default now()
);
create index alnoor_readings_subscription_date_idx on public.alnoor_readings(subscription_id,reading_date desc);

create table public.alnoor_payments (
  legacy_id text primary key,
  subscription_id bigint not null references public.electricity_subscriptions(id) on delete restrict,
  payment_date date not null,
  amount numeric(18,2) not null check (amount > 0),
  payment_method text not null,
  receipt_number text,
  created_at timestamptz not null default now()
);
create index alnoor_payments_subscription_date_idx on public.alnoor_payments(subscription_id,payment_date desc);

-- Preserve source details that should not be available through the public API.
create table alnoor_private.legacy_record_details (
  source_kind text not null check (source_kind in ('subscriber','invoice','reading','payment','outage','audit','import')),
  legacy_id text not null,
  payload jsonb not null,
  recorded_at timestamptz not null default now(),
  primary key(source_kind,legacy_id)
);
alter table alnoor_private.legacy_record_details enable row level security;
revoke all on alnoor_private.legacy_record_details from public, anon, authenticated;

alter table public.alnoor_invoices enable row level security;
alter table public.alnoor_readings enable row level security;
alter table public.alnoor_payments enable row level security;
revoke all on public.alnoor_invoices,public.alnoor_readings,public.alnoor_payments from public,anon,authenticated;
grant select on public.alnoor_invoices,public.alnoor_readings,public.alnoor_payments to authenticated;

-- Check the specific account explicitly, in addition to the subscription's own RLS.
-- An authenticated user alone is never sufficient. The helper is invoker-security,
-- so the caller must also be allowed to read the underlying subscription/link rows.
create function alnoor_private.can_read_ledger(p_subscription_id bigint)
returns boolean language sql stable security invoker set search_path = '' as $$
  select (select auth.uid()) is not null and exists(
    select 1 from public.electricity_subscriptions s
    where s.id=p_subscription_id and (
      ((select auth.jwt()->>'aal')='aal2' and alnoor_private.staff_in_scope(
        array['general_manager','auditor','district_manager','collector'],s.area,s.mahala))
      or exists(select 1 from public.citizen_subscription_links l
        where l.subscription_id=s.id and l.user_id=(select auth.uid()))));
$$;
revoke execute on function alnoor_private.can_read_ledger(bigint) from public,anon;
grant execute on function alnoor_private.can_read_ledger(bigint) to authenticated;

-- Read-only until server-validated financial operations are implemented.
create policy alnoor_invoice_read_linked_or_scoped on public.alnoor_invoices
  for select to authenticated using (alnoor_private.can_read_ledger(alnoor_invoices.subscription_id));
create policy alnoor_reading_read_linked_or_scoped on public.alnoor_readings
  for select to authenticated using (alnoor_private.can_read_ledger(alnoor_readings.subscription_id));
create policy alnoor_payment_read_linked_or_scoped on public.alnoor_payments
  for select to authenticated using (alnoor_private.can_read_ledger(alnoor_payments.subscription_id));

-- Preserve V53's accounting rule: signed billed amount minus payments; show credit separately.
create view public.alnoor_balances with (security_invoker=true) as
  with billed as (select subscription_id,sum(billed_amount) as amount from public.alnoor_invoices group by subscription_id),
       paid as (select subscription_id,sum(amount) as amount from public.alnoor_payments group by subscription_id)
  select s.id as subscription_id,
    s.data_status,
    (billed.amount is not null or paid.amount is not null) as has_financial_data,
    case when s.data_status='no_data' and billed.amount is null and paid.amount is null then null else coalesce(billed.amount,0) end::numeric(18,2) as billed_amount,
    case when s.data_status='no_data' and billed.amount is null and paid.amount is null then null else coalesce(paid.amount,0) end::numeric(18,2) as paid_amount,
    case when s.data_status='no_data' and billed.amount is null and paid.amount is null then null else greatest(coalesce(billed.amount,0)-coalesce(paid.amount,0),0) end::numeric(18,2) as debt_amount,
    case when s.data_status='no_data' and billed.amount is null and paid.amount is null then null else greatest(coalesce(paid.amount,0)-coalesce(billed.amount,0),0) end::numeric(18,2) as credit_amount
  from public.electricity_subscriptions s
  left join billed on billed.subscription_id=s.id
  left join paid on paid.subscription_id=s.id
  where alnoor_private.can_read_ledger(s.id);
revoke all on public.alnoor_balances from public,anon,authenticated;
grant select on public.alnoor_balances to authenticated;
