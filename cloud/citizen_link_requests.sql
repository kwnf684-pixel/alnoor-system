-- A citizen may request a link, but never grant access to an electricity account.
-- A general manager with MFA must verify documentary ownership before approval.
create table public.alnoor_citizen_link_requests (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
 login_name text not null default split_part(coalesce(auth.jwt()->>'email',''),'@',1),
 account_number text not null check(account_number ~ '^[0-9]{1,32}$'),
 subscriber_name text not null check(length(trim(subscriber_name)) between 2 and 180),
 status text not null default 'pending' check(status in ('pending','approved','rejected')),
 created_at timestamptz not null default now(), reviewed_at timestamptz, reviewed_by uuid references auth.users(id),
 unique(user_id,account_number)
);
alter table public.alnoor_citizen_link_requests enable row level security;
revoke all on public.alnoor_citizen_link_requests from public,anon,authenticated;
grant select on public.alnoor_citizen_link_requests to authenticated;
grant insert(account_number,subscriber_name) on public.alnoor_citizen_link_requests to authenticated;
create policy citizen_owns_link_request on public.alnoor_citizen_link_requests for select to authenticated using (user_id=(select auth.uid()));
create policy citizen_submit_link_request on public.alnoor_citizen_link_requests for insert to authenticated with check (user_id=(select auth.uid()) and status='pending' and reviewed_at is null and reviewed_by is null and login_name=split_part(coalesce(auth.jwt()->>'email',''),'@',1) and not coalesce((select auth.jwt()->>'is_anonymous')::boolean,false));
create policy manager_reads_link_requests on public.alnoor_citizen_link_requests for select to authenticated using ((select alnoor_private.staff_has_role(array['general_manager'])));
create index alnoor_link_request_status_idx on public.alnoor_citizen_link_requests(status,created_at);

-- This function is only executable by an authenticated general manager with AAL2.
-- A request never exposes an account match to an unapproved citizen.
create function alnoor_private.review_citizen_link(p_request uuid,p_approve boolean)
returns boolean language plpgsql security definer set search_path='' as $$
declare req public.alnoor_citizen_link_requests%rowtype; target bigint; existing_owner uuid;
begin
 if (select auth.uid()) is null or not (select alnoor_private.staff_has_role(array['general_manager'])) then raise exception 'Not authorized'; end if;
 if p_approve is null then raise exception 'Invalid decision'; end if;
 select * into req from public.alnoor_citizen_link_requests where id=p_request and status='pending' for update;
 if not found then raise exception 'Request unavailable'; end if;
 if p_approve then
  select s.id into target from public.electricity_subscriptions s where s.subscription_number=req.account_number and regexp_replace(trim(s.subscriber_name),'[[:space:]]+',' ','g')=regexp_replace(trim(req.subscriber_name),'[[:space:]]+',' ','g') and s.data_status='complete';
  if target is null then raise exception 'Account or name does not match'; end if;
  insert into public.citizen_subscription_links(subscription_id,user_id) values(target,req.user_id) on conflict(subscription_id) do nothing;
  select user_id into existing_owner from public.citizen_subscription_links where subscription_id=target;
  if existing_owner is distinct from req.user_id then raise exception 'Account already linked'; end if;
 end if;
 update public.alnoor_citizen_link_requests set status=case when p_approve then 'approved' else 'rejected' end,reviewed_at=now(),reviewed_by=(select auth.uid()) where id=p_request;
 return true;
end $$;
revoke execute on function alnoor_private.review_citizen_link(uuid,boolean) from public,anon,authenticated;
grant execute on function alnoor_private.review_citizen_link(uuid,boolean) to authenticated;
create function public.alnoor_review_citizen_link(p_request uuid,p_approve boolean) returns boolean language sql security invoker set search_path='' as $$ select alnoor_private.review_citizen_link(p_request,p_approve); $$;
revoke execute on function public.alnoor_review_citizen_link(uuid,boolean) from public,anon,authenticated;
grant execute on function public.alnoor_review_citizen_link(uuid,boolean) to authenticated;
