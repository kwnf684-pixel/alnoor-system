-- Break the circular RLS dependency without granting access to unpublished media.
create or replace function alnoor_private.news_media_is_published(p_path text)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select (select auth.uid()) is not null and exists (
    select 1 from public.alnoor_news n
    where n.media_path = p_path and n.published and not n.archived
  );
$$;
revoke all on function alnoor_private.news_media_is_published(text) from public, anon, authenticated;
grant execute on function alnoor_private.news_media_is_published(text) to authenticated;
alter policy alnoor_news_media_read on storage.objects
using (
  bucket_id = 'alnoor-news-media'
  and (select auth.uid()) is not null
  and (
    (select alnoor_private.staff_has_role(array['media','general_manager']))
    or alnoor_private.news_media_is_published(name)
  )
);
