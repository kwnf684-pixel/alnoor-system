-- Extend the existing scoped report with totals per period. Never treat source totals as collectible balances.
do $migration$
declare
 definition text:=pg_get_functiondef('alnoor_private.manager_imported_statements(text,text,integer)'::regprocedure);
 anchor constant text:='''pages'',pages,''rows'',';
begin
 if strpos(definition,anchor)=0 then
  raise exception 'Unexpected manager source report definition';
 end if;
 execute replace(definition,anchor,$replacement$
 'pages',pages,'source_totals',coalesce((
    select jsonb_agg(to_jsonb(t) order by t.period desc) from (
     select left(issue_date,7) as period,count(*) as records,
      sum(case when prior_debt ~ '^[+-]?[0-9]{1,13}([.][0-9]{1,2})?$' then prior_debt::numeric end) as prior_debt,
      sum(case when current_amount ~ '^[+-]?[0-9]{1,13}([.][0-9]{1,2})?$' then current_amount::numeric end) as current_amount,
      sum(case when billed_amount ~ '^[+-]?[0-9]{1,13}([.][0-9]{1,2})?$' then billed_amount::numeric end) as billed_amount
     from statements group by left(issue_date,7)
    ) t
   ),'[]'::jsonb),'rows',$replacement$);
end
$migration$;
