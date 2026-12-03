@echo off
cd /d "%~dp0"
py -3.12 -X utf8 BACKUP_DATABASE.py
pause
