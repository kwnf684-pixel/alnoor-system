-- Apply only when the Iraqi citizen phone provider has been configured and tested.
-- Existing requests and approved subscriptions remain unchanged.
alter table public.alnoor_citizen_link_requests alter column login_name set default coalesce(nullif(auth.jwt()->>'phone',''),split_part(coalesce(auth.jwt()->>'email',''),'@',1));
alter policy citizen_submit_link_request on public.alnoor_citizen_link_requests with check (
 user_id=(select auth.uid()) and status='pending' and reviewed_at is null and reviewed_by is null
 and login_name=coalesce(nullif(auth.jwt()->>'phone',''),split_part(coalesce(auth.jwt()->>'email',''),'@',1))
 and not coalesce((select auth.jwt()->>'is_anonymous')::boolean,false)
);
