@echo off
rem Re-runs the first sign-in setup (apps, Edge removal, themes, tiling desktop) on an installed PC.
net session >nul 2>&1 || (powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs" & exit /b)
set S=C:\Windows\Setup\Scripts
set F=C:\Windows\Setup\Files
mkdir "%S%" "%F%\komorebi" "%F%\whkd" "%F%\yasb" 2>nul
for %%f in (firstlogon.ps1 RemoveEdge.ps1 EdgeGuard.ps1 Set-Theme.ps1 Theme-Menu.ps1 Performance-Mode.ps1 userphase.ps1 Update-Now.ps1 Desktop-Shell.ps1 Notify-Bar.ps1 Tune.ps1 Game-Mode.ps1 Apply-Update.ps1 Radios.ps1 Quit-App.ps1 Keybinds.ps1 Set-Displays.ps1 Win11Custom.ps1 Fullscreen.ps1 themes.json SetupUI.cs Set-Autostart.ps1 Set-Weather.ps1 Build-Tools.ps1 Menu.cs menu.txt Setup-Extras.ps1) do copy /y "%~dp0source\%%f" "%S%\%%f" >nul
copy /y "%~dp0source\Setup-YubiKey.ps1" "%F%\Setup-YubiKey.ps1" >nul
copy /y "%~dp0source\config\komorebi\komorebi.json" "%F%\komorebi\" >nul
copy /y "%~dp0source\config\whkd\whkdrc" "%F%\whkd\" >nul
copy /y "%~dp0source\config\yasb\config.yaml" "%F%\yasb\" >nul
copy /y "%~dp0source\config\yasb\styles.css" "%F%\yasb\" >nul
if exist "%~dp0..\Apps\" ( mkdir "C:\Windows\Setup\Apps" 2>nul & xcopy /e /y /q "%~dp0..\Apps\*" "C:\Windows\Setup\Apps\" >nul )
del /q "%S%\firstlogon.done" 2>nul
rem Runs hidden in the background; you get a notification when it starts and when it finishes.
start "" conhost.exe --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%S%\firstlogon.ps1"
exit /b
