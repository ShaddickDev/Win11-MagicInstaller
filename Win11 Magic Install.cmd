@echo off
title Win11 Magic Install
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0app\make-usb.ps1" %*
