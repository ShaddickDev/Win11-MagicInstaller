# Runs parts of the first sign-in scripts for real, with a fake winget:
#   1. every script parses in this PowerShell
#   2. Finish-Later.ps1: apps that lose the internet wait and install; stuck or broken ones are reported
#   3. firstlogon.ps1: the terminal step finishes even though Set-ExecutionPolicy throws under -ExecutionPolicy Bypass
#   4. firstlogon.ps1: the progress bar only moves forward, and the password question never cuts you off mid-typing
#   5. the setup screen (SetupUI.cs) stays up while setup runs and closes by itself when it's done
# Writes PowerShell profiles for the current account, so run it on a CI machine:
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\test-setup-steps.ps1
$ErrorActionPreference = 'Stop'
$src = Join-Path (Split-Path -Parent $PSScriptRoot) 'app/source'
$script:bad = 0
function Check([bool]$ok, [string]$what) { if ($ok) { Write-Host "ok    $what" } else { Write-Host "FAIL  $what"; $script:bad++ } }
function Get-Ast([string]$file) {
    $err = $null; $tok = $null
    # as text, the way setup writes it (UTF-8), so PowerShell 5.1 doesn't misread files without a BOM
    $ast = [System.Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText($file), [ref]$tok, [ref]$err)
    Check (-not $err) "$(Split-Path -Leaf $file) parses $(@($err)[0])"
    $ast
}
$asts = @{}
foreach ($f in Get-ChildItem $src -Filter *.ps1) { $asts[$f.Name] = Get-Ast $f.FullName }

# PowerShell ignores case: a $s in a script that keeps its folder in $S changes the folder
$clash = foreach ($n in $asts.Keys) {
    $vars = @($asts[$n].FindAll({ param($a) $a -is [System.Management.Automation.Language.AssignmentStatementAst] }, $false) | ForEach-Object { "$($_.Left)" }) +
        @($asts[$n].FindAll({ param($a) $a -is [System.Management.Automation.Language.ForEachStatementAst] }, $false) | ForEach-Object { "$($_.Variable)" })
    if ($vars -ccontains '$S' -and $vars -ccontains '$s') { $n }
}
Check (-not $clash) "no script overwrites its own folder variable $clash"

# ---- 2. app retries
$fl = $asts['Finish-Later.ps1']
foreach ($n in 'Test-NetworkCode', 'Install-Apps') {
    $fn = $fl.Find({ param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq $n }, $true)
    . ([scriptblock]::Create($fn.Extent.Text))
}
$okCodes = @(0, -1978335189, -1978335135, -1978335215, 3010, 1641)
Check (Test-NetworkCode -2147012889) 'name not resolved (0x80072EE7) counts as a network failure'
Check (-not (Test-NetworkCode -1978335212)) 'no package found is not a network failure'
$script:clock = [datetime]'2026-01-01'; $script:tries = @{}
$outageEnds = $script:clock.AddSeconds(65)
function Get-Date { $script:clock }
function Start-Sleep { param($Seconds, $Milliseconds) $script:clock = $script:clock.AddMilliseconds(1000 * $Seconds + $Milliseconds) }
function taskkill.exe { }
function Start-Winget([string]$id) {
    $script:tries[$id]++
    $code = switch ($id) {
        'wifi' { if ($script:clock -lt $outageEnds) { -2147012889 } else { 0 } }
        'never' { -2147012889 }
        'broken' { 5 }
        'busy' { if ($script:tries[$id] -lt 3) { 1618 } else { 0 } }
        default { 0 }
    }
    $p = [pscustomobject]@{ Id = 1; Handle = 1; HasExited = ($id -ne 'stuck'); ExitCode = $code }
    $p | Add-Member ScriptMethod WaitForExit { param($ms) $true } -PassThru
}
$left = @(Install-Apps @('good', 'wifi', 'never', 'broken', 'busy', 'stuck' | ForEach-Object { [pscustomobject]@{ Id = $_; Name = $_ } }))
Remove-Item function:Get-Date, function:Start-Sleep
$why = @{}; foreach ($j in $left) { $why[$j.Id] = $j.Why }
Check (-not $why.ContainsKey('wifi')) "an app hit by a 65-second Wi-Fi drop installs (after $($script:tries['wifi']) tries)"
Check (-not $why.ContainsKey('good') -and $script:tries['good'] -eq 1) 'a working app installs once'
Check (-not $why.ContainsKey('busy')) 'an app that found another installer running installs'
Check ($why['never'] -eq 'code -2147012889' -and $script:tries['never'] -eq 9) 'no internet at all ends, and is reported'
Check ($why['broken'] -eq 'code 5' -and $script:tries['broken'] -eq 3) 'a broken installer is reported after 3 tries'
Check ($why['stuck'] -like '*stuck*') 'a stuck installer is stopped and reported'
Check ($left.Count -eq 3) 'only the real failures are returned'
Check (@(Install-Apps @([pscustomobject]@{ Id = 'good'; Name = 'good' })).Count -eq 0) 'nothing is returned when everything installs'

