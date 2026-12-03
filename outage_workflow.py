"""Local debt referral workflow, independent of the financial ledger."""
import datetime as dt
import hmac
import json
import calendar
from collections import defaultdict

TZ = dt.timezone(dt.timedelta(hours=3))
STATES = {'pending', 'cut', 'paid_reported'}

def ensure(c):
    c.execute('''CREATE TABLE IF NOT EXISTS outage_tasks (
        sid TEXT PRIMARY KEY, officer TEXT NOT NULL, assigned_by TEXT NOT NULL,
        status TEXT NOT NULL, assigned_at TEXT NOT NULL, updated_at TEXT NOT NULL)''')
    c.execute('''CREATE TABLE IF NOT EXISTS outage_events (
        id INTEGER PRIMARY KEY AUTOINCREMENT, sid TEXT NOT NULL, actor TEXT NOT NULL,
        officer TEXT NOT NULL, action TEXT NOT NULL, at TEXT NOT NULL)''')

def local_date():
    return dt.datetime.now(TZ).date()

def aged_debts(data, subs, visible, body, today):
    """Date unpaid amounts using documented invoices; allocate recorded payments oldest-first."""
    current_day=today
    try:
        as_of=dt.date.fromisoformat(body['asOf']) if body.get('asOf') else today
        from_date=dt.date.fromisoformat(body['fromDate']) if body.get('fromDate') else None
    except (TypeError,ValueError):raise ValueError('التاريخ غير صالح')
    if as_of>current_day:raise ValueError('تاريخ الاحتساب لا يمكن أن يكون بعد اليوم')
    if from_date and from_date>as_of:raise ValueError('تاريخ البداية يجب أن يسبق تاريخ الاحتساب أو يساويه')
    today=as_of
    first=today.replace(day=1); invoices=defaultdict(list); credits=defaultdict(float); paid=defaultdict(float)
    for i in data.get('invoices', []):
        sid=str(i.get('sid','')); amount=float(i.get('sourceTotal',(i.get('current') or 0)+(i.get('fees') or 0)) or 0)
        try:day=dt.date.fromisoformat(str(i.get('date',''))[:10])
        except (TypeError,ValueError):day=None
        if day and day>as_of or not day and as_of<current_day:continue
        if amount<0:credits[sid]+=-amount;continue
        if amount==0:continue
        carried=max(0,min(amount,float(i.get('sourcePriorAmount') or 0)))
        if carried>0:
            try:debt_day=dt.date.fromisoformat(str(i.get('sourceDebtDate',''))[:10])
            except (TypeError,ValueError):debt_day=day
            invoices[sid].append((debt_day,carried,True,True))
            if amount>carried:invoices[sid].append((day,amount-carried,False,False))
        else:invoices[sid].append((day,amount,('sourceTotal' in i and float(i.get('priorDebt') or 0)>0),False))
    for p in data.get('payments',[]):
        try: day=dt.date.fromisoformat(str(p.get('date',''))[:10])
        except (ValueError,TypeError):day=None
        if day and day>as_of or not day and as_of<current_day:continue
        paid[str(p.get('sid',''))]+=float(p.get('amount') or 0)
    q=str(body.get('query','')).strip().casefold();area=str(body.get('area',''));mahala=str(body.get('mahala',''))
    try:minimum=max(0,int(body.get('minDays',0)));page=max(1,int(body.get('page',1)))
    except (TypeError,ValueError):minimum=0;page=1
    rows=[];areas=set()
    for sid,s in subs.items():
        if not visible(s):continue
        pool=max(0,paid[sid]+credits[sid]);oldest=None;old_due=0;total=0;unknown=False
        for day,amt,carried,force_prior in sorted(invoices[sid],key=lambda x:(x[0] or dt.date.max,not x[3])):
            used=min(amt,pool);pool-=used;remaining=amt-used;total+=remaining
            if remaining>0 and day and (day<first or force_prior):
                old_due+=remaining;oldest=day if oldest is None else min(oldest,day);unknown=unknown or carried
        if not oldest or old_due<=0:continue
        if from_date and oldest<from_date:continue
        delta=(today-oldest).days
        if delta<minimum:continue
        areas.add((str(s.get('area','')),str(s.get('mahala',''))))
        if area and area!=str(s.get('area','')) or mahala and mahala!=str(s.get('mahala','')):continue
        if q and not any(q in str(s.get(k,'')).casefold() for k in ('name','account','meter')):continue
        months=(today.year-oldest.year)*12+today.month-oldest.month
        def month_start(n):
            y=oldest.year+(oldest.month-1+n)//12;m=(oldest.month-1+n)%12+1
            return dt.date(y,m,min(oldest.day,calendar.monthrange(y,m)[1]))
        if month_start(months)>today:months-=1
        rows.append(dict(sid=sid,name=s.get('name',''),account=s.get('account',''),meter=s.get('meter',''),area=s.get('area',''),mahala=s.get('mahala',''),oldest=oldest.isoformat(),today=today.isoformat(),days=delta,months=months,remainderDays=(today-month_start(months)).days,previousDue=round(old_due,2),balance=round(total,2),originUnknown=unknown))
    rows.sort(key=lambda x:(x['oldest'],x['area'],x['mahala'],x['account']));count=len(rows);limit=100;pages=max(1,(count+limit-1)//limit);page=min(page,pages)
    return dict(day=today.isoformat(),currentDay=current_day.isoformat(),count=count,total=round(sum(r['previousDue'] for r in rows),2),oldest=rows[0]['oldest'] if rows else '',unknown=sum(r['originUnknown'] for r in rows),areas=[list(x) for x in sorted(areas)],rows=rows[(page-1)*limit:page*limit],page=page,pages=pages)

def run(c, body):
    ensure(c)
    row = c.execute("SELECT value FROM kv WHERE key='state'").fetchone()
    if not row: raise ValueError('لا توجد قاعدة بيانات')
    data = json.loads(row[0]); users = data.get('loginUsers', {})
    login = str(body.get('login', '')); user = users.get(login, {})
    password = body.get('password')
    if not isinstance(password, str) or not password or not hmac.compare_digest(password.encode(), str(user.get('password', '')).encode()) or user.get('enabled') is False:
        raise PermissionError('الحساب غير مصرح')
    role = user.get('role')
    if role not in ('manager', 'director', 'outages'): raise PermissionError('الحساب لا يملك صلاحية متابعة القطوعات')
    today = local_date(); first = today.replace(day=1); last = first - dt.timedelta(days=1); previous = last.strftime('%Y-%m')
    now = dt.datetime.now(TZ).isoformat(timespec='seconds')
    subs = {str(s['id']): s for s in data.get('subscribers', [])}
    scope = data.get('assignments', {}).get(user.get('scope'), {})
    scope_keys = set(scope.get('scopeKeys') if isinstance(scope.get('scopeKeys'), list) else [str(scope.get('area', ''))+':'+str(m) for m in scope.get('mahalas', [])])
    def visible(s):
        return role != 'director' or f"{s.get('area')}:{s.get('mahala')}" in scope_keys
    if body.get('action')=='aged':
        if role not in ('manager','director'):raise PermissionError('عرض أعمار الديون للمدير فقط')
        return aged_debts(data,subs,visible,body,today)
    totals = defaultdict(int); prior = defaultdict(int); prior_month = defaultdict(int); paid = defaultdict(int)
    for i in data.get('invoices', []):
        sid = str(i.get('sid')); amount = i.get('sourceTotal', (i.get('current') or 0)+(i.get('fees') or 0)); amount = float(amount or 0); date = str(i.get('date', ''))[:10]
        totals[sid] += amount
        if date and date <= last.isoformat(): prior[sid] += amount
        elif date and date <= today.isoformat():prior[sid]+=max(0,min(amount,float(i.get('sourcePriorAmount') or 0)))
        if date.startswith(previous): prior_month[sid] += amount
    for p in data.get('payments', []):
        paid[str(p.get('sid'))] += float(p.get('amount') or 0)
    due = lambda sid: max(0, totals[sid]-paid[sid])
    previous_due = lambda sid: min(due(sid), max(0, prior[sid]-paid[sid]))
    month_due = lambda sid: min(previous_due(sid), max(0, prior_month[sid]-max(0,paid[sid]-(prior[sid]-prior_month[sid]))))
    all_tasks = {r[0]: dict(zip(('sid','officer','assigned_by','status','assigned_at','updated_at'),r)) for r in c.execute('SELECT sid,officer,assigned_by,status,assigned_at,updated_at FROM outage_tasks')}
    tasks = {sid:task for sid,task in all_tasks.items() if task['status']!='returned'}
    action = body.get('action','list')
    if action == 'assign':
        if role not in ('manager','director'):raise PermissionError('الإحالة للمدير فقط')
        officer = str(body.get('officer','')); u = users.get(officer,{})
        if u.get('role') != 'outages' or u.get('enabled') is False: raise ValueError('اختر مسؤول قطوعات فعالاً')
        ids = body.get('ids'); mode = body.get('mode','prior')
        if not isinstance(ids,list) or not 1 <= len(ids) <= 500 or any(not isinstance(x,str) for x in ids): raise ValueError('حدد من 1 إلى 500 حساب')
        ids = list(dict.fromkeys(ids)); changed = 0
        for sid in ids:
            if sid not in subs or not visible(subs[sid]): raise PermissionError('الحساب خارج المحلات المخولة')
            if due(sid)<=0 or (mode=='prior' and previous_due(sid)<=0) or (mode=='month' and month_due(sid)<=0): raise ValueError('تغير الرصيد؛ حدّث القائمة أولاً')
            old=tasks.get(sid)
            if old and old['officer']==officer: continue
            if old: raise ValueError('أحد الحسابات محال مسبقاً؛ اختر حسابات غير محالة')
        for sid in ids:
            if sid in tasks: continue
            c.execute('INSERT INTO outage_tasks VALUES(?,?,?,?,?,?) ON CONFLICT(sid) DO UPDATE SET officer=excluded.officer,assigned_by=excluded.assigned_by,status=excluded.status,assigned_at=excluded.assigned_at,updated_at=excluded.updated_at',(sid,officer,login,'pending',now,now))
            c.execute('INSERT INTO outage_events(sid,actor,officer,action,at) VALUES(?,?,?,?,?)',(sid,login,officer,'assigned',now)); changed+=1
        return {'ok':True,'changed':changed}
    if action == 'return':
        if role not in ('manager','director'):raise PermissionError('الاسترجاع للمدير فقط')
        ids=body.get('ids')
        if not isinstance(ids,list) or not 1<=len(ids)<=500 or any(not isinstance(x,str) for x in ids):raise ValueError('حدد من 1 إلى 500 حساب محال')
        ids=list(dict.fromkeys(ids))
        for sid in ids:
            if sid not in subs or not visible(subs[sid]):raise PermissionError('الحساب خارج المحلات المخولة')
            if sid not in tasks:raise ValueError('أحد الحسابات غير محال حالياً؛ حدّث القائمة')
        for sid in ids:
            task=tasks[sid]
            c.execute("UPDATE outage_tasks SET status='returned',updated_at=? WHERE sid=?",(now,sid))
            c.execute('INSERT INTO outage_events(sid,actor,officer,action,at) VALUES(?,?,?,?,?)',(sid,login,task['officer'],'returned',now))
        return {'ok':True,'changed':len(ids)}
    if action == 'status':
        sid = str(body.get('sid','')); task = tasks.get(sid); status = body.get('status')
        if status not in STATES: raise ValueError('الحالة غير صالحة')
        if not task or sid not in subs or not visible(subs[sid]) or (role=='outages' and task['officer']!=login): raise PermissionError('الحساب غير محال إليك أو خارج الصلاحية')
        if status=='cut' and (due(sid)<=0 or task['status']=='paid_reported'):raise ValueError('لا يمكن القطع بعد الإبلاغ عن الدفع أو تسوية الرصيد')
        if task['status']!=status:
            c.execute('UPDATE outage_tasks SET status=?,updated_at=? WHERE sid=?',(status,now,sid))
            c.execute('INSERT INTO outage_events(sid,actor,officer,action,at) VALUES(?,?,?,?,?)',(sid,login,task['officer'],status,now))
        return {'ok':True}
    if action!='list':raise ValueError('إجراء غير معروف')
    mode = body.get('mode','prior'); query = str(body.get('query','')).strip().casefold(); area = str(body.get('area','')); mahala = str(body.get('mahala','')); status = str(body.get('filterStatus','all'))
    if mode not in ('all','prior','month','assigned','returned'):raise ValueError('الفترة غير صالحة')
    try: page=max(1,int(body.get('page',1)))
    except (TypeError,ValueError):page=1
    rows=[]; filters=set()
    for sid,s in subs.items():
        if not visible(s):continue
        task=all_tasks.get(sid) if mode=='returned' else tasks.get(sid)
        if mode=='returned' and (not task or task['status']!='returned'):continue
        if role=='outages' and (not task or task['officer']!=login):continue
        if mode=='assigned' and not task:continue
        if role!='outages' and mode not in ('assigned','returned') and (due(sid)<=0 or (mode=='prior' and previous_due(sid)<=0) or (mode=='month' and month_due(sid)<=0)):continue
        filters.add((str(s.get('area','')),str(s.get('mahala',''))))
        if area and area!=str(s.get('area','')) or mahala and mahala!=str(s.get('mahala','')):continue
        if query and not any(query in str(s.get(k,'')).casefold() for k in ('name','account','meter')):continue
        effective='returned' if mode=='returned' else 'paid_confirmed' if task and due(sid)<=0 else task['status'] if task else 'unassigned'
        if status=='paid' and effective not in ('paid_reported','paid_confirmed'):continue
        if status not in ('all','paid') and status!=effective:continue
        rows.append(dict(sid=sid,name=s.get('name',''),account=s.get('account',''),meter=s.get('meter',''),area=s.get('area',''),mahala=s.get('mahala',''),balance=due(sid),previousBalance=previous_due(sid),monthBalance=month_due(sid),status=effective,officer=task['officer'] if task else '',officerName=users.get(task['officer'],{}).get('name','') if task else '',updated=task['updated_at'] if task else '',assigned=task['assigned_at'] if task else ''))
    rows.sort(key=lambda x:(x['area'],x['mahala'],x['account']))
    limit=100; count=len(rows); page=min(page,max(1,(count+limit-1)//limit)); officers=[dict(id=k,name=u.get('name','')) for k,u in users.items() if u.get('role')=='outages' and u.get('enabled') is not False] if role!='outages' else []
    row_ids={x['sid'] for x in rows}; today_events=defaultdict(set)
    for sid,action in c.execute('SELECT sid,action FROM outage_events WHERE substr(at,1,10)=?',(today.isoformat(),)):
        if sid in row_ids:today_events[action].add(sid)
    return dict(day=today.isoformat(),previousMonth=previous,updated=now,rows=rows[(page-1)*limit:page*limit],count=count,total=sum(x['balance'] for x in rows),previousTotal=sum(x['previousBalance'] for x in rows),monthTotal=sum(x['monthBalance'] for x in rows),page=page,pages=max(1,(count+limit-1)//limit),officers=officers,areas=[list(x) for x in sorted(filters)],todayUpdates=sum(1 for x in rows if x['updated'].startswith(today.isoformat())),todayAssigned=len(today_events['assigned']),todayCut=len(today_events['cut']),todayPaid=len(today_events['paid_reported']),todayReturned=len(today_events['returned']))
