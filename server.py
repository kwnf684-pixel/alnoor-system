"""Al-Noor V44 LOCAL DEVELOPMENT ONLY. Demo credentials; no production authentication."""
from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler
from pathlib import Path
import sqlite3, json, threading, os, datetime, re, socket
from urllib.parse import urlsplit
from outage_workflow import run as run_outage_workflow, ensure as ensure_outage_workflow
from excel_import import run as run_excel_import

ROOT=Path(__file__).resolve().parent
DB=ROOT/'alnoor_v38.sqlite3'
LOCK=threading.RLock()
PORT=int(os.environ.get('ALNOOR_PORT','8765'))

def connect():
    c=sqlite3.connect(DB, timeout=20)
    c.execute('PRAGMA journal_mode=WAL')
    c.execute('PRAGMA busy_timeout=20000')
    c.execute('CREATE TABLE IF NOT EXISTS kv (key TEXT PRIMARY KEY, value TEXT NOT NULL, updated_at TEXT NOT NULL)')
    c.execute('CREATE TABLE IF NOT EXISTS receipts (seq INTEGER PRIMARY KEY AUTOINCREMENT, payment_id TEXT UNIQUE NOT NULL, created_at TEXT NOT NULL)')
    c.execute('CREATE TABLE IF NOT EXISTS cash_requests (request_id TEXT PRIMARY KEY, payment_id TEXT UNIQUE NOT NULL, created_at TEXT NOT NULL)')
    c.execute('CREATE TABLE IF NOT EXISTS tickets (id INTEGER PRIMARY KEY AUTOINCREMENT, phone TEXT NOT NULL, account TEXT NOT NULL, type TEXT NOT NULL, description TEXT NOT NULL, attachment TEXT NOT NULL DEFAULT "", status TEXT NOT NULL DEFAULT "جديد", assignee TEXT NOT NULL DEFAULT "", created_at TEXT NOT NULL, updated_at TEXT NOT NULL)')
    c.execute('CREATE TABLE IF NOT EXISTS migrations (name TEXT PRIMARY KEY, applied_at TEXT NOT NULL)')
    ensure_outage_workflow(c)
    return c

def migrate_v42():
    with LOCK, connect() as c:
        c.execute('BEGIN IMMEDIATE')
        if c.execute('SELECT 1 FROM migrations WHERE name=?',('v42_core_credentials',)).fetchone():return
        row=c.execute('SELECT value FROM kv WHERE key=?',('state',)).fetchone()
        if row:
            state=json.loads(row[0]);users=state.setdefault('loginUsers',{})
            manager=users.get('1000') or {}
            users['1000']={**manager,'name':'المدير المفوض','role':'manager','enabled':True}
            it=users.get('10001') or users.get('2000') or {}
            users['10001']={**it,'name':'مسؤول تقنية المعلومات','role':'it','enabled':True}
            if users.get('2000',{}).get('role')=='it':users.pop('2000',None)
            c.execute('UPDATE kv SET value=?,updated_at=? WHERE key=?',(json.dumps(state,ensure_ascii=False),datetime.datetime.now(datetime.timezone.utc).isoformat(),'state'))
        c.execute('INSERT INTO migrations(name,applied_at) VALUES(?,?)',('v42_core_credentials',datetime.datetime.now(datetime.timezone.utc).isoformat()))

def read(key):
    with LOCK, connect() as c:
        row=c.execute('SELECT value FROM kv WHERE key=?',(key,)).fetchone()
        return row[0] if row else ('{}' if key=='citizens' else '[]' if key in ('posts','branches') else 'null')

