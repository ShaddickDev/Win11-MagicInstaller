# watch-iso.ps1 - runs hidden in the background (Startup folder). When a Windows ISO is dragged or
# copied into the main folder and has finished copying, it opens Win11 Custom.exe with it (or make-usb.ps1
# when the folder came from the zip without the exe): admin prompt, then ERASE.
# What it sees is logged to .work\watch.log.
$App = Split-Path -Parent $MyInvocation.MyCommand.Path   # <folder>\app
$Here = Split-Path -Parent $App                          # <folder>: where the ISO is dropped
$work = Join-Path $Here '.work'
New-Item -ItemType Directory -Force -Path $work | Out-Null
$log = Join-Path $work 'watch.log'
function Log([string]$m) { try { Add-Content -LiteralPath $log "$(Get-Date -Format s)  $m" } catch { } }

# Only one watcher per folder
try {
    $mutex = New-Object System.Threading.Mutex($false, 'Local\WinUsbIsoWatcher_' + ($Here -replace '[^A-Za-z0-9]', '_'))
    if (-not $mutex.WaitOne(0)) { exit 0 }
} catch [System.Threading.AbandonedMutexException] { } catch { exit 0 }

function Notify([string]$title, [string]$text) {
    try {
        Add-Type -AssemblyName System.Windows.Forms, System.Drawing
        $n = New-Object System.Windows.Forms.NotifyIcon
        $n.Icon = [System.Drawing.SystemIcons]::Information; $n.Visible = $true
        $n.ShowBalloonTip(8000, $title, $text, 'Info'); Start-Sleep -Seconds 4; $n.Dispose()
    } catch { }
}
function Get-Isos { @(Get-ChildItem -LiteralPath $Here -File -ErrorAction SilentlyContinue | Where-Object { ($_.Extension -eq '.iso' -and $_.Name -notlike '*-custom.iso') -or $_.Extension -eq '.esd' }) }
function Get-Key($f) { "$($f.Length)|$($f.LastWriteTimeUtc.Ticks)" }
function Test-Finished([IO.FileInfo]$f) {
    # finished = big enough, size unchanged for 4 s, and nothing still writing to it
    $f.Refresh()
    if ($f.Length -lt 500MB) { return $false }
    $a = $f.Length; Start-Sleep -Seconds 2; $f.Refresh(); if ($f.Length -ne $a) { return $false }
    Start-Sleep -Seconds 2; $f.Refresh(); if ($f.Length -ne $a) { return $false }
    try { $s = [IO.File]::Open($f.FullName, 'Open', 'Read', 'Read'); $s.Close(); return $true } catch { return $false }
}

# ISOs already here when the watcher starts are left alone; anything that arrives (or changes) after this starts a build.
$known = @{}
foreach ($f in Get-Isos) { $known[$f.Name] = Get-Key $f }
Log "watching $Here (already here: $(@($known.Keys) -join ', '))"

while ($true) {
    $now = Get-Isos
    foreach ($n in @($known.Keys)) { if ($now.Name -notcontains $n) { $known.Remove($n); Log "gone  $n" } }   # removed: dragging it back in counts as new
    foreach ($f in $now) {
        if ($known[$f.Name] -eq (Get-Key $f)) { continue }
        if (-not (Test-Finished $f)) { continue }
        $known[$f.Name] = Get-Key $f
        $skip = Join-Path $work "no-watch-$($f.Name)"
        if (Test-Path -LiteralPath $skip) { Remove-Item -LiteralPath $skip -Force; Log "new   $($f.Name), downloaded by the app itself: left to it"; continue }
        # The Win11 Custom.exe app: hand the ISO to it (open), or start it with the ISO
        $guiFile = Join-Path $work 'gui-exe.txt'
        $gui = if (Test-Path -LiteralPath $guiFile) { (Get-Content -LiteralPath $guiFile -Raw).Trim() } else { '' }
        if ($gui -and (Test-Path -LiteralPath $gui)) {
            if (Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($gui)) -ErrorAction SilentlyContinue) {
                Set-Content -LiteralPath (Join-Path $work 'gui-iso.txt') -Value $f.FullName; Log "new   $($f.Name): handed to the open app"; continue
            }
            Log "new   $($f.Name) ($([math]::Round($f.Length / 1GB, 1)) GB): opening the app"
            Notify 'Windows ISO found' "Building the custom USB from $($f.Name). Allow the admin prompt, plug in the stick and type ERASE."
            try { Start-Process -FilePath $gui -ArgumentList "`"$($f.FullName)`"" } catch { Log "couldn't open the app: $_"; $known.Remove($f.Name) }
            continue
        }
        if (Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*make-usb.ps1*' -and $_.CommandLine -notlike '*-Api*' }) {
            Log "new   $($f.Name), but a build is already running"; continue
        }
        Log "new   $($f.Name) ($([math]::Round($f.Length / 1GB, 1)) GB): starting the build"
        Notify 'Windows ISO found' "Building the custom USB from $($f.Name). Allow the admin prompt, plug in the stick and type ERASE."
        try {
            Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$App\make-usb.ps1`" -Iso `"$($f.FullName)`""
        } catch {
            Log "admin prompt was declined: $_"
            $known.Remove($f.Name)   # try again next time it's dragged in
        }
    }
    Start-Sleep -Seconds 3
}
