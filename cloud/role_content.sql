-- V53 media and branch administration; preserve existing and removed content.
alter table public.alnoor_news add column archived boolean not null default false;
alter table public.alnoor_news add constraint alnoor_news_archive_unpublished check(not archived or not published);
alter policy alnoor_news_staff_read on public.alnoor_news using ((select auth.uid()) is not null and ((published and not archived) or (select alnoor_private.staff_has_role(array['general_manager','media']))));
create policy alnoor_news_create on public.alnoor_news for insert to authenticated with check (
 (select alnoor_private.staff_has_role(array['media'])) and not archived and length(title) between 1 and 300 and length(body) between 1 and 20000
 and (media is null or (length(media)<=6000000 and media_type in ('image/jpeg','image/png','image/gif','image/webp','video/mp4','video/webm') and media like 'data:'||media_type||';base64,%')));
create policy alnoor_news_archive on public.alnoor_news for update to authenticated using ((select alnoor_private.staff_has_role(array['media']))) with check ((select alnoor_private.staff_has_role(array['media'])));
grant insert(id,title,body,category,publication_date,published,media,media_type) on public.alnoor_news to authenticated;
grant update(published,archived) on public.alnoor_news to authenticated;

create table public.alnoor_branches(id text primary key,name text not null,address text not null,latitude numeric not null check(latitude between -90 and 90),longitude numeric not null check(longitude between -180 and 180),hours text,phone text,archived boolean not null default false,check(latitude<>0 or longitude<>0));
alter table public.alnoor_branches enable row level security;
revoke all on public.alnoor_branches from public,anon,authenticated;
grant select on public.alnoor_branches to authenticated;
grant insert(id,name,address,latitude,longitude,hours,phone) on public.alnoor_branches to authenticated;
grant update(archived) on public.alnoor_branches to authenticated;
create policy alnoor_branch_read on public.alnoor_branches for select to authenticated using ((select auth.uid()) is not null and (not archived or (select alnoor_private.staff_has_role(array['it_admin']))));
create policy alnoor_branch_create on public.alnoor_branches for insert to authenticated with check ((select alnoor_private.staff_has_role(array['it_admin'])) and not archived and length(name) between 1 and 200 and length(address) between 1 and 500);
create policy alnoor_branch_archive on public.alnoor_branches for update to authenticated using ((select alnoor_private.staff_has_role(array['it_admin']))) with check ((select alnoor_private.staff_has_role(array['it_admin'])));
insert into public.alnoor_branches(id,name,address,latitude,longitude,hours,phone)
select legacy_id,payload->>'name',payload->>'address',(payload->>'lat')::numeric,(payload->>'lon')::numeric,payload->>'hours',payload->>'phone'
from alnoor_private.legacy_record_details where source_kind='branch';
