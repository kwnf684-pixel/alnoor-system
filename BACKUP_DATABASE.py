"""Creates a consistent SQLite snapshot, including committed WAL transactions."""
from pathlib import Path
import sqlite3, datetime
root=Path(__file__).resolve().parent
src=root/'alnoor_v38.sqlite3'
if not src.exists():
    print('لا توجد قاعدة بيانات بعد. شغّل النظام أولاً.')
    raise SystemExit(1)
folder=root/'BACKUPS';folder.mkdir(exist_ok=True)
target=folder/('alnoor_backup_'+datetime.datetime.now().strftime('%Y%m%d_%H%M%S_%f')+'.sqlite3')
with sqlite3.connect(src) as source, sqlite3.connect(target) as dest:
    source.backup(dest)
with sqlite3.connect(target) as check:
    result=check.execute('PRAGMA integrity_check').fetchone()[0]
if result!='ok':
    target.unlink(missing_ok=True)
    raise RuntimeError('فشل فحص سلامة النسخة الاحتياطية')
print('تم إنشاء نسخة احتياطية سليمة:',target)
