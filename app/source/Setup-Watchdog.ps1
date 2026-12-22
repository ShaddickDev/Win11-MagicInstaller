# Setup-Watchdog.ps1 - makes sure first-sign-in setup always reaches the end.
# firstlogon.ps1 starts it (hidden) with its own process id. If setup stops moving for 15 minutes (not counting
# while it waits for you: the password or joining Wi-Fi), works for over an hour (waiting for you doesn't count), or dies, the watchdog stops it
# and restarts the PC:
#   - the first time, setup runs again after the restart and carries on (everything in it is safe to repeat)
#   - the second time, setup is marked finished; the rest installs after the restart (Finish-Later.ps1)
# Either way the normal admin prompts (UAC) are switched back on.
param([int]$SetupPid)
$ErrorActionPreference = 'Continue'
$S = 'C:\Windows\Setup\Scripts'
$prog = "$S\progress.json"; $done = "$S\firstlogon.done"; $att = "$S\setup-attempts.txt"
$log = "$S\watchdog.log"
function Log([string]$t) { Add-Content $log ('{0:s}  {1}' -f (Get-Date), $t) }
$start = Get-Date
Log "watching setup (process $SetupPid)"
$reason = $null; $last = ''
$busy = 0.0     # minutes setup has been working, not counting the time it waits for you (Wi-Fi, password)
while (-not $reason) {
    Start-Sleep -Seconds 10
    if (Test-Path $done) { Log 'setup finished normally'; exit }
    $alive = [bool](Get-Process -Id $SetupPid -ErrorAction SilentlyContinue)
    $j = $null; try { $j = Get-Content $prog -Raw -ErrorAction Stop | ConvertFrom-Json } catch { }
    $last = if ($j -and $j.steps) { @($j.steps)[-1] } else { '' }
    $detail = if ($j) { [string]$j.detail } else { '' }
    $onYou = ($last -like '*password*') -or ($detail -like 'Waiting for Wi-Fi*')
    $idle = try { ((Get-Date) - (Get-Item $prog).LastWriteTime).TotalMinutes } catch { 0 }
    if (-not $onYou) { $busy += 10 / 60 }
    if (-not $alive) { Start-Sleep -Seconds 5; if (-not (Test-Path $done)) { $reason = "setup stopped unexpectedly at '$last'" } }
    elseif (-not $onYou -and $idle -ge 15) { $reason = "no progress for 15 minutes at '$last'" }
    elseif (-not $onYou -and $busy -ge 60) { $reason = "still running after an hour of work, at '$last'" }
}
Log "stepping in: $reason"
try { & taskkill.exe /PID $SetupPid /T /F | Out-Null } catch { }
$n = 1; try { $n = [int](Get-Content $att -ErrorAction Stop) + 1 } catch { }
Set-Content $att $n
# Normal admin prompts back on only when setup won't run again: on a first stop, setup resumes after the restart
# and would otherwise stop at an admin prompt (it puts them back itself at the end)
if ($n -ge 2) {
    $sys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
    Set-ItemProperty $sys -Name ConsentPromptBehaviorAdmin -Value 5 -Type DWord -ErrorAction SilentlyContinue
    Set-ItemProperty $sys -Name PromptOnSecureDesktop -Value 1 -Type DWord -ErrorAction SilentlyContinue
}
$state = 'running'; $msg = 'Something got stuck, so the PC restarts and setup picks up where it left off.'
if ($n -ge 2) {
    # Second time: finished as it stands; what's missing installs after the restart
    Set-Content $done "finished by the watchdog $(Get-Date -Format s): $reason"
    Remove-Item "$S\setup-runs.txt" -Force -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce' -Name 'CustomSetup' -ErrorAction SilentlyContinue
    $p = Join-Path ([Environment]::GetFolderPath('Desktop')) 'SETUP-PROBLEMS.txt'
    Add-Content $p "Setup got stuck twice ($reason). It was finished off and the rest installs in the background. Details: $S\firstlogon.log"
    $state = 'done'; $msg = 'Setup is finished. The rest installs in the background after the restart.'
}
try {
    $j = Get-Content $prog -Raw | ConvertFrom-Json
    $j.state = $state; $j.detail = $msg
    [IO.File]::WriteAllText($prog, ($j | ConvertTo-Json -Depth 3), (New-Object System.Text.UTF8Encoding($false)))
} catch { }
Log "attempt $n, restarting ($state)"
& shutdown.exe /r /t 8 /c 'Setup is restarting the PC to carry on.' /d p:4:1
