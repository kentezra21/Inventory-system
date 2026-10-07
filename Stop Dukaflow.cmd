@echo off
rem Stops Dukaflow. Data is kept.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\stop-dukaflow.ps1"
timeout /t 5
