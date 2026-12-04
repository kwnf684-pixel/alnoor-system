-- Citizen complaints/requests are handled by the assigned district directors only.
-- Citizen ownership policies and enrollment/identity administration remain separate.
alter policy alnoor_ticket_staff_read on public.alnoor_citizen_tickets using (
 not archived and exists(select 1 from public.electricity_subscriptions s where s.id=subscription_id and alnoor_private.staff_in_scope(array['district_manager'],s.area,s.mahala))
);
alter policy alnoor_ticket_staff_update on public.alnoor_citizen_tickets using (
 not archived and exists(select 1 from public.electricity_subscriptions s where s.id=subscription_id and alnoor_private.staff_in_scope(array['district_manager'],s.area,s.mahala))
) with check (
 not archived and exists(select 1 from public.electricity_subscriptions s where s.id=subscription_id and alnoor_private.staff_in_scope(array['district_manager'],s.area,s.mahala))
);