# ---- 3. the terminal step
if ($env:OS -eq 'Windows_NT') {
    $ErrorActionPreference = 'Continue'
    $threw = $false
    try { Set-ExecutionPolicy RemoteSigned -Scope LocalMachine -Force -ErrorAction SilentlyContinue } catch { $threw = $true }
    Write-Host "      Set-ExecutionPolicy throws here even with SilentlyContinue: $threw"
    $failed = [System.Collections.Generic.List[string]]::new()
    $step = $asts['firstlogon.ps1'].Find({ param($a) $a -is [System.Management.Automation.Language.TryStatementAst] -and $a.Extent.Text -like '*Add("Terminal setup:*' -and $a.Body.Extent.Text -like '*starship*' }, $true)
    . ([scriptblock]::Create($step.Extent.Text))
    Check ($failed.Count -eq 0) "the terminal step reports no problem $failed"
    $docs = [Environment]::GetFolderPath('MyDocuments')
    foreach ($d in 'PowerShell', 'WindowsPowerShell') {
        $pf = Join-Path $docs "$d\Microsoft.PowerShell_profile.ps1"
        Check ((Test-Path $pf) -and (Get-Content $pf -Raw) -match 'starship init' -and (Get-Content $pf -Raw) -match 'Set-Alias update topgrade') "$d profile has Starship, zoxide and update"
    }
    Check (Test-Path (Join-Path $env:USERPROFILE '.config\starship.toml')) 'starship.toml is written'
}
# ---- 4. progress and the password question
$fa = $asts['firstlogon.ps1']
function Get-Function($ast, [string]$name) {
    $ast.Find({ param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq $name }.GetNewClosure(), $true).Extent.Text
}
$planAst = $fa.Find({ param($a) $a -is [System.Management.Automation.Language.AssignmentStatementAst] -and $a.Left.Extent.Text -eq '$plan' }, $true)
. ([scriptblock]::Create($planAst.Extent.Text))
. ([scriptblock]::Create((Get-Function $fa 'Note')))
. ([scriptblock]::Create((Get-Function $fa 'Step')))
. ([scriptblock]::Create((Get-Function $fa 'Get-PasswordSecondsLeft')))
$script:bars = @()
function Save-Progress { $script:bars += [pscustomobject]@{ From = $script:from; To = $script:to } }
$stepsDone = [System.Collections.Generic.List[string]]::new()
$calls = @($fa.FindAll({ param($a) $a -is [System.Management.Automation.Language.CommandAst] -and $a.GetCommandName() -eq 'Step' }, $true) | Sort-Object { $_.Extent.StartOffset })
$ids = @($calls | ForEach-Object { if ($_.CommandElements.Count -gt 2) { $_.CommandElements[2].Value } else { '' } })
Check (-not @($ids | Where-Object { $_ -and -not $plan.Contains($_) }).Count) 'every step on the screen has a place in the plan'
Check (-not @($plan.Keys | Where-Object { $ids -notcontains $_ }).Count) 'everything in the plan is used'
foreach ($id in $ids) { Step 'x' $id 6>$null }
$back = 0; for ($i = 1; $i -lt $script:bars.Count; $i++) { if ($script:bars[$i].From -lt $script:bars[$i - 1].From) { $back++ } }
Check ($back -eq 0 -and $script:bars[0].From -eq 0 -and [Math]::Abs($script:bars[-1].To - 1) -lt 0.001) 'the bar starts at 0, never goes back and ends at 100%'
$pwTyping = Join-Path ([IO.Path]::GetTempPath()) 'w11m-password.typing'
Remove-Item $pwTyping -ErrorAction SilentlyContinue
Check ((Get-PasswordSecondsLeft (Get-Date)) -in 19, 20) 'the password question waits 20 seconds'
Check ((Get-PasswordSecondsLeft (Get-Date).AddSeconds(-30)) -eq 0) 'and then moves on'
Set-Content $pwTyping ''
Check ((Get-PasswordSecondsLeft (Get-Date).AddSeconds(-30)) -in 19, 20) 'typing starts the 20 seconds again'
Check ((Get-PasswordSecondsLeft (Get-Date).AddMinutes(-4)) -eq 0) 'three minutes is the limit'
Remove-Item $pwTyping -ErrorAction SilentlyContinue

