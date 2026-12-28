@echo off
rem Double click to get the guild data from Warcraft Logs. Requires Python 3 (python.org).
cd /d "%~dp0"
where py >nul 2>nul
if %errorlevel%==0 (py -3 wcl_sync.py --wait) else (python wcl_sync.py --wait)
pause
