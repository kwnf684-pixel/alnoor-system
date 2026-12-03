-- Administrative referral/review records only. No equipment connection or financial writes.
create table alnoor_private.outage_review_tasks(subscription_id bigint primary key references public.electricity_subscriptions(id),officer_id uuid not null,assigned_by uuid not null,status text not null check(status in ('pending','cut','paid_reported','returned')),assigned_at timestamptz not null default now(),updated_at timestamptz not null default now());
create table alnoor_private.outage_review_events(id bigint generated always as identity primary key,subscription_id bigint not null references public.electricity_subscriptions(id),actor_id uuid not null,officer_id uuid not null,action text not null,occurred_at timestamptz not null default now());
alter table alnoor_private.outage_review_tasks enable row level security;
alter table alnoor_private.outage_review_events enable row level security;
revoke all on alnoor_private.outage_review_tasks,alnoor_private.outage_review_events from public,anon,authenticated;
create index outage_review_officer_idx on alnoor_private.outage_review_tasks(officer_id,status);
create index outage_review_events_date_idx on alnoor_private.outage_review_events(occurred_at,subscription_id);

-- Scope + signed balance validation. Called only inside authorized private routines.
create function alnoor_private.outage_review_balances() returns table(subscription_id bigint,previous_due numeric,month_due numeric)
language sql stable security invoker set search_path='' as $$
 with dates as(select (now() at time zone 'Asia/Baghdad')::date today,date_trunc('month',now() at time zone 'Asia/Baghdad')::date first_day),
 sums as(select e.subscription_id,sum(e.amount) filter(where e.source_date<dates.first_day or (e.source_date<=dates.today and e.force_prior)) prior,
 sum(e.amount) filter(where e.source_date>=dates.first_day-interval '1 month' and e.source_date<dates.first_day) billed_month from public.alnoor_aged_entries e cross join dates where e.source_id like 'i:%' group by e.subscription_id),
 p as(select o.subscription_id,least(coalesce(o.debt_amount,0),greatest(0,coalesce(s.prior,0)-coalesce(o.paid_amount,0))) previous_due,coalesce(s.prior,0) prior,coalesce(s.billed_month,0) billed_month,coalesce(o.paid_amount,0) paid from public.alnoor_account_overview o left join sums s using(subscription_id))
 select p.subscription_id,p.previous_due,least(p.previous_due,greatest(0,p.billed_month-greatest(0,p.paid-(p.prior-p.billed_month)))) from p;
$$;
revoke execute on function alnoor_private.outage_review_balances() from public,anon,authenticated;

