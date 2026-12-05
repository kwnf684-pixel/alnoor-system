create policy alnoor_cash_collector_own_read on public.alnoor_payments for select to authenticated using (
 payment_method='cash' and (select alnoor_private.staff_has_role(array['collector'])) and collector_login=(select staff_login from public.staff_members where user_id=(select auth.uid()) and active and staff_role='collector')
);
