-- Fast filtering for imported rows with specific missing source fields.
create index alnoor_auditor_missing_fields_idx
 on public.alnoor_auditor_import_review_rows using gin (payload jsonb_path_ops)
 where category='missing';
