-- Demo-only ledger. No function in this migration writes to the billing ledger.
create table alnoor_private.demo_payment_settings (
 id boolean primary key default true check(id),
 mode text not null default 'DEMO' check(mode in ('DISABLED','DEMO','LIVE')),
 live_ready boolean not null default false check(not live_ready),
 scenario text not null default 'succeeded' check(scenario in ('succeeded','failed','pending','cancelled','expired','interrupted','refunded','all')),
 generation bigint not null default 1,
 check(mode<>'LIVE' or live_ready)
);
insert into alnoor_private.demo_payment_settings default values;
create table alnoor_private.demo_payment_balances (
 generation bigint not null, citizen uuid not null, subscription bigint not null,
 full_due numeric(16,2) not null check(full_due>=0),
 primary key(generation,citizen,subscription)
);
create table alnoor_private.demo_payment_operations (
 id uuid primary key default gen_random_uuid(),
 operation_number integer not null unique check(operation_number between 1000000 and 9999999),
 generation bigint not null,
 citizen uuid not null, subscription bigint not null, request_id uuid not null,
 account_mask text not null, provider text not null check(provider='demo_company'),
 amount numeric(16,2) not null check(amount>0),
 remaining numeric(16,2) not null check(remaining>=0),
 status text not null check(status in ('succeeded','failed','pending','cancelled','expired','interrupted','refunded')),
 created_at timestamptz not null default clock_timestamp(), updated_at timestamptz not null default clock_timestamp(),
 unique(generation,citizen,request_id)
);
create index demo_payment_history_idx on alnoor_private.demo_payment_operations(generation,citizen,created_at desc);
create index demo_payment_report_idx on alnoor_private.demo_payment_operations(generation,created_at desc);
create table alnoor_private.demo_payment_audit (
 id bigint generated always as identity primary key, actor uuid not null,
 generation bigint not null, operation uuid, action text not null,
 detail jsonb not null default '{}', created_at timestamptz not null default clock_timestamp()
);
alter table alnoor_private.demo_payment_settings enable row level security;
alter table alnoor_private.demo_payment_balances enable row level security;
alter table alnoor_private.demo_payment_operations enable row level security;
alter table alnoor_private.demo_payment_audit enable row level security;
revoke all on alnoor_private.demo_payment_settings,alnoor_private.demo_payment_balances,
 alnoor_private.demo_payment_operations,alnoor_private.demo_payment_audit from public,anon,authenticated;

-- Provider-neutral Demo adapter. Production verification and settlement require a separately approved adapter.
create sequence alnoor_private.demo_gateway_cycle minvalue 1 maxvalue 7 cycle;
revoke all on sequence alnoor_private.demo_gateway_cycle from public,anon,authenticated;

create function alnoor_private.demo_gateway_outcome(p_scenario text) returns text
language sql volatile set search_path='' as $$
 select case when p_scenario='all' then
  (array['succeeded','failed','pending','cancelled','expired','interrupted','refunded'])[nextval('alnoor_private.demo_gateway_cycle'::regclass)::int]
 else p_scenario end
$$;
revoke all on function alnoor_private.demo_gateway_outcome(text) from public,anon,authenticated;

create function alnoor_private.demo_payment_view(p_row alnoor_private.demo_payment_operations) returns jsonb
language sql stable set search_path='' as $$
 select jsonb_build_object('id',p_row.operation_number::text,'receipt',case when p_row.status in ('succeeded','refunded') then p_row.operation_number::text end,
 'account',p_row.account_mask,'provider',p_row.provider,'amount',p_row.amount,
 'remaining',p_row.remaining,'status',p_row.status,'created_at',p_row.created_at,'updated_at',p_row.updated_at)
$$;
revoke all on function alnoor_private.demo_payment_view(alnoor_private.demo_payment_operations) from public,anon,authenticated;

-- Refuse an incomplete source rather than treating an unknown settlement as zero.
create function alnoor_private.demo_full_due(p_debt numeric,p_current numeric,p_paid numeric) returns numeric
language sql immutable strict set search_path='' as $$
 select case when p_paid>=0 then greatest(0,p_debt+p_current-p_paid) end