# ---- a quick update never puts an older version on by accident
$ua = $asts['Apply-Update.ps1']; $tmp = Join-Path ([IO.Path]::GetTempPath()) "w11m-up-$PID"
foreach ($n in 'Get-BuildVersion', 'Get-OlderReason') { . ([scriptblock]::Create((Get-Function $ua $n))) }
New-Item -ItemType Directory -Force (Join-Path $tmp 'app/source') | Out-Null; $verFile = Join-Path $tmp 'version.txt'
$real = Get-BuildVersion $src
Check ($real -is [version] -and $real -ge [version]'2.9.19') "the version of this build is read ($real)"
Check ($null -eq (Get-BuildVersion (Join-Path $tmp 'app/source'))) 'a build without a version has none'
Check (-not (Get-OlderReason ([version]'2.9.1') $verFile)) 'a PC with no known version is updated'
Set-Content $verFile '2.9.15'       # as autowipe.cmd writes it
Check ((Get-OlderReason ([version]'2.9.9') $verFile) -like 'not updated:*2.9.9*2.9.15*AllowOlder*') '2.9.9 over 2.9.15 is refused, with the reason and the switch'
Check (-not (Get-OlderReason ([version]'2.9.15') $verFile) -and -not (Get-OlderReason ([version]'2.10.0') $verFile)) 'the same or a newer version goes on'
$refuse = $ua.Extent.Text.IndexOf('throw $refused')
Check ($refuse -gt 0 -and $refuse -lt $ua.Extent.Text.IndexOf('Copy-Item $_') -and $ua.Extent.Text -match 'if \(-not \$AllowOlder\) \{\s+\$why = Get-OlderReason') 'it is refused before anything is copied, unless you say so'

# ---- a folder with programs left over from another version is noticed
. ([scriptblock]::Create((Get-Function $ua 'Get-ProgramsReason')))
$bin = Join-Path $tmp 'bin'; New-Item -ItemType Directory -Force $bin | Out-Null; $wm = Join-Path $bin 'win11-magic-wm.exe'; $v = [version]'2.9.20'
Check (-not (Get-ProgramsReason $bin $v)) 'a folder without built programs is fine'
Set-Content $wm 'new'; $sum = (Get-FileHash $wm -Algorithm SHA256).Hash.ToLowerInvariant()
Check ((Get-ProgramsReason $bin $v) -like 'not updated:*may be old*') 'programs without a list are refused'
[IO.File]::WriteAllText("$bin/programs.txt", "version 2.9.20`n$sum  win11-magic-wm.exe`n")
Check (-not (Get-ProgramsReason $bin $v)) 'the right programs go on'
Check ((Get-ProgramsReason $bin ([version]'2.9.21')) -like 'not updated:*not from version 2.9.21*') 'programs from another version are refused'
Set-Content $wm 'old'
Check ((Get-ProgramsReason $bin $v) -like 'not updated:*window manager*2.9.20*') 'an old window manager in a newer folder is refused'

