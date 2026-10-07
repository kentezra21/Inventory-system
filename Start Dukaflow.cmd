@echo off
rem Starts Dukaflow: Docker, the servers and the apps, then opens them.
rem Add -Rebuild to rebuild everything.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\start-dukaflow.ps1" %*
if errorlevel 1 pause
if not errorlevel 1 timeout /t 8
