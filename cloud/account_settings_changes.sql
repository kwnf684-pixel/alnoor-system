-- Narrow branch edits to the existing IT-only update policy.
grant update(name,address,latitude,longitude,hours,phone) on public.alnoor_branches to authenticated;
alter policy alnoor_branch_archive on public.alnoor_branches with check (
 (select alnoor_private.staff_has_role(array['it_admin'])) and length(trim(name)) between 1 and 200 and length(trim(address)) between 1 and 500 and (hours is null or length(hours)<=500) and (phone is null or length(phone)<=80)
);
-- Preserve complaint history. A citizen may submit a complaint without linking a bill.
alter table public.alnoor_citizen_tickets alter column subscription_id drop not null;
alter policy alnoor_ticket_owner_create on public.alnoor_citizen_tickets with check (
 created_by=(select auth.uid()) and not archived and status='جديد' and assignee is null
 and type='شكوى'
 and ((select auth.jwt()->'app_metadata'->>'registration_mode')='manual_verified')
 and (subscription_id is null or subscription_id in (select l.subscription_id from public.citizen_subscription_links l where l.user_id=(select auth.uid())))
);
alter policy alnoor_ticket_owner_read on public.alnoor_citizen_tickets using (not archived and created_by=(select auth.uid()));
alter policy alnoor_ticket_staff_read on public.alnoor_citizen_tickets using (
 not archived and ((select alnoor_private.staff_has_role(array['general_manager'])) or exists(select 1 from public.electricity_subscriptions s where s.id=subscription_id and alnoor_private.staff_in_scope(array['district_manager'],s.area,s.mahala)))
);
alter policy alnoor_ticket_staff_update on public.alnoor_citizen_tickets using (
 not archived and ((select alnoor_private.staff_has_role(array['general_manager'])) or exists(select 1 from public.electricity_subscriptions s where s.id=subscription_id and alnoor_private.staff_in_scope(array['district_manager'],s.area,s.mahala)))
) with check (
 ((select alnoor_private.staff_has_role(array['general_manager'])) or (not archived and exists(select 1 from public.electricity_subscriptions s where s.id=subscription_id and alnoor_private.staff_in_scope(array['district_manager'],s.area,s.mahala))))
);
-- Removing a bill in Settings removes only the citizen's own link, not the bill.
grant delete on public.citizen_subscription_links to authenticated;
create policy citizen_can_remove_own_links on public.citizen_subscription_links for delete to authenticated using (user_id=(select auth.uid()));
