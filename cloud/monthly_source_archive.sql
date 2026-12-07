-- Candidate only: preserves source data without posting subscriptions, debts, readings or payments.
create table alnoor_private.monthly_source_files(
 actor_id uuid not null references auth.users(id),file_sha text not null check(file_sha~'^[0-9a-f]{64}$'),period date not null check(extract(day from period)=1),
 file_name text not null,sheets jsonb not null check(jsonb_typeof(sheets)='array'),created_at timestamptz not null default now(),sealed_at timestamptz,
 primary key(actor_id,file_sha)
);
create table alnoor_private.monthly_source_rows(
 actor_id uuid not null,file_sha text not null,sheet text not null,row_number int not null check(row_number>0),
 is_primary boolean not null,account text,source_cells jsonb not null check(jsonb_typeof(source_cells)='array'),review jsonb not null,
 primary key(actor_id,file_sha,sheet,row_number),foreign key(actor_id,file_sha) references alnoor_private.monthly_source_files(actor_id,file_sha)
);
create index monthly_source_rows_account_idx on alnoor_private.monthly_source_rows(actor_id,file_sha,account) where is_primary and account is not null;
-- One staged identity per account and one independent period per identity.
-- File revisions are retained, never silently substituted for an earlier month.
create table alnoor_private.monthly_source_accounts(
 actor_id uuid not null references auth.users(id),account text not null,existing_subscription_id bigint,
 primary key(actor_id,account)
);
create table alnoor_private.monthly_source_period_accounts(
 actor_id uuid not null,account text not null,period date not null,file_sha text not null,
 source_rows int[] not null,duplicate_conflict boolean not null,revision_conflict boolean not null default false,
 primary key(actor_id,account,period),
 foreign key(actor_id,account) references alnoor_private.monthly_source_accounts(actor_id,account),
 foreign key(actor_id,file_sha) references alnoor_private.monthly_source_files(actor_id,file_sha)
);
alter table alnoor_private.monthly_source_files enable row level security;
alter table alnoor_private.monthly_source_rows enable row level security;
alter table alnoor_private.monthly_source_accounts enable row level security;
alter table alnoor_private.monthly_source_period_accounts enable row level security;
revoke all on alnoor_private.monthly_source_files,alnoor_private.monthly_source_rows,alnoor_private.monthly_source_accounts,alnoor_private.monthly_source_period_accounts from public,anon,authenticated;

