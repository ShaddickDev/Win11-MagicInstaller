@echo off
rem Win11 Custom: run this on the PC Windows is going on, before you build the stick somewhere else.
rem It changes nothing; it saves pc-check.json (drives, drivers needed, Secure Boot) for the builder.
title Win11 Custom - check this PC
powershell -NoProfile -ExecutionPolicy Bypass -Command "Unblock-File -LiteralPath '%~dp0app\check-pc.ps1'" 2>nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0app\check-pc.ps1"
