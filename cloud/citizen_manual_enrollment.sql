-- Public citizens can submit a telephone-only request; only a trusted manager can read and activate it.
create table public.alnoor_phone_enrollment_requests (
 id uuid primary key default gen_random_uuid(),
 phone text not null check (phone ~ '^\+9647[0-9]{9}$'),
 requested_at timestamptz not null default now(),
 status text not null default 'pending' check(status in ('pending','processing','activated','rejected')),
 reviewed_at timestamptz, reviewed_by uuid references auth.users(id), activated_user_id uuid references auth.users(id),
 check((status='activated' and activated_user_id is not null) or (status<>'activated' and activated_user_id is null))
);
alter table public.alnoor_phone_enrollment_requests enable row level security;
revoke all on public.alnoor_phone_enrollment_requests from public,anon,authenticated;
grant insert(phone) on public.alnoor_phone_enrollment_requests to anon,authenticated;
grant select on public.alnoor_phone_enrollment_requests to authenticated;
create policy citizen_submit_phone_enrollment on public.alnoor_phone_enrollment_requests for insert to anon,authenticated with check (status='pending' and reviewed_at is null and reviewed_by is null and activated_user_id is null);
create policy managers_read_phone_enrollments on public.alnoor_phone_enrollment_requests for select to authenticated using ((select alnoor_private.staff_has_role(array['general_manager'])));
create unique index alnoor_one_pending_phone_enrollment on public.alnoor_phone_enrollment_requests(phone) where status in ('pending','processing','activated');
create index alnoor_phone_enrollment_status_idx on public.alnoor_phone_enrollment_requests(status,requested_at);
grant select,update on public.alnoor_phone_enrollment_requests to service_role;

-- For manually provisioned accounts, the login identifier is a private internal alias.
alter table public.alnoor_citizen_link_requests alter column login_name set default coalesce(nullif(auth.jwt()->>'phone',''),split_part(coalesce(auth.jwt()->>'email',''),'@',1));
alter policy citizen_submit_link_request on public.alnoor_citizen_link_requests with check (
 user_id=(select auth.uid()) and status='pending' and reviewed_at is null and reviewed_by is null
 and login_name=coalesce(nullif(auth.jwt()->>'phone',''),split_part(coalesce(auth.jwt()->>'email',''),'@',1))
 and not coalesce((select auth.jwt()->>'is_anonymous')::boolean,false)
);
