import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {parseMonthlySource,monthlySourceHash} from './portal/monthly-source-intake.js';
const {PGlite}=await import('@electric-sql/pglite').catch(()=>import('../../pg-validation/node_modules/@electric-sql/pglite/dist/index.js'));
const db=new PGlite(),actor='00000000-0000-0000-0000-000000000001',other='00000000-0000-0000-0000-000000000002',citizen='00000000-0000-0000-0000-000000000003',sha='a'.repeat(64);
try{
 await db.exec(`create role anon nologin;create role authenticated nologin;create schema auth;create schema alnoor_private;grant usage on schema auth,alnoor_private to authenticated;create table auth.users(id uuid primary key);insert into auth.users values('${actor}'),('${other}'),('${citizen}');create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;create function alnoor_private.staff_has_role(x text[]) returns boolean language sql stable as $$select auth.uid() in ('${actor}'::uuid,'${other}'::uuid) and 'auditor'=any(x)$$;create table public.test_ledger(account text primary key,balance numeric);insert into public.test_ledger values('00100000001',500);`);
 await db.exec("create table public.alnoor_account_overview(subscription_id bigint primary key,subscription_number text,area text,mahala text);insert into public.alnoor_account_overview values(1,'00100000001','TEST','0');create function alnoor_private.staff_in_scope(x text[],a text,m text) returns boolean language sql stable as $$select a='TEST' and 'auditor'=any(x)$$;");
 await db.exec(await readFile(new URL('./monthly_source_archive.sql',import.meta.url),'utf8'));
 const user=async id=>{await db.exec('reset role');await db.query("select set_config('request.jwt.claim.sub',$1,false)",[id]);await db.exec('set role authenticated');};
 const q=async (sql,args=[])=> (await db.query(sql,args)).rows[0].result;
 const spec=[{sheet:'All',primary:true,headers:[{v:'ت'},{v:'الحساب'},{v:'الحالي'}],headerRow:1,count:3}];
 const cell=v=>v===null?null:{t:typeof v==='number'?'n':'s',v};const rows=[{sheet:'All',row:2,raw:[cell(1),cell('00100000001'),null],fields:{current:null},issues:['incomplete'],notes:[]},{sheet:'All',row:3,raw:[cell(2),cell('00100000001'),cell(0)],fields:{current:0},issues:[],notes:[]},{sheet:'All',row:4,raw:[cell(3),null,null],fields:{current:null},issues:['invalid_account'],notes:[]}];
 await user(actor);assert.equal((await q('select public.alnoor_monthly_source_begin($1,$2::date,$3,$4::jsonb) result',[sha,'2026-10-01','test.xlsx',JSON.stringify(spec)])).sealed,false);
 await assert.rejects(q('select public.alnoor_monthly_source_begin($1,$2::date,$3,$4::jsonb) result',['b'.repeat(64),'2026-10-01','test.xlsx',JSON.stringify([...spec,{sheet:'Query1',primary:false,headers:[{v:'raw'}],headerRow:1,count:1}])]));
 const append=rs=>q('select public.alnoor_monthly_source_append($1,$2::jsonb) result',[sha,JSON.stringify(rs)]);
 await append(rows.slice(0,2));await assert.rejects(q('select public.alnoor_monthly_source_finish($1) result',[sha]));await append(rows.slice(2));await append(rows);
 const summary=await q('select public.alnoor_monthly_source_finish($1) result',[sha]);assert.deepEqual([summary.rows,summary.unique,summary.duplicate_rows,summary.conflicts,summary.unknown],[3,1,1,1,1]);
 await assert.rejects(append([{sheet:'Query1',row:2,raw:[cell('source-only')],fields:null,issues:[],notes:[]}]));
 const page=await q('select public.alnoor_monthly_source_page($1,1) result',[sha]);assert.equal(page.count,3);assert.deepEqual(page.rows.map(r=>r.raw),rows.map(r=>r.raw));assert.equal(page.rows[0].account,'00100000001');assert.equal(page.rows[0].raw[2],null);assert.equal(page.rows[1].raw[2].v,0);
 await assert.rejects(append([{...rows[0],raw:[cell(1),cell('00100000001'),cell(99)]}]));await assert.rejects(q('select public.alnoor_monthly_source_begin($1,$2::date,$3,$4::jsonb) result',[sha,'2026-11-01','test.xlsx',JSON.stringify(spec)]));
 await user(other);assert.deepEqual(await q('select public.alnoor_monthly_source_history() result'),[]);await assert.rejects(q('select public.alnoor_monthly_source_page($1,1) result',[sha]));await user(citizen);await assert.rejects(q('select public.alnoor_monthly_source_history() result'));
 await db.exec('reset role');assert.equal(Number((await db.query('select balance from public.test_ledger')).rows[0].balance),500);assert.equal(Number((await db.query('select count(*) n from alnoor_private.monthly_source_rows')).rows[0].n),3);assert.equal(Number((await db.query('select existing_subscription_id from alnoor_private.monthly_source_accounts')).rows[0].existing_subscription_id),1);assert.equal((await db.query('select duplicate_conflict from alnoor_private.monthly_source_period_accounts')).rows[0].duplicate_conflict,true);
 console.log('PASS: archive database, all source rows, complete sealing, idempotent retry, duplicate conflict, zero/null, immutable row, month isolation, auditor isolation, unchanged ledger.');
 if(process.argv.length>=4){await user(actor);for(const [idx,file] of process.argv.slice(2,4).entries()){
  const bytes=await readFile(file),p=parseMonthlySource(bytes,idx?'2026-11':'2026-10',file.split(/[\\/]/).at(-1)),hash=await monthlySourceHash(p);
  await q('select public.alnoor_monthly_source_begin($1,$2::date,$3,$4::jsonb) result',[hash,p.month+'-01',p.name,JSON.stringify(p.sheets)]);
  for(let i=0;i<p.rows.length;i+=100){const rs=p.rows.slice(i,i+100);const a=await q('select public.alnoor_monthly_source_append($1,$2::jsonb) result',[hash,JSON.stringify(rs)]);assert.equal(a.accepted,rs.length);}
  const sealed=await q('select public.alnoor_monthly_source_finish($1) result',[hash]);assert.equal(sealed.rows,p.summary.rows);assert.equal(sealed.unique,p.summary.unique);assert.equal(sealed.unknown,p.summary.unmatched);assert.equal(sealed.duplicate_rows,p.summary.duplicates);
  const expected=new Map(p.rows.map(r=>[r.sheet+':'+r.row,r.raw]));let checked=0;
  for(let page=1;checked<p.rows.length;page++){const result=await q('select public.alnoor_monthly_source_page($1,$2) result',[hash,page]);assert.equal(result.count,p.rows.length);assert.ok(result.rows.length);for(const r of result.rows){assert.deepEqual(r.raw,expected.get(r.sheet+':'+r.row));expected.delete(r.sheet+':'+r.row);checked++;}}
  assert.equal(expected.size,0);const replay=await q('select public.alnoor_monthly_source_begin($1,$2::date,$3,$4::jsonb) result',[hash,p.month+'-01',p.name,JSON.stringify(p.sheets)]);assert.equal(replay.sealed,true);
  console.log(JSON.stringify({period:p.month,sourceRows:checked,primaryRows:sealed.rows,unique:sealed.unique,replay:'same archive'}));
 }await db.exec('reset role');assert.equal(Number((await db.query('select balance from public.test_ledger')).rows[0].balance),500);}
}finally{await db.close();}
