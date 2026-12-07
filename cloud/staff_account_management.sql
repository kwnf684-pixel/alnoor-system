create table public.alnoor_staff_role_profiles (
 id uuid primary key default gen_random_uuid(),
 name text not null check (length(trim(name)) between 2 and 100),
 base_role text not null check (base_role in ('district_manager','auditor','collector','media','outages','custom')),
 created_at timestamptz not null default now()
);
create unique index alnoor_role_profile_name on public.alnoor_staff_role_profiles(lower(trim(name)));
alter table public.alnoor_staff_role_profiles enable row level security;
revoke all on public.alnoor_staff_role_profiles from public,anon,authenticated;
grant select on public.alnoor_staff_role_profiles to authenticated;
grant select,insert on public.alnoor_staff_role_profiles to service_role;
create policy profile_admin_read on public.alnoor_staff_role_profiles for select to authenticated
 using (alnoor_private.staff_has_role(array['general_manager','it_admin']));

alter table public.staff_members add column employee_number text, add column username text, add column role_profile_id uuid references public.alnoor_staff_role_profiles(id);
alter table public.alnoor_staff_registry add column employee_number text, add column username text, add column role_profile_id uuid references public.alnoor_staff_role_profiles(id);
update public.staff_members set employee_number=staff_login,username=staff_login where staff_login is not null;
update public.alnoor_staff_registry set employee_number=staff_login,username=staff_login;
create unique index staff_employee_number_unique on public.staff_members(employee_number);
create unique index staff_username_unique on public.staff_members(username);
create unique index registry_employee_number_unique on public.alnoor_staff_registry(employee_number);
create unique index registry_username_unique on public.alnoor_staff_registry(username);

create function public.alnoor_admin_update_staff(p_actor uuid,p_login text,p_number text,p_username text,p_name text,p_role text,p_profile uuid,p_scopes text[])
returns void language plpgsql security invoker set search_path='' as $$
declare actor_role text; old_role text; target uuid; registry_role text; profile_role text; profile_name text; s text;
begin
 select staff_role into actor_role from public.staff_members where user_id=p_actor and active;
 if actor_role is null or actor_role not in ('general_manager','it_admin') then raise exception 'not authorized'; end if;
 perform pg_advisory_xact_lock(482901);
 select staff_role into registry_role from public.alnoor_staff_registry where staff_login=p_login for update;
 if not found then raise exception 'unknown employee'; end if;
 select user_id,staff_role into target,old_role from public.staff_members where staff_login=p_login for update;
 if target=p_actor or registry_role='general_manager' or old_role='general_manager'
 or (actor_role='it_admin' and (registry_role='it_admin' or old_role='it_admin')) then raise exception 'target not permitted'; end if;
 if p_role not in ('district_manager','auditor','collector','media','outages','custom') then raise exception 'role not permitted'; end if;
 if p_profile is not null then
  select base_role,name into profile_role,profile_name from public.alnoor_staff_role_profiles where id=p_profile;
  if profile_role is distinct from p_role then raise exception 'invalid profile'; end if;
 end if;
 if p_number !~ '^[0-9]{4,12}$' or p_username !~ '^[a-z0-9_.-]{3,40}$' or length(trim(p_name)) not between 3 and 160 or p_scopes is null then raise exception 'invalid fields'; end if;
 if exists(select 1 from public.alnoor_staff_registry where staff_login<>p_login and (employee_number=p_number or username=p_username))
 or exists(select 1 from public.staff_members where staff_login is distinct from p_login and (employee_number=p_number or username=p_username)) then raise exception 'duplicate employee number or username'; end if;
 if p_role in ('district_manager','auditor') then
  if cardinality(p_scopes) not between 1 and 20 then raise exception 'scope required'; end if;
  foreach s in array p_scopes loop
   if s is null or s not in ('زيونة:710','زيونة:712','زيونة:714','زيونة:716','زيونة:718','الغدير:704','الغدير:706','شارع فلسطين:105','شارع فلسطين:506','شارع فلسطين:508','شارع فلسطين:510','شارع فلسطين:720','شارع فلسطين:722','شارع فلسطين:724') then raise exception 'invalid scope'; end if;
  end loop;
 elsif cardinality(p_scopes)<>0 then raise exception 'scope not permitted'; end if;
 update public.alnoor_staff_registry set employee_number=p_number,username=p_username,full_name=trim(p_name),staff_role=p_role,role_profile_id=p_profile,role_title=profile_name,scope_keys=p_scopes where staff_login=p_login;
 if target is not null then
  update public.staff_members set employee_number=p_number,username=p_username,full_name=trim(p_name),staff_role=p_role,role_profile_id=p_profile where user_id=target;
  delete from public.staff_mahala_assignments where staff_user_id=target;
  insert into public.staff_mahala_assignments(staff_user_id,area,mahala) select distinct target,split_part(x,':',1),split_part(x,':',2) from unnest(p_scopes) x;
 end if;
end $$;
revoke all on function public.alnoor_admin_update_staff(uuid,text,text,text,text,text,uuid,text[]) from public,anon,authenticated;
grant execute on function public.alnoor_admin_update_staff(uuid,text,text,text,text,text,uuid,text[]) to service_role;
