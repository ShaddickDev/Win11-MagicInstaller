# Theme-Menu.ps1 - Super+Ctrl+Shift+Space: the theme dropdown, in the middle of the screen
# (every theme with its colours; Enter applies it). Falls back to the Win11 Magic Install app's theme page.
$exe = 'C:\Windows\Setup\Scripts\Win11 Magic Install Themes.exe'
if (Test-Path $exe) { Start-Process $exe -ArgumentList '--center' }
else { Start-Process conhost.exe -ArgumentList 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\Win11Custom.ps1 -Page theme' }