# ---- one update at a time
foreach ($n in 'Lock-Update', 'Find-OtherUpdate') { . ([scriptblock]::Create((Get-Function $ua $n))) }
$lockFile = Join-Path $tmp 'update.lock'; $exe = (Get-Process -Id $PID).Path; $mark = Join-Path $tmp 'locked'
$holder = Start-Process $exe -PassThru -ArgumentList "-NoProfile -Command `"`$h = [IO.File]::Open('$lockFile', 'OpenOrCreate', 'ReadWrite', 'None'); Set-Content '$mark' x; Start-Sleep 60`""
for ($i = 0; $i -lt 150 -and -not (Test-Path $mark); $i++) { Start-Sleep -Milliseconds 100 }
Check ($null -eq (Lock-Update $lockFile)) 'a second update waits its turn'
$holder.Kill(); $holder.WaitForExit()
$h = Lock-Update $lockFile
Check ([bool]$h) 'an update that was killed does not block the next one'
if ($h) { $h.Dispose() }
$t = [datetime]'2026-01-01'
$ps = { param($id, $parent, $cmd, $age) [pscustomobject]@{ Name = 'powershell.exe'; ProcessId = $id; ParentProcessId = $parent; CommandLine = $cmd; CreationDate = $t.AddMinutes(-$age) } }
$me = @((& $ps 10 1 'powershell -Command "& C:\new\Apply-Update.ps1"' 0), (& $ps 11 10 'powershell -File C:\new\Apply-Update.ps1' 0), (& $ps 12 1 'powershell -File Notify-Bar.ps1' 0))
Check (-not (Find-OtherUpdate $me 11 $t)) 'an update does not mistake itself for another one'
Check ((Find-OtherUpdate ($me + (& $ps 20 1 'powershell -File C:\old\app\source\Apply-Update.ps1 -Source x' 1)) 11 $t).ProcessId -eq 20) 'an older copy that takes no lock is noticed'
Check (-not (Find-OtherUpdate ($me + (& $ps 20 1 'powershell -File C:\old\Apply-Update.ps1' 16)) 11 $t)) 'one that has been stuck for 15 minutes is not waited for'

