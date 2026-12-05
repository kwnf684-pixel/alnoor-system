-- Archive complaints without removing their history; only the active delegated manager.
create function alnoor_private.archive_citizen_ticket(p_id bigint) returns boolean language plpgsql security definer set search_path='' as $$
begin
 if (select auth.uid()) is null or not (select alnoor_private.staff_has_role(array['general_manager'])) then raise exception 'Not authorized';end if;
 update public.alnoor_citizen_tickets set archived=true where id=p_id and not archived;
 return found;
end $$;
revoke all on function alnoor_private.archive_citizen_ticket(bigint) from public,anon,authenticated;
grant execute on function alnoor_private.archive_citizen_ticket(bigint) to authenticated;
create function public.alnoor_archive_citizen_ticket(p_id bigint) returns boolean language sql security invoker set search_path='' as $$select alnoor_private.archive_citizen_ticket(p_id);$$;
revoke all on function public.alnoor_archive_citizen_ticket(bigint) from public,anon,authenticated;
grant execute on function public.alnoor_archive_citizen_ticket(bigint) to authenticated;