create function alnoor_private.monthly_source_begin(p_sha text,p_period date,p_name text,p_sheets jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid();f alnoor_private.monthly_source_files%rowtype;spec jsonb;
begin
 if actor is null or not coalesce(alnoor_private.staff_has_role(array['auditor']),false) then raise exception 'Not authorized';end if;
 if p_sha is null or p_sha!~'^[0-9a-f]{64}$' or p_period is null or extract(day from p_period)<>1 or p_name is null or char_length(p_name)>255 or jsonb_typeof(p_sheets) is distinct from 'array' or jsonb_array_length(p_sheets)<>1 then raise exception 'Only All is accepted';end if;
 if (select count(*) from jsonb_array_elements(p_sheets) s where s->>'primary'='true' and lower(s->>'sheet')='all')<>1 or (select count(distinct s->>'sheet') from jsonb_array_elements(p_sheets) s)<>jsonb_array_length(p_sheets) then raise exception 'Invalid sheets';end if;
 for spec in select value from jsonb_array_elements(p_sheets) loop
  if not coalesce(jsonb_typeof(spec->'headers')='array' and (spec->>'count')::int between 0 and 1000000 and (spec->>'headerRow')::int between 1 and 100 and char_length(spec->>'sheet') between 1 and 100,false) then raise exception 'Invalid sheet';end if;
 end loop;
 insert into alnoor_private.monthly_source_files(actor_id,file_sha,period,file_name,sheets) values(actor,p_sha,p_period,p_name,p_sheets) on conflict do nothing;
 select * into f from alnoor_private.monthly_source_files where actor_id=actor and file_sha=p_sha;
 if f.period is distinct from p_period or f.sheets is distinct from p_sheets then raise exception 'File metadata conflict';end if;
 return jsonb_build_object('ok',true,'sealed',f.sealed_at is not null);
end $$;

create function alnoor_private.monthly_source_append(p_sha text,p_rows jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid(); f alnoor_private.monthly_source_files%rowtype; x jsonb; spec jsonb; sheet_name text; rn int; acc text; account_idx int; primary_row boolean; existing alnoor_private.monthly_source_rows%rowtype;
begin
 if actor is null or not coalesce(alnoor_private.staff_has_role(array['auditor']),false) then raise exception 'Not authorized';end if;
 if jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows) not between 1 and 100 or octet_length(p_rows::text)>4000000 then raise exception 'Invalid batch';end if;
 select * into f from alnoor_private.monthly_source_files where actor_id=actor and file_sha=p_sha for update;if not found then raise exception 'File unavailable';end if;
 for x in select value from jsonb_array_elements(p_rows) loop
  sheet_name:=x->>'sheet';rn:=(x->>'row')::int;
  select value into spec from jsonb_array_elements(f.sheets) where value->>'sheet'=sheet_name;
  if not found or not coalesce(rn>(spec->>'headerRow')::int and rn<=(spec->>'headerRow')::int+(spec->>'count')::int and jsonb_typeof(x->'raw')='array' and jsonb_array_length(x->'raw')=jsonb_array_length(spec->'headers'),false) then raise exception 'Invalid row';end if;
  primary_row:=coalesce((spec->>'primary')::boolean,false);
  -- Derive identity solely from the original account cell; never trust a supplied normalized account.
  acc:=null;
  if primary_row then
   select (ordinality-1)::int into account_idx from jsonb_array_elements(spec->'headers') with ordinality as h(value,ordinality) where lower(regexp_replace(trim(value->>'v'),'[ _/-]+','','g')) in ('الحساب','رقمالحساب','account','accountno');
   if account_idx is null then raise exception 'Missing account column';end if;
   acc:=translate(trim(coalesce(x->'raw'->account_idx->>'v','')),'٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹','01234567890123456789');
   if x->'raw'->account_idx->>'t'='n' and coalesce(x->'raw'->account_idx->>'w','')~'^[0-9]+$' and acc~'^[0-9]+$' and (x->'raw'->account_idx->>'w')::numeric=acc::numeric then acc:=x->'raw'->account_idx->>'w';end if;
   if acc!~'^[0-9]{1,32}$' then acc:=null;end if;
  end if;
  select * into existing from alnoor_private.monthly_source_rows where actor_id=actor and file_sha=p_sha and sheet=sheet_name and row_number=rn;
  if found then if existing.source_cells is distinct from x->'raw' then raise exception 'Immutable source conflict';end if;continue;end if;
  if f.sealed_at is not null then raise exception 'File already sealed';end if;
  insert into alnoor_private.monthly_source_rows values(actor,p_sha,sheet_name,rn,primary_row,acc,x->'raw',jsonb_build_object('fields',x->'fields','issues',x->'issues','notes',x->'notes','status','review_only'));
 end loop;
 return jsonb_build_object('ok',true,'accepted',jsonb_array_length(p_rows));
end $$;

create function alnoor_private.monthly_source_finish(p_sha text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid(); f alnoor_private.monthly_source_files%rowtype; spec jsonb;n int; groups int;conflicts int;unknown_rows int; total int; serial_idx int;
begin
 if actor is null or not coalesce(alnoor_private.staff_has_role(array['auditor']),false) then raise exception 'Not authorized';end if;
 select * into f from alnoor_private.monthly_source_files where actor_id=actor and file_sha=p_sha for update;if not found then raise exception 'File unavailable';end if;
 for spec in select value from jsonb_array_elements(f.sheets) loop
  select count(*) into n from alnoor_private.monthly_source_rows where actor_id=actor and file_sha=p_sha and sheet=spec->>'sheet';
  if n<>(spec->>'count')::int then raise exception 'Incomplete archive';end if;
 end loop;
 select (ordinality-1)::int into serial_idx from jsonb_array_elements(f.sheets->0->'headers') with ordinality as h(value,ordinality) where trim(value->>'v')='ت';
 select count(*),count(*) filter(where account is null) into total,unknown_rows from alnoor_private.monthly_source_rows where actor_id=actor and file_sha=p_sha and is_primary;
 select count(*),count(*) filter(where variants>1) into groups,conflicts from (select account,count(distinct (case when serial_idx is null then source_cells else source_cells-serial_idx end)) variants from alnoor_private.monthly_source_rows where actor_id=actor and file_sha=p_sha and is_primary and account is not null group by account) g;
 insert into alnoor_private.monthly_source_accounts(actor_id,account,existing_subscription_id)
 with incoming as materialized(select distinct account from alnoor_private.monthly_source_rows where actor_id=actor and file_sha=p_sha and is_primary and account is not null),
 scoped as materialized(select o.subscription_number,min(o.subscription_id) sid from public.alnoor_account_overview o join incoming g on g.account=o.subscription_number where alnoor_private.staff_in_scope(array['auditor'],o.area,o.mahala) group by o.subscription_number having count(*)=1)
 select actor,g.account,s.sid from incoming g left join scoped s on s.subscription_number=g.account
 on conflict(actor_id,account) do nothing;
 insert into alnoor_private.monthly_source_period_accounts(actor_id,account,period,file_sha,source_rows,duplicate_conflict)
 select actor,account,f.period,p_sha,array_agg(row_number order by row_number),count(distinct (case when serial_idx is null then source_cells else source_cells-serial_idx end))>1 from alnoor_private.monthly_source_rows where actor_id=actor and file_sha=p_sha and is_primary and account is not null group by account
 on conflict(actor_id,account,period) do update set revision_conflict=alnoor_private.monthly_source_period_accounts.revision_conflict or alnoor_private.monthly_source_period_accounts.file_sha<>excluded.file_sha;
 update alnoor_private.monthly_source_files set sealed_at=coalesce(sealed_at,now()) where actor_id=actor and file_sha=p_sha;
 return jsonb_build_object('ok',true,'rows',total,'unique',groups,'duplicate_rows',total-unknown_rows-groups,'conflicts',conflicts,'unknown',unknown_rows,'status','archived_only');
end $$;
create function alnoor_private.monthly_source_history() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare actor uuid:=auth.uid();
begin
 if actor is null or not coalesce(alnoor_private.staff_has_role(array['auditor']),false) then raise exception 'Not authorized';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('sha',file_sha,'period',period,'name',file_name,'sealed',sealed_at is not null,'created',created_at) order by period desc,created_at desc) from alnoor_private.monthly_source_files where actor_id=actor),'[]'::jsonb);