# ---- OBS: the start-up error of older versions is repaired without touching anything else
$oa = $asts['Setup-OBS.ps1']; $obs = Join-Path $tmp 'obs'; New-Item -ItemType Directory -Force $obs | Out-Null
foreach ($n in 'Repair-ObsGlobalIni', 'Test-CpuProfile', 'Get-GpuVendor') { . ([scriptblock]::Create((Get-Function $oa $n))) }
foreach ($v in 'cpuStream', 'cpuRec') {
    $a = $oa.Find({ param($x) $x -is [System.Management.Automation.Language.AssignmentStatementAst] -and $x.Left.Extent.Text -eq "`$$v" }.GetNewClosure(), $true); . ([scriptblock]::Create($a.Extent.Text))
}
$gi = Join-Path $obs 'global.ini'; $nl = "`r`n"
$old = "[General]${nl}FirstRun=true${nl}LastVersion=503316480${nl}Pre31Migrated=false${nl}InstallGUID=abc${nl}${nl}[Basic]${nl}Profile=Mine${nl}"
[IO.File]::WriteAllText($gi, $old, (New-Object System.Text.UTF8Encoding($true)))
Check (-not (Repair-ObsGlobalIni $obs)) 'OBS: without user.ini there is nothing to repair'
Set-Content (Join-Path $obs 'user.ini') 'x'
Check (Repair-ObsGlobalIni $obs) 'OBS: an old global.ini is repaired'
$now = [IO.File]::ReadAllText($gi)
Check ($now -eq "[General]${nl}Pre31Migrated=true${nl}FirstRun=true${nl}LastVersion=503316480${nl}InstallGUID=abc${nl}${nl}[Basic]${nl}Profile=Mine${nl}") 'OBS: only that one setting changed'
Check ([IO.File]::ReadAllBytes($gi)[0] -eq 0xEF -and [IO.File]::ReadAllText("$gi.before-repair") -eq $old) 'OBS: the encoding stays and the old file is kept'
Check (-not (Repair-ObsGlobalIni $obs)) 'OBS: a second time does nothing'
$written = [regex]::Match($oa.Extent.Text, '(?s)\$globalIni = @"\r?\n(.*?)\r?\n"@').Groups[1].Value
[IO.File]::WriteAllText($gi, $written)
Check ($written -match '(?m)^LastVersion=(\d+)' -and [int64]$Matches[1] -ge 520093696 -and -not (Repair-ObsGlobalIni $obs)) 'OBS: what a new install writes needs no repair'
[IO.File]::WriteAllText((Join-Path $obs 'basic.ini'), "[AdvOut]${nl}RecEncoder=obs_x264${nl}Encoder=obs_x264${nl}")
[IO.File]::WriteAllText((Join-Path $obs 'streamEncoder.json'), $cpuStream + $nl); [IO.File]::WriteAllText((Join-Path $obs 'recordEncoder.json'), $cpuRec + $nl)
Check (Test-CpuProfile $obs) 'OBS: untouched CPU encoding may move to the graphics card'
[IO.File]::WriteAllText((Join-Path $obs 'recordEncoder.json'), '{"crf":16}')
Check (-not (Test-CpuProfile $obs)) 'OBS: encoder settings you changed stay yours'
Check ((Get-GpuVendor @('Intel(R) Arc(TM) A770 Graphics Intel Corporation', 'AMD Radeon(TM) Graphics Advanced Micro Devices, Inc.')) -eq 'intel') 'OBS: an Arc card comes before the graphics inside a Ryzen'
Check ((Get-GpuVendor @('Intel(R) Arc(TM) Graphics Intel Corporation', 'AMD Radeon RX 7800 XT Advanced Micro Devices, Inc.')) -eq 'amd') 'OBS: a Radeon card comes before the graphics inside a Core Ultra'
Check ((Get-GpuVendor @('Intel(R) UHD Graphics 770 Intel Corporation', 'NVIDIA GeForce RTX 4070 NVIDIA')) -eq 'nvidia' -and (Get-GpuVendor @('Microsoft Basic Display Adapter (Standard display types)')) -eq 'cpu') 'OBS: NVIDIA first, and no driver means the CPU'
Check ($ua.Extent.Text -match 'Setup-OBS\.ps1" -Upgrade') 'OBS: a quick update runs the repair'
# ---- a clock that is years off (empty mainboard battery) is set from the web, a right one is left alone
. ([scriptblock]::Create((Get-Function $fa 'Repair-Clock')))
$script:set = $null; $script:web = (Get-Date).AddYears(1)
function Set-Date($d) { $script:set = $d }
function Invoke-WebRequest { [pscustomobject]@{ Headers = @{ Date = $script:web.ToUniversalTime().ToString('r', [Globalization.CultureInfo]::InvariantCulture) } } }
Repair-Clock 6>$null
Check ($script:set -and [Math]::Abs(($script:set - $script:web).TotalSeconds) -lt 2) 'a clock that is a year off is set right'
$script:set = $null; $script:web = (Get-Date).AddMinutes(2)
Repair-Clock 6>$null
Check (-not $script:set) 'a clock that is right is left alone'
Remove-Item function:Set-Date, function:Invoke-WebRequest

