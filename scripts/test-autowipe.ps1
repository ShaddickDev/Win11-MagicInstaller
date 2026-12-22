# Runs app\autowipe.cmd on real cmd.exe with fake disk tools (FakeWinPE.cs) and checks the code each problem reports.
# Safe on any PC: diskpart, format, dism, bcdboot, reg and the rest are all replaced, and the drives are plain folders.
# Needs the letters X:, G:, S: and W: free.   powershell -File scripts\test-autowipe.ps1 [-Script other.cmd] [-Only name]
param([string]$Script = "$PSScriptRoot\..\app\autowipe.cmd", [string]$Only)
$ErrorActionPreference = 'Stop'
$Script = (Resolve-Path $Script).Path
foreach ($d in 'X', 'G', 'S', 'W') { if (Test-Path "${d}:\") { throw "Drive letter ${d}: is in use; the test needs it." } }
$tmp = Join-Path $env:TEMP "autowipe-test-$PID"
$bin = "$tmp\bin"
New-Item -ItemType Directory -Force $bin | Out-Null
$csc = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
& $csc /nologo "/out:$tmp\fake.exe" "$PSScriptRoot\FakeWinPE.cs"
if ($LASTEXITCODE) { throw 'FakeWinPE.cs did not compile' }
$tools = 'reg', 'dism', 'diskpart', 'format', 'bcdboot', 'ping', 'fsutil', 'drvload', 'wpeutil', 'chkdsk'
foreach ($t in $tools) { Copy-Item "$tmp\fake.exe" "$bin\$t.exe" }
$oldPath = $env:Path

function Invoke-Case([string]$Faults, [string[]]$Target, [string]$Cmd, [string]$Pick, [switch]$Done, [switch]$NoImage) {
    $root = "$tmp\run"
    if (Test-Path $root) { Remove-Item $root -Recurse -Force }
    New-Item -ItemType Directory -Force "$root\x", "$root\g\sources" | Out-Null
    Copy-Item $Cmd "$root\g\autowipe.cmd"
    if ($Target) { Set-Content "$root\g\target.txt" $Target -Encoding ASCII }
    if (-not $NoImage) { Set-Content "$root\g\sources\install.wim" 'x' }
    if ($Faults -notmatch 'noxml') { Set-Content "$root\g\autounattend.xml" '<x/>' }
    if ($Faults -match 'own') { Copy-Item "$tmp\fake.exe" "$root\g\w11m-fat32.exe" }
    if ($Done) { Set-Content "$root\g\autowipe.done" 'x' }
    if ($Faults -notmatch 'blank') { Set-Content "$root\partitioned" '' }
    Set-Content "$root\x\aw-answer.txt" 'Y' -Encoding ASCII
    subst X: "$root\x"; subst G: "$root\g"
    if ($Faults -match 'fresh') {      # a Windows from a moment ago
        New-Item -ItemType Directory -Force "$root\c\Windows\Setup\Scripts", "$root\c\Windows\Panther" | Out-Null
        Set-Content "$root\c\Windows\Setup\Scripts\version.txt" '2.9.19'; Set-Content "$root\c\Windows\Panther\unattend.xml" 'x'
        if ($Faults -match 'started') { Set-Content "$root\c\Windows\Setup\Scripts\specialize.log" 'x' }
        if ($Faults -match 'again') { Set-Content "$root\g\autowipe.again" 'x' }
        subst W: "$root\c"
    }
    try {
        $env:FAKE = $Faults; $env:FAKE_ROOT = $root; $env:AW_GUI = '1'; $env:AW_CHILD = $null
        $env:Path = "$bin;$env:SystemRoot\System32"
        Push-Location $bin   # cmd looks here first, so a real diskpart can't be reached
        # autowipe.cmd deletes aw-pick.txt before it waits for one, so the pick is written once the list is up
        $p = Start-Process "$env:SystemRoot\System32\cmd.exe" '/d /c ""G:\autowipe.cmd""' -PassThru -WindowStyle Hidden
        for ($i = 0; $i -lt 600 -and -not $p.HasExited; $i++) {
            Start-Sleep -Milliseconds 100
            if ((Test-Path X:\aw-status.txt) -and -not (Test-Path X:\aw-pick.txt) -and (Select-String -Quiet -Path X:\aw-status.txt -Pattern '^PICK')) {
                Set-Content X:\aw-pick.txt $(if ($Pick) { $Pick } else { 'N' }) -Encoding ASCII
            }
        }
        if (-not $p.HasExited) { taskkill /t /f /pid $p.Id | Out-Null; throw 'autowipe.cmd did not finish' }
        $read = { param($f) if (Test-Path $f) { [IO.File]::ReadAllText($f) } else { '' } }
        [pscustomobject]@{ Status = & $read X:\aw-status.txt; Log = & $read X:\autowipe.log; StickLog = & $read G:\autowipe-last.log
            Report = & $read G:\autowipe-error.txt; Calls = & $read "$root\calls.txt"; Stderr = & $read X:\aw-stderr.txt
            Version = (& $read W:\Windows\Setup\Scripts\version.txt).Trim() }
    } finally {
        Pop-Location; $env:Path = $oldPath
        foreach ($d in 'S', 'W', 'G', 'X') { if (Test-Path "${d}:\") { subst "${d}:" /d } }
    }
}

# a script mistake put in on purpose, to test the crash guard
$src = [IO.File]::ReadAllText($Script)
$early = "$tmp\early.cmd"; $late = "$tmp\late.cmd"
$bad = "if defined U ( echo a (b) c )`r`n"
[IO.File]::WriteAllText($early, $src.Replace("rem ---- find the Windows image", $bad + "rem ---- find the Windows image"))
[IO.File]::WriteAllText($late, $src.Replace("rem Layout 2:", $bad + "rem Layout 2:"))

$auto = 'MODE=AUTO_NVME'
$picked = @('MODEL=Samsung SSD 980', 'BUS=NVMe', 'SIZEGB=476')
$cases = @(
    @{ N = 'drive with old partitions'; Want = 'DONE'; Log = 'has partitions' }
    @{ N = 'blank drive'; F = 'blank'; Want = 'DONE'; Log = 'blank - no partitions' }
    @{ N = 'blank drive, clean refused'; F = 'blank,cleanfail'; Want = 'DONE'; Log = 'Layout 1' }
    @{ N = 'EFI format needs layout 2'; F = 'blank,efifail1'; Want = 'DONE'; Log = 'Layout 2' }
    @{ N = 'drive letter still in use'; F = 'letterbusy'; Want = 'DONE'; Log = 'the same layout runs again' }
    @{ N = 'EFI format needs NoTrim'; F = 'neednotrim'; Want = 'DONE'; Log = 'Layout 3' }
    @{ N = 'EFI format needs a full format'; F = 'needfull'; Want = 'DONE'; Log = 'Layout 3' }
    @{ N = 'EFI format needs our own formatter'; F = 'efifail,own'; Want = 'DONE'; Log = 'the PC starts Windows' }
    @{ N = 'NTFS format needs our own formatter'; F = 'ntfsfail,own'; Want = 'DONE'; Log = 'our own NTFS formatter ended with code 0' }
    @{ N = 'both formats need our own formatter'; F = 'efifail,ntfsfail,own'; Want = 'DONE'; Log = 'our own NTFS formatter ended with code 0' }
    @{ N = 'our own NTFS refused'; F = 'ntfsfail,own,rawntfsfail'; Want = 'W11M-E314'; Report = 'our own NTFS formatter ended with code 3' }
    @{ N = 'our own NTFS cannot grow'; F = 'ntfsfail,own,growfail'; Want = 'W11M-E314'; Report = 'could not grow it' }
    @{ N = 'our own formatter refused too'; F = 'efifail,ntfsfail,own,rawfail'; Want = 'W11M-E316'; Report = 'our own formatter ended with code 3' }
    @{ N = 'drive picked in the app'; T = $picked; Want = 'DONE' }
    @{ N = 'crash before erasing'; C = $early; Want = 'W11M-E000'; NoErase = 1; Report = 'unexpected at this time' }
    @{ N = 'crash after erasing'; C = $late; F = 'efifail1'; Want = 'W11M-E001'; Report = 'unexpected at this time' }
    @{ N = 'legacy BIOS'; F = 'bios'; Want = 'W11M-E101'; NoErase = 1 }
    @{ N = 'no image'; NoImage = 1; Want = 'W11M-E102'; NoErase = 1 }
    @{ N = 'no Pro'; F = 'nopro'; Want = 'W11M-E103'; NoErase = 1 }
    @{ N = 'only the stick'; F = 'nodrive'; Want = 'W11M-E201'; NoErase = 1 }
    @{ N = 'drive too small'; F = 'small'; Want = 'W11M-E202'; NoErase = 1 }
    @{ N = 'picked drive missing'; T = @('MODEL=WD Blue', 'BUS=NVMe', 'SIZEGB=476'); Want = 'NOTE [W11M-E203]'; NoErase = 1 }
    @{ N = 'two matches'; F = 'blank,two'; T = $picked; Want = 'NOTE [W11M-E204]'; NoErase = 1 }
    @{ N = 'nothing picked'; T = @('BUS=NVMe'); Want = 'NOTE [W11M-E205]'; NoErase = 1 }
    @{ N = 'stick used, then a drive chosen'; F = 'blank'; Done = 1; Pick = '0'; Want = 'NOTE [W11M-E206]'; Also = 'DONE' }
    @{ N = 'the PC starts from the stick again'; F = 'fresh,own'; Done = 1; Want = 'DONE'; Log = 'handing over to it'; NoErase = 1 }
    @{ N = 'handing over did not help'; F = 'fresh,own,again'; Done = 1; Want = 'NOTE [W11M-E206]'; NoErase = 1 }
    @{ N = 'handing over is refused'; F = 'fresh,own,rawfail'; Done = 1; Want = 'NOTE [W11M-E206]'; NoErase = 1 }
    @{ N = 'the stick in a PC that is set up'; F = 'fresh,own,started'; Done = 1; Want = 'NOTE [W11M-E206]'; NoErase = 1 }
    @{ N = 'chosen drive in the report'; F = 'partfail'; Done = 1; Pick = '0'; Want = 'W11M-E311'; Report = 'Target disk: 0 Samsung SSD 980 (500GB) NVMe 476 GB' }
    @{ N = 'clean fails'; F = 'cleanfail'; Want = 'W11M-E301'; Report = 'Last tool message: DiskPart has encountered an error: The request could not be completed.' }
    @{ N = 'write protected'; F = 'readonly'; Want = 'W11M-E302' }
    @{ N = 'drive I/O error'; F = 'cleanio'; Want = 'W11M-E303' }
    @{ N = 'drive gone'; F = 'gone'; Want = 'W11M-E304' }
    @{ N = 'cannot partition'; F = 'blank,partfail'; Want = 'W11M-E311'; Report = 'not enough usable space' }
    @{ N = 'no letters'; F = 'blank,efifail,noletters'; Want = 'W11M-E312' }
    @{ N = 'EFI format refused'; F = 'blank,efifail'; Want = 'W11M-E313'; Report = 'Last tool message: Incorrect function' }
    @{ N = 'NTFS format refused'; F = 'blank,ntfsfail'; Want = 'W11M-E314'; Report = 'Last tool message: Incorrect function' }
    @{ N = 'every format refused'; F = 'efifail,ntfsfail'; Want = 'W11M-E316'; Report = 'Last tool message: Incorrect function' }
    @{ N = 'volumes never open'; F = 'blank,notvisible'; Want = 'W11M-E315' }
    @{ N = 'DISM other'; F = 'dismother'; Want = 'W11M-E401' }
    @{ N = 'one read error while copying'; F = 'dismonce'; Want = 'DONE'; Log = 'on try 1, copying again' }
    @{ N = 'image damaged'; F = 'dismcorrupt'; Want = 'W11M-E402'; Report = 'Last tool message: Error: 1392 The file or directory is corrupted' }
    @{ N = 'drive full'; F = 'dismfull'; Want = 'W11M-E403' }
    @{ N = 'DISM I/O'; F = 'dismio'; Want = 'W11M-E404' }
    @{ N = 'no answer file'; F = 'noxml'; Want = 'W11M-E501'; NoErase = 1 }
    @{ N = 'bcdboot fails once'; F = 'bcdonce'; Want = 'DONE'; Log = 'bcdboot failed, trying again' }
    @{ N = 'bcdboot fails'; F = 'bcdfail'; Want = 'W11M-E601' }
)
$failed = 0
foreach ($c in $cases) {
    if ($Only -and $c.N -ne $Only) { continue }
    $r = Invoke-Case -Faults "$($c.F)" -Target $(if ($c.T) { $c.T } else { $auto }) -Cmd $(if ($c.C) { $c.C } else { $Script }) -Pick $c.Pick -Done:([bool]$c.Done) -NoImage:([bool]$c.NoImage)
    $why = @()
    if (-not $r.Status.Contains($c.Want)) { $why += "no '$($c.Want)' in the status" }
    if ($c.Also -and -not $r.Status.Contains($c.Also)) { $why += "no '$($c.Also)' in the status" }
    if ($c.Log -and -not $r.Log.Contains($c.Log)) { $why += "no '$($c.Log)' in the log" }
    if ($c.Report -and -not $r.Report.Contains($c.Report)) { $why += "no '$($c.Report)' in the report" }
    if ($c.Want -eq 'DONE' -and -not $c.NoErase -and -not $src.Contains("set `"AWVER=$($r.Version)`"")) { $why += "the new Windows says version '$($r.Version)'" }
    if ($c.NoErase -and $r.Calls -match 'aw-lay') { $why += 'the drive was erased' }
    if ($c.Want -like 'W11M*') {
        if (-not $r.Report.Contains("Code: $($c.Want)")) { $why += 'the stick has no report with the code' }
        if (-not $r.StickLog) { $why += 'the log was not copied to the stick' }
    }
    if (-not $c.C -and $r.Stderr -match 'unexpected at this time') { $why += "script mistake: $($r.Stderr.Trim())" }
    # the window shows four lines of a stop message (about 290 characters) and keeps 511 characters of any line
    foreach ($l in $r.Status -split "`r?`n") { if ($l.Length -gt $(if ($l -match '^(FAIL|SKIP) ') { 295 } else { 516 })) { $why += "status line too long for the window ($($l.Length))" } }
    if ($why) {
        $failed++
        Write-Host "FAIL  $($c.N): $($why -join '; ')" -ForegroundColor Red
        Write-Host "--- status`n$($r.Status)--- stderr`n$($r.Stderr)--- log`n$($r.Log)"
    } else {
        Write-Host "ok    $($c.N)"
        ($r.Status -split "`r?`n") -match '^(FAIL|SKIP) ' | ForEach-Object { Write-Host "        $_" }
    }
}
# every code in the script is explained, documented and tested
$used = [regex]::Matches($src, 'W11M-E\d{3}') | ForEach-Object Value | Sort-Object -Unique
$doc = [IO.File]::ReadAllText("$PSScriptRoot\..\ERROR-CODES.md")
foreach ($u in $used) {
    if (-not $src.Contains("`"%EC%`"==`"$u`"")) { $failed++; Write-Host "FAIL  $u is not in :explain" -ForegroundColor Red }
    if (-not $doc.Contains("``$u``")) { $failed++; Write-Host "FAIL  $u is not in ERROR-CODES.md" -ForegroundColor Red }
    if (-not ($cases | Where-Object { $_.Want -match $u })) { $failed++; Write-Host "FAIL  $u has no test" -ForegroundColor Red }
}
# the version in the script is the newest one in the changelog
$ver = [regex]::Match($src, 'set "AWVER=([\d.]+)"').Groups[1].Value
if (-not ([IO.File]::ReadAllText("$PSScriptRoot\..\CHANGELOG.md") -match "^# Changelog\s+## $([regex]::Escape($ver)) ")) { $failed++; Write-Host "FAIL  AWVER $ver is not the newest version in CHANGELOG.md" -ForegroundColor Red }
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
if ($failed) { Write-Host "$failed failed" -ForegroundColor Red; exit 1 }
Write-Host 'All autowipe.cmd tests passed.' -ForegroundColor Green
