"""Auditor-scoped, previewed Excel balance-snapshot import, localhost only."""
import base64, collections, datetime as dt, hashlib, hmac, io, json, math, re, secrets, sqlite3, sys, time, zipfile
from decimal import Decimal, InvalidOperation
from pathlib import Path

ROOT=Path(__file__).resolve().parent
sys.path.insert(0,str(ROOT.parent/'excel-import-libs'))
REGIONS={**{m:'زيونة' for m in ('710','712','714','716','718')},**{m:'الغدير' for m in ('704','706')},**{m:'شارع فلسطين' for m in ('105','506','508','510','720','722','724')}}
ARABIC_DIGITS=str.maketrans('٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹','01234567890123456789')
PENDING={}; MAX_FILE=20*1024*1024

def ensure(c):
    c.execute('CREATE TABLE IF NOT EXISTS excel_imports(id TEXT PRIMARY KEY,actor TEXT NOT NULL,filename TEXT NOT NULL,sha256 TEXT NOT NULL,created_at TEXT NOT NULL,summary TEXT NOT NULL)')
    c.execute('CREATE TABLE IF NOT EXISTS excel_import_records(import_id TEXT NOT NULL,account TEXT NOT NULL,before_json TEXT NOT NULL,after_json TEXT NOT NULL,PRIMARY KEY(import_id,account))')

def text(v):
    if v is None:return ''
    if isinstance(v,float) and v.is_integer():return str(int(v))
    return str(v).strip()

def norm(v):return ' '.join(text(v).replace('ـ','').translate(ARABIC_DIGITS).replace('أ','ا').replace('إ','ا').replace('آ','ا').split())

HEADERS={
    'account':['الحساب','رقم الحساب'], 'name':['الاسم','اسم المشترك','اسم'], 'meter':['المقياس','رقم المقياس','العداد','رقم العداد'], 'category':['الصنف','نوع الاشتراك'],
    'alley':['الزقاق'], 'house':['الدار'], 'subscription':['رقم الاشتراك','الاشتراك'], 'prev':['ق سابقة','القراءة السابقة','القراءة السابقه'], 'prevDate':['ت السابقة','تاريخ القراءة السابقة','تاريخ السابقة'],
    'next':['ق لاحقة','القراءة اللاحقة','القراءة اللاحقه'], 'nextDate':['ت اللاحقة','تاريخ القراءة اللاحقة','تاريخ اللاحقة'], 'duration':['المدة'], 'multiplier':['معامل الضرب'],
    'issue':['ت الاصدار','تاريخ الاصدار','تاريخ الفاتورة','تاريخ القائمة'], 'current':['الحالي','المبلغ الحالي'], 'debt':['الديون','الدين السابق','الذمم السابقة'], 'gross':['الكلي','المبلغ الكلي','الاجمالي','المبلغ قبل التسديد'],
    'paid':['المدفوع','المبلغ المدفوع','مبلغ التسديد','المسدد','التسديد'], 'remaining':['المتبقي','الرصيد المتبقي','المبلغ المتبقي','الباقي'], 'paidDate':['ت التسديد','تاريخ التسديد','تاريخ الدفع'], 'note':['الملاحظات','ملاحظات']}
ALIASES={k:[norm(x) for x in vs] for k,vs in HEADERS.items()}

def header_map(row):
    names=[norm(x) for x in row];result={}
    for key, aliases in ALIASES.items():
        for a in aliases:
            if a in names:result[key]=names.index(a);break
    return result if {'account','name','gross','issue'}<=result.keys() else None

def worksheet_rows(raw):
    if raw.startswith(b'\xd0\xcf\x11\xe0'):
        import xlrd
        b=xlrd.open_workbook(file_contents=raw,on_demand=True)
        try:
            for name in sorted(b.sheet_names(),key=lambda n:n.casefold()!='all'):
                s=b.sheet_by_name(name)
                if s.nrows>100000 or s.ncols>150:continue
                for r in range(min(20,s.nrows)):
                    cols=header_map(s.row_values(r))
                    if cols:
                        converter=lambda v:xlrd.xldate_as_datetime(v,b.datemode).date() if isinstance(v,(float,int)) else v
                        return name,cols,[s.row_values(i) for i in range(r+1,s.nrows)],converter
            raise ValueError('لم يتم العثور على جدول يحتوي على الحساب والاسم والكلي وتاريخ الإصدار')
        finally:b.release_resources()
    if raw.startswith(b'PK'):
        import openpyxl
        with zipfile.ZipFile(io.BytesIO(raw)) as z:
            if len(z.infolist())>2000 or sum(x.file_size for x in z.infolist())>150*1024*1024:raise ValueError('ملف Excel كبير بعد فك الضغط')
        b=openpyxl.load_workbook(io.BytesIO(raw),read_only=True,data_only=True,keep_links=False)
        try:
            for s in sorted(b.worksheets,key=lambda sh:sh.title.casefold()!='all'):
                if (s.max_row or 0)>100000 or (s.max_column or 0)>150:continue
                rows=s.iter_rows(max_col=min(s.max_column or 150,150),values_only=True)
                for index,row in enumerate(rows):
                    if index>=20:break
                    cols=header_map(row)
                    if cols:
                        from openpyxl.utils.datetime import from_excel
                        converter=lambda v:from_excel(v,b.epoch) if isinstance(v,(float,int)) else v
                        return s.title,cols,list(rows),converter
            raise ValueError('لم يتم العثور على جدول البيانات المطلوب')
        finally:b.close()
    raise ValueError('اختر ملف Excel بصيغة XLS أو XLSX')

