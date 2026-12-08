-- The last approved November workbook was verified against the production import log.
do $$
begin
 insert into alnoor_private.citizen_approved_excel_imports(actor_id,import_id,approved_at)
 select actor_id,import_id,max(created_at)
 from alnoor_private.auditor_excel_snapshot_rows
 group by actor_id,import_id
 having count(*)=14618 and count(*) filter(where payload->>'gross' is not null and payload->>'issue'='2026-11-22')=14618
 and max(created_at)='2026-12-08T08:23:51.407443+00:00'::timestamptz;
 if not found then raise exception 'Verified November import missing'; end if;
end $$;