def write(key,value):
    obj=json.loads(value)
    if key=='state':
        if not isinstance(obj,dict) or obj.get('version')!=9 or not isinstance(obj.get('subscribers'),list):
            raise ValueError('صيغة بيانات المدققين غير صالحة')
        users=obj.setdefault('loginUsers',{})
        manager=users.get('1000') or {}
        users['1000']={**manager,'name':'المدير المفوض','role':'manager','enabled':True}
        it=users.get('10001') or users.get('2000') or {}
        users['10001']={**it,'name':'مسؤول تقنية المعلومات','role':'it','enabled':True}
        if users.get('2000',{}).get('role')=='it':users.pop('2000',None)
    elif key=='citizens':
        if not isinstance(obj,dict): raise ValueError('صيغة المواطنين غير صالحة')
        staff=json.loads(read('state')) if read('state')!='null' else {}
        valid={str(s.get('account','')).strip() for s in staff.get('subscribers',[]) if isinstance(s,dict)}
        for phone,user in obj.items():
            if not re.fullmatch(r'07\d{9}',phone) or not isinstance(user,dict): raise ValueError('رقم هاتف غير صالح')
            if not isinstance(user.get('accounts',[]),list): raise ValueError('قائمة الحسابات غير صالحة')
            for account in user.get('accounts',[]):
                if str(account.get('number','')).strip() not in valid:
                    raise ValueError('رقم الحساب غير موجود في سجلات المدققين')
    elif key in ('posts','branches'):
        if not isinstance(obj,list) or len(obj)>500:raise ValueError('صيغة القائمة غير صالحة')
        for x in obj:
            if not isinstance(x,dict):raise ValueError('عنصر غير صالح')
            if key=='posts' and (not str(x.get('title','')).strip() or not str(x.get('body','')).strip()):raise ValueError('عنوان ونص المنشور مطلوبان')
            if key=='branches' and (not str(x.get('name','')).strip() or not str(x.get('address','')).strip()):raise ValueError('اسم وعنوان الفرع مطلوبان')
    else: raise ValueError('مفتاح غير صالح')
    with LOCK, connect() as c:
        c.execute('INSERT INTO kv(key,value,updated_at) VALUES(?,?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value,updated_at=excluded.updated_at',
                  (key,json.dumps(obj,ensure_ascii=False),datetime.datetime.now(datetime.timezone.utc).isoformat()))

