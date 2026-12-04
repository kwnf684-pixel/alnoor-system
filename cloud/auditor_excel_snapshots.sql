-- Scoped, audited Excel statement intake. Approved ledger and collection records are not overwritten during financial review.
create table alnoor_private.auditor_excel_snapshot_rows (
 actor_id uuid not null references auth.users(id),import_id uuid not null,account text not null,area text not null,mahala text not null,
 payload jsonb not null,before_snapshot jsonb,created_at timestamptz not null default now(),primary key(actor_id,import_id,account)
);
alter table alnoor_private.auditor_excel_snapshot_rows enable row level security;
revoke all on alnoor_private.auditor_excel_snapshot_rows from public,anon,authenticated;
create function alnoor_private.auditor_excel_snapshot_import(p_import_id uuid,p_rows jsonb,p_commit boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=(select auth.uid()); today date:=(now() at time zone 'Asia/Baghdad')::date; item record; acc text; nm text; a text; m text; existing_id bigint; old_snapshot jsonb; status text; new_row boolean; empty_row boolean; issue date; gross numeric; paid numeric; remaining numeric; results jsonb:='[]'::jsonb; duplicate_count int; accepted int:=0;
begin
 if actor is null or not (select alnoor_private.staff_has_role(array['auditor'])) then raise exception 'Not authorized'; end if;
 if p_import_id is null or p_commit is null or p_rows is null or jsonb_typeof(p_rows)<>'array' or jsonb_array_length(p_rows) not between 1 and 250 then raise exception 'Invalid batch'; end if;
 for item in select value x,ordinality idx from jsonb_array_elements(p_rows) with ordinality loop
  status:='ok';acc:=trim(coalesce(item.x->>'account',''));nm:=trim(coalesce(item.x->>'name',''));a:=null;m:=null;existing_id:=null;old_snapshot:=null;issue:=null;gross:=null;paid:=null;remaining:=null;new_row:=false;empty_row:=false;
  begin
   if acc!~'^[0-9]{11}$' or char_length(nm)>180 or octet_length(item.x::text)>4000 then status:='invalid_account';else
    select count(*) into duplicate_count from jsonb_array_elements(p_rows) j where trim(coalesce(j->>'account',''))=acc;
    if duplicate_count>1 then status:='duplicate_file';else
     select o.subscription_id,o.area,o.mahala,to_jsonb(o) into existing_id,a,m,old_snapshot from public.alnoor_account_overview o where o.subscription_number=acc;
     if not found then m:=substring(acc from 2 for 3);a:=case when m in ('710','712','714','716','718') then 'زيونة' when m in ('704','706') then 'الغدير' when m in ('105','506','508','510','720','722','724') then 'شارع فلسطين' end;new_row:=true;end if;
     if a is null or not exists(select 1 from public.staff_mahala_assignments s where s.staff_user_id=actor and s.area=a and s.mahala=m) then status:='not_in_scope';else
      empty_row:=coalesce((item.x->>'noData')::boolean,false);
      if empty_row then if item.x->>'gross' is not null or item.x->>'paid' is not null or item.x->>'remaining' is not null or item.x->>'issue' is not null then status:='invalid_amount';elsif nm<>'لا توجد بيانات' then status:='invalid_amount';end if;
      else
       issue:=(item.x->>'issue')::date;gross:=(item.x->>'gross')::numeric;paid:=(item.x->>'paid')::numeric;remaining:=(item.x->>'remaining')::numeric;
       if issue is null or issue>today or gross is null or paid is null or remaining is null or paid<0 or abs(gross)>1000000000000 or abs(paid)>1000000000000 or abs(remaining)>2000000000000 or round(gross,2)<>gross or round(paid,2)<>paid or round(remaining,2)<>remaining or gross-paid<>remaining then status:='invalid_amount';end if;
      end if;
      if status='ok' and p_commit then insert into alnoor_private.auditor_excel_snapshot_rows(actor_id,import_id,account,area,mahala,payload,before_snapshot) values(actor,p_import_id,acc,a,m,item.x,old_snapshot) on conflict(actor_id,import_id,account) do nothing;status:='saved';end if;
     end if;
    end if;
   end if;
  exception when invalid_text_representation or numeric_value_out_of_range or datetime_field_overflow or invalid_datetime_format then status:='invalid_amount';end;
  if status in ('ok','saved') then accepted:=accepted+1;end if;
  results:=results||jsonb_build_array(jsonb_build_object('row_index',item.idx,'status',status,'area',case when status in ('ok','saved') then a end,'mahala',case when status in ('ok','saved') then m end,'new',case when status in ('ok','saved') then new_row end));
 end loop;
 return jsonb_build_object('rows',results,'accepted',accepted);
end $$;
revoke execute on function alnoor_private.auditor_excel_snapshot_import(uuid,jsonb,boolean) from public,anon,authenticated;
grant execute on function alnoor_private.auditor_excel_snapshot_import(uuid,jsonb,boolean) to authenticated;
create function public.alnoor_auditor_excel_snapshot_import(p_import_id uuid,p_rows jsonb,p_commit boolean default false) returns jsonb language sql security invoker set search_path='' as $$select alnoor_private.auditor_excel_snapshot_import(p_import_id,p_rows,p_commit);$$;
revoke execute on function public.alnoor_auditor_excel_snapshot_import(uuid,jsonb,boolean) from public,anon;
grant execute on function public.alnoor_auditor_excel_snapshot_import(uuid,jsonb,boolean) to authenticated;