# ---- setting up without internet always ends, and nothing is dropped
$fText = $fa.Extent.Text; $lText = $asts['Finish-Later.ps1'].Extent.Text
$wait = $fa.Find({ param($a) $a -is [System.Management.Automation.Language.WhileStatementAst] -and $a.Condition.Extent.Text -match '-not \$online' }, $true)
Check ($wait -and $wait.Condition.Extent.Text -match 'noNet' -and $wait.Condition.Extent.Text -match 'TotalMinutes') 'the wait for the internet has a button and a limit'
Check ($fText -match '-not \$winget -or -not \$online\) \{ \$later\.User = \$true; Save-Later -Everything') 'without internet every app is kept for later'
$tail = $lText.Substring($lText.IndexOf('# Apps that still aren''t in'))
$tail = [scriptblock]::Create($tail.Substring(0, $tail.IndexOf('$prob = Join-Path')).Replace('$S\later.json', '$S/later.json').Replace('Unregister-ScheduledTask', '$script:ended = $true; Out-Null #'))
$S = Join-Path ([IO.Path]::GetTempPath()) 'w11m-later'; New-Item -ItemType Directory -Force $S | Out-Null
function Invoke-Tail([bool]$haveWinget, $goes, $left) {
    $script:ended = $false; $online = $true; $winget = if ($haveWinget) { 'winget' }; $appsLeft = @($left)
    $failed = [System.Collections.Generic.List[string]]::new()
    $later = [pscustomobject]@{ Apps = @([pscustomobject]@{ Id = 'a.a'; Name = 'A' }, [pscustomobject]@{ Id = 'b.b'; Name = 'B' }); User = $false; Desktop = $true; Goes = $goes }
    Set-Content "$S\later.json" 'old'
    . $tail 6>$null
    if (Test-Path "$S\later.json") { Get-Content "$S\later.json" -Raw | ConvertFrom-Json }
}
$env:LOCALAPPDATA = $(if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { $S })
$j = Invoke-Tail $false $null @(); Check (@($j.Apps).Count -eq 2 -and $j.Goes -eq 1 -and -not $script:ended) 'without winget every app waits for the next sign-in'
$j = Invoke-Tail $true 1 @([pscustomobject]@{ Id = 'b.b'; Name = 'B'; Why = 'code 5' }); Check (@($j.Apps).Count -eq 1 -and $j.Apps[0].Id -eq 'b.b' -and $j.Goes -eq 2) 'only the app that failed is tried again'
$j = Invoke-Tail $true 2 @([pscustomobject]@{ Id = 'b.b'; Name = 'B'; Why = 'code 5' }); Check (-not $j -and $script:ended) 'after the third go it ends'
$j = Invoke-Tail $true $null @(); Check (-not $j -and $script:ended) 'and it ends straight away when everything is in'

# ---- a restart waits for apps that ask to save your work
Check ($fa.Extent.Text -notmatch 'AutoEndTasks|WaitToKill|HungAppTimeout') 'setup leaves the waiting times of a restart alone'
if ($env:OS -eq 'Windows_NT') {
    . ([scriptblock]::Create((Get-Function $asts['Tune.ps1'] 'Restore-ShutdownDefaults')))
    $done = [System.Collections.Generic.List[string]]::new(); $k = 'HKCU:\Software\W11MTest'
    Remove-Item $k -Recurse -Force -ErrorAction SilentlyContinue; New-Item "$k\d", "$k\c" -Force | Out-Null
    foreach ($n in 'AutoEndTasks=1', 'WaitToKillAppTimeout=2000', 'HungAppTimeout=3000', 'MenuShowDelay=0') { New-ItemProperty "$k\d" -Name $n.Split('=')[0] -Value $n.Split('=')[1] | Out-Null }
    New-ItemProperty "$k\c" -Name WaitToKillServiceTimeout -Value '2000' | Out-Null
    Restore-ShutdownDefaults "$k\d" "$k\c"
    $d = Get-ItemProperty "$k\d"
    Check ($null -eq $d.AutoEndTasks -and $null -eq $d.WaitToKillAppTimeout -and (Get-ItemProperty "$k\c").WaitToKillServiceTimeout -eq '5000') 'the values setup wrote go back to the defaults'
    Check ($d.HungAppTimeout -eq '3000' -and $d.MenuShowDelay -eq '0') 'values you chose stay'
    Restore-ShutdownDefaults "$k\d" "$k\c"; Check ($done.Count -eq 3) 'a second time does nothing'
    Remove-Item $k -Recurse -Force
}