class Handler(SimpleHTTPRequestHandler):
    def __init__(self,*args,**kwargs): super().__init__(*args,directory=str(ROOT),**kwargs)
    def parse_request(self):
        if not super().parse_request(): return False
        host=self.headers.get('Host','').lower()
        if host not in (f'127.0.0.1:{PORT}',f'localhost:{PORT}'):
            self.send_error(403,'Local access only');return False
        origin=self.headers.get('Origin')
        if origin and origin not in (f'http://127.0.0.1:{PORT}',f'http://localhost:{PORT}'):
            self.send_error(403,'Local origin only');return False
        return True
    def _send(self,status,data):
        b=data.encode('utf-8');self.send_response(status)
        self.send_header('Content-Type','application/json; charset=utf-8')
        self.send_header('Cache-Control','no-store')
        self.send_header('X-Content-Type-Options','nosniff')
        self.send_header('Content-Length',str(len(b)));self.end_headers();self.wfile.write(b)
    def do_GET(self):
        p=urlsplit(self.path).path
        if p in ('/api/state','/api/citizens','/api/posts','/api/branches'):
            try:self._send(200,read(p.rsplit('/',1)[-1]))
            except Exception as e:self._send(500,json.dumps({'error':str(e)},ensure_ascii=False))
        elif p in ('/posts.json','/branches.json'):
            try:self._send(200,read(p[1:-5]))
            except Exception as e:self._send(500,json.dumps({'error':str(e)},ensure_ascii=False))
        elif p=='/api/tickets':
            from urllib.parse import parse_qs
            phone=parse_qs(urlsplit(self.path).query).get('phone',[''])[0]
            with LOCK, connect() as c:
                rows=c.execute('SELECT id,phone,account,type,description,attachment,status,assignee,created_at,updated_at FROM tickets '+('WHERE phone=? ' if phone else '')+'ORDER BY id DESC LIMIT 500',(phone,) if phone else ()).fetchall()
            cols=['id','phone','account','type','description','attachment','status','assignee','created_at','updated_at']
            self._send(200,json.dumps([dict(zip(cols,row)) for row in rows],ensure_ascii=False))
        elif p=='/api/health':self._send(200,json.dumps({'ok':True,'version':'V53','database':DB.name}))
        elif p.startswith('/api/') or p.endswith('.sqlite3') or p.endswith('.sqlite3-wal') or p.endswith('.sqlite3-shm'):
            self._send(404,'{"error":"not found"}')
        else:super().do_GET()
    def do_PUT(self):
        p=urlsplit(self.path).path
        if p not in ('/api/state','/api/citizens','/api/posts','/api/branches'):return self._send(404,'{"error":"not found"}')
        try:
            size=int(self.headers.get('Content-Length','0'))
            if size<2 or size>48*1024*1024:return self._send(413,'{"error":"invalid size"}')
            body=self.rfile.read(size).decode('utf-8')
            write(p.rsplit('/',1)[-1],body)
            self._send(200,'{"ok":true}')
        except (ValueError,json.JSONDecodeError) as e:self._send(400,json.dumps({'error':str(e)},ensure_ascii=False))
        except Exception as e:self._send(500,json.dumps({'error':str(e)},ensure_ascii=False))
    def do_PATCH(self):
        p=urlsplit(self.path).path
        if re.fullmatch(r'/api/users/\d{4,12}/status',p):
            try:
                login=p.split('/')[-2]
                if login in ('1000','10001'):return self._send(403,json.dumps({'error':'الحساب الأساسي محمي'},ensure_ascii=False))
                n=int(self.headers.get('Content-Length','0'))
                if n<2 or n>200:return self._send(400,'{"error":"invalid size"}')
                data=json.loads(self.rfile.read(n))
                if type(data.get('enabled')) is not bool:return self._send(400,'{"error":"invalid enabled"}')
                with LOCK,connect() as c:
                    c.execute('BEGIN IMMEDIATE')
                    row=c.execute("SELECT value FROM kv WHERE key='state'").fetchone()
                    if not row:return self._send(404,'{"error":"missing state"}')
                    state=json.loads(row[0]);user=state.get('loginUsers',{}).get(login)
                    if not user:return self._send(404,'{"error":"unknown user"}')
                    user['enabled']=data['enabled']
                    c.execute("UPDATE kv SET value=?,updated_at=? WHERE key='state'",(json.dumps(state,ensure_ascii=False),datetime.datetime.now(datetime.timezone.utc).isoformat()))
                return self._send(200,json.dumps({'ok':True,'enabled':data['enabled']}))
            except Exception as e:return self._send(500,json.dumps({'error':str(e)},ensure_ascii=False))
        if not re.fullmatch(r'/api/tickets/\d+',p):return self._send(404,'{"error":"not found"}')
        try:
            n=int(self.headers.get('Content-Length','0'))
            if n<2 or n>2000:raise ValueError('حجم غير صالح')
            data=json.loads(self.rfile.read(n));status=data.get('status','')
            if status not in ['جديد','قيد المراجعة','محال للفريق المختص','قيد المعالجة','مكتمل','مغلق']:raise ValueError('حالة غير صالحة')
            with LOCK,connect() as c:
                cur=c.execute('UPDATE tickets SET status=?,assignee=?,updated_at=? WHERE id=?',(status,str(data.get('assignee',''))[:120],datetime.datetime.now(datetime.timezone.utc).isoformat(),int(p.split('/')[-1])))
            self._send(200,json.dumps({'ok':bool(cur.rowcount)}))
        except (ValueError,TypeError,json.JSONDecodeError) as e:self._send(400,json.dumps({'error':str(e)},ensure_ascii=False))
    def do_DELETE(self):
        p=urlsplit(self.path).path
        if not re.fullmatch(r'/api/tickets/\d+',p):return self._send(404,'{"error":"not found"}')
        try:
            n=int(self.headers.get('Content-Length','0'))
            if n<2 or n>512:return self._send(400,'{"error":"invalid size"}')
            data=json.loads(self.rfile.read(n))
            if data.get('managerLogin')!='1000':return self._send(403,json.dumps({'error':'المدير المفوض فقط'},ensure_ascii=False))
            with LOCK,connect() as c:
                row=c.execute("SELECT value FROM kv WHERE key='state'").fetchone()
                users=json.loads(row[0]).get('loginUsers',{}) if row else {}
                manager=users.get('1000',{})
                if manager.get('role')!='manager' or str(manager.get('password',''))!=str(data.get('password','')) or not data.get('password'):
                    return self._send(403,json.dumps({'error':'كلمة مرور المدير غير صحيحة'},ensure_ascii=False))
                cur=c.execute('DELETE FROM tickets WHERE id=?',(int(p.split('/')[-1]),))
            self._send(200,json.dumps({'ok':bool(cur.rowcount)}))
        except (ValueError,TypeError,json.JSONDecodeError) as e:self._send(400,json.dumps({'error':str(e)},ensure_ascii=False))
        except Exception as e:self._send(500,json.dumps({'error':str(e)},ensure_ascii=False))
    def do_POST(self):
        p=urlsplit(self.path).path
        if p=='/api/excel-import':
            try:
                n=int(self.headers.get('Content-Length','0'))
                if n<2 or n>30*1024*1024: return self._send(413,json.dumps({'error':'حجم الملف غير صالح'},ensure_ascii=False))
                data=json.loads(self.rfile.read(n))
                if not isinstance(data,dict):raise ValueError('طلب غير صالح')
                with LOCK, connect() as c:result=run_excel_import(c,data)
                return self._send(200,json.dumps(result,ensure_ascii=False))
            except PermissionError as e:return self._send(403,json.dumps({'error':str(e)},ensure_ascii=False))
            except (ValueError,TypeError,KeyError) as e:return self._send(400,json.dumps({'error':str(e)},ensure_ascii=False))
            except Exception:return self._send(500,json.dumps({'error':'تعذر قراءة أو حفظ الملف؛ تحقق من تنسيق Excel وسلامته'},ensure_ascii=False))
        if p=='/api/outages':
            try:
                n=int(self.headers.get('Content-Length','0'))
                if n<2 or n>100000: return self._send(400,'{"error":"invalid size"}')
                data=json.loads(self.rfile.read(n))
                if not isinstance(data,dict): raise ValueError('طلب غير صالح')
                with LOCK, connect() as c:
                    result=run_outage_workflow(c,data)
                return self._send(200,json.dumps(result,ensure_ascii=False))
            except PermissionError as e:return self._send(403,json.dumps({'error':str(e)},ensure_ascii=False))
            except (ValueError,TypeError,KeyError) as e:return self._send(400,json.dumps({'error':str(e)},ensure_ascii=False))
            except Exception:return self._send(500,json.dumps({'error':'تعذر تحديث بيانات القطوعات'},ensure_ascii=False))
        if p=='/api/tickets':
            try:
                n=int(self.headers.get('Content-Length','0'))
                if n<2 or n>850000:return self._send(413,'{"error":"المرفق كبير"}')
                data=json.loads(self.rfile.read(n));phone=str(data.get('phone',''));account=str(data.get('account','')).strip()
                if not re.fullmatch(r'07\d{9}',phone):raise ValueError('هاتف غير صالح')
                if not (1<=len(str(data.get('description','')).strip())<=3000):raise ValueError('تفاصيل الطلب غير صالحة')
                attachment=str(data.get('attachment',''))
                if attachment and (len(attachment)>700000 or not re.match(r'^data:(image/(png|jpeg|webp)|application/pdf);base64,',attachment)):raise ValueError('مرفق غير صالح')
                citizens=json.loads(read('citizens'));person=citizens.get(phone,{})
                if account not in [str(x.get('number','')) for x in person.get('accounts',[])]:raise ValueError('الحساب غير مرتبط بالمواطن')
                now=datetime.datetime.now(datetime.timezone.utc).isoformat()
                with LOCK,connect() as c:
                    cur=c.execute('INSERT INTO tickets(phone,account,type,description,attachment,created_at,updated_at) VALUES(?,?,?,?,?,?,?)',(phone,account,str(data.get('type',''))[:80],str(data['description']).strip(),attachment,now,now))
                return self._send(200,json.dumps({'ok':True,'id':cur.lastrowid}))
            except (ValueError,KeyError,TypeError,json.JSONDecodeError) as e:return self._send(400,json.dumps({'error':str(e)},ensure_ascii=False))
        if p!='/api/cash':return self._send(405,'{"error":"method not allowed"}')
        try:
            n=int(self.headers.get('Content-Length','0'))
            if n<2 or n>4096:return self._send(413,'{"error":"invalid size"}')
            data=json.loads(self.rfile.read(n))
            with LOCK, connect() as c:
                c.execute('BEGIN IMMEDIATE')
                row=c.execute("SELECT value FROM kv WHERE key='state'").fetchone()
                if not row:raise ValueError('لا توجد بيانات مدققين')
                state=json.loads(row[0]);
                if state.get('importReview',{}).get('financialOperationsBlocked'):raise ValueError('التحصيل متوقف حتى اعتماد بيانات الاستيراد')
                sid=str(data.get('sid',''));login=str(data.get('collectorLogin',''))
                request_id=str(data.get('requestId',''))
                if not re.fullmatch(r'[a-zA-Z0-9_-]{12,100}',request_id):raise ValueError('معرّف عملية التحصيل غير صالح')
                previous=c.execute('SELECT payment_id FROM cash_requests WHERE request_id=?',(request_id,)).fetchone()
                if previous:
                    existing=next((p for p in state.get('payments',[]) if p.get('id')==previous[0]),None)
                    if not existing or existing.get('sid')!=sid or existing.get('collectorLogin')!=login:raise ValueError('معرّف العملية لا يطابق طلب التحصيل')
                    self._send(200,json.dumps({'ok':True,'payment':existing,'replayed':True},ensure_ascii=False));return
                user=state.get('loginUsers',{}).get(login)
                sub=next((x for x in state.get('subscribers',[]) if x.get('id')==sid),None)
                if not user or user.get('role')!='collector' or user.get('enabled') is False or not sub:raise ValueError('جابي أو مشترك غير صالح')
                amount=sum(float(x.get('sourceTotal',float(x.get('current',0))+float(x.get('fees',0)))) for x in state.get('invoices',[]) if x.get('sid')==sid)-sum(float(x.get('amount',0)) for x in state.get('payments',[]) if x.get('sid')==sid)
                amount=round(amount,2)
                if amount<=0:raise ValueError('لا يوجد رصيد مستحق')
                now=datetime.datetime.now(datetime.timezone.utc).isoformat()
                import uuid
                pid=uuid.uuid4().hex
                cur=c.execute('INSERT INTO receipts(payment_id,created_at) VALUES(?,?)',(pid,now))
                receipt=str(cur.lastrowid)
                payment={'id':pid,'sid':sid,'amount':amount,'method':'cash','collector':user.get('name',''),'collectorLogin':login,'receipt':receipt,'date':now}
                c.execute('INSERT INTO cash_requests(request_id,payment_id,created_at) VALUES(?,?,?)',(request_id,pid,now))
                state.setdefault('payments',[]).append(payment)
                state.setdefault('audit',[]).insert(0,{'id':uuid.uuid4().hex,'date':now,'action':'تحصيل نقدي','details':f"{login} | {sub.get('account')} | {amount} | وصل {receipt}"})
                c.execute('UPDATE kv SET value=?,updated_at=? WHERE key=?',(json.dumps(state,ensure_ascii=False),now,'state'))
            self._send(200,json.dumps({'ok':True,'payment':payment},ensure_ascii=False))
        except (ValueError,KeyError,TypeError,json.JSONDecodeError) as e:self._send(400,json.dumps({'error':str(e)},ensure_ascii=False))
        except Exception as e:self._send(500,json.dumps({'error':str(e)},ensure_ascii=False))

class LocalHTTPServer(ThreadingHTTPServer):
    allow_reuse_address=False
    def server_bind(self):
        if hasattr(socket,'SO_EXCLUSIVEADDRUSE'):
            self.socket.setsockopt(socket.SOL_SOCKET,socket.SO_EXCLUSIVEADDRUSE,1)
        super().server_bind()

if __name__=='__main__':
    migrate_v42()
    with connect():pass
    print('Al-Noor V53 local server: http://127.0.0.1:'+str(PORT),flush=True)
    print('SQLite database:',DB,flush=True)
    LocalHTTPServer(('127.0.0.1',PORT),Handler).serve_forever()