def date_value(v,converter):
    if v in ('',None):return ''
    try:v=converter(v)
    except (ValueError,OverflowError,TypeError):return ''
    if isinstance(v,dt.datetime):return v.date().isoformat()
    if isinstance(v,dt.date):return v.isoformat()
    s=text(v).translate(ARABIC_DIGITS)
    for f in ('%Y-%m-%d','%d/%m/%Y','%Y/%m/%d','%d-%m-%Y'):
        try:return dt.datetime.strptime(s[:10],f).date().isoformat()
        except ValueError:pass
    return ''

def amount(v):
    if v is None or not text(v):return None
    if isinstance(v,bool):raise ValueError('قيمة غير رقمية')
    s=text(v).translate(ARABIC_DIGITS).replace('٬',',').replace('٫','.').replace(' ','')
    if ',' in s:
        if not re.fullmatch(r'[+-]?\d{1,3}(,\d{3})+(\.\d+)?',s):raise ValueError('قيمة غير رقمية')
        s=s.replace(',','')
    try:d=Decimal(s)
    except InvalidOperation:raise ValueError('قيمة غير رقمية')
    if not d.is_finite() or abs(d)>Decimal('1000000000000') or d!=d.quantize(Decimal('.01')):raise ValueError('قيمة مالية غير صالحة')
    return int(d) if d==int(d) else float(d)

def num(v,default=None):
    try:r=amount(v);return default if r is None else r
    except ValueError:return default

def authorize(state,body):
    login=str(body.get('login',''));u=state.get('loginUsers',{}).get(login,{})
    p=body.get('password');a=state.get('auditors',{}).get(u.get('scope'),{})
    if u.get('role')!='auditor' or u.get('enabled') is False or not a or a.get('enabled') is False or not isinstance(p,str) or not p or not hmac.compare_digest(p.encode(),str(u.get('password','')).encode()):raise PermissionError('رفع Excel متاح للمدقق الفعّال فقط')
    scope=set(a.get('scopeKeys') if isinstance(a.get('scopeKeys'),list) else [str(a.get('area',''))+':'+str(m) for m in a.get('mahalas',[])])
    if not scope:raise PermissionError('لم يتم تكليف المدقق بمحلات بعد')
    return login,scope