end $$;
revoke all on function alnoor_private.monthly_source_begin(text,date,text,jsonb),alnoor_private.monthly_source_append(text,jsonb),alnoor_private.monthly_source_finish(text),alnoor_private.monthly_source_history() from public,anon,authenticated;
grant execute on function alnoor_private.monthly_source_begin(text,date,text,jsonb),alnoor_private.monthly_source_append(text,jsonb),alnoor_private.monthly_source_finish(text),alnoor_private.monthly_source_history() to authenticated;
create function public.alnoor_monthly_source_begin(p_sha text,p_period date,p_name text,p_sheets jsonb) returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.monthly_source_begin(p_sha,p_period,p_name,p_sheets)$$;
create function public.alnoor_monthly_source_append(p_sha text,p_rows jsonb) returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.monthly_source_append(p_sha,p_rows)$$;
create function public.alnoor_monthly_source_finish(p_sha text) returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.monthly_source_finish(p_sha)$$;
create function public.alnoor_monthly_source_history() returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.monthly_source_history()$$;
create function alnoor_private.monthly_source_page(p_sha text,p_page int) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare actor uuid:=auth.uid();f alnoor_private.monthly_source_files%rowtype; result jsonb;n int;
begin
 if actor is null or not coalesce(alnoor_private.staff_has_role(array['auditor']),false) then raise exception 'Not authorized';end if;
 if p_page is null or p_page<1 or p_page>20000 then raise exception 'Invalid page';end if;
 select * into f from alnoor_private.monthly_source_files where actor_id=actor and file_sha=p_sha and sealed_at is not null;if not found then raise exception 'File unavailable';end if;
 select count(*) into n from alnoor_private.monthly_source_rows where actor_id=actor and file_sha=p_sha;
 select coalesce(jsonb_agg(jsonb_build_object('sheet',r.sheet,'row',r.row_number,'primary',r.is_primary,'account',r.account,'raw',r.source_cells,'fields',r.review->'fields','issues',r.review->'issues','notes',r.review->'notes') order by r.sheet,r.row_number),'[]'::jsonb) into result from (select * from alnoor_private.monthly_source_rows where actor_id=actor and file_sha=p_sha order by sheet,row_number limit 250 offset (p_page-1)*250) r;
 return jsonb_build_object('month',to_char(f.period,'YYYY-MM'),'name',f.file_name,'sheets',f.sheets,'count',n,'rows',result);
end $$;
revoke all on function alnoor_private.monthly_source_page(text,int) from public,anon,authenticated;
grant execute on function alnoor_private.monthly_source_page(text,int) to authenticated;
create function public.alnoor_monthly_source_page(p_sha text,p_page int) returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.monthly_source_page(p_sha,p_page)$$;
revoke all on function public.alnoor_monthly_source_page(text,int) from public,anon;grant execute on function public.alnoor_monthly_source_page(text,int) to authenticated;
revoke all on function public.alnoor_monthly_source_begin(text,date,text,jsonb),public.alnoor_monthly_source_append(text,jsonb),public.alnoor_monthly_source_finish(text),public.alnoor_monthly_source_history() from public,anon;
grant execute on function public.alnoor_monthly_source_begin(text,date,text,jsonb),public.alnoor_monthly_source_append(text,jsonb),public.alnoor_monthly_source_finish(text),public.alnoor_monthly_source_history() to authenticated;
