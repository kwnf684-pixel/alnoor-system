-- Import historical readings as supplied. A descending pair has no derived consumption.
do $migration$
declare
 validator text:=pg_get_functiondef('alnoor_private.auditor_statement_fields_valid(jsonb)'::regprocedure);
 persist text:=pg_get_functiondef('alnoor_private.auditor_excel_persist(uuid,jsonb,boolean)'::regprocedure);
 old_comparison constant text:='(lv<pv or (m is not null and (lv-pv)*m>999999999999999))';
 old_units constant text:='units_used:=case when prev_value is not null and later_value is not null and mult is not null then';
begin
 if strpos(validator,old_comparison)=0 or strpos(persist,old_units)=0 then
  raise exception 'Unexpected Excel import definition';
 end if;
 execute replace(validator,old_comparison,'(m is not null and (lv-pv)*m>999999999999999)');
 execute replace(persist,old_units,'units_used:=case when prev_value is not null and later_value is not null and later_value>=prev_value and mult is not null then');
end
$migration$;
