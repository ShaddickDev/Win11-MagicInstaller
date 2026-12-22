@echo off
rem Re-runs the first sign-in setup (apps, Edge removal, themes, tiling desktop) on an installed PC.
net session >nul 2>&1 || (powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs" & exit /b)
set S=C:\Windows\Setup\Scripts
set F=C:\Windows\Setup\Files
mkdir "%S%" "%F%\komorebi" "%F%\whkd" "%F%\yasb" 2>nul
rem Every script, the same ones a quick update copies (Apply-Update.ps1). profile.json stays the one this PC was set up with.
for %%f in ("%~dp0source\*.ps1" "%~dp0source\*.cs" "%~dp0source\*.json" "%~dp0source\menu.txt") do if /i not "%%~nxf"=="Setup-YubiKey.ps1" if /i not "%%~nxf"=="profile.json" copy /y "%%f" "%S%\" >nul
if exist "%~dp0bin\win11-magic-wm.exe" (
    taskkill /f /im "Win11 Magic Install WM.exe" >nul 2>&1
    copy /y "%~dp0bin\win11-magic-wm.exe" "%S%\Win11 Magic Install WM.exe" >nul
)
copy /y "%~dp0source\Setup-YubiKey.ps1" "%F%\Setup-YubiKey.ps1" >nul
copy /y "%~dp0source\config\komorebi\komorebi.json" "%F%\komorebi\" >nul
copy /y "%~dp0source\config\whkd\whkdrc" "%F%\whkd\" >nul
copy /y "%~dp0source\config\yasb\config.yaml" "%F%\yasb\" >nul
copy /y "%~dp0source\config\yasb\styles.css" "%F%\yasb\" >nul
xcopy /e /i /y /q "%~dp0source\config\yasb\layouts" "%F%\yasb\layouts" >nul
if exist "%~dp0..\Apps\" ( mkdir "C:\Windows\Setup\Apps" 2>nul & xcopy /e /y /q "%~dp0..\Apps\*" "C:\Windows\Setup\Apps\" >nul )
del /q "%S%\firstlogon.done" "%S%\setup-runs.txt" "%S%\offline.go" "%S%\setup-attempts.txt" 2>nul
rem Runs hidden in the background; you get a notification when it starts and when it finishes.
start "" conhost.exe --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%S%\firstlogon.ps1"
exit /b