def plan_import(state,scope,raw,blank_zero):
    sheet,cols,rows,converter=worksheet_rows(raw)
    allsubs={str(s.get('account','')):s for s in state.get('subscribers',[])}
    inv_by=collections.defaultdict(list);pay_by=collections.defaultdict(list);read_by=collections.defaultdict(list)
    for i in state.get('invoices',[]):inv_by[str(i.get('sid'))].append(i)
    for p in state.get('payments',[]):pay_by[str(p.get('sid'))].append(p)
    for r in state.get('readings',[]):read_by[str(r.get('sid'))].append(r)
    def value(row,k):return row[cols[k]] if k in cols and cols[k]<len(row) else None
    complete=[r for r in rows if text(value(r,'name')) and text(value(r,'account'))];freq=collections.Counter(text(value(r,'account')).translate(ARABIC_DIGITS) for r in complete)
    seen_unnamed=set()
    stats=collections.Counter(totalRows=len(rows));plans=[];issues=[];now=dt.datetime.now(dt.timezone(dt.timedelta(hours=3))).date().isoformat()
    for r in rows:
        account=text(value(r,'account')).translate(ARABIC_DIGITS);name=text(value(r,'name'))
        if not account:
            stats['empty']+=1;continue
        old=allsubs.get(account);mahala=str(old.get('mahala')) if old else account[1:4];area=str(old.get('area')) if old else REGIONS.get(mahala,'')
        if f'{area}:{mahala}' not in scope:stats['outside']+=1;continue
        def skip(kind,message):
            stats[kind]+=1
            if len(issues)<30:issues.append({'account':account,'reason':message})
        if not re.fullmatch(r'\d{11}',account):skip('invalid','رقم الحساب يجب أن يكون 11 رقماً');continue
        if not name:
            if account in freq or account in seen_unnamed:
                stats['duplicateEmpty']+=1;continue
            seen_unnamed.add(account)
            if not any(text(value(r,k)) for k in cols if k!='account'):
                if old:
                    stats['duplicateEmpty']+=1;continue
                sid='S'+account
                subscriber=dict(id=sid,account=account,name='لا توجد بيانات',area=area,mahala=mahala,meter='',category='',subscription='',alley='',house='',noData=True)
                plans.append(dict(account=account,sid=sid,subscriber=subscriber,invoice=None,payment=None,readings=[],new=True))
                stats['new']+=1;stats['noData']+=1;continue
            name=str(old.get('name') or 'لا توجد بيانات') if old else 'لا توجد بيانات'
        if freq[account]>1:skip('invalid','رقم حساب مكرر في الملف');continue
        sid=str(old['id']) if old else 'S'+account
        previous=inv_by[sid];payments=pay_by[sid]
        if any('sourceTotal' not in i for i in previous) or any(p.get('method')!='imported' for p in payments):skip('conflict','توجد فواتير أو دفعات صادرة من النظام؛ تحتاج مطابقة مالية');continue
        if len(previous)>1:skip('conflict','توجد أكثر من قائمة رصيد مستوردة للحساب');continue
        issue=date_value(value(r,'issue'),converter)
        if not issue or issue>now:skip('invalid','تاريخ إصدار غير صالح');continue
        if previous and str(previous[0].get('date',''))[:10]>issue:skip('conflict','الملف أقدم من آخر قائمة مستوردة');continue
        try:gross=amount(value(r,'gross'))
        except ValueError:skip('invalid','قيمة الكلي غير رقمية');continue
        if gross is None:skip('invalid','قيمة الكلي غير موجودة');continue
        raw_paid=value(r,'paid');raw_remaining=value(r,'remaining');paid=None;remaining=None
        try:paid=amount(raw_paid)
        except ValueError:pass
        try:remaining=amount(raw_remaining)
        except ValueError:skip('ambiguous','المتبقي غير رقمي');continue
        if remaining is not None:
            expected=round(gross-remaining,2)
            if paid is not None and abs(paid-expected)>.005:skip('conflict','الكلي ناقص المدفوع لا يساوي المتبقي');continue
            paid=expected
        if paid is None:
            if text(raw_paid):skip('ambiguous','خانة التسديد نصية ولا يوجد متبقٍ رقمي');continue
            if not blank_zero:skip('ambiguous','التسديد فارغ؛ لم تعتمد اعتبار الفراغ صفراً');continue
            if payments and previous and previous[0].get('date')==issue and sum(float(p.get('amount',0)) for p in payments)>0:skip('conflict','لا يمكن استبدال تسديد رقمي سابق بخانة فارغة');continue
            paid=0
        if paid<0:skip('invalid','المبلغ المدفوع سالب');continue
        remaining=round(gross-paid,2)
        existing=dict(old or {});existing.pop('noData',None);existing.update(id=sid,account=account,name=name,area=area,mahala=mahala)
        for key in ('meter','category','subscription','alley','house'):
            incoming=text(value(r,key));existing[key]=incoming or existing.get(key,'')
        prev=num(value(r,'prev'));nxt=num(value(r,'next'));prev_date=date_value(value(r,'prevDate'),converter);next_date=date_value(value(r,'nextDate'),converter);mult=num(value(r,'multiplier'),1)
        current=num(value(r,'current'),0);debt=num(value(r,'debt'),0);paid_date=date_value(value(r,'paidDate'),converter)
        if paid_date and paid_date>now:skip('invalid','تاريخ تسديد مستقبلي');continue
        invoice=dict(id=previous[0]['id'] if previous else 'I'+account,sid=sid,invoiceNo='XLS-'+account,date=issue,prev=prev,next=nxt if next_date else None,units=(nxt-prev)*mult if prev is not None and nxt is not None and next_date and nxt>=prev else None,current=current,fees=0,priorDebt=debt,sourceTotal=gross,sourcePaid=paid,sourceRemaining=remaining,sourceDifference=round(gross-current-debt,2),sourcePreviousDate=prev_date,sourceLaterDate=next_date,sourceLaterRaw=nxt,sourceDuration=num(value(r,'duration'),0),sourceMultiplier=mult,sourceSettlement=text(raw_paid),sourceSettlementDate=paid_date,sourceSettlementDateRaw=text(value(r,'paidDate')),sourceNote=text(value(r,'note')))
        # A new monthly statement includes the earlier balance instead of adding it again.
        # Retain the earliest documented date of a carried balance, if the previous snapshot supports it.
        carried=max(0,min(gross,debt));old_due=max(0,previous[0].get('sourceTotal',0)-sum(float(p.get('amount',0)) for p in payments)) if previous else 0
        invoice['sourcePriorAmount']=carried
        invoice['sourceDebtDate']=(str(previous[0].get('sourceDebtDate') or previous[0].get('date') or issue)[:10] if previous and old_due>0 and carried>0 else issue)
        observed=next((p.get('date') for p in payments if p.get('sourceIssue')==issue and p.get('amount')==paid and p.get('dateKind')=='snapshot'),now)
        payment=dict(id='XLS-P-'+account+'-'+issue,sid=sid,amount=paid,method='imported',date=paid_date or observed or now,dateKind='actual' if paid_date else 'snapshot',receipt='',sourceIssue=issue) if paid>0 else None
        readings=[{'id':'XLS-R-'+account+'-'+d,'sid':sid,'value':v,'date':d,'at':d+'T00:00:00','opening':False,'approvedBy':'استيراد Excel','approvedById':''} for d,v in ((prev_date,prev),(next_date,nxt)) if d and v is not None and v>=0]
        if len(readings)==2 and readings[0]['date']==readings[1]['date'] and readings[0]['value']!=readings[1]['value']:skip('conflict','قراءتان مختلفتان في التاريخ نفسه');continue
        if any(oldr.get('approvedBy')!='استيراد Excel' and str(oldr.get('date',''))[:10]==rd['date'] and oldr.get('value')!=rd['value'] for oldr in read_by[sid] for rd in readings):skip('conflict','قراءة مدقق معتمدة تختلف عن الملف في التاريخ نفسه');continue
        plans.append(dict(account=account,sid=sid,subscriber=existing,invoice=invoice,payment=payment,readings=readings,new=not old))
        stats['new' if not old else 'updated']+=1
    stats['ready']=len(plans)
    financial=[p['invoice'] for p in plans if p['invoice'] is not None]
    summary=dict(stats, gross=round(sum(i['sourceTotal'] for i in financial),2),paid=round(sum(i['sourcePaid'] for i in financial),2),remaining=round(sum(i['sourceRemaining'] for i in financial),2),sheet=sheet)
    preview=[dict(account=p['account'],name=p['subscriber']['name'],mahala=p['subscriber']['mahala'],gross=p['invoice']['sourceTotal'] if p['invoice'] else None,paid=p['invoice']['sourcePaid'] if p['invoice'] else None,remaining=p['invoice']['sourceRemaining'] if p['invoice'] else None,issue=p['invoice']['date'] if p['invoice'] else '',new=p['new'],noData=p['invoice'] is None) for p in plans[:30]]
    return plans,summary,preview,issues

