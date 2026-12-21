@echo off
rem Win11 Custom: the one app for everything in this folder (build the USB stick, your apps, repair, ...).
title Win11 Custom
powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-ChildItem -LiteralPath '%~dp0' -Recurse -File | Unblock-File"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0app\make-usb.ps1" %*