create function alnoor_private.outage_review_list(p_mode text,p_status text,p_area text,p_mahala text,p_query text,p_page int) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare actor uuid:=(select auth.uid()); admin boolean:=(select alnoor_private.staff_has_role(array['general_manager','district_manager'])); manager boolean:=(select alnoor_private.staff_has_role(array['general_manager'])); officer boolean:=(select alnoor_private.staff_has_role(array['outages'])); today date:=(now() at time zone 'Asia/Baghdad')::date; result jsonb;
begin
 if actor is null or not(admin or officer) then raise exception 'Not authorized'; end if;
 if p_mode is null or p_status is null or p_mode not in ('all','prior','month','assigned','returned') or p_status not in ('all','unassigned','pending','cut','paid','paid_reported','paid_confirmed','returned') then raise exception 'Invalid filter'; end if;
 if officer and not admin and p_mode not in ('assigned','returned') then raise exception 'Not authorized'; end if;
 with base as materialized(select o.subscription_id,o.subscriber_name as name,o.subscription_number as account,o.meter_reference as meter,o.area,o.mahala,o.debt_amount as balance,b.previous_due as previous_balance,b.month_due as month_balance,t.officer_id,s.full_name as officer_name,t.assigned_at,t.updated_at,
 case when t.status='returned' then 'returned' when t.status is not null and coalesce(o.debt_amount,0)=0 then 'paid_confirmed' else coalesce(t.status,'unassigned') end as status
 from public.alnoor_account_overview o join alnoor_private.outage_review_balances() b using(subscription_id) left join alnoor_private.outage_review_tasks t using(subscription_id) left join public.staff_members s on s.user_id=t.officer_id
 where (admin and (manager or (o.area,o.mahala) in (select a.area,a.mahala from public.staff_mahala_assignments a where a.staff_user_id=actor))) or (officer and t.officer_id=actor)),
 eligible as materialized(select * from base where (p_mode='returned' and status='returned') or (p_mode='assigned' and status not in ('returned','unassigned')) or (admin and p_mode in ('all','prior','month') and status in ('unassigned','returned') and balance>0 and (p_mode='all' or (p_mode='prior' and previous_balance>0) or (p_mode='month' and month_balance>0)))),
 filtered as materialized(select *,case when p_mode in ('all','prior','month') and status='returned' then 'unassigned' else status end as effective_status from eligible where (coalesce(p_area,'')='' or area=p_area) and (coalesce(p_mahala,'')='' or mahala=p_mahala) and (coalesce(trim(p_query),'')='' or position(lower(trim(p_query)) in lower(name))>0 or position(trim(p_query) in account)>0 or position(trim(p_query) in coalesce(meter,''))>0)),
 selected as materialized(select * from filtered where p_status='all' or p_status=effective_status or (p_status='paid' and effective_status in ('paid_reported','paid_confirmed'))),
 stats as(select count(*) n,coalesce(sum(case p_mode when 'prior' then previous_balance when 'month' then month_balance else balance end),0) total from selected),
 pages as(select *,greatest(1,((n+99)/100)::int) pages,least(greatest(1,coalesce(p_page,1)),greatest(1,((n+99)/100)::int)) page from stats),
 page_rows as(select * from selected order by area,mahala,account limit 100 offset (select (page-1)*100 from pages)),
 events as(select count(distinct e.subscription_id) filter(where action='assigned') assigned,count(distinct e.subscription_id) filter(where action='cut') cut,count(distinct e.subscription_id) filter(where action='paid_reported') paid from alnoor_private.outage_review_events e join selected s using(subscription_id) where (e.occurred_at at time zone 'Asia/Baghdad')::date=today)
 select jsonb_build_object('day',today,'previousMonth',to_char(today-interval '1 month','YYYY-MM'),'updated',now(),'count',n,'total',total,'page',page,'pages',pages,'todayAssigned',assigned,'todayCut',cut,'todayPaid',paid,
 'areas',coalesce((select jsonb_agg(jsonb_build_array(area,mahala) order by area,mahala) from(select distinct area,mahala from eligible) x),'[]'::jsonb),
 'officers',case when admin then coalesce((select jsonb_agg(jsonb_build_object('id',user_id,'name',full_name,'login',staff_login) order by full_name) from public.staff_members where active and staff_role='outages'),'[]'::jsonb) else '[]'::jsonb end,
 'rows',coalesce((select jsonb_agg(jsonb_build_object('id',subscription_id,'name',name,'account',account,'area',area,'mahala',mahala,'balance',balance,'previousBalance',previous_balance,'monthBalance',month_balance,'status',effective_status,'officerName',officer_name,'updated',updated_at) order by area,mahala,account) from page_rows),'[]'::jsonb)) into result from pages,events;
 return result;
end $$;
revoke execute on function alnoor_private.outage_review_list(text,text,text,text,text,int) from public,anon,authenticated;
grant execute on function alnoor_private.outage_review_list(text,text,text,text,text,int) to authenticated;
create function public.alnoor_outage_review_list(p_mode text default 'assigned',p_status text default 'all',p_area text default '',p_mahala text default '',p_query text default '',p_page int default 1) returns jsonb language sql stable security invoker set search_path='' as $$ select alnoor_private.outage_review_list(p_mode,p_status,p_area,p_mahala,p_query,p_page); $$;
revoke execute on function public.alnoor_outage_review_list(text,text,text,text,text,int) from public,anon;
grant execute on function public.alnoor_outage_review_list(text,text,text,text,text,int) to authenticated;