def backup(c):
    folder=ROOT.parent/(ROOT.name+'-backup');folder.mkdir(exist_ok=True)
    target=folder/('before_excel_'+dt.datetime.now().strftime('%Y%m%d_%H%M%S_%f')+'.sqlite3')
    with sqlite3.connect(target) as dest:c.backup(dest)
    with sqlite3.connect(target) as check:
        if check.execute('PRAGMA integrity_check').fetchone()[0]!='ok':raise RuntimeError('فشل التحقق من النسخة الاحتياطية')
    return target.name

def run(c,body):
    ensure(c);row=c.execute("SELECT value,updated_at FROM kv WHERE key='state'").fetchone()
    if not row:raise ValueError('لا توجد بيانات النظام')
    state=json.loads(row[0]);login,scope=authorize(state,body);action=body.get('action')
    if action=='history':
        return {'history':[dict(filename=r[0],date=r[1],summary=json.loads(r[2])) for r in c.execute('SELECT filename,created_at,summary FROM excel_imports WHERE actor=? ORDER BY created_at DESC LIMIT 20',(login,))]}
    for token,p in list(PENDING.items()):
        if time.monotonic()-p['created']>900:PENDING.pop(token,None)
    if action=='preview':
        encoded=body.get('file');filename=Path(str(body.get('filename','Excel'))).name[:150]
        if not isinstance(encoded,str) or len(encoded)>MAX_FILE*4//3+8:raise ValueError('حجم الملف أكبر من 20 ميغابايت')
        try:raw=base64.b64decode(encoded,validate=True)
        except (ValueError,TypeError):raise ValueError('الملف غير صالح')
        if len(raw)>MAX_FILE:raise ValueError('حجم الملف أكبر من 20 ميغابايت')
        plans,summary,preview,issues=plan_import(state,scope,raw,body.get('blankZero') is True)
        for k,p in list(PENDING.items()):
            if p['login']==login:PENDING.pop(k,None)
        if len(PENDING)>=8:PENDING.pop(next(iter(PENDING)))
        token=secrets.token_urlsafe(24);PENDING[token]=dict(login=login,scope=scope,revision=row[1],created=time.monotonic(),plans=plans,summary=summary,filename=filename,sha=hashlib.sha256(raw).hexdigest())
        return dict(token=token,summary=summary,rows=preview,issues=issues)
    if action!='commit':raise ValueError('إجراء غير صالح')
    token=str(body.get('token',''));p=PENDING.get(token)
    if not p or p['login']!=login or p['scope']!=scope:raise ValueError('انتهت المعاينة أو تغير التكليف؛ عاين الملف مجدداً')
    if p['revision']!=row[1]:raise ValueError('تغيرت قاعدة البيانات منذ المعاينة؛ عاين الملف مجدداً')
    plans=p['plans'];summary=p['summary']
    if not plans:raise ValueError('لا توجد سجلات صالحة للاعتماد')
    backup_name=backup(c);now=dt.datetime.now(dt.timezone.utc).isoformat();import_id=secrets.token_hex(16)
    ids={x['sid'] for x in plans};oldsubs={str(s['id']):s for s in state['subscribers']};oldinv=collections.defaultdict(list);oldpay=collections.defaultdict(list);oldread=collections.defaultdict(list)
    for i in state.get('invoices',[]):
        if str(i.get('sid')) in ids:oldinv[str(i['sid'])].append(i)
    for i in state.get('payments',[]):
        if str(i.get('sid')) in ids:oldpay[str(i['sid'])].append(i)
    for i in state.get('readings',[]):
        if str(i.get('sid')) in ids:oldread[str(i['sid'])].append(i)
    state['subscribers']=[s for s in state['subscribers'] if str(s['id']) not in ids]+[x['subscriber'] for x in plans]
    financial_ids={x['sid'] for x in plans if x['invoice'] is not None}
    state['invoices']=[i for i in state.get('invoices',[]) if str(i['sid']) not in financial_ids]+[x['invoice'] for x in plans if x['invoice'] is not None]
    state['payments']=[i for i in state.get('payments',[]) if str(i['sid']) not in financial_ids]+[x['payment'] for x in plans if x['payment']]
    updates={(rd['sid'],rd['date']):rd for x in plans for rd in x['readings']}
    readings=state['readings']=[r for r in state.get('readings',[]) if not (r.get('approvedBy')=='استيراد Excel' and (str(r.get('sid')),str(r.get('date',''))[:10]) in updates and r.get('value')!=updates[(str(r.get('sid')),str(r.get('date',''))[:10])]['value'])];existing={(str(r.get('sid')),str(r.get('date',''))[:10],r.get('value')) for r in readings}
    for x in plans:
        for rd in x['readings']:
            key=(rd['sid'],rd['date'],rd['value'])
            if key not in existing:readings.append(rd);existing.add(key)
    state.setdefault('audit',[]).insert(0,dict(id=import_id,date=now,action='تحديث Excel',details=f'{login} — {summary["ready"]} حساب، نسخة احتياطية {backup_name}'))
    summary={**summary,'backup':backup_name}
    c.execute('BEGIN IMMEDIATE')
    c.execute('INSERT INTO excel_imports VALUES(?,?,?,?,?,?)',(import_id,login,p['filename'],p['sha'],now,json.dumps(summary,ensure_ascii=False)))
    for x in plans:
        sid=x['sid'];before=dict(subscriber=oldsubs.get(sid),invoices=oldinv[sid],payments=oldpay[sid],readings=oldread[sid]);c.execute('INSERT INTO excel_import_records VALUES(?,?,?,?)',(import_id,x['account'],json.dumps(before,ensure_ascii=False),json.dumps(x,ensure_ascii=False)))
    c.execute("UPDATE kv SET value=?,updated_at=? WHERE key='state'",(json.dumps(state,ensure_ascii=False,separators=(',',':')),now))
    PENDING.pop(token,None)
    return dict(ok=True,summary=summary)
