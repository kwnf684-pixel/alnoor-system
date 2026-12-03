-- V53 IT scope maintenance: atomic replacement of assignments, with a private audit trail.
create table alnoor_private.scope_change_history(id bigint generated always as identity primary key,operator_id uuid not null,staff_login text not null,old_keys text[] not null,new_keys text[] not null,changed_at timestamptz not null default now());
alter table alnoor_private.scope_change_history enable row level security;
revoke all on alnoor_private.scope_change_history from public,anon,authenticated;
create function alnoor_private.replace_staff_scope(p_login text,p_keys text[]) returns boolean language plpgsql security definer set search_path='' as $$
declare allowed constant text[]:=array['زيونة:710','زيونة:712','زيونة:714','زيونة:716','زيونة:718','الغدير:704','الغدير:706','شارع فلسطين:105','شارع فلسطين:506','شارع فلسطين:508','شارع فلسطين:510','شارع فلسطين:720','شارع فلسطين:722','شارع فلسطين:724'];
 target uuid; target_role text; previous text[]; keys text[];
begin
 if (select auth.uid()) is null or not (select alnoor_private.staff_has_role(array['it_admin'])) then raise exception 'Not authorized'; end if;
 if p_keys is null or cardinality(p_keys)>14 or exists(select 1 from unnest(p_keys) k where k is null or not(k=any(allowed))) then raise exception 'Invalid scope'; end if;
 select coalesce(array_agg(distinct k order by k),'{}'::text[]) into keys from unnest(p_keys) k;
 select r.staff_role,r.scope_keys into target_role,previous from public.alnoor_staff_registry r where r.staff_login=p_login for update;
 if not found or target_role not in ('auditor','district_manager') then raise exception 'Invalid account'; end if;
 select user_id into target from public.staff_members where staff_login=p_login and staff_role=target_role and active for update;
 if not found then raise exception 'Activate account first'; end if;
 delete from public.staff_mahala_assignments where staff_user_id=target;
 insert into public.staff_mahala_assignments(staff_user_id,area,mahala) select target,split_part(k,':',1),split_part(k,':',2) from unnest(keys) k;
 update public.alnoor_staff_registry set scope_keys=keys where staff_login=p_login;
 insert into alnoor_private.scope_change_history(operator_id,staff_login,old_keys,new_keys) values ((select auth.uid()),p_login,previous,keys);
 return true;
end $$;
revoke execute on function alnoor_private.replace_staff_scope(text,text[]) from public,anon,authenticated;
grant execute on function alnoor_private.replace_staff_scope(text,text[]) to authenticated;
create function public.alnoor_replace_staff_scope(p_login text,p_keys text[]) returns boolean language sql security invoker set search_path='' as $$ select alnoor_private.replace_staff_scope(p_login,p_keys); $$;
revoke execute on function public.alnoor_replace_staff_scope(text,text[]) from public,anon;
grant execute on function public.alnoor_replace_staff_scope(text,text[]) to authenticated;
