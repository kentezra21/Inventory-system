@echo off
rem Stops NK Flow. Data is kept.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\stop-nkflow.ps1"
timeout /t 5
