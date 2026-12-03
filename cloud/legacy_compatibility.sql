-- Preserve even short nonempty subscriber names from the original records.
alter table public.electricity_subscriptions drop constraint electricity_subscriptions_subscriber_name_check;
alter table public.electricity_subscriptions add constraint electricity_subscriptions_subscriber_name_check
  check (char_length(btrim(subscriber_name)) between 1 and 180);

-- Additional operational metadata is retained in the existing private table only.
-- Passwords, password hashes, and legacy demo-authentication material are excluded.
alter table alnoor_private.legacy_record_details drop constraint legacy_record_details_source_kind_check;
alter table alnoor_private.legacy_record_details add constraint legacy_record_details_source_kind_check
  check (source_kind in ('subscriber','invoice','reading','payment','outage','audit','import','staff','settings','citizen','post','branch','ticket','receipt','cash_request'));