$$;
revoke all on function alnoor_private.demo_full_due(numeric,numeric,numeric) from public,anon,authenticated;

create function alnoor_private.demo_payment(p_action text,p_data jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 actor uuid := auth.uid();
 cfg alnoor_private.demo_payment_settings%rowtype;
 op alnoor_private.demo_payment_operations%rowtype;
 bal alnoor_private.demo_payment_balances%rowtype;
 sid bigint; request_key uuid; account text; payable numeric;
 value_due numeric;
 outcome text; output jsonb; rows_json jsonb; mode_input text; scope_status text; scope_provider text; search text;
 report_offset int; total_rows bigint; staff_manager boolean; district_manager boolean;
begin
 if actor is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then
  raise exception using errcode='42501',message='Authentication required';
 end if;
 if p_action is null or jsonb_typeof(p_data) is distinct from 'object' or octet_length(p_data::text)>4000 then
  return jsonb_build_object('error','invalid');
 end if;
 staff_manager := coalesce(alnoor_private.staff_has_role(array['general_manager']),false);
 district_manager := coalesce(alnoor_private.staff_has_role(array['district_manager']),false);
 if p_action in ('report','configure','configure_scenario','reset','resolve','refund') and not staff_manager
    and (p_action<>'report' or not (district_manager or coalesce(alnoor_private.staff_has_role(array['it_admin']),false))) then
  raise exception using errcode='42501',message='Management authorization required';
 end if;
 if p_action in ('configure','configure_scenario','reset') then
  select * into cfg from alnoor_private.demo_payment_settings where id for update;
 else
  select * into cfg from alnoor_private.demo_payment_settings where id for share;
 end if;

 if p_action in ('configure','configure_scenario') then
  mode_input:=case when p_action='configure_scenario' then cfg.mode else p_data->>'mode' end;
  outcome:=p_data->>'scenario';
  if mode_input is null or mode_input not in ('DISABLED','DEMO') or outcome is null
     or outcome not in ('succeeded','failed','pending','cancelled','expired','interrupted','refunded','all') then return jsonb_build_object('error','invalid'); end if;
  update alnoor_private.demo_payment_settings set mode=mode_input,scenario=outcome where id;
  insert into alnoor_private.demo_payment_audit(actor,generation,action,detail)
    values(actor,cfg.generation,p_action,jsonb_build_object('mode',mode_input,'scenario',outcome));
  return jsonb_build_object('ok',true);
 end if;
 if p_action='reset' then
  if p_data->>'confirm' is distinct from 'RESET_DEMO' then return jsonb_build_object('error','invalid'); end if;
  update alnoor_private.demo_payment_settings set generation=generation+1 where id;
  insert into alnoor_private.demo_payment_audit(actor,generation,action) values(actor,cfg.generation,'reset');
  return jsonb_build_object('ok',true);
 end if;
 if p_action='report' then
  scope_status:=nullif(p_data->>'status','');scope_provider:=nullif(p_data->>'provider','');search:=left(lower(trim(coalesce(p_data->>'search',''))),80);
  report_offset:=least(100000,greatest(0,coalesce((p_data->>'offset')::int,0)));
  with visible as materialized (
   select o.* from alnoor_private.demo_payment_operations o
   where o.generation=cfg.generation and (
    not district_manager or exists (
     select 1 from public.electricity_subscriptions s where s.id=o.subscription
     and alnoor_private.staff_in_scope(array['district_manager'],s.area,s.mahala)
    )
   )
  ), filtered as materialized (
   select * from visible o where (scope_status is null or o.status=scope_status)
    and (scope_provider is null or o.provider=scope_provider)
    and (search='' or position(search in o.operation_number::text)>0 or position(search in o.account_mask)>0)
  ), page as (
   select * from filtered order by created_at desc,id limit 50 offset report_offset
  ), stats as (
   select provider,status,count(*) total,sum(amount) amount from visible group by provider,status
  )
  select (select count(*) from filtered),
   (select coalesce(jsonb_agg(alnoor_private.demo_payment_view(p) order by p.created_at desc,p.id),'[]') from page p),
   (select coalesce(jsonb_agg(to_jsonb(x) order by x.provider,x.status),'[]') from stats x)
  into total_rows,rows_json,output;
  return jsonb_build_object('mode',cfg.mode,'can_manage',staff_manager,'district_scope',district_manager,'scenario',case when staff_manager then cfg.scenario end,
                            'rows',rows_json,'total',total_rows,'stats',output);
 end if;
 if p_action in ('resolve','refund') then
  select * into op from alnoor_private.demo_payment_operations where generation=cfg.generation and operation_number=(p_data->>'id')::integer for update;
  if not found then return jsonb_build_object('error','unavailable'); end if;
  if (p_action='resolve' and op.status<>'pending') or (p_action='refund' and op.status<>'succeeded') then
   return jsonb_build_object('error','transition'); end if;
  select * into bal from alnoor_private.demo_payment_balances
  where generation=op.generation and citizen=op.citizen and subscription=op.subscription for update;
  if not found then return jsonb_build_object('error','unavailable'); end if;
  if p_action='refund' then
   outcome:='refunded';
   bal.full_due:=bal.full_due+op.amount;
  else
   outcome:=p_data->>'status';
   if outcome is null or outcome not in ('succeeded','failed','cancelled','expired') then return jsonb_build_object('error','transition'); end if;
   if outcome='succeeded' then
    if bal.full_due<op.amount then return jsonb_build_object('error','balance'); end if;
    bal.full_due:=bal.full_due-op.amount;
   end if;
  end if;
  update alnoor_private.demo_payment_balances set full_due=bal.full_due
  where generation=bal.generation and citizen=bal.citizen and subscription=bal.subscription;
  update alnoor_private.demo_payment_operations set status=outcome,remaining=bal.full_due,updated_at=clock_timestamp() where id=op.id returning * into op;
  insert into alnoor_private.demo_payment_audit(actor,generation,operation,action,detail)
   values(actor,cfg.generation,op.id,p_action,jsonb_build_object('status',outcome));
  return alnoor_private.demo_payment_view(op);
 end if;

 if exists(select 1 from public.staff_members s where s.user_id=actor) then
  raise exception using errcode='42501',message='Citizen account required';
 end if;
 if p_action='overview' then
  select coalesce(jsonb_agg(jsonb_build_object('subscription',l.subscription_id,'account',o.subscription_number,'name',o.subscriber_name,
   'debt',b.prior_debt,'current',b.current_amount,'gross',b.prior_debt+b.current_amount,'paid',b.paid_amount,'remaining',total.due,
   'demo_full',coalesce(d.full_due,total.due)) order by o.subscription_number),'[]') into rows_json
  from public.citizen_subscription_links l join public.alnoor_account_overview o using(subscription_id)
  left join alnoor_private.citizen_current_excel_bills() b using(subscription_id)
  cross join lateral (select alnoor_private.demo_full_due(b.prior_debt,b.current_amount,b.paid_amount) due) total
  left join alnoor_private.demo_payment_balances d on d.generation=cfg.generation and d.citizen=actor and d.subscription=l.subscription_id
  where l.user_id=actor;
  return jsonb_build_object('mode',cfg.mode,'accounts',rows_json);
 end if;
 if p_action='history' then
  report_offset:=least(100000,greatest(0,coalesce((p_data->>'offset')::int,0)));
  select coalesce(jsonb_agg(alnoor_private.demo_payment_view(p) order by p.created_at desc,p.id),'[]') into rows_json
  from (select o.* from alnoor_private.demo_payment_operations o
        join public.citizen_subscription_links l on l.subscription_id=o.subscription and l.user_id=actor
        where o.generation=cfg.generation and o.citizen=actor order by o.created_at desc,o.id limit 50 offset report_offset) p;
  return rows_json;
 end if;
 if p_action not in ('quote','confirm') then return jsonb_build_object('error','invalid'); end if;
 if cfg.mode<>'DEMO' then return jsonb_build_object('error','disabled'); end if;
 -- Quote/confirm accept neither a caller-supplied payment method nor a partial amount.
 if (p_data ?| array['kind','provider','amount']) then return jsonb_build_object('error','invalid'); end if;
 sid:=(p_data->>'subscription')::bigint;
 if sid is null then return jsonb_build_object('error','invalid'); end if;
 select o.subscription_number into account from public.citizen_subscription_links l
 join public.alnoor_account_overview o using(subscription_id)
 where l.subscription_id=sid and l.user_id=actor for share of l;
 if not found then return jsonb_build_object('error','unavailable'); end if;
 if p_action='confirm' then
  request_key:=(p_data->>'key')::uuid;
  if request_key is null then return jsonb_build_object('error','invalid'); end if;
  perform pg_advisory_xact_lock(hashtextextended('alnoor-demo:'||actor||':'||request_key,0));
  select * into op from alnoor_private.demo_payment_operations where generation=cfg.generation and citizen=actor and request_id=request_key;
  if found then
   if op.subscription<>sid then
    return jsonb_build_object('error','duplicate'); end if;
   return alnoor_private.demo_payment_view(op);
  end if;
 end if;
 select alnoor_private.demo_full_due(b.prior_debt,b.current_amount,b.paid_amount) into payable
 from alnoor_private.citizen_current_excel_bills() b where b.subscription_id=sid;
 if payable is null or payable>=100000000000000 then return jsonb_build_object('error','balance'); end if;
 if p_action='confirm' then
  insert into alnoor_private.demo_payment_balances(generation,citizen,subscription,full_due)
   values(cfg.generation,actor,sid,payable) on conflict do nothing;
  select * into bal from alnoor_private.demo_payment_balances where generation=cfg.generation and citizen=actor and subscription=sid for update;
 else
  select * into bal from alnoor_private.demo_payment_balances where generation=cfg.generation and citizen=actor and subscription=sid;
 end if;
 if found then payable:=bal.full_due; end if;
 value_due:=payable;
 if value_due<=0 then return jsonb_build_object('error','amount'); end if;
 if p_action='quote' then return jsonb_build_object('amount',value_due,'account','•••• '||right(account,4),'generation',cfg.generation); end if;
 if (p_data->>'expected')::numeric is distinct from value_due or (p_data->>'generation')::bigint is distinct from cfg.generation then
  return jsonb_build_object('error','changed'); end if;
 outcome:=alnoor_private.demo_gateway_outcome(cfg.scenario);
 if outcome='succeeded' then
  payable:=payable-value_due;
  update alnoor_private.demo_payment_balances set full_due=payable
  where generation=cfg.generation and citizen=actor and subscription=sid;
 end if;
 for attempt in 1..64 loop
  insert into alnoor_private.demo_payment_operations(operation_number,generation,citizen,subscription,request_id,account_mask,provider,amount,remaining,status)
  values(1000000+floor(random()*9000000)::integer,cfg.generation,actor,sid,request_key,'•••• '||right(account,4),'demo_company',value_due,payable,outcome)
  on conflict(operation_number) do nothing returning * into op;
  exit when found;
 end loop;
 if op.id is null then raise exception 'No unique demo operation number available'; end if;
 insert into alnoor_private.demo_payment_audit(actor,generation,operation,action,detail)
 values(actor,cfg.generation,op.id,'simulate',jsonb_build_object('status',outcome));
 return alnoor_private.demo_payment_view(op);
exception when invalid_text_representation or numeric_value_out_of_range then
 return jsonb_build_object('error','invalid');
end $$;

create function public.alnoor_demo_payment(p_action text,p_data jsonb default '{}') returns jsonb
language sql security invoker set search_path='' as $$select alnoor_private.demo_payment(p_action,p_data)$$;
revoke all on function alnoor_private.demo_payment(text,jsonb),public.alnoor_demo_payment(text,jsonb) from public,anon,authenticated;
grant execute on function alnoor_private.demo_payment(text,jsonb),public.alnoor_demo_payment(text,jsonb) to authenticated;
