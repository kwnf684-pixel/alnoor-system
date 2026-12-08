-- Keep the first copy of an identical statement already stored by this auditor.
create index if not exists auditor_snapshot_actor_account_idx
on alnoor_private.auditor_excel_snapshot_rows(actor_id,account);

do $migration$
declare
 definition text:=pg_get_functiondef('alnoor_private.auditor_excel_snapshot_import(uuid,jsonb,boolean)'::regprocedure);
 anchor constant text:='if status=''ok'' and p_commit then insert into alnoor_private.auditor_excel_snapshot_rows';
begin
 if strpos(definition,anchor)=0 then
  raise exception 'Unexpected Excel snapshot definition';
 end if;
 execute replace(definition,anchor,$replacement$
 if status='ok' and exists(
  select 1 from alnoor_private.auditor_excel_snapshot_rows s
  where s.actor_id=actor and s.account=acc and s.payload=item.x
 ) then status:='duplicate_saved'; end if;
 if status='ok' and p_commit then insert into alnoor_private.auditor_excel_snapshot_rows$replacement$);
end
$migration$;
