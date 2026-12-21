# EdgeGuard.ps1 - runs elevated at every sign-in (scheduled task \Custom\EdgeGuard).
# If a Windows update has put Microsoft Edge back, uninstall it again. WebView2 is left alone.
$ErrorActionPreference = 'SilentlyContinue'
if (-not (Test-Path 'C:\Windows\Setup\Scripts\firstlogon.done')) { exit }
$log = 'C:\Windows\Setup\Scripts\EdgeGuard.log'
$edge = Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'
if (Test-Path $edge) {
    Add-Content $log "$(Get-Date -Format s) Edge found again, removing"
    & 'C:\Windows\Setup\Scripts\RemoveEdge.ps1' -UninstallEdge -NonInteractive *>> $log
}
Get-ChildItem 'C:\Users\*\Desktop\Microsoft Edge.lnk', 'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Microsoft Edge.lnk' | Remove-Item -Force