create function alnoor_private.outage_review_change(p_action text,p_ids bigint[],p_officer uuid,p_mode text,p_status text) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=(select auth.uid()); admin boolean:=(select alnoor_private.staff_has_role(array['general_manager','district_manager'])); officer boolean:=(select alnoor_private.staff_has_role(array['outages'])); ids bigint[]; item record; changed int:=0; assigned_to uuid; action_name text;
begin
 if actor is null or not(admin or officer) then raise exception 'Not authorized'; end if;
 if p_action is null or p_action not in ('assign','return','status') or p_ids is null or cardinality(p_ids) not between 1 and 500 or array_position(p_ids,null) is not null then raise exception 'Invalid action'; end if;
 if p_action in ('assign','return') and not admin then raise exception 'Not authorized'; end if;
 if p_action='status' and (cardinality(p_ids)<>1 or p_status is null or p_status not in ('cut','paid_reported')) then raise exception 'Invalid status'; end if;
 if p_action='assign' and (p_mode is null or p_mode not in ('prior','month','all') or not exists(select 1 from public.staff_members where user_id=p_officer and staff_role='outages' and active)) then raise exception 'Invalid officer'; end if;
 select array_agg(distinct x order by x) into ids from unnest(p_ids) x;
 -- Lock only explicitly selected subscriptions; event and task changes are atomic.
 perform 1 from public.electricity_subscriptions where id=any(ids) order by id for update;
 for item in select o.subscription_id,o.area,o.mahala,o.debt_amount,b.previous_due,b.month_due,t.status,t.officer_id from public.alnoor_account_overview o join alnoor_private.outage_review_balances() b using(subscription_id) left join alnoor_private.outage_review_tasks t using(subscription_id) where o.subscription_id=any(ids) order by o.subscription_id loop
  if not coalesce((admin and alnoor_private.staff_in_scope(array['general_manager','district_manager'],item.area,item.mahala)) or (officer and item.officer_id=actor),false) then raise exception 'Not authorized'; end if;
  if p_action='assign' then
   if item.debt_amount is null or item.debt_amount<=0 or (p_mode='prior' and item.previous_due<=0) or (p_mode='month' and item.month_due<=0) or (item.status is not null and item.status<>'returned') then raise exception 'Invalid referral'; end if;
   insert into alnoor_private.outage_review_tasks(subscription_id,officer_id,assigned_by,status) values(item.subscription_id,p_officer,actor,'pending') on conflict(subscription_id) do update set officer_id=excluded.officer_id,assigned_by=excluded.assigned_by,status='pending',assigned_at=now(),updated_at=now();assigned_to:=p_officer;action_name:='assigned';
  elsif p_action='return' then
   if item.status is null or item.status='returned' then raise exception 'Invalid referral'; end if;
   update alnoor_private.outage_review_tasks set status='returned',updated_at=now() where subscription_id=item.subscription_id;assigned_to:=item.officer_id;action_name:='returned';
  else
   if item.status is null or item.status='returned' or (p_status='cut' and (item.debt_amount is null or item.debt_amount<=0 or item.status='paid_reported' or coalesce((select financial_operations_blocked from public.alnoor_operational_settings where id=true),true))) then raise exception 'Invalid status'; end if;
   update alnoor_private.outage_review_tasks set status=p_status,updated_at=now() where subscription_id=item.subscription_id;assigned_to:=item.officer_id;action_name:=p_status;
  end if;
  insert into alnoor_private.outage_review_events(subscription_id,actor_id,officer_id,action) values(item.subscription_id,actor,assigned_to,action_name);changed:=changed+1;
 end loop;
 if changed<>cardinality(ids) then raise exception 'Invalid account'; end if;
 return jsonb_build_object('ok',true,'changed',changed);
end $$;
revoke execute on function alnoor_private.outage_review_change(text,bigint[],uuid,text,text) from public,anon,authenticated;
grant execute on function alnoor_private.outage_review_change(text,bigint[],uuid,text,text) to authenticated;
create function public.alnoor_outage_review_change(p_action text,p_ids bigint[],p_officer uuid default null,p_mode text default 'prior',p_status text default '') returns jsonb language sql security invoker set search_path='' as $$ select alnoor_private.outage_review_change(p_action,p_ids,p_officer,p_mode,p_status); $$;
revoke execute on function public.alnoor_outage_review_change(text,bigint[],uuid,text,text) from public,anon;
grant execute on function public.alnoor_outage_review_change(text,bigint[],uuid,text,text) to authenticated;