# ---- settings app: "Restart the tiling desktop and bar" restarts the window manager this PC uses
& {
    $S = Join-Path ([IO.Path]::GetTempPath()) "w11m-rd-$PID"; $ThemeDir = Join-Path $S 'theme'; New-Item -ItemType Directory -Force -Path $ThemeDir | Out-Null
    . ([scriptblock]::Create((Get-Function $asts['Win11Custom.ps1'] 'Restart-Desktop')))
    $script:ran = @(); $script:alive = @(); $script:bar = 'native-top'; $keepLocal = $env:LOCALAPPDATA; $env:LOCALAPPDATA = $S
    function Busy { }
    function Start-Sleep { }
    function Get-BarLayout { $script:bar }
    function Run-Hidden([string]$file, [string]$arguments) { $script:ran += "$(Split-Path -Leaf $file) $arguments"; $true }
    function Get-Process { param($Name, $ErrorAction) if ($script:alive -contains $Name) { [pscustomobject]@{ ProcessName = $Name } } }
    try {
        [IO.File]::WriteAllText((Join-Path $S 'Win11 Magic Install WM.exe'), '')
        $script:alive = 'Win11 Magic Install WM', 'Win11 Magic Install Bar'
        $said = Restart-Desktop
        Check ($said -eq 'Desktop restarted.' -and "$script:ran" -eq 'Set-Bar.ps1 -RelaunchDesktop') "restart desktop: brings back our window manager and bar ($said)"
        $script:alive = @('Win11 Magic Install WM'); $said = Restart-Desktop
        Check ($said -like 'Did not start: bar.*') "restart desktop: says when the bar is missing ($said)"
        [IO.File]::WriteAllText((Join-Path $ThemeDir 'wm-engine'), 'komorebi'); $script:bar = 'shibumi-top'; $script:alive = 'komorebi', 'yasb'; $said = Restart-Desktop
        Check ($said -like 'Did not start: shortcuts.*') "restart desktop: still looks after komorebi ($said)"
    } finally { $env:LOCALAPPDATA = $keepLocal; Remove-Item $S -Recurse -Force -ErrorAction SilentlyContinue }
}

# ---- 5. the setup screen
if ($env:OS -eq 'Windows_NT') {
    $dir = Join-Path $env:TEMP 'w11m-setupui'; New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $exe = Join-Path $dir 'ui.exe'; $json = Join-Path $dir 'progress.json'
    & "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /codepage:65001 /target:winexe "/out:$exe" /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.DirectoryServices.AccountManagement.dll (Join-Path $src 'SetupUI.cs') | Out-Host
    Set-Content (Join-Path $dir 'password.set') 'yes'
    Remove-Item $json -ErrorAction SilentlyContinue
    $ui = Start-Process $exe -ArgumentList $json -PassThru       # before setup has written anything, like the answer file does
    Start-Sleep -Seconds 3
    Check (-not $ui.HasExited) 'the setup screen opens before setup has written any progress'
    $prog = '{ "started": "2026-01-01T00:00:00", "steps": ["Getting ready"], "detail": "", "sub": 0, "from": 0, "to": 0.5, "secs": 5, "problems": 0, "state": "STATE" }'
    Set-Content $json $prog.Replace('STATE', 'running'); Start-Sleep -Seconds 3
    Check (-not $ui.HasExited) 'it stays while setup runs'
    Set-Content $json $prog.Replace('STATE', 'done')
    Check ($ui.WaitForExit(7000)) 'it closes by itself when setup is done'
    if (-not $ui.HasExited) { $ui.Kill() }
}
if ($script:bad) { Write-Host "$script:bad check(s) failed"; exit 1 }
Write-Host 'All checks passed.'; exit 0
