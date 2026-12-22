# make-usb.ps1 - Windows version of the USB builder.
# Turns the Windows 11 ISO in this folder into the custom install stick:
#   Pro only, split into <4 GB pieces (FAT32, boots on any UEFI PC with Secure Boot on),
#   autounattend.xml + autowipe.cmd, and this PC's own drivers (Wi-Fi, Bluetooth, storage...).
#
#   Double-click "Win11 Custom.cmd" in the main folder (it asks for admin), or run:  .\app\make-usb.ps1
#   It opens a small Nord-coloured app: arrow keys + Enter, Q to quit.
#   .\make-usb.ps1 -Watch    turn on the folder watcher (drop an ISO in, the build starts)
#   .\make-usb.ps1 -Unwatch  turn it off
#   -Api status|build|getiso|update|repair|reboot|watchon|watchoff -Out <json>   no window: the
#   Win11 Custom.exe app runs it hidden and reads its progress from the json file.
# Everything is logged to make-usb.log in this folder.
[CmdletBinding()]
param([switch]$Watch, [switch]$Unwatch, [string]$Iso,
      # Used by Win11 Custom.exe, which runs this hidden and shows its own window:
      [string]$Api, [int]$Disk = -1, [string]$Out, [int]$Parent = 0)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
# Layout: <folder>\Win11 Custom.cmd starts this; <folder>\app holds the scripts and answer file;
# the ISO, Apps, the log and the .work folder live in <folder> itself.
$App = Split-Path -Parent $MyInvocation.MyCommand.Path
$Here = Split-Path -Parent $App
Set-Location $Here

# ---------------------------------------------------------------- folder watcher on/off (no admin needed)
$startupLink = Join-Path ([Environment]::GetFolderPath('Startup')) 'Windows USB ISO watcher.lnk'
function Install-Watcher([switch]$Start) {
    # Always points the Startup shortcut at THIS folder (so a freshly unzipped copy takes over)
    $w = New-Object -ComObject WScript.Shell
    $l = $w.CreateShortcut($startupLink)
    $l.TargetPath = 'conhost.exe'
    $l.Arguments = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$App\watch-iso.ps1`""
    $l.WorkingDirectory = $Here; $l.WindowStyle = 7; $l.Save()
    if (-not $Start) { return }
    $mine = "*$App\watch-iso.ps1*"
    $procs = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object CommandLine -like '*watch-iso.ps1*')
    # stop watchers left over from an older copy of this folder
    $procs | Where-Object { $_.CommandLine -notlike $mine } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    if (-not ($procs | Where-Object { $_.CommandLine -like $mine })) {
        Start-Process conhost.exe -ArgumentList $l.Arguments -WorkingDirectory $Here
        Start-Sleep -Seconds 3
        if (-not (Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object CommandLine -like $mine)) {
            # conhost --headless not available: plain hidden PowerShell instead (same for future sign-ins)
            $l.TargetPath = 'powershell.exe'
            $l.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$App\watch-iso.ps1`""
            $l.Save()
            Start-Process powershell.exe -ArgumentList $l.Arguments -WorkingDirectory $Here -WindowStyle Hidden
        }
    }
    Write-Host "Folder watcher is on: drag a Windows ISO into $Here and the build starts by itself." -ForegroundColor Green
}
if ($Unwatch) {
    Remove-Item $startupLink -ErrorAction SilentlyContinue
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object CommandLine -like '*watch-iso.ps1*' |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Write-Host 'Folder watcher is off.'; exit 0
}
if ($Watch) { Install-Watcher -Start; exit 0 }


# ---------------------------------------------------------------- admin
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin -and $Api) { exit 3 }
if (-not $isAdmin) {
    try { Install-Watcher -Start } catch { Write-Host "Folder watcher could not start: $_" -ForegroundColor Yellow }
    $a = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    if ($Iso) { $a += " -Iso `"$Iso`"" }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $a
    exit 0
}
try { Install-Watcher } catch { }   # shortcut only; the watcher itself runs un-elevated

$Work = Join-Path $Here '.work'
$Stage = Join-Path $Work 'stage'
$LogFile = Join-Path $Here 'make-usb.log'
New-Item -ItemType Directory -Force -Path $Work | Out-Null
function Log([string]$t) { try { Add-Content -LiteralPath $LogFile -Value ('{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $t) -Encoding UTF8 } catch { } }
Log '---- USB builder opened'

# ================================================================ the TUI
# A small window (not full screen), Nord colours, redrawn in place. Keys: arrows, Enter, Esc, Q.
$WinW = 70; $WinH = 33
if (-not $Api) {   # the console look is only for the terminal version; the exe has its own window
$Host.UI.RawUI.WindowTitle = 'Win11 Custom'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
try {
    [Console]::SetWindowSize(1, 1)
    [Console]::SetBufferSize($WinW + 1, $WinH + 1)   # one spare column, so full-width lines never wrap
    [Console]::SetWindowSize($WinW + 1, $WinH + 1)
} catch { }
Add-Type -Namespace UsbTui -Name Con -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern System.IntPtr GetStdHandle(int h);
[DllImport("kernel32.dll")] public static extern bool GetConsoleMode(System.IntPtr h, out uint m);
[DllImport("kernel32.dll")] public static extern bool SetConsoleMode(System.IntPtr h, uint m);
'@
$h = [UsbTui.Con]::GetStdHandle(-11); $mode = 0
if ([UsbTui.Con]::GetConsoleMode($h, [ref]$mode)) { [void][UsbTui.Con]::SetConsoleMode($h, $mode -bor 4) }
# Turn off QuickEdit: a stray click in a classic console window otherwise freezes the app until a key is pressed
$hin = [UsbTui.Con]::GetStdHandle(-10); $imode = 0
if ([UsbTui.Con]::GetConsoleMode($hin, [ref]$imode)) { [void][UsbTui.Con]::SetConsoleMode($hin, (($imode -band (-bnot 0x40)) -bor 0x80)) }
[Console]::CursorVisible = $false
}

$E = [char]27
function Fg([string]$hex) { "$E[38;2;$([Convert]::ToInt32($hex.Substring(1,2),16));$([Convert]::ToInt32($hex.Substring(3,2),16));$([Convert]::ToInt32($hex.Substring(5,2),16))m" }
$BG = "$E[48;2;46;52;64m"                    # nord0
$cFg = Fg '#d8dee9'; $cHi = Fg '#eceff4'; $cDim = Fg '#4c566a'; $cMut = Fg '#81a1c1'; $cAcc = Fg '#88c0d0'
$cOk = Fg '#a3be8c'; $cWarn = Fg '#ebcb8b'; $cBad = Fg '#bf616a'; $cSel = "$E[48;2;59;66;82m"   # nord1 row highlight
$cTrack = Fg '#434c5e'; $cBand = Fg '#3b4252'; $cInk = Fg '#2e3440'; $bAcc = "$E[48;2;136;192;208m"   # bar track, header band, key chips
$B1 = "$E[1m"; $B0 = "$E[22m"
$ch = @{ tl = [char]0x256D; tr = [char]0x256E; bl = [char]0x2570; br = [char]0x256F; hz = [char]0x2500; vt = [char]0x2502
         full = [char]0x2588; empty = [char]0x2591; half = [char]0x2592; dot = [char]0x25CF; ring = [char]0x25CB; ptr = [char]0x25B8; mid = [char]0x00B7
         heavy = [char]0x2501; upper = [char]0x2580; lbar = [char]0x258C; logo = [char]0x25A0 }
$Inner = $WinW - 4

# A row is a list of (text, colour) pieces (Seg); Row turns it into one padded line of the window.
# -Panel puts it inside a rounded panel (PanelTop / PanelBot); -Sel highlights it with an accent edge.
function Seg([string]$t, [string]$c = $cFg) { [pscustomobject]@{ t = $t; c = $c } }
function Row { param([object[]]$p, [switch]$Sel, [switch]$Panel)
    $width = if ($Panel) { $WinW - 8 } else { $Inner }
    $vis = 0; $sb = New-Object System.Text.StringBuilder
    foreach ($x in $p) {
        if ($null -eq $x) { continue }
        $t = [string]$x.t
        if ($vis + $t.Length -gt $width) { $t = $t.Substring(0, [Math]::Max(0, $width - $vis - 1)) + [char]0x2026 }
        [void]$sb.Append($x.c + $t); $vis += $t.Length
    }
    $rowBg = if ($Sel) { $cSel } else { $BG }
    $body = $sb.ToString() + "$rowBg" + (' ' * [Math]::Max(0, $width - $vis))
    $lead = if ($Sel) { "$rowBg$cAcc$($ch.lbar)" } else { "$rowBg " }
    if ($Panel) { "$BG  $cDim$($ch.vt)$lead$rowBg$body$BG $cDim$($ch.vt)$BG  " }
    else { "$BG $lead$rowBg$body$BG  " }
}
function Blank { Row @() }
function PanelTop([string]$title) {
    "$BG  $cDim$($ch.tl)$($ch.hz) $B1$cMut$title$B0 $cDim" + ([string]$ch.hz * [Math]::Max(0, $WinW - 9 - $title.Length)) + "$($ch.tr)  "
}
function PanelBot { "$BG  $cDim$($ch.bl)" + ([string]$ch.hz * ($WinW - 6)) + "$($ch.br)  " }
# Key hints as chips: "Enter select . Q quit" -> [Enter] select  [Q] quit
function Chips([string]$keys) {
    $known = @("$([char]0x2191)$([char]0x2193)", 'Enter', 'Esc', 'Q', 'M', 'L', 'Space')
    $sb = New-Object System.Text.StringBuilder; $vis = 2; [void]$sb.Append("$BG  ")
    foreach ($part in ($keys -split " $($ch.mid) ")) {
        $w = $part.Trim() -split ' ', 2
        if ($w[0] -in $known) { $txt = " $($w[0]) "; [void]$sb.Append("$bAcc$cInk$B1$txt$B0$BG"); $vis += $txt.Length; $part = if ($w.Count -gt 1) { " $($w[1])" } else { '' } }
        $part = "$part   "; if ($vis + $part.Length -gt $WinW) { break }
        [void]$sb.Append("$cMut$part"); $vis += $part.Length
    }
    $sb.ToString() + (' ' * [Math]::Max(0, $WinW - $vis))
}
function Frame([string]$title, [string]$right, [object[]]$rows, [string]$keys) {
    $band = "$E[48;2;59;66;82m"
    $left = "  $($ch.logo) Win11 Custom"; $rr = if ($title -ne 'Win11 Custom') { "$title$(if ($right) { " $($ch.mid) $right" })  " } elseif ($right) { "$right  " } else { '' }
    if ($left.Length + $rr.Length -gt $WinW) { $rr = $rr.Substring($rr.Length - ($WinW - $left.Length)) }
    $top = "$band$cAcc  $($ch.logo) $B1${cHi}Win11 ${cAcc}Custom$B0" + (' ' * ($WinW - $left.Length - $rr.Length)) + "$cMut$rr"
    $under = "$BG$cBand" + ([string]$ch.upper * $WinW)
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add($top); $lines.Add($under)
    foreach ($r in $rows) { if ($lines.Count -lt $WinH - 1) { $lines.Add($r) } }
    while ($lines.Count -lt $WinH - 1) { $lines.Add((Blank)) }
    $lines.Add((Chips $keys))
    [Console]::SetCursorPosition(0, 0)
    [Console]::Write(($lines -join "`n") + "$E[0m")
}
# A slim progress line: accent for done, dark track for the rest, green when finished.
function Bar([double]$f, [int]$w, [switch]$Done) {
    $f = [Math]::Max(0.0, [Math]::Min(1.0, [double]$f)); $n = [int][Math]::Floor($f * $w)
    $col = if ($Done) { $cOk } else { $cAcc }
    $pieces = @((Seg ([string]$ch.heavy * $n) $col))
    if (-not $Done -and $n -lt $w) { $p = if (([Environment]::TickCount / 400) % 2 -lt 1) { $cHi } else { $cAcc }; $pieces += , (Seg ([string]$ch.heavy) $p); $n++ }
    $pieces += , (Seg ([string]$ch.heavy * ($w - $n)) $cTrack)
    $pieces += , (Seg ('  {0,3}%' -f [int][Math]::Floor($f * 100)) "$B1$cHi")
    $pieces += , (Seg '' $B0)
    , $pieces
}
function Key { try { if ([Console]::KeyAvailable) { return [Console]::ReadKey($true) } } catch { }; $null }
function Size([double]$b) { if ($b -ge 1GB) { '{0:N1} GB' -f ($b / 1GB) } else { '{0:N0} MB' -f ($b / 1MB) } }
function Clock([TimeSpan]$t) { if ($t.TotalHours -ge 1) { '{0:h\:mm\:ss}' -f $t } else { '{0:mm\:ss}' -f $t } }
if (-not $Api) { [Console]::Write("$BG$E[2J") }

# ---------------------------------------------------------------- what's around: ISOs, sticks, watcher, last build
# ISOs in this folder, plus ones you added in the app from elsewhere (they stay where they are: .work\added-isos.txt)
function Get-Isos {
    $l = @(Get-ChildItem $Here -File -ErrorAction SilentlyContinue | Where-Object { ($_.Extension -eq '.iso' -and $_.Name -notlike '*-custom.iso') -or $_.Extension -eq '.esd' })
    $added = Join-Path $Here '.work\added-isos.txt'
    if (Test-Path $added) { foreach ($p in Get-Content $added -ErrorAction SilentlyContinue) { if ($p -and (Test-Path -LiteralPath $p -PathType Leaf)) { $l += Get-Item -LiteralPath $p } } }
    @($l | Sort-Object FullName -Unique | Sort-Object LastWriteTime -Descending)
}
function Get-Protected([string]$isoPath) {
    # Disks that hold Windows, the ISO or this folder are never offered.
    $p = @()
    $qs = @($env:SystemDrive)
    foreach ($x in @($Here, $isoPath)) { if ($x) { try { $qs += Split-Path -Qualifier $x -ErrorAction Stop } catch { } } }
    foreach ($q in $qs) {
        if (-not $q) { continue }
        try { $p += (Get-Partition -DriveLetter $q.TrimEnd(':') -ErrorAction Stop).DiskNumber } catch { }
    }
    $p
}
# Is this disk on USB? Windows reports that in different places depending on the stick, so check them all:
# the disk's bus type, the physical disk's bus type, the device path (USBSTOR / UAS "scsi" sticks hang off a
# USB parent). Internal SATA/NVMe drives match none of these.
function Test-UsbDisk($d) {
    $bus = [string]$d.BusType
    if ($bus -in 'USB', 'SD', 'MMC', '7', '12', '13') { return $true }
    if ($bus -in 'SATA', 'NVMe', 'ATA', 'RAID', '11', '17', '3', '8') { return $false }   # internal drives: never
    try { $pd = Get-PhysicalDisk -ErrorAction Stop | Where-Object { [string]$_.DeviceId -eq [string]$d.Number } | Select-Object -First 1
          if ($pd -and [string]$pd.BusType -in 'USB', 'SD', 'MMC', '7', '12', '13') { return $true } } catch { }
    if ([string]$d.Path -match 'usbstor|uaspstor|#usb') { return $true }
    try {
        $dd = Get-CimInstance Win32_DiskDrive -Filter "Index=$($d.Number)" -ErrorAction Stop
        if ($dd.InterfaceType -eq 'USB' -or $dd.PNPDeviceID -like 'USBSTOR*') { return $true }   # (not MediaType: hot-swap SATA drives call themselves removable)
        $parent = (Get-PnpDeviceProperty -InstanceId $dd.PNPDeviceID -KeyName DEVPKEY_Device_Parent -ErrorAction Stop).Data
        if ($parent -like 'USB*') { return $true }
    } catch { }
    $false
}
function Get-DiskOf([string]$path) {
    if (-not $path) { return $null }
    try { (Get-Partition -DriveLetter (Split-Path -Qualifier $path -ErrorAction Stop).TrimEnd(':') -ErrorAction Stop).DiskNumber } catch { $null }
}
# Every disk, with whether it is a usable USB stick and, if not, why (shown while waiting, so it never just sits there).
function Get-UsbReport([string]$isoPath) {
    $sys = Get-DiskOf $env:SystemDrive; $here = Get-DiskOf $Here; $iso = Get-DiskOf $isoPath
    foreach ($d in @(Get-Disk -ErrorAction SilentlyContinue | Sort-Object Number)) {
        $usb = Test-UsbDisk $d
        $why = if (-not $usb) { "internal $([string]$d.BusType) drive, never offered" }
               elseif ($d.IsBoot -or $d.IsSystem -or $sys -eq $d.Number) { 'Windows is on it' }
               elseif ($here -eq $d.Number) { 'this folder is on it' }
               elseif ($iso -eq $d.Number) { 'the ISO is on it' }
               elseif ($d.Size -lt 7GB) { 'too small (needs 8 GB)' }
               elseif ($d.Size -gt 4TB) { 'too big (over 4 TB)' }
               else { '' }
        [pscustomobject]@{ Disk = $d; Usb = $usb; Why = $why }
    }
}
function Get-Sticks([string]$isoPath) { $r = @(Get-UsbReport $isoPath); @($r | Where-Object { -not $_.Why } | ForEach-Object { $_.Disk }) }
$script:lastDiskLog = ''
function Log-Disks($rep) {
    $t = ($rep | ForEach-Object { "$($_.Disk.Number) $($_.Disk.FriendlyName) bus=$($_.Disk.BusType) $(Size $_.Disk.Size) [$(if ($_.Why) { $_.Why } else { 'usable' })]" }) -join '; '
    if ($t -ne $script:lastDiskLog) { Log "Disks: $t"; $script:lastDiskLog = $t }
}
function Folder-OnUsb { $n = Get-DiskOf $Here; if ($null -eq $n) { return $false }; $d = Get-Disk -Number $n -ErrorAction SilentlyContinue; [bool]($d -and (Test-UsbDisk $d)) }
# The stick can't be wiped while this folder (or the ISO) is on it: copy both to Downloads and restart from there.
function Move-ToPc($isoItem) {
    $dest = Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads\win11-custom'
    if ((Test-Path $dest) -and (Get-ChildItem $dest -Force -ErrorAction SilentlyContinue)) { $dest = "$dest-$(Get-Date -Format yyyyMMdd-HHmm)" }   # never mix with an older copy
    $need = (Get-ChildItem $Here -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notlike "$Work\*" } | Measure-Object Length -Sum).Sum
    if ($isoItem -and $isoItem.DirectoryName -ne $Here) { $need += $isoItem.Length }
    $free = (Get-Volume -DriveLetter $env:SystemDrive.TrimEnd(':')).SizeRemaining
    if ($free -lt $need + 15GB) { return "Not enough space on $env:SystemDrive (needs $(Size ($need + 15GB)) free). Free some space, or copy the folder yourself." }
    $rows = @((Blank), (Row @((Seg '  This folder is on the USB stick, so the stick can''t be erased.' "$B1$cWarn"), (Seg '' $B0))), (Blank),
        (Row @((Seg '  Copy it (and the ISO) to this PC and carry on from there?' $cFg))),
        (Row @((Seg "  To  $dest" $cMut))), (Row @((Seg "  Size  $(Size $need)" $cMut))))
    if (-not (Ask 'Move off the stick' $rows 'Yes, copy and carry on')) { return 'Not moved. Copy the folder off the stick to build.' }
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    $job = Start-Job -ScriptBlock { param($s, $d, $iso) robocopy $s $d /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP /XD (Join-Path $s '.work') | Out-Null
        if ($iso -and (Split-Path -Parent $iso) -ne $s) { Copy-Item -LiteralPath $iso -Destination $d -Force } } -ArgumentList $Here, $dest, $(if ($isoItem) { $isoItem.FullName })
    $t0 = Get-Date
    while ($job.State -in 'NotStarted', 'Running') {
        $done = (Get-ChildItem $dest -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
        Frame 'Copying to this PC' (Clock ((Get-Date) - $t0)) @((Blank), (Blank), (Row (@((Seg '  ')) + (Bar ($done / [Math]::Max(1.0, [double]$need)) ($Inner - 10)))), (Blank),
            (Row @((Seg "  $(Size $done) of $(Size $need)" "$B1$cHi"), (Seg '' $B0))), (Row @((Seg "  to $dest" $cMut)))) 'working...'
        Start-Sleep -Milliseconds 500
    }
    Remove-Job $job -Force
    if (-not (Test-Path "$dest\app\make-usb.ps1") -or ($isoItem -and -not (Test-Path (Join-Path $dest $isoItem.Name)))) {
        Log "Move to $dest failed"; return "Copying to $dest didn't finish. Check the space on $env:SystemDrive and try again."
    }
    Log "Moved the folder to $dest"
    $a = "-NoProfile -ExecutionPolicy Bypass -File `"$dest\app\make-usb.ps1`""
    if ($isoItem) { $a += " -Iso `"$(Join-Path $dest $isoItem.Name)`"" }
    Start-Process powershell.exe -ArgumentList $a   # already admin, so no new prompt
    [Console]::Write("$E[0m"); exit 0
}
function Watcher-On { [bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object CommandLine -like "*$App\watch-iso.ps1*") }
function Iso-Key($item) { "$($item.Name) $($item.Length) $($item.LastWriteTimeUtc.Ticks)" }
function Stick-Label($d) { $n = if ($d.FriendlyName) { $d.FriendlyName.Trim() } else { 'USB disk' }; '{0} {1} {2} (disk {3})' -f $n, $ch.mid, (Size $d.Size), $d.Number }

# ---------------------------------------------------------------- generic screens
function Pick([string]$title, [string[]]$items, [int]$sel = 0, [string]$hint = '') {
    while ($true) {
        $rows = @((Blank))
        if ($hint) { $rows += (Row @((Seg "  $hint" $cMut))); $rows += (Blank) }
        for ($i = 0; $i -lt $items.Count; $i++) {
            if ($i -eq $sel) { $rows += (Row @((Seg " $($ch.ptr) " $cAcc), (Seg $items[$i] "$B1$cHi"), (Seg '' $B0)) -Sel) }
            else { $rows += (Row @((Seg '   '), (Seg $items[$i] $cFg))) }
        }
        Frame $title '' $rows "$([char]0x2191)$([char]0x2193) move $($ch.mid) Enter choose $($ch.mid) Esc back"
        $k = [Console]::ReadKey($true)
        switch ($k.Key) {
            'UpArrow' { $sel = ($sel - 1 + $items.Count) % $items.Count }
            'DownArrow' { $sel = ($sel + 1) % $items.Count }
            'Enter' { return $sel }
            'Escape' { return -1 }
        }
    }
}
function Message([string]$title, [object[]]$rows, [string]$keys = 'Enter back') {
    Frame $title '' $rows $keys
    while ($true) { $k = [Console]::ReadKey($true); if ($k.Key -in 'Enter', 'Escape', 'Q') { return $k.Key } ; if ($k.Key -eq 'L') { Start-Process notepad.exe $LogFile } }
}
function Confirm-Erase($d) {
    $vols = @(Get-Partition -DiskNumber $d.Number -ErrorAction SilentlyContinue | Where-Object DriveLetter | ForEach-Object {
        $v = Get-Volume -DriveLetter $_.DriveLetter -ErrorAction SilentlyContinue; "$($_.DriveLetter): $($v.FileSystemLabel) ($(Size $v.Size))" })
    $typed = ''
    while ($true) {
        $rows = @((Blank),
            (Row @((Seg '  Everything on this stick will be erased.' "$B1$cBad"), (Seg '' $B0))),
            (Blank),
            (Row @((Seg '  Stick    ' $cMut), (Seg (Stick-Label $d) $cHi))))
        if ($vols) { $rows += (Row @((Seg '  Holds    ' $cMut), (Seg ($vols -join ', ') $cFg))) }
        $rows += @((Blank),
            (Row @((Seg '  Type ' $cFg), (Seg 'ERASE' "$B1$cWarn"), (Seg '' $B0), (Seg ' and press Enter to start.' $cFg))),
            (Blank),
            (Row @((Seg '    > ' $cAcc), (Seg $typed "$B1$cHi"), (Seg '_' $cAcc), (Seg '' $B0))))
        Frame 'Erase and write' '' $rows "type ERASE $($ch.mid) Enter start $($ch.mid) Esc back"
        $k = [Console]::ReadKey($true)
        if ($k.Key -eq 'Escape') { return $false }
        if ($k.Key -eq 'Enter') { if ($typed -eq 'ERASE') { return $true } else { $typed = '' }; continue }
        if ($k.Key -eq 'Backspace') { if ($typed) { $typed = $typed.Substring(0, $typed.Length - 1) }; continue }
        if ($k.KeyChar -match '[A-Za-z]' -and $typed.Length -lt 10) { $typed += ([string]$k.KeyChar).ToUpper() }
    }
}

# ---------------------------------------------------------------- the build, one progress bar
$script:Prog = @{ Frac = 0.0; Step = ''; Detail = ''; Start = Get-Date; IsoName = ''; Stick = '' }
$BuildSteps = @(@(0.03, 'Reading the ISO'), @(0.45, 'Keeping only Windows 11 Pro'), @(0.55, 'Splitting it into pieces under 4 GB'),
    @(0.64, "Adding the answer file, your apps and this PC's drivers"), @(0.94, 'Formatting and copying to the stick'), @(1.0, 'Checking every file on the stick'))
function Draw-Build([switch]$Done) {
    $p = $script:Prog
    $rows = @((Blank),
        (Row @((Seg '  ISO    ' $cMut), (Seg $p.IsoName $cFg))),
        (Row @((Seg '  Stick  ' $cMut), (Seg $p.Stick $cFg))),
        (Blank), (Blank),
        (Row (@((Seg '  ')) + (Bar $p.Frac ($Inner - 10) -Done:$Done))),
        (Blank))
    $cur = 0; while ($cur -lt $BuildSteps.Count - 1 -and $p.Frac -ge $BuildSteps[$cur][0]) { $cur++ }
    for ($i = 0; $i -lt $BuildSteps.Count; $i++) {
        if ($Done -or $i -lt $cur) { $rows += (Row @((Seg "  $($ch.dot) " $cOk), (Seg $BuildSteps[$i][1] $cDim))) }
        elseif ($i -eq $cur) {
            $rows += (Row @((Seg "  $($ch.ptr) " $cAcc), (Seg $p.Step "$B1$cHi"), (Seg '' $B0)))
            if ($p.Detail) { $rows += (Row @((Seg "    $($p.Detail)" $cMut))) }
        }
        else { $rows += (Row @((Seg "  $($ch.mid) " $cDim), (Seg $BuildSteps[$i][1] $cDim))) }
    }
    $rows += (Blank)
    if ($Done) { $rows += @((Row @((Seg "  $($p.Step)" "$B1$cOk"), (Seg '' $B0))), (Row @((Seg "  $($p.Detail)" $cMut)))) }
    else { $rows += (Row @((Seg "  Don't unplug the stick while this runs." $cDim))) }
    $title = if ($Done) { 'Stick ready' } else { 'Writing your installer' }
    Frame $title (Clock ((Get-Date) - $p.Start)) $rows $(if ($Done) { 'Enter home ' + $ch.mid + ' Q quit' } else { 'working' + [char]0x2026 })
    try { $Host.UI.RawUI.WindowTitle = ('USB builder {0}%' -f [int]($p.Frac * 100)) } catch { }
}
function Phase([string]$step, [double]$at, [string]$detail = '') {
    $script:Prog.Step = $step; $script:Prog.Detail = $detail; $script:Prog.Frac = [Math]::Max($script:Prog.Frac, $at)
    Log $step; Draw-Build
}
# Runs a long step in a background job so the bar keeps moving. $measure returns 0..1 (real progress) or $null
# (then the bar eases towards the end of the step over about $tau seconds).
function Run-Step([string]$step, [double]$from, [double]$to, [scriptblock]$job, [object[]]$jobArgs = @(), [scriptblock]$measure = $null, [double]$tau = 60, [string]$detail = '') {
    Phase $step $from $detail
    $j = Start-Job -ScriptBlock $job -ArgumentList $jobArgs
    $t0 = Get-Date; $last = [datetime]::MinValue
    while ($j.State -in 'NotStarted', 'Running') {
        $f = $null
        if ($measure -and ((Get-Date) - $last).TotalMilliseconds -ge 700) { try { $f = & $measure } catch { }; $last = Get-Date; $script:lastMeasure = $f }
        elseif ($measure) { $f = $script:lastMeasure }
        if ($null -eq $f) { $f = 1 - [Math]::Exp(-((Get-Date) - $t0).TotalSeconds / $tau) }
        $script:Prog.Frac = [Math]::Max($script:Prog.Frac, $from + ($to - $from) * [Math]::Min(0.98, [double]$f))
        Draw-Build
        try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch { }
        Start-Sleep -Milliseconds 120
    }
    $script:lastMeasure = $null
    $out = $null; $err = $null
    try { $out = Receive-Job $j -Wait -ErrorAction Stop } catch { $err = $_.Exception.Message }
    if (-not $err -and $j.State -eq 'Failed') { $err = $j.ChildJobs[0].JobStateInfo.Reason.Message }
    Remove-Job $j -Force -ErrorAction SilentlyContinue
    if ($err) { Stop-Build "$step failed: $err" }
    $script:Prog.Frac = $to; Draw-Build
    $out
}
$script:StickState = 'was not touched'
function Stop-Build([string]$t) { throw [System.InvalidOperationException]::new("STOP|$t") }

# For a stick made for another PC: that PC's network, Wi-Fi, Bluetooth and RAID/VMD drivers from the Microsoft
# Update Catalog, by the hardware IDs in its check. Newest x64 Windows 11 (or 10) driver first; a download is
# only kept if one of its .inf files names that exact hardware ID. Runs as a background job; returns log lines.
$CatalogDrivers = {
    param([string]$out, $ids)
    $ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)'; $cat = 'https://www.catalog.update.microsoft.com'
    $ProgressPreference = 'SilentlyContinue'
    function Page([string]$u, $body) {
        for ($i = 0; $i -lt 3; $i++) {
            try {
                if ($body) { return (Invoke-WebRequest -UseBasicParsing -Uri $u -Method Post -Body $body -UserAgent $ua -TimeoutSec 60).Content }
                return (Invoke-WebRequest -UseBasicParsing -Uri $u -UserAgent $ua -TimeoutSec 60).Content
            } catch { Start-Sleep 3 }
        }
        $null
    }
    function Find([string]$q) {
        $h = Page "$cat/Search.aspx?q=$([uri]::EscapeDataString($q))" $null
        if (-not $h) { return @() }
        $r = @()
        foreach ($m in [regex]::Matches($h, '<tr id="([0-9a-f-]{36})_R\d+"(.*?)</tr>', 'Singleline, IgnoreCase')) {
            $cells = @([regex]::Matches($m.Groups[2].Value, '<td[^>]*>(.*?)</td>', 'Singleline') | ForEach-Object { ([Net.WebUtility]::HtmlDecode(($_.Groups[1].Value -replace '<[^>]+>', ' ')) -replace '\s+', ' ').Trim() })
            $text = $cells -join ' | '; $date = [datetime]'1970-01-01'
            if ($text -match '\b(\d{1,2})/(\d{1,2})/(\d{4})\b') { try { $date = Get-Date -Year $Matches[3] -Month $Matches[1] -Day $Matches[2] } catch { } }
            $r += [pscustomobject]@{ Id = $m.Groups[1].Value; Text = $text; Date = $date }
        }
        $r
    }
    $log = @()
    foreach ($d in $ids) {
        $id = [string]$d.id; $desc = [string]$d.desc; $bare = $id.Split('\')[-1]
        $c = @(Find "`"$bare`""); if (-not $c) { $c = @(Find $id) }
        if (-not $c) { $log += "$desc ($id): no driver in the catalog (Windows probably has one built in)"; continue }
        $kind = if ($desc -match 'storage') { '- scsiadapter -|- hdc -|- system -|storage|raid|vmd|rst' } elseif ($desc -match '^network') { '- net -|ethernet|wireless|wlan' } else { '- net -|- bluetooth -|wireless|wlan|wifi|802\.11' }
        $c = $c | Sort-Object -Descending -Property @{ E = { $_.Text -notmatch 'arm64' } }, @{ E = { (($_.Text -split '\|')[1]) -match $kind } }, @{ E = { if ($_.Text -match 'windows 11') { 2 } elseif ($_.Text -match 'windows 10') { 1 } else { 0 } } }, @{ E = { $_.Date } }
        $got = $false
        foreach ($x in @($c | Select-Object -First 6)) {
            $payload = '[{"size":0,"languages":"","uidInfo":"' + $x.Id + '","updateID":"' + $x.Id + '"}]'
            $dlg = Page "$cat/DownloadDialog.aspx" @{ updateIDs = $payload }
            if (-not $dlg) { continue }
            foreach ($u in @([regex]::Matches($dlg, "downloadInformation\[\d+\]\.files\[\d+\]\.url\s*=\s*'([^']+)'") | ForEach-Object { $_.Groups[1].Value })) {
                $tmp = Join-Path $env:TEMP ("w11c-" + [guid]::NewGuid().ToString('N') + '.cab')
                $folder = Join-Path $out (($id + '_' + $x.Date.ToString('yyyyMMdd')) -replace '[^A-Za-z0-9_.-]+', '_')
                try {
                    Invoke-WebRequest -UseBasicParsing -Uri $u -OutFile $tmp -UserAgent $ua -TimeoutSec 300
                    New-Item -ItemType Directory -Force -Path $folder | Out-Null
                    & expand.exe $tmp -F:* $folder | Out-Null
                    $ok = $false
                    foreach ($inf in Get-ChildItem $folder -Filter *.inf -File -Recurse) {
                        $t = (Get-Content -LiteralPath $inf.FullName -Raw -ErrorAction SilentlyContinue)
                        if ($t -and $t.ToLower().Contains($id.ToLower()) -and $t.ToLower().Contains('ntamd64')) { $ok = $true; break }
                    }
                    if ($ok) { $got = $true; $log += "$desc ($id): added $($x.Text.Trim(' |').Substring(0, [Math]::Min(110, $x.Text.Trim(' |').Length)))"; break }
                    Remove-Item $folder -Recurse -Force -ErrorAction SilentlyContinue
                } catch { Remove-Item $folder -Recurse -Force -ErrorAction SilentlyContinue }
                finally { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
            }
            if ($got) { break }
        }
        if (-not $got) { $log += "$desc ($id): no usable x64 driver from the catalog (Windows may have one built in)" }
    }
    $log
}

function Build-Usb($isoItem, $disk) {
    $script:StickState = 'was not touched'
    $script:Prog = @{ Frac = 0.0; Step = ''; Detail = ''; Start = Get-Date; IsoName = "$($isoItem.Name)  ($(Size $isoItem.Length))"; Stick = (Stick-Label $disk) }
    Log "Build: $($isoItem.FullName) -> disk $($disk.Number) $($disk.FriendlyName)"
    if (-not (Test-Path "$App\autounattend.xml")) { Stop-Build "autounattend.xml is missing from $App. Extract the whole zip again." }
    $isoKey = Iso-Key $isoItem
    # Whose drivers go on the stick: this PC's (saved in the background while the image work runs), or, for a
    # stick made for another PC, that PC's hardware from its check (pc-check.json, made by Check This PC.cmd)
    # fetched from the Microsoft Update Catalog. Another PC that wasn't checked gets none.
    $prof = Get-Profile; $check = $null; $forOther = [bool]$prof.forOtherPc
    if ($forOther -and (Test-Path (Join-Path $Here 'pc-check.json'))) { try { $check = Get-Content (Join-Path $Here 'pc-check.json') -Raw -Encoding UTF8 | ConvertFrom-Json } catch { Log "pc-check.json: $($_.Exception.Message)" } }
    if ($check -and $check.dbx2011Revoked -and -not $check.db2023) {
        Stop-Build "$($check.pc) has revoked Microsoft's 2011 boot certificate but doesn't trust the 2023 one, so no Windows stick can start on it with Secure Boot on. Update that PC's firmware (BIOS) first, then run Check This PC.cmd on it again."
    }
    $boot2023 = [bool]($check -and ($check.db2023 -or $check.dbx2011Revoked))
    $drv = Join-Path $Work 'drivers'
    if (Test-Path $drv) { Remove-Item $drv -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $drv | Out-Null
    $drvJob = $null
    if (-not $forOther) {
        $drvWhat = "Saving this PC's drivers"
        $drvJob = Start-Job -ScriptBlock { param($d) Export-WindowsDriver -Online -Destination $d | Out-Null } -ArgumentList $drv
    } elseif ($check) {
        $drvWhat = "Getting $($check.pc)'s drivers from Microsoft"
        $ids = @($check.hwids.PSObject.Properties | Where-Object { $_.Name -match '^(PCI\\VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4}|USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4})$' } | ForEach-Object { @{ id = $_.Name; desc = [string]$_.Value } })
        Log "Drivers for $($check.pc) from its check: $(($ids | ForEach-Object { $_.id }) -join ', ')"
        $drvJob = Start-Job -ScriptBlock $CatalogDrivers -ArgumentList $drv, $ids
    } else {
        $drvWhat = 'No extra drivers'
        Log 'Stick for another PC that was not checked: no extra drivers.'
    }

    # ---- Windows image: Pro only, split (reused if the ISO hasn't changed)
    $built = Join-Path $Work 'stage.built'
    # A build from before the start-up image fix is never reused (its boot.wim could hold the wrong system)
    $bootOk = (Test-Path "$Stage\sources\boot.wim") -and (((dism.exe /English /Get-WimInfo /WimFile:"$Stage\sources\boot.wim" /Index:2 2>&1) -join "`n") -match '(?m)^Name\s*:\s*Microsoft Windows Setup')
    if ($bootOk -and (Test-Path $built) -and (Get-Content $built -Raw).Trim() -eq $isoKey -and (Test-Path "$Stage\sources\install.swm")) {
        Phase 'Reusing the image from last time' 0.55 'same ISO as before, so this part is skipped'
    } else {
        Phase 'Reading the ISO' 0.01
        if (Test-Path $Stage) { Remove-Item $Stage -Recurse -Force }
        Remove-Item (Join-Path $Work 'boot.patched') -ErrorAction SilentlyContinue
        foreach ($b in 'bootmgr-2011.efi', 'bootmgr-2011-root.efi', 'fonts-2011') { Remove-Item (Join-Path $Work $b) -Recurse -Force -ErrorAction SilentlyContinue }
        try {
            $free = (Get-Volume -DriveLetter (Split-Path -Qualifier $Work).TrimEnd(':') -ErrorAction Stop).SizeRemaining
            $need = [long]($isoItem.Length * 1.8) + 2GB
            if ($free -lt $need) { Stop-Build "not enough free space on $(Split-Path -Qualifier $Work) for the build: needs about $(Size $need), has $(Size $free)." }
        } catch { if ($_.Exception.Message -like 'STOP|*') { throw } }
        New-Item -ItemType Directory -Force -Path "$Stage\sources" | Out-Null
        if ($isoItem.Extension -eq '.esd') {
            # Straight from Microsoft's update servers (the Media Creation Tool's own file): one .esd holds the
            # installer files, Windows Setup's start-up image and every edition. Laid out here like an ISO.
            $esd = $isoItem.FullName
            $imgs = @(Get-WindowsImage -ImagePath $esd)
            # Exact names: 'Windows Setup Media' (the installer files) also contains 'Windows Setup', and picking it
            # as the start-up system made a stick that stopped at a blue Recovery screen (winload.efi, 0xc000000f)
            $media = $imgs | Where-Object ImageName -eq 'Windows Setup Media' | Select-Object -First 1
            $pe = $imgs | Where-Object ImageName -like 'Microsoft Windows PE (*' | Select-Object -First 1
            $setup = $imgs | Where-Object ImageName -like 'Microsoft Windows Setup (*' | Select-Object -First 1
            $pro = $imgs | Where-Object ImageName -eq 'Windows 11 Pro' | Select-Object -First 1
            if (-not ($media -and $pe -and $setup)) { Stop-Build 'this .esd is not a full Windows 11 download (no installer files in it). Download it again.' }
            if (-not $pro) { Stop-Build "no 'Windows 11 Pro' edition in this download." }
            Log "Windows 11 Pro is edition $($pro.ImageIndex) of $esd"
            Run-Step 'Unpacking the installer files' 0.01 0.05 {
                param($e, $i, $s) Expand-WindowsImage -ImagePath $e -Index $i -ApplyPath $s | Out-Null
            } @($esd, $media.ImageIndex, $Stage) $null 30 'from the Microsoft download' | Out-Null
            Remove-Item "$Stage\sources\boot.wim" -Force -ErrorAction SilentlyContinue
            Run-Step 'Building the installer start-up image' 0.05 0.10 {
                param($e, $a, $b, $w)
                Export-WindowsImage -SourceImagePath $e -SourceIndex $a -DestinationImagePath $w -CompressionType fast | Out-Null
                Export-WindowsImage -SourceImagePath $e -SourceIndex $b -DestinationImagePath $w -CompressionType fast -Setbootable | Out-Null
            } @($esd, $pe.ImageIndex, $setup.ImageIndex, "$Stage\sources\boot.wim") $null 40 'Windows Setup and its start-up system' | Out-Null
            $tmp = Join-Path $Work 'install.wim'
            Remove-Item $tmp -ErrorAction SilentlyContinue
            Run-Step 'Keeping only Windows 11 Pro' 0.10 0.45 {
                param($w, $i, $t) Export-WindowsImage -SourceImagePath $w -SourceIndex $i -DestinationImagePath $t -CompressionType fast | Out-Null
            } @($esd, $pro.ImageIndex, $tmp) $null 200 'unpacked from the compressed download' | Out-Null
            Get-ChildItem $Stage -Recurse -File | ForEach-Object { $_.IsReadOnly = $false }
        } else {
            $img = Get-DiskImage -ImagePath $isoItem.FullName -ErrorAction SilentlyContinue
            if (-not $img -or -not $img.Attached) { $img = Mount-DiskImage -ImagePath $isoItem.FullName -PassThru }   # already open in Explorer is fine too
            try {
                $letter = ($img | Get-Volume).DriveLetter
                if (-not $letter) { Start-Sleep 2; $letter = (Get-DiskImage -ImagePath $isoItem.FullName | Get-Volume).DriveLetter }
                $src = "${letter}:"
                $wim = @("$src\sources\install.wim", "$src\sources\install.esd") | Where-Object { Test-Path $_ } | Select-Object -First 1
                if (-not $wim) { Stop-Build 'this ISO has no sources\install.wim or install.esd. Is it a Windows 11 ISO?' }
                $pro = Get-WindowsImage -ImagePath $wim | Where-Object ImageName -eq 'Windows 11 Pro' | Select-Object -First 1
                if (-not $pro) { Stop-Build "no 'Windows 11 Pro' edition in this ISO." }
                Log "Windows 11 Pro is edition $($pro.ImageIndex) of $wim"
                # The installer files are copied while the Pro image is exported: both read the ISO at once
                $copyJob = Start-Job -ScriptBlock {
                    param($s, $d) robocopy $s $d /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP /XF install.wim install.esd | Out-Null; $LASTEXITCODE
                } -ArgumentList $src, $Stage
                $tmp = Join-Path $Work 'install.wim'
                Remove-Item $tmp -ErrorAction SilentlyContinue
                # A .wim keeps its own compression (no recompressing); a .esd is unpacked with fast compression,
                # which is several times quicker than max and only makes the stick copy a little bigger
                $comp = if ($wim -like '*.esd') { 'fast' } else { 'max' }
                Run-Step 'Keeping only Windows 11 Pro' 0.03 0.45 {
                    param($w, $i, $t, $c) Export-WindowsImage -SourceImagePath $w -SourceIndex $i -DestinationImagePath $t -CompressionType $c | Out-Null
                } @($wim, $pro.ImageIndex, $tmp, $comp) $null 200 'and copying the installer files at the same time' | Out-Null
                $code = Receive-Job $copyJob -Wait; Remove-Job $copyJob -Force
                if ([int]($code | Select-Object -Last 1) -ge 8) { Stop-Build "copying the ISO failed (robocopy code $code)." }
                Get-ChildItem $Stage -Recurse -File | ForEach-Object { $_.IsReadOnly = $false }
            } finally { Dismount-DiskImage -ImagePath $isoItem.FullName -ErrorAction SilentlyContinue | Out-Null }
        }
        Run-Step 'Splitting it into pieces under 4 GB' 0.45 0.55 {
            param($t, $d) Split-WindowsImage -ImagePath $t -SplitImagePath $d -FileSize 3800 | Out-Null
        } @($tmp, "$Stage\sources\install.swm") $null 40 'FAT32 sticks cannot hold files over 4 GB' | Out-Null
        Remove-Item $tmp -Force
        Remove-Item "$Work\stage.hashes" -ErrorAction SilentlyContinue
        Set-Content $built $isoKey
    }

    # ---- the stick starts straight into the Nord installer window instead of Windows Setup's blue screens.
    # Windows Setup's own startup (boot.wim, edition 2) gets a winpeshl.ini that runs autoinstall.exe; only if
    # that doesn't install (a check fails, or you press Stop) does the normal Windows Setup open.
    $bootDone = Join-Path $Work 'boot.patched'
    if (-not ((Test-Path $bootDone) -and (Get-Content $bootDone -Raw).Trim() -eq "$isoKey|3") -and (Test-Path "$Stage\sources\boot.wim")) {
        $mnt = Join-Path $Work 'bootmount'
        try {
            Get-WindowsImage -Mounted -ErrorAction SilentlyContinue | Where-Object Path -eq $mnt | ForEach-Object { Dismount-WindowsImage -Path $mnt -Discard | Out-Null }
            if (Test-Path $mnt) { Remove-Item $mnt -Recurse -Force }
            New-Item -ItemType Directory -Force -Path $mnt | Out-Null
            (Get-Item "$Stage\sources\boot.wim").IsReadOnly = $false
            Run-Step 'Making the stick start in the Win11 Magic Install window' 0.555 0.56 {
                param($w, $m)
                Mount-WindowsImage -ImagePath $w -Index 2 -Path $m | Out-Null
                $ini = "[LaunchApps]`r`n%SYSTEMROOT%\System32\wpeinit.exe`r`n%SYSTEMROOT%\System32\cmd.exe, /c %SYSTEMROOT%\System32\aw-start.cmd`r`n"
                [IO.File]::WriteAllText("$m\Windows\System32\winpeshl.ini", $ini, [Text.Encoding]::ASCII)
                $cmd = @(
                    '@echo off'
                    'rem Win11 Magic Install: start the Nord installer window from the stick; normal Windows Setup is the fallback.'
                    'rem Wait up to 3 minutes for slow USB controllers, then launch autoinstall.exe (or autowipe.cmd).'
                    'set /a T=0'
                    ':find'
                    'for %%i in (C D E F G H I J K L M N O P Q R S T U V W Y Z) do if exist %%i:\autoinstall.exe ( start "" /wait %%i:\autoinstall.exe & (if not errorlevel 1 echo.> X:\aw-ran) & goto setup )'
                    'for %%i in (C D E F G H I J K L M N O P Q R S T U V W Y Z) do if exist %%i:\autowipe.cmd ( call %%i:\autowipe.cmd & echo.> X:\aw-ran & goto setup )'
                    'set /a T+=1'
                    'if %T% LSS 120 ( ping -n 2 127.0.0.1 >nul & goto find )'
                    ':setup'
                    'if exist X:\aw-done exit /b 0'
                    'if exist X:\setup.exe ( X:\setup.exe ) else ( X:\sources\setup.exe )'
                ) -join "`r`n"
                [IO.File]::WriteAllText("$m\Windows\System32\aw-start.cmd", $cmd + "`r`n", [Text.Encoding]::ASCII)
                Dismount-WindowsImage -Path $m -Save | Out-Null
                # Written out fresh with edition 2 marked as the one the stick starts: the stick's boot menu
                # loads only the edition marked bootable, and without that mark it stops at a blue Recovery
                # screen (winload.efi, 0xc000000f) before anything runs.
                $n = "$w.new"
                Remove-Item $n -Force -ErrorAction SilentlyContinue
                Export-WindowsImage -SourceImagePath $w -SourceIndex 1 -DestinationImagePath $n -CompressionType fast | Out-Null
                Export-WindowsImage -SourceImagePath $w -SourceIndex 2 -DestinationImagePath $n -CompressionType fast -Setbootable | Out-Null
                Move-Item $n $w -Force
            } @("$Stage\sources\boot.wim", $mnt) $null 60 'so the blue Windows Setup screens never show' | Out-Null
            Set-Content $bootDone "$isoKey|3"
            Remove-Item "$Work\stage.hashes" -ErrorAction SilentlyContinue
        } catch {
            if ($_.Exception.Message -like 'STOP|Cancelled*') { throw }
            Log "Starting straight into the installer window wasn't set up ($($_.Exception.Message)); Windows Setup starts it instead."
            try { Dismount-WindowsImage -Path $mnt -Discard -ErrorAction SilentlyContinue | Out-Null } catch { }
        }
        Remove-Item $mnt -Recurse -Force -ErrorAction SilentlyContinue
    }

    # ---- which signed boot manager the stick starts with. PCs that revoked Microsoft's 2011 boot certificate
    # (KB5025885) only start one signed with "Windows UEFI CA 2023"; PCs without that certificate only start the
    # 2011 one. For a checked PC that trusts 2023, the 2023-signed files from boot.wim go in, as Microsoft's
    # Make2023BootableMedia.ps1 does; otherwise the image's own 2011-signed files stay (put back if needed).
    Set-BootManager $boot2023

    # ---- the files the stick needs to start at all, checked before anything is written to it
    Test-BootFiles $Stage

    # ---- answer file, auto-install script, your installers, this PC's drivers
    Phase 'Adding the answer file and your apps' 0.56
    Write-Answerfile
    if (Test-Path "$App\autowipe.cmd") { Copy-Item "$App\autowipe.cmd" "$Stage\autowipe.cmd" -Force }
    if (Test-Path "$App\autoinstall.exe") { Copy-Item "$App\autoinstall.exe" "$Stage\autoinstall.exe" -Force }   # the installer window
    if (Test-Path "$App\bin\w11m-fat32.exe") { Copy-Item "$App\bin\w11m-fat32.exe" "$Stage\w11m-fat32.exe" -Force }   # autowipe.cmd's own formatter
    if (Test-Path "$App\bin\win11-magic-wm.exe") {
        New-Item -ItemType Directory -Force -Path "$Stage\Setup", "$Stage\sources\`$OEM`$\`$`$\Setup\Scripts" | Out-Null
        Copy-Item "$App\bin\win11-magic-wm.exe" "$Stage\Setup\Win11 Magic Install WM.exe" -Force
        Copy-Item "$App\bin\win11-magic-wm.exe" "$Stage\sources\`$OEM`$\`$`$\Setup\Scripts\Win11 Magic Install WM.exe" -Force
    }
    if (Test-Path "$App\fonts") {   # the desktop's icon font, so the bar and dock have their icons without internet too
        New-Item -ItemType Directory -Force -Path "$Stage\Setup\Fonts", "$Stage\sources\`$OEM`$\`$`$\Fonts" | Out-Null
        Copy-Item "$App\fonts\*.ttf" "$Stage\Setup\Fonts" -Force
        Copy-Item "$App\fonts\*.ttf" "$Stage\sources\`$OEM`$\`$`$\Fonts" -Force
    }
    Remove-Item "$Stage\autowipe.done" -ErrorAction SilentlyContinue
    Write-Target
    if (Test-Path "$Stage\Apps") { Remove-Item "$Stage\Apps" -Recurse -Force }
    if (Get-ChildItem "$Here\Apps" -File -ErrorAction SilentlyContinue | Where-Object Name -ne 'README.txt') {
        Copy-Item "$Here\Apps" "$Stage\Apps" -Recurse -Force
        Log "Your own installers: $((Get-ChildItem "$Stage\Apps" -File).Name -join ', ')"
    }
    foreach ($d in '$WinPEDriver$', 'Drivers') { if (Test-Path -LiteralPath "$Stage\$d") { Remove-Item -LiteralPath "$Stage\$d" -Recurse -Force } }
    # The drivers this PC is using right now (Realtek Wi-Fi/Bluetooth, network, storage, chipset...), saved in the background
    Phase $drvWhat 0.57 'Wi-Fi, Bluetooth, network and storage'
    if ($drvJob) {
        while ($drvJob.State -in 'NotStarted', 'Running') { Draw-Build; Start-Sleep -Milliseconds 120 }
        if ($forOther) { try { foreach ($l in @(Receive-Job $drvJob -ErrorAction Stop)) { Log "  $l" } } catch { Log "Driver download: $($_.Exception.Message)" } }   # missing drivers don't stop the build
        else { try { Receive-Job $drvJob -ErrorAction Stop | Out-Null } catch { Stop-Build "Saving this PC's drivers failed: $($_.Exception.Message)" } }
        Remove-Job $drvJob -Force
    }
    $nStorage = 0; $nOther = 0
    $bootClasses = @('scsiadapter', 'hdc')
    $nonPeClasses = @('bluetooth', 'net', 'display', 'audioendpoint', 'media', 'camera', 'image', 'printer')
    foreach ($folder in Get-ChildItem $drv -Directory) {
        $infs = @(Get-ChildItem $folder.FullName -Filter *.inf -File -Recurse)
        if (-not $infs.Count) { continue }
        $classes = @()
        foreach ($inf in $infs) {
            try {
                $raw = Get-Content -LiteralPath $inf.FullName -Raw -ErrorAction Stop
                if ($raw -match '(?mi)^\s*Class\s*=\s*"?([A-Za-z0-9_]+)"?') {
                    $c = $Matches[1].ToLowerInvariant()
                    if ($classes -notcontains $c) { $classes += $c }
                }
            } catch { }
        }
        $hasBoot = [bool]($classes | Where-Object { $bootClasses -contains $_ })
        $hasBad  = [bool]($classes | Where-Object { $nonPeClasses -contains $_ })
        # Only storage controllers may go in $WinPEDriver$ (Setup stops with 0xE0000219 on non-WinPE classes)
        if ($hasBoot -and -not $hasBad) { $dest = Join-Path $Stage '$WinPEDriver$'; $nStorage++ } else { $dest = Join-Path $Stage 'Drivers'; $nOther++ }
        New-Item -ItemType Directory -Force -Path $dest | Out-Null
        Copy-Item -LiteralPath $folder.FullName -Destination $dest -Recurse -Force
    }
    Log "$nStorage storage driver(s) for Setup (`$WinPEDriver`$`), $nOther other driver(s) installed after setup (Drivers\)."

    # ---- the image pieces' SHA-256, worked out once (kept for quick rebuilds) while the stick is written
    $hashFile = Join-Path $Work 'stage.hashes'
    $hashJob = if (Test-Path $hashFile) { $null } else {
        Start-Job -ScriptBlock { param($s, $h) Get-ChildItem "$s\sources" -Filter 'install*.swm' | ForEach-Object { "$($_.Name)|$((Get-FileHash $_.FullName -Algorithm SHA256).Hash)" } | Set-Content $h } -ArgumentList $Stage, $hashFile
    }

    # ---- write the stick
    Phase 'Formatting the stick' 0.64 "disk $($disk.Number), FAT32, label WIN11CUSTOM"
    $script:StickState = 'was being erased when this stopped, so it needs writing again'
    # FAT32 so it boots everywhere with Secure Boot on. Windows only formats FAT32 up to 32 GB, which is plenty.
    try { Set-Disk -Number $disk.Number -IsOffline $false -ErrorAction SilentlyContinue; Set-Disk -Number $disk.Number -IsReadOnly $false -ErrorAction SilentlyContinue } catch { }
    Clear-Disk -Number $disk.Number -RemoveData -RemoveOEM -Confirm:$false -ErrorAction SilentlyContinue
    $d2 = Get-Disk -Number $disk.Number
    if ($d2.PartitionStyle -eq 'RAW') { Initialize-Disk -Number $disk.Number -PartitionStyle GPT } else { Set-Disk -Number $disk.Number -PartitionStyle GPT }
    $size = [Math]::Min($d2.Size - 64MB, 32GB - 1MB)
    $part = New-Partition -DiskNumber $disk.Number -Size $size -AssignDriveLetter
    for ($i = 0; $i -lt 20 -and -not (Get-Partition -DiskNumber $disk.Number -PartitionNumber $part.PartitionNumber).DriveLetter; $i++) { Start-Sleep -Milliseconds 100 }
    Format-Volume -Partition $part -FileSystem FAT32 -NewFileSystemLabel 'WIN11CUSTOM' -Confirm:$false | Out-Null
    $letter = (Get-Partition -DiskNumber $disk.Number -PartitionNumber $part.PartitionNumber).DriveLetter
    $usb = "${letter}:"
    if ($usb -eq ':') { Stop-Build 'the stick got no drive letter after formatting.' }
    $total = (Get-ChildItem -LiteralPath $Stage -Recurse -File | Measure-Object Length -Sum).Sum
    $base = (Get-Volume -DriveLetter $letter).SizeRemaining
    $script:copyStart = Get-Date
    $code = Run-Step "Copying to the stick ($usb)" 0.66 0.94 {
        param($s, $d) robocopy $s $d /E /J /MT:8 /R:2 /W:2 /NFL /NDL /NJH /NJS /NP | Out-Null; $LASTEXITCODE
    } @($Stage, "$usb\") {
        $done = $base - (Get-Volume -DriveLetter $letter).SizeRemaining
        $secs = ((Get-Date) - $script:copyStart).TotalSeconds
        if ($secs -gt 3 -and $done -gt 0) { $script:Prog.Detail = '{0} of {1}  {2}  {3:N0} MB/s' -f (Size $done), (Size $total), $ch.mid, ($done / 1MB / $secs) }
        $done / [Math]::Max(1.0, [double]$total)
    }
    if ([int]($code | Select-Object -Last 1) -ge 8) { Stop-Build "copying to the stick failed (robocopy code $code)." }

    # ---- check every file
    $script:StickState = 'was written but failed the check, so write it again (or try another stick/port)'
    if ($hashJob) { Receive-Job $hashJob -Wait -ErrorAction SilentlyContinue | Out-Null; Remove-Job $hashJob -Force }
    $check = {
        param($s, $u, $h)
        $bad = @()
        foreach ($f in Get-ChildItem -LiteralPath $s -Recurse -File) {
            $rel = $f.FullName.Substring($s.Length)
            $t = Get-Item -LiteralPath "$u$rel" -ErrorAction SilentlyContinue
            if (-not $t -or $t.Length -ne $f.Length) { $bad += $rel }
        }
        $want = @{}
        if (Test-Path $h) { foreach ($l in Get-Content $h) { $n, $v = $l -split '\|', 2; $want[$n] = $v } }
        foreach ($swm in Get-ChildItem "$s\sources" -Filter 'install*.swm') {
            $exp = if ($want[$swm.Name]) { $want[$swm.Name] } else { (Get-FileHash $swm.FullName -Algorithm SHA256).Hash }
            if ($exp -ne (Get-FileHash "$u\sources\$($swm.Name)" -Algorithm SHA256).Hash) { $bad += "\sources\$($swm.Name)" }
        }
        # the start-up files too: one bad byte in these and the stick won't start
        foreach ($rel in '\sources\boot.wim', '\efi\microsoft\boot\bcd', '\efi\boot\bootx64.efi', '\boot\boot.sdi', '\bootmgr.efi') {
            if (-not (Test-Path -LiteralPath "$s$rel")) { continue }
            $t = Get-FileHash -LiteralPath "$u$rel" -Algorithm SHA256 -ErrorAction SilentlyContinue
            if (-not $t -or $t.Hash -ne (Get-FileHash -LiteralPath "$s$rel" -Algorithm SHA256).Hash) { $bad += $rel }
        }
        $bad
    }
    $what = 'sizes, plus SHA-256 of the Windows image and start-up files'
    $bad = @(Run-Step 'Checking every file on the stick' 0.94 1.0 $check @($Stage, $usb, $hashFile) $null 40 $what | Where-Object { $_ })
    if ($bad) {
        # one bad write on an otherwise fine stick: those files are written once more and everything is checked again
        Log "Didn't match, copied again: $($bad -join ', ')"
        $bad = @(Run-Step 'Copying some files again' 0.94 0.96 {
            param($s, $u, $files)
            foreach ($rel in $files) {
                Remove-Item -LiteralPath "$u$rel" -Force -ErrorAction SilentlyContinue
                New-Item -ItemType Directory -Force -Path (Split-Path "$u$rel") | Out-Null
                Copy-Item -LiteralPath "$s$rel" "$u$rel" -Force -ErrorAction SilentlyContinue
            }
        } @($Stage, $usb, $bad) $null 60 "$($bad.Count) file(s)")
        $bad = @(Run-Step 'Checking every file on the stick' 0.96 1.0 $check @($Stage, $usb, $hashFile) $null 40 $what | Where-Object { $_ })
    }
    if ($bad) { Stop-Build "these files on the stick don't match: $(@($bad) -join ', ')" }
    # ---- the Wi-Fi this PC is on, so the new install is online by itself (no joining a network during setup).
    # Saved straight onto the stick (never into the work folder). The new install imports it and then deletes
    # the file from the stick and the PC, so the password isn't left lying around.
    try {
        $ssid = (netsh.exe wlan show interfaces) | Where-Object { $_ -match '^\s*SSID\s*:\s*(.+)$' } | ForEach-Object { $Matches[1].Trim() } | Select-Object -First 1
        if ($ssid) {
            New-Item -ItemType Directory -Force -Path "$usb\Wifi" | Out-Null
            netsh.exe wlan export profile name="$ssid" key=clear folder="$usb\Wifi" | Out-Null
            if (Get-ChildItem "$usb\Wifi" -Filter *.xml -ErrorAction SilentlyContinue) { Log "Wi-Fi '$ssid' saved to the stick for the new install." }
            else { Remove-Item "$usb\Wifi" -Recurse -Force -ErrorAction SilentlyContinue; Log "Wi-Fi '$ssid' could not be saved (the install will ask for Wi-Fi only if there's no cable)." }
        } else { Log 'Not on Wi-Fi now, so no Wi-Fi was saved to the stick.' }
    } catch { Log "Wi-Fi not saved: $($_.Exception.Message)" }
    $script:StickState = 'is ready'
    $script:Prog.Step = 'Done. Boot the PC from this stick.'
    $script:Prog.Detail = "$usb WIN11CUSTOM $($ch.mid) pick its UEFI entry in the boot menu"
    $script:Prog.Frac = 1.0
    Log "Done: stick $usb is ready."
    if ($Api) { return 'home' }
    try { [console]::Beep(880, 120); [console]::Beep(1175, 160) } catch { }
    while ($true) {
        Draw-Build -Done
        $k = Key
        if ($k -and $k.Key -in 'Enter', 'Escape') { return 'home' }
        if ($k -and $k.Key -eq 'Q') { return 'quit' }
        Start-Sleep -Milliseconds 150
    }
}

# ---------------------------------------------------------------- the extra tools on the home screen
function Ask([string]$title, [object[]]$rows, [string]$yes, [string]$no = 'No, go back') {
    $sel = 0
    while ($true) {
        $r = @($rows) + @((Blank))
        $opts = @($no, $yes)
        for ($i = 0; $i -lt 2; $i++) {
            if ($i -eq $sel) { $r += (Row @((Seg " $($ch.ptr) " $cAcc), (Seg $opts[$i] "$B1$cHi"), (Seg '' $B0)) -Sel) } else { $r += (Row @((Seg '   '), (Seg $opts[$i] $cFg))) }
        }
        Frame $title '' $r "$([char]0x2191)$([char]0x2193) move $($ch.mid) Enter choose $($ch.mid) Esc back"
        $k = [Console]::ReadKey($true)
        switch ($k.Key) { 'UpArrow' { $sel = 1 - $sel } 'DownArrow' { $sel = 1 - $sel } 'Enter' { return ($sel -eq 1) } 'Escape' { return $false } }
    }
}
$AppsDir = Join-Path $Here 'Apps'
$WingetTxt = Join-Path $AppsDir 'winget.txt'
function Get-Installers { @(Get-ChildItem $AppsDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.exe', '.msi', '.msix', '.msixbundle', '.appx', '.appxbundle' }) }
function Get-WingetIds { if (Test-Path $WingetTxt) { @(Get-Content $WingetTxt | ForEach-Object { ($_ -replace '#.*$', '').Trim() } | Where-Object { $_ }) } else { @() } }
function Add-Installers {
    Add-Type -AssemblyName System.Windows.Forms
    $d = New-Object System.Windows.Forms.OpenFileDialog
    $d.Title = 'Add installers to the stick'; $d.Multiselect = $true
    $d.Filter = 'Installers (*.exe, *.msi, *.msix, *.appx)|*.exe;*.msi;*.msix;*.msixbundle;*.appx;*.appxbundle|All files|*.*'
    $d.InitialDirectory = [Environment]::GetFolderPath('UserProfile') + '\Downloads'
    $owner = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true; ShowInTaskbar = $false }
    $n = 0
    if ($d.ShowDialog($owner) -eq 'OK') {
        New-Item -ItemType Directory -Force -Path $AppsDir | Out-Null
        foreach ($f in $d.FileNames) { Copy-Item -LiteralPath $f -Destination $AppsDir -Force; $n++; Log "Added installer $f" }
    }
    $owner.Dispose()
    if ($n) { "$n installer(s) added. They go on the stick at the next build." } else { '' }
}
function Edit-Winget {
    New-Item -ItemType Directory -Force -Path $AppsDir | Out-Null
    if (-not (Test-Path $WingetTxt)) {
        Set-Content $WingetTxt -Encoding UTF8 -Value @('# Extra apps to install from winget at first sign-in: one winget ID per line.',
            '# Find IDs with  winget search <name>  or on https://winget.run. Lines starting with # are ignored.', '# Mozilla.Firefox', '# VideoLAN.VLC', '')
    }
    Start-Process notepad.exe -ArgumentList "`"$WingetTxt`""
    'Add one winget ID per line in Notepad and save. The count here updates by itself.'
}
# ---------------------------------------------------------------- your choices (the app's "Your PC" page)
$ProfileFile = Join-Path $Here 'profile.json'
function Get-Profile {
    $p = $null
    if (Test-Path $ProfileFile) { try { $p = Get-Content $ProfileFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { } }
    if (-not $p -or -not ([string]$p.user).Trim()) {
        # Fresh Windows PC with no profile.json yet: initialize sensible defaults automatically
        $defUser = ($env:USERNAME -replace '["/\\\[\]:|<>+=;,?*@]', '').Trim()
        if (-not $defUser -or $defUser -in 'Administrator', 'DefaultAccount', 'Guest', 'User', 'Admin') { $defUser = 'Owner' }
        $defPc = (($env:COMPUTERNAME -replace '[^A-Za-z0-9-]', '').ToUpper()); if ($defPc.Length -gt 15) { $defPc = $defPc.Substring(0, 15) }; if (-not $defPc -or $defPc -match '^\d+$') { $defPc = 'WIN11-PC' }
        $p = [pscustomobject]@{
            user      = $defUser
            pc        = $defPc
            locale    = (Get-Culture).Name
            tz        = (Get-TimeZone).Id
            barLayout = 'native-top'
            theme     = 'nord'
            shellMode = 'minimal'
            disk      = [pscustomobject]@{ auto = 'nvme' }
            extras    = @()
        }
        try { [IO.File]::WriteAllText($ProfileFile, ($p | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding($false))) } catch { }
        Log "Initialized default profile.json (account '$defUser', PC '$defPc', auto-pick NVMe)"
    }
    $p
}
function Get-ImageLanguage([string]$dir, [string]$fallback) {
    foreach ($n in 'install.wim', 'install.esd', 'install.swm') {
        $f = Join-Path $dir "sources\$n"
        if (-not (Test-Path $f)) { continue }
        try {
            $i = Get-WindowsImage -ImagePath $f -ErrorAction Stop | Where-Object ImageName -eq 'Windows 11 Pro' | Select-Object -First 1
            if ($i) { $l = @((Get-WindowsImage -ImagePath $f -Index $i.ImageIndex -ErrorAction Stop).Languages); if ($l.Count -and $l[0]) { return [string]$l[0] } }
        } catch { Log "Image language: $($_.Exception.Message)" }
    }
    $fallback
}
# The answer file with your account name, PC name, region and time zone filled in
function Write-Answerfile {
    $p = Get-Profile
    $user = ([string]$p.user).Trim()
    if (-not $user) { Stop-Build 'Pick an account name first: open "Your PC" in the app.' }
    $pc = ([string]$p.pc).Trim(); if (-not $pc) { $pc = 'WIN11-PC' }
    $loc = ([string]$p.locale).Trim(); if (-not $loc) { $loc = (Get-Culture).Name }
    $tz = ([string]$p.tz).Trim(); if (-not $tz) { $tz = (Get-TimeZone).Id }
    $ui = Get-ImageLanguage $Stage $loc
    $esc = { param($v) [Security.SecurityElement]::Escape([string]$v) }
    $json = $p | ConvertTo-Json -Depth 4 -Compress
    $x = [IO.File]::ReadAllText("$App\autounattend.xml")
    $x = $x.Replace('__W11C_USER__', (& $esc $user)).Replace('__W11C_PC__', (& $esc $pc)).Replace('__W11C_LOCALE__', (& $esc $loc)).
            Replace('__W11C_UILANG__', (& $esc $ui)).Replace('__W11C_TZ__', (& $esc $tz)).Replace('__W11C_PROFILE__', (& $esc $json))
    if ($x -match '__W11C_[A-Z0-9_]+__') { Stop-Build "Answer file still has unresolved placeholder $($Matches[0])." }
    try { [void][xml]$x } catch { Stop-Build "Generated autounattend.xml is invalid XML: $($_.Exception.Message)" }
    [IO.File]::WriteAllText("$Stage\autounattend.xml", $x, (New-Object Text.UTF8Encoding($false)))
    Log "Answer file: account '$user', PC '$pc', region $loc, Windows language $ui, time zone $tz"
}
# The drive the installer may erase (target.txt); nothing picked = the normal disk screen
function Write-Target {
    $t = "$Stage\target.txt"
    Remove-Item $t -ErrorAction SilentlyContinue
    $d = (Get-Profile).disk
    if ($d -and $d.auto -eq 'nvme') {
        [IO.File]::WriteAllText($t, "MODE=AUTO_NVME`r`n", (New-Object Text.ASCIIEncoding))
        Log 'Install onto: Auto-pick on target PC (scans internal drives, favours NVMe)'
        return
    }
    if (-not $d -or -not $d.model -or -not $d.sizeGB) { Log 'Install onto: you choose during install'; return }
    $model = ([string]$d.model -replace '[^A-Za-z0-9 ._-]', ' ' -replace '\s+', ' ').Trim()
    $bus = ([string]$d.bus -replace '[^A-Za-z0-9]', '')
    [IO.File]::WriteAllText($t, "MODEL=$model`r`nBUS=$bus`r`nSIZEGB=$([int]$d.sizeGB)`r`n", (New-Object Text.ASCIIEncoding))
    Log "Install onto: $model, $bus, $([int]$d.sizeGB) GB"
}
function Set-BootManager([bool]$use2023) {
    $bx = "$Stage\efi\boot\bootx64.efi"; $fonts = "$Stage\efi\microsoft\boot\fonts"; $mark = "$Stage\efi\boot\w11c-boot2023.txt"
    $b1 = Join-Path $Work 'bootmgr-2011.efi'; $b2 = Join-Path $Work 'bootmgr-2011-root.efi'; $bf = Join-Path $Work 'fonts-2011'
    if (-not (Test-Path $b1) -and (Test-Path $bx)) {
        Copy-Item $bx $b1 -Force
        if (Test-Path "$Stage\bootmgr.efi") { Copy-Item "$Stage\bootmgr.efi" $b2 -Force }
        if (Test-Path $fonts) { Copy-Item $fonts $bf -Recurse -Force }
    }
    if (-not $use2023) {
        if (Test-Path $b1) { Copy-Item $b1 $bx -Force }
        if (Test-Path $b2) { Copy-Item $b2 "$Stage\bootmgr.efi" -Force }
        if (Test-Path $bf) { Copy-Item "$bf\*" $fonts -Recurse -Force }
        Remove-Item $mark -ErrorAction SilentlyContinue
        return
    }
    Phase 'Using the 2023-signed boot manager' 0.56 'the PC trusts Microsoft''s 2023 certificate'
    $mnt = Join-Path $Work 'boot2023mount'
    try {
        if (Test-Path $mnt) { Remove-Item $mnt -Recurse -Force }
        New-Item -ItemType Directory -Force -Path $mnt | Out-Null
        Mount-WindowsImage -ImagePath "$Stage\sources\boot.wim" -Index 2 -Path $mnt -ReadOnly | Out-Null
        $ex = "$mnt\Windows\Boot\EFI_EX\bootmgfw_EX.efi"
        if (-not (Test-Path $ex)) { throw "this Windows image has no 2023-signed boot manager (Windows\Boot\EFI_EX). Use a newer ISO." }
        Copy-Item $ex $bx -Force
        if (Test-Path "$mnt\Windows\Boot\EFI_EX\bootmgr_EX.efi") { Copy-Item "$mnt\Windows\Boot\EFI_EX\bootmgr_EX.efi" "$Stage\bootmgr.efi" -Force }
        New-Item -ItemType Directory -Force -Path $fonts | Out-Null
        foreach ($f in Get-ChildItem "$mnt\Windows\Boot\Fonts_EX" -Filter '*_EX.ttf' -ErrorAction SilentlyContinue) { Copy-Item $f.FullName (Join-Path $fonts ($f.Name -replace '_EX', '')) -Force }
        if ((Test-Path "$mnt\Windows\Boot\EFI\boot.stl") -and -not (Test-Path "$Stage\efi\microsoft\boot\boot.stl")) { Copy-Item "$mnt\Windows\Boot\EFI\boot.stl" "$Stage\efi\microsoft\boot\boot.stl" -Force }
        Set-Content $mark '2023' -Encoding ASCII   # autowipe.cmd then installs the 2023 boot manager too (bcdboot /bootex)
        Log 'Boot manager: 2023-signed (from boot.wim)'
    } catch {
        if ($_.Exception.Message -like 'STOP|*') { throw }
        Stop-Build "the 2023-signed boot manager couldn't be added: $($_.Exception.Message)"
    } finally {
        try { Dismount-WindowsImage -Path $mnt -Discard -ErrorAction SilentlyContinue | Out-Null } catch { }
        Remove-Item $mnt -Recurse -Force -ErrorAction SilentlyContinue
    }
}
function Test-BootFiles([string]$root) {
    # What a UEFI PC reads from the stick before Windows Setup starts. Any of these missing, or the start-up
    # image not marked bootable, ends at a blue Recovery screen (winload.efi, 0xc000000f) instead of the installer.
    $need = @('efi\boot\bootx64.efi', 'efi\microsoft\boot\bcd', 'boot\boot.sdi', 'sources\boot.wim')
    $miss = @($need | Where-Object { -not (Test-Path -LiteralPath (Join-Path $root $_)) })
    if ($miss) { Stop-Build "the installer's start-up files are missing ($($miss -join ', ')). Pick the ISO again or download it again." }
    $info = (dism.exe /English /Get-WimInfo /WimFile:"$(Join-Path $root 'sources\boot.wim')" /Index:2 2>&1) -join "`n"
    Log "boot.wim index 2: $(($info -split "`n" | Where-Object { $_ -match '^(Name|Bootable)' }) -join '; ')"
    if ($info -notmatch '(?m)^Name\s*:\s*Microsoft Windows Setup') {
        Remove-Item (Join-Path $Work 'boot.patched'), (Join-Path $Work 'stage.built') -ErrorAction SilentlyContinue
        Stop-Build "the installer's start-up image (boot.wim) has the wrong system in it, so the stick wouldn't start. Build again to rebuild it from the download."
    }
    if ($info -notmatch '(?m)^Bootable\s*:\s*Yes') {
        Remove-Item (Join-Path $Work 'boot.patched') -ErrorAction SilentlyContinue
        Stop-Build "the installer's start-up image (boot.wim) isn't marked as bootable, so the stick wouldn't start. Build again; if it keeps happening, pick the ISO again."
    }
}
function Get-Monitors {
    @(Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID -ErrorAction SilentlyContinue | ForEach-Object {
        ((@($_.UserFriendlyName) | Where-Object { $_ -gt 0 } | ForEach-Object { [char]$_ }) -join '').Trim()
    } | Where-Object { $_ } | Select-Object -Unique)
}
function Get-BuiltStick {
    # a stick this app has already written (label WIN11CUSTOM)
    $v = Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.FileSystemLabel -eq 'WIN11CUSTOM' -and $_.DriveLetter } | Select-Object -First 1
    if (-not $v) { return $null }
    $d = Get-Partition -DriveLetter $v.DriveLetter -ErrorAction SilentlyContinue | Get-Disk -ErrorAction SilentlyContinue
    if ($d -and $d.BusType -eq 'USB' -and (Test-Path "$($v.DriveLetter):\autounattend.xml")) { [pscustomobject]@{ Disk = $d; Letter = $v.DriveLetter } } else { $null }
}
function Restart-ToUsb($built) {
    # Find the stick in the PC's UEFI boot list and boot it once; if that can't be told apart, open the firmware menu.
    $entries = @(); $cur = $null
    foreach ($line in (bcdedit /enum firmware 2>$null)) {
        if ($line -match '^identifier\s+(\{[^}]+\})') { $cur = [pscustomobject]@{ Id = $Matches[1]; Desc = '' }; $entries += $cur }
        elseif ($cur -and $line -match '^description\s+(.+)$') { $cur.Desc = $Matches[1].Trim() }
    }
    $usbEntries = @($entries | Where-Object { $_.Desc -and $_.Desc -notmatch 'Windows Boot Manager|Network|PXE|IPv4|IPv6|Setup|Shell' -and $_.Id -ne '{fwbootmgr}' })
    $word = ($built.Disk.FriendlyName -split '\s+')[0]
    $match = @($usbEntries | Where-Object { $word -and $_.Desc -like "*$word*" })
    if ($match.Count -ne 1) { $match = @($usbEntries | Where-Object { $_.Desc -match 'USB' }) }
    $rows = @((Blank), (Row @((Seg '  Restart into the Windows installer on the stick?' "$B1$cHi"), (Seg '' $B0))), (Blank),
        (Row @((Seg '  Stick   ' $cMut), (Seg "$($built.Letter): WIN11CUSTOM $($ch.mid) $(Stick-Label $built.Disk)" $cFg))))
    if ($match.Count -eq 1) {
        $rows += (Row @((Seg '  Boots   ' $cMut), (Seg "$($match[0].Desc) (this once only)" $cFg)))
    } else {
        $rows += (Row @((Seg '  Boots   ' $cMut), (Seg 'the PC''s firmware menu: pick the USB stick there' $cFg)))
    }
    $rows += @((Blank), (Row @((Seg '  Save your work first. With the stick in, the installer wipes the' $cWarn))),
        (Row @((Seg '  drive you picked after 10 seconds unless you press N.' $cWarn))))
    if (-not (Ask 'Restart into the installer' $rows 'Yes, restart now')) { return 'Restart cancelled.' }
    Log "Restart into USB: entries=$(($usbEntries | ForEach-Object { $_.Desc }) -join '; ') chosen=$(if ($match.Count -eq 1) { $match[0].Desc } else { 'firmware menu' })"
    if ($match.Count -eq 1) { bcdedit /set '{fwbootmgr}' bootsequence $match[0].Id | Out-Null; shutdown.exe /r /t 5 /c 'Restarting into the Windows installer' }
    else { shutdown.exe /r /fw /t 5 /c 'Restarting into the firmware boot menu' }
    Frame 'Restarting' '' @((Blank), (Row @((Seg '  Restarting in 5 seconds...' $cHi)))) 'shutdown /a in a terminal cancels'
    Start-Sleep -Seconds 10
    'Restart is under way.'
}
function Repair-ThisPc {
    $rows = @((Blank), (Row @((Seg '  Run the first sign-in setup again on this PC?' "$B1$cHi"), (Seg '' $B0))), (Blank),
        (Row @((Seg '  For a PC already installed from the stick: re-installs the apps,' $cFg))),
        (Row @((Seg '  tiling desktop, bar, themes and settings, using the files in this' $cFg))),
        (Row @((Seg '  folder and your Apps folder. It runs in the background with the' $cFg))),
        (Row @((Seg '  progress window, and restarts the PC when it has finished.' $cWarn))))
    if (-not (Ask 'Repair this PC' $rows 'Yes, run setup again')) { return '' }
    Log 'Repair: running repair-setup.cmd'
    Start-Process cmd.exe -ArgumentList "/c `"`"$App\repair-setup.cmd`"`"" -WindowStyle Hidden
    'Setup is running again in the background. Watch its progress window.'
}

# ---------------------------------------------------------------- clean format: back to a normal empty USB drive
# One exFAT partition (MBR, labelled USB): works on Windows, Mac, Linux, TVs and cars, and holds files over 4 GB.
function Format-Stick($disk) {
    $script:StickState = 'was not touched'
    $script:Prog = @{ Frac = 0.0; Step = 'Erasing the stick'; Detail = (Stick-Label $disk); Start = Get-Date; IsoName = ''; Stick = (Stick-Label $disk) }
    Log "Format: disk $($disk.Number) $($disk.FriendlyName)"
    Frame 'Formatting the USB stick' '' @((Blank), (Row @((Seg '  Erasing the stick...' "$B1$cHi"), (Seg '' $B0)))) 'working'
    $script:StickState = 'was being formatted when this stopped, so format it again'
    try { Set-Disk -Number $disk.Number -IsOffline $false -ErrorAction SilentlyContinue; Set-Disk -Number $disk.Number -IsReadOnly $false -ErrorAction SilentlyContinue } catch { }
    Clear-Disk -Number $disk.Number -RemoveData -RemoveOEM -Confirm:$false -ErrorAction SilentlyContinue
    $d2 = Get-Disk -Number $disk.Number
    if ($d2.PartitionStyle -eq 'RAW') { Initialize-Disk -Number $disk.Number -PartitionStyle MBR } else { Set-Disk -Number $disk.Number -PartitionStyle MBR }
    $script:Prog.Frac = 0.4; $script:Prog.Step = 'Making one partition, exFAT'
    Frame 'Formatting the USB stick' '' @((Blank), (Row @((Seg '  Making one exFAT partition...' "$B1$cHi"), (Seg '' $B0)))) 'working'
    $part = New-Partition -DiskNumber $disk.Number -UseMaximumSize -AssignDriveLetter
    for ($i = 0; $i -lt 30 -and -not (Get-Partition -DiskNumber $disk.Number -PartitionNumber $part.PartitionNumber).DriveLetter; $i++) { Start-Sleep -Milliseconds 100 }
    Format-Volume -Partition $part -FileSystem exFAT -NewFileSystemLabel 'USB' -Confirm:$false | Out-Null
    $letter = (Get-Partition -DiskNumber $disk.Number -PartitionNumber $part.PartitionNumber).DriveLetter
    $script:StickState = 'is formatted'
    $script:Prog.Frac = 1.0; $script:Prog.Step = (Stick-Label $disk)
    $where = if ($letter) { "${letter}: USB" } else { 'USB' }
    Log "Format done: $where ($(Size (Get-Disk -Number $disk.Number).Size), exFAT)"
    "The stick is clean and empty: $where, exFAT, $(Size $d2.Size). It works on Windows, Mac, Linux and TVs."
}

# ---------------------------------------------------------------- download Windows 11 from Microsoft
# Uses Fido (github.com/pbatard/Fido, by the author of Rufus, signed by Akeo Consulting) to get the
# official download link from Microsoft's own site, then downloads the ISO from Microsoft with BITS.
function Get-Windows11 {
    $rows = @((Blank), (Row @((Seg '  Download Windows 11 from Microsoft?' "$B1$cHi"), (Seg '' $B0))), (Blank),
        (Row @((Seg '  Newest release (26H2), 64-bit, about 6 GB, in your region''s language.' $cFg))),
        (Row @((Seg '  It includes Pro. Straight from Microsoft, checked against its checksum.' $cFg))),
        (Row @((Seg '  When it has finished, the USB build starts by itself.' $cMut))))
    if (-not (Ask 'Download Windows 11' $rows 'Yes, download it')) { return '' }
    $free = (Get-PSDrive ($Here.Substring(0, 1))).Free
    if ($free -lt 9GB) { return "Not enough space: $(Size $free) free on $($Here.Substring(0, 2)), about 9 GB needed." }
    New-Item -ItemType Directory -Force -Path $Work | Out-Null
    $script:Prog = @{ Frac = 0.0; Step = 'Asking Microsoft for the download link'; Detail = "newest Windows 11, $(Get-WantedLanguage), 64-bit"; Start = Get-Date; IsoName = ''; Stick = '' }
    Frame 'Download Windows 11' '' @((Blank), (Row @((Seg '  Asking Microsoft for the download link...' "$B1$cHi"), (Seg '' $B0)))) 'working'
    # First choice: the Media Creation Tool's own source. Its catalog and files come from Microsoft's update
    # servers, which don't have the website's anti-bot check, so this works when the website says no.
    $r = Get-Windows11Esd
    if ($r -eq 'cancelled') { return 'Download cancelled.' }
    if ($r -eq 'ok') {
        $script:autoStart = $true
        return "Downloaded Windows 11 ($([IO.Path]::GetFileName($script:IsoPick))). Building the USB stick now."
    }
    Log "Media Creation Tool source: $r. Trying Microsoft's website (Fido)."
    $fido = Join-Path $Work 'Fido.ps1'
    try {
        Invoke-WebRequest -UseBasicParsing -Uri 'https://raw.githubusercontent.com/pbatard/Fido/master/Fido.ps1' -OutFile $fido -ErrorAction Stop
        # GitHub serves it with Unix line endings, but it was signed with Windows ones (CRLF): put them back,
        # so the file is byte-for-byte the signed release and the signature can be checked
        $in = [IO.File]::ReadAllBytes($fido); $ms = New-Object IO.MemoryStream ($in.Length + 4096); $prev = 0
        foreach ($c in $in) { if ($c -eq 10 -and $prev -ne 13) { $ms.WriteByte(13) }; $ms.WriteByte($c); $prev = $c }
        [IO.File]::WriteAllBytes($fido, $ms.ToArray()); $ms.Dispose()
        $sig = Get-AuthenticodeSignature $fido
        if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'Akeo') { Remove-Item $fido -Force; return Manual-Download "Fido's signature didn't check out ($($sig.Status)), so it wasn't run." }
    } catch { return Manual-Download "Couldn't reach GitHub for Fido: $($_.Exception.Message)" }

    # ---- the link: retried, and the language is picked from the list Microsoft offers today
    $url = $null; $why = ''
    for ($try = 1; $try -le 3 -and -not $url; $try++) {
        if (Test-Path -LiteralPath "$Out.cancel") { return 'Download cancelled.' }
        if ($try -gt 1) {
            $wait = @(0, 0, 10, 30, 60)[$try]
            $script:Prog.Detail = "Microsoft said no ($why). Trying again in $wait s, attempt $try of 3"
            for ($i = 0; $i -lt $wait * 4; $i++) { Frame 'Download Windows 11' '' @() 'working'; $k = Key; if ($k -and $k.Key -eq 'Escape') { return 'Download cancelled.' }; Start-Sleep -Milliseconds 250 }
        }
        # One request only (each one counts towards Microsoft's limit): Fido matches -Lang as a pattern and takes
        # the first language Microsoft lists that fits, so UK/International English is asked for in one go
        $wl = Get-WantedLanguage
        $fl = if ($wl -eq 'en-gb') { 'English International|English (United Kingdom)' } elseif ($wl -eq 'en-us') { 'English' } else { try { (New-Object Globalization.CultureInfo $wl).Parent.EnglishName } catch { 'English' } }
        $script:Prog.Detail = "newest Windows 11, $wl, 64-bit"; Frame 'Download Windows 11' '' @() 'working'
        $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $fido -Win 11 -Rel Latest -Ed Pro -Lang $fl -Arch x64 -GetUrl 2>&1 | Out-String
        if ($out -match 'Invalid Windows language') {   # neither offered today: plain English
            $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $fido -Win 11 -Rel Latest -Ed Pro -Lang 'English' -Arch x64 -GetUrl 2>&1 | Out-String
        }
        $url = ([regex]::Matches($out, 'https://\S+\.iso\S*') | Select-Object -Last 1).Value
        if (-not $url) { $url = ([regex]::Matches($out, 'https://\S+') | Select-Object -Last 1).Value }
        if (-not $url) { $why = Fido-Why $out; Log "Fido attempt $try`: $why"; if ($out -match '715-123130|Sentinel|rejected|banned|blocked') { break } }   # retrying a block only makes it last longer
    }
    Log "Download Windows 11: $(if ($url) { ($url -split '\?')[0] } else { $why })"
    if (-not $url) { return Manual-Download "Microsoft's update servers didn't work ($r), and Microsoft's website didn't give a download link ($why)." }
    $name = [IO.Path]::GetFileName(([uri]$url).AbsolutePath); if ($name -notlike '*.iso') { $name = 'Win11_EnglishInternational_x64.iso' }
    $dest = Join-Path $Here $name; $part = Join-Path $Work "$name.download"   # BITS keeps its temp file next to this, so both stay out of sight in .work
    Set-Content (Join-Path $Work "no-watch-$name") 'downloaded by the app'   # the folder watcher leaves it alone

    # ---- the download: BITS (resumes by itself after a dropped connection), then curl.exe as a second way
    $r = Download-Bits $url $part $name
    if ($r -eq 'cancelled') { return 'Download cancelled.' }
    if ($r -ne 'ok') {
        Log "BITS: $r. Trying curl."
        $r = Download-Curl $url $part $name
        if ($r -eq 'cancelled') { return 'Download cancelled.' }
    }
    if ($r -ne 'ok') { return Manual-Download "The download kept stopping ($r)." }
    $len = (Get-Item -LiteralPath $part).Length
    if ($len -lt 3GB) { Remove-Item -LiteralPath $part -Force; return Manual-Download "The file that came down was too small ($(Size $len)) to be Windows." }
    Remove-Item $dest -Force -ErrorAction SilentlyContinue
    Move-Item -LiteralPath $part -Destination $dest -Force
    Log "Downloaded $name ($(Size (Get-Item $dest).Length))"
    $script:IsoPick = $dest
    $script:autoStart = $true      # straight on to customising it and writing the USB stick
    "Downloaded $name. Building the USB stick now."
}
# The Media Creation Tool's way: Microsoft's catalog (products.cab) lists every edition and language as one
# .esd file on Microsoft's update servers, with its SHA-256. The .esd is checked against it after downloading.
function Get-EsdFile([string]$name, [string]$url, [string]$alg, [string]$want, [double]$size) {
    # Microsoft's catalog lists these files as http:// and dl.delivery.mp.microsoft.com refuses HTTPS (TLS error),
    # so the link stays as it is. Safe: the file is only kept if its hash matches the one from the catalog,
    # which comes over HTTPS from microsoft.com (or is built into this script).
    if (-not $want) { return 'no checksum to check the download against' }
    if (([uri]$url).Host -notlike '*.microsoft.com') { return "the link pointed outside Microsoft ($(([uri]$url).Host))" }
    $dest = Join-Path $Here $name; $part = Join-Path $Work "$name.download"
    Set-Content (Join-Path $Work "no-watch-$name") 'downloaded by the app'
    Log "Microsoft update servers: $name ($(Size $size))"
    $r = Download-Bits $url $part $name
    if ($r -eq 'cancelled') { return 'cancelled' }
    if ($r -ne 'ok') { $r = Download-Curl $url $part $name; if ($r -eq 'cancelled') { return 'cancelled' } }
    if ($r -ne 'ok') { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue; return "the download kept stopping ($r)" }
    $script:Prog.Step = 'Checking the download'; $script:Prog.Detail = "$alg against Microsoft's catalog"
    Frame 'Download Windows 11' '' @() 'working'
    $have = (Get-FileHash -LiteralPath $part -Algorithm $alg).Hash
    if (-not $want -or $have -ne $want) { Remove-Item -LiteralPath $part -Force; return "the download didn't match Microsoft's checksum" }
    Remove-Item $dest -Force -ErrorAction SilentlyContinue
    Move-Item -LiteralPath $part -Destination $dest -Force
    Log "Downloaded $name ($(Size (Get-Item $dest).Length)), $alg matches"
    $script:IsoPick = $dest
    'ok'
}

# The Media Creation Tool's way: Microsoft's catalog lists every edition and language as one .esd file on
# Microsoft's update servers (dl.delivery.mp.microsoft.com, the servers Windows Update uses), with its checksum.
# The language follows the region on the app's "Your PC" page (English (UK) when that's English outside the US).
# 1. English (UK) only: the newest release (26H2, 26300.9457), pinned from the current Media Creation Tool catalog
# 2. Microsoft's live catalog (fwlink): every language, and a fallback if that file is ever withdrawn
function Get-WantedLanguage {
    $l = ([string](Get-Profile).locale).ToLower(); if (-not $l) { $l = (Get-Culture).Name.ToLower() }
    if ($l -like 'en-*' -and $l -ne 'en-us') { return 'en-gb' }
    $l
}
function Get-Windows11Esd {
    $wantLang = Get-WantedLanguage
    $script:Prog.Step = "Downloading from Microsoft's update servers"; $script:Prog.Detail = "newest Windows 11, $wantLang, 64-bit"
    Frame 'Download Windows 11' '' @() 'working'
    $r = if ($wantLang -ne 'en-gb') { 'not English (UK)' } else { Get-EsdFile '26300.9457.260913-1737.26h2_ge_release_svc_refresh_CLIENTCONSUMER_RET_x64FRE_en-gb.esd' `
        'http://dl.delivery.mp.microsoft.com/filestreamingservice/files/2a0e5ba9-88b3-4255-b89c-6aab9dfdc7d0/26300.9457.260913-1737.26h2_ge_release_svc_refresh_CLIENTCONSUMER_RET_x64FRE_en-gb.esd' `
        'SHA256' '6C5D2F9A2916B3C580BF0F7B510535ABFA3F192BDF638910661E343C3C9DD226' 6237917797 }
    if ($r -in 'ok', 'cancelled') { return $r }
    Log "Newest release: $r. Trying Microsoft's live catalog."

    $cab = Join-Path $Work 'products.cab'; $xmlDir = Join-Path $Work 'products'
    $script:Prog.Step = "Asking Microsoft's update servers"; $script:Prog.Detail = 'the Media Creation Tool catalog'
    Frame 'Download Windows 11' '' @() 'working'
    $got = $false
    foreach ($u in 'https://go.microsoft.com/fwlink/?LinkId=2156292',
                   'https://download.microsoft.com/download/8e0c23e7-ddc2-45c4-b7e1-85a808b408ee/Products-Win11-24H2-6B.cab') {
        try {
            $resp = Invoke-WebRequest -UseBasicParsing -Uri $u -OutFile $cab -PassThru -TimeoutSec 60 -ErrorAction Stop
            $host_ = $resp.BaseResponse.ResponseUri.Host
            if ($host_ -and $host_ -notlike '*.microsoft.com') { throw "it came from $host_, not microsoft.com" }
            $got = $true; break
        } catch { Log "Catalog $u`: $($_.Exception.Message)" }
    }
    if (-not $got) { return "couldn't get Microsoft's catalog" }
    Remove-Item $xmlDir -Recurse -Force -ErrorAction SilentlyContinue; New-Item -ItemType Directory -Force -Path $xmlDir | Out-Null
    & expand.exe $cab -F:products.xml $xmlDir | Out-Null
    $xmlFile = Join-Path $xmlDir 'products.xml'
    if (-not (Test-Path $xmlFile)) { return 'the catalog had no products.xml' }
    $files = @(([xml](Get-Content $xmlFile -Raw)).SelectNodes('//File'))
    $pick = $null
    $langs = @($wantLang) + @($files | ForEach-Object { [string]$_.LanguageCode } | Where-Object { $_ -like "$($wantLang.Split('-')[0])-*" } | Select-Object -Unique) + @('en-gb', 'en-us')
    foreach ($lang in $langs) {
        $pick = $files | Where-Object { $_.LanguageCode -eq $lang -and $_.Architecture -eq 'x64' -and $_.Edition -eq 'Professional' -and $_.FileName -like '*CLIENTCONSUMER*' } | Select-Object -First 1
        if ($pick) { break }
    }
    if (-not $pick) { return 'no 64-bit Pro download in the catalog' }
    if ($pick.LanguageCode -ne $wantLang) { Log "No $wantLang download in the catalog; using $($pick.LanguageCode)" }
    $alg = if ($pick.Sha256) { 'SHA256' } else { 'SHA1' }
    $want = if ($pick.Sha256) { [string]$pick.Sha256 } else { [string]$pick.Sha1 }
    Get-EsdFile ([string]$pick.FileName) ([string]$pick.FilePath) $alg $want.ToUpper() ([double]$pick.Size)
}
function Fido-Why([string]$out) {
    $l = @(($out -split "`n") | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch '^Use .-' })
    if ($out -match '715-123130|Sentinel|rejected') { return 'Microsoft is refusing downloads from this internet connection for a while, after too many requests' }
    if ($l.Count) { $l[-1] } else { 'no answer' }
}
# Last resort: Microsoft's own page in the browser. Saving the ISO into this folder is all it takes after that.
function Manual-Download([string]$why) {
    Log "Download: falling back to the browser. $why"
    try { Start-Process explorer.exe 'https://www.microsoft.com/software-download/windows11' } catch { }
    "$why Microsoft's download page is open in your browser instead: under Download Windows 11 Disk Image (ISO), pick Windows 11, then English International, and save the file into $Here. The app picks it up by itself."
}
function Show-Download($got, $tot, $rate, $name, $t0) {
    $f = if ($tot -gt 0) { [Math]::Min(1.0, $got / [double]$tot) } else { 0.0 }
    $info = if ($tot -gt 0) { "$(Size $got) of $(Size $tot)" } else { Size $got }
    $script:Prog.Frac = $f; $script:Prog.Step = "Downloading $name"
    $script:Prog.Detail = "$info$(if ($rate -gt 0) { "  $($ch.mid)  $([int]($rate / 1MB)) MB/s" }), straight from Microsoft"
    Frame 'Download Windows 11' (Clock ((Get-Date) - $t0)) @((Blank), (Blank), (Row (@((Seg '  ')) + (Bar $f ($Inner - 10)))), (Blank),
        (Row @((Seg "  $info" "$B1$cHi"), (Seg $(if ($rate -gt 0) { "   $([int]($rate / 1MB)) MB/s" } else { '' }) $cMut), (Seg '' $B0))),
        (Row @((Seg "  $name, straight from Microsoft" $cMut)))) 'Esc cancel'
}
function Download-Bits([string]$url, [string]$part, [string]$name) {
    Remove-Item $part -Force -ErrorAction SilentlyContinue
    try { $job = Start-BitsTransfer -Source $url -Destination $part -Asynchronous -DisplayName 'Windows 11 ISO' -Priority Foreground -RetryInterval 60 -RetryTimeout 1800 -ErrorAction Stop }
    catch { return "BITS couldn't start: $($_.Exception.Message)" }
    $t0 = Get-Date; $last = 0.0; $lastT = $t0; $rate = 0; $resumes = 0
    while ($true) {
        $st = [string]$job.JobState
        if ($st -eq 'Transferred') { Complete-BitsTransfer $job; return 'ok' }
        if ($st -eq 'Error' -and $resumes -lt 5) { $resumes++; Log "BITS error, resuming ($resumes): $($job.ErrorDescription)"; Start-Sleep -Seconds 5; try { Resume-BitsTransfer $job -Asynchronous | Out-Null } catch { }; continue }
        if ($st -notin 'Connecting', 'Transferring', 'Queued', 'TransientError', 'Suspended') {
            $err = "$($job.ErrorDescription)".Trim(); Remove-BitsTransfer $job -ErrorAction SilentlyContinue; Remove-Item $part -Force -ErrorAction SilentlyContinue
            return $(if ($err) { $err } else { $st })
        }
        if ($st -eq 'Suspended') { try { Resume-BitsTransfer $job -Asynchronous | Out-Null } catch { } }
        $k = Key
        if ($k -and $k.Key -eq 'Escape') { Remove-BitsTransfer $job; Remove-Item $part -Force -ErrorAction SilentlyContinue; return 'cancelled' }
        # BITS reports an unknown size as UInt64.MaxValue, which doesn't fit in a [long]: use doubles, 0 = unknown
        $got = [double]$job.BytesTransferred; $tot = [double]$job.BytesTotal; if ($tot -ge 1e18) { $tot = 0 }
        $now = Get-Date; $dt = ($now - $lastT).TotalSeconds
        if ($dt -ge 1) { $rate = ($got - $last) / $dt; $last = $got; $lastT = $now }
        Show-Download $got $tot $rate $name $t0
        Start-Sleep -Milliseconds 250
    }
}
function Download-Curl([string]$url, [string]$part, [string]$name) {
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (-not (Test-Path $curl)) { return 'curl.exe is not on this PC' }
    $tot = 0.0; try { $tot = [double](@(Invoke-WebRequest -UseBasicParsing -Method Head -Uri $url -ErrorAction Stop).Headers['Content-Length'])[0] } catch { }
    $t0 = Get-Date; $last = 0L; $lastT = $t0; $rate = 0
    $p = Start-Process $curl -ArgumentList "-L -s -f -C - --retry 10 --retry-delay 5 --retry-all-errors -o `"$part`" `"$url`"" -WindowStyle Hidden -PassThru
    while (-not $p.HasExited) {
        $k = Key
        if ($k -and $k.Key -eq 'Escape') { try { $p.Kill() } catch { }; Start-Sleep 1; Remove-Item $part -Force -ErrorAction SilentlyContinue; return 'cancelled' }
        $got = if (Test-Path -LiteralPath $part) { (Get-Item -LiteralPath $part).Length } else { 0 }
        $now = Get-Date; $dt = ($now - $lastT).TotalSeconds
        if ($dt -ge 1) { $rate = ($got - $last) / $dt; $last = $got; $lastT = $now }
        Show-Download $got $tot $rate $name $t0
        Start-Sleep -Milliseconds 250
    }
    if ($p.ExitCode -ne 0) { return "curl stopped with code $($p.ExitCode)" }
    if ($tot -gt 0 -and (Get-Item -LiteralPath $part).Length -ne $tot) { return 'the file is not complete' }
    'ok'
}

function Update-ThisPc {
    # Quick update: newer scripts, keybinds, bar, borders and settings, in about 20 seconds. No app
    # reinstalls and no restart. Runs the Apply-Update.ps1 from this (newer) build.
    $script_ = Join-Path $App 'source\Apply-Update.ps1'
    if (-not (Test-Path $script_)) { return 'This build has no quick update (Apply-Update.ps1 missing).' }
    $done = 'C:\Windows\Setup\Scripts\update-desktop.done'
    $started = Get-Date
    Log 'Quick update: Apply-Update.ps1'
    try {
        $p = Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -PassThru -ErrorAction Stop `
            -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$script_`" -Source `"$(Join-Path $App 'source')`""
    } catch { return 'The update needs the admin prompt. Nothing changed.' }
    $script:Prog = @{ Frac = 0.0; Step = 'Copying the new build and restarting the desktop'; Detail = 'Apps stay as they are. The PC does not restart.'; Start = Get-Date; IsoName = ''; Stick = '' }
    $spin = '|/-\'; $i = 0
    while (-not $p.HasExited -and ((Get-Date) - $started).TotalMinutes -lt 5) {
        $t = [int]((Get-Date) - $started).TotalSeconds
        Frame 'Updating this PC' "$t s" @((Blank), (Row @((Seg "  $($spin[$i++ % 4])  " $cAcc), (Seg 'Copying the new build and restarting the desktop...' "$B1$cHi"), (Seg '' $B0))),
            (Blank), (Row @((Seg '  Apps stay as they are. The PC does not restart.' $cMut)))) 'working'
        Start-Sleep -Milliseconds 150
    }
    $r = if ((Test-Path $done) -and (Get-Item $done).LastWriteTime -ge $started) { (Get-Content $done -Raw).Trim() } else { 'no result (see C:\Windows\Setup\Scripts\update-desktop.log)' }
    Log "Quick update: $r"
    if ($r -eq 'ok') { 'This PC is updated: keys, bar, borders and settings are the new ones.' }
    elseif ($r -like 'not updated*') { "This PC was $r" }
    else { "Updated, with $r" }
}

# ---------------------------------------------------------------- API mode, for Win11 Custom.exe
# The exe shows the window; this runs hidden and writes what is going on to the -Out json file.
# Creating "<Out>.cancel" cancels a download, or a build before the stick has been touched.
if ($Api) {
    $CancelFile = "$Out.cancel"
    $utf8 = New-Object System.Text.UTF8Encoding $false
    function Write-Json($obj, [string]$path) {
        $j = ConvertTo-Json -InputObject $obj -Depth 6 -Compress
        $tmp = "$path.$PID.tmp"
        [IO.File]::WriteAllText($tmp, $j, $utf8)
        for ($n = 0; $n -lt 5; $n++) {   # the app may be reading the old one: try again a moment later
            try { Move-Item -LiteralPath $tmp -Destination $path -Force -ErrorAction Stop; return } catch { Start-Sleep -Milliseconds 40 }
        }
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
    $script:ApiKind = $Api; $script:apiLast = [datetime]::MinValue; $script:IsoPick = $null
    if (-not $script:Prog) { $script:Prog = @{ Frac = 0.0; Step = ''; Detail = ''; Start = Get-Date; IsoName = ''; Stick = '' } }
    function Write-Prog([string]$state = 'running', [string]$msg = '', [switch]$Force) {
        if (-not $Force -and ((Get-Date) - $script:apiLast).TotalMilliseconds -lt 250) { return }
        $script:apiLast = Get-Date
        $p = $script:Prog
        $cur = 0; while ($cur -lt $BuildSteps.Count - 1 -and $p.Frac -ge $BuildSteps[$cur][0]) { $cur++ }
        Write-Json @{ kind = $script:ApiKind; state = $state; message = $msg; frac = [double]$p.Frac; step = [string]$p.Step; detail = [string]$p.Detail
            iso = [string]$p.IsoName; stick = [string]$p.Stick; steps = @($BuildSteps | ForEach-Object { $_[1] }); cur = $cur
            canCancel = ($script:StickState -eq 'was not touched'); isoPath = [string]$script:IsoPick } $Out
    }
    # The terminal screens become progress reports, and the questions were already asked by the app
    function Frame([string]$title, [string]$right, [object[]]$rows, [string]$keys) { Write-Prog }
    function Draw-Build([switch]$Done) {
        if ($script:StickState -eq 'was not touched' -and (Test-Path -LiteralPath $CancelFile)) { Stop-Build 'Cancelled. Nothing on the stick was touched.' }
        Write-Prog
    }
    function Ask { $true }
    function Key { if (Test-Path -LiteralPath $CancelFile) { [pscustomobject]@{ Key = 'Escape' } } else { $null } }
    function Finish([string]$state, [string]$msg) {
        Write-Prog $state $msg -Force
        Get-Job -ErrorAction SilentlyContinue | Stop-Job -ErrorAction SilentlyContinue
        Get-Job -ErrorAction SilentlyContinue | Remove-Job -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $CancelFile -Force -ErrorAction SilentlyContinue
        exit 0
    }
    function Run-Api([scriptblock]$sb) {
        try { & $sb }
        catch {
            $msg = $_.Exception.Message
            if ($msg -like 'STOP|*') { $msg = $msg.Substring(5) } else { $msg = "$msg (line $($_.InvocationInfo.ScriptLineNumber))" }
            Log "STOPPED: $msg"
            if ($msg -like 'Cancelled*') { Finish 'cancelled' $msg }
            Finish 'failed' $(if ($script:ApiKind -in 'build', 'format') { "$msg`nThe USB stick $script:StickState." } else { $msg })
        }
    }
    switch ($Api) {
        'status' {
            # Keeps the app's home screen up to date until the app closes
            $isCustomPc = Test-Path 'C:\Windows\Setup\Scripts\firstlogon.ps1'
            $lastCache = Get-Date
            while ($true) {
                if ($Parent -and -not (Get-Process -Id $Parent -ErrorAction SilentlyContinue)) { exit 0 }
                try {
                    $isos = @(Get-Isos)
                    $pick = $null; if (Test-Path -LiteralPath "$Out.pick") { $pick = (Get-Content -LiteralPath "$Out.pick" -Raw).Trim() }
                    $isoFor = if ($pick -and (Test-Path -LiteralPath $pick)) { $pick } elseif ($isos.Count) { $isos[0].FullName } else { $null }
                    if (((Get-Date) - $lastCache).TotalSeconds -ge 10) { try { Update-HostStorageCache -ErrorAction SilentlyContinue } catch { }; $lastCache = Get-Date }
                    $rep = @(Get-UsbReport $isoFor); Log-Disks $rep
                    $builtKey = if (Test-Path "$Work\stage.built") { (Get-Content "$Work\stage.built" -Raw).Trim() } else { '' }
                    $hasSwm = Test-Path "$Stage\sources\install.swm"
                    $built = Get-BuiltStick
                    if (-not $script:monitors) { $script:monitors = @(Get-Monitors) }
                    Write-Json @{
                        here = $Here; time = (Get-Date).ToString('s')
                        isos = @($isos | ForEach-Object { @{ path = $_.FullName; name = $_.Name; size = [double]$_.Length; reuse = [bool]($hasSwm -and $builtKey -eq (Iso-Key $_)) } })
                        disks = @($rep | ForEach-Object { @{ number = [int]$_.Disk.Number; label = (Stick-Label $_.Disk); size = [double]$_.Disk.Size; usb = [bool]$_.Usb; why = [string]$_.Why
                            model = [string]$_.Disk.FriendlyName; bus = [string]$_.Disk.BusType; windows = [bool]($_.Disk.IsBoot -or $_.Disk.IsSystem) } })
                        monitors = $script:monitors
                        built = $(if ($built) { @{ number = [int]$built.Disk.Number; letter = [string]$built.Letter; label = (Stick-Label $built.Disk) } } else { $null })
                        watcher = [bool](Watcher-On); onUsb = [bool](Folder-OnUsb); customPc = [bool]$isCustomPc
                        nInst = [int](Get-Installers).Count; nWing = [int](Get-WingetIds).Count
                    } $Out
                } catch { Log "status: $($_.Exception.Message)" }
                Start-Sleep -Milliseconds 1500
            }
        }
        'build' {
            Run-Api {
                if (-not $Iso -or -not (Test-Path -LiteralPath $Iso)) { Stop-Build 'the ISO is not there any more.' }
                $isoItem = Get-Item -LiteralPath $Iso
                $rep = @(Get-UsbReport $isoItem.FullName); Log-Disks $rep
                $d = $rep | Where-Object { $_.Disk.Number -eq $Disk } | Select-Object -First 1
                if (-not $d) { Stop-Build "the USB stick (disk $Disk) isn't plugged in any more." }
                if ($d.Why) { Stop-Build "disk $Disk can't be used: $($d.Why)." }
                Build-Usb $isoItem $d.Disk | Out-Null
                Finish 'done' $script:Prog.Detail
            }
        }
        'getiso' {
            Run-Api {
                $r = Get-Windows11
                if ($script:IsoPick) { Finish 'done' $r }
                if ($r -like '*cancelled*') { Finish 'cancelled' $r }
                Finish 'failed' $r
            }
        }
        'format' {
            Run-Api {
                $rep = @(Get-UsbReport $null); Log-Disks $rep
                $d = $rep | Where-Object { $_.Disk.Number -eq $Disk } | Select-Object -First 1
                if (-not $d) { Stop-Build "the USB stick (disk $Disk) isn't plugged in any more." }
                if ($d.Why) { Stop-Build "disk $Disk can't be formatted: $($d.Why)." }
                $r = Format-Stick $d.Disk; Finish 'done' $r
            }
        }
        'update' { Run-Api { $r = Update-ThisPc; Finish $(if ($r -like 'This PC is updated*') { 'done' } else { 'failed' }) $r } }
        'repair' { Run-Api { $r = Repair-ThisPc; Finish 'done' $r } }
        'reboot' {
            Run-Api {
                $b = Get-BuiltStick
                if (-not $b) { Finish 'failed' 'No finished stick (WIN11CUSTOM) is plugged in.' }
                $r = Restart-ToUsb $b; Finish 'done' $r
            }
        }
        'watchon' {
            Run-Api {
                Install-Watcher
                Start-Process explorer.exe -ArgumentList "`"$startupLink`""   # via Explorer, so it runs un-elevated
                Start-Sleep -Seconds 2; Finish 'done' 'Folder watcher is on: drop a Windows ISO in the folder and the build starts.'
            }
        }
        'watchoff' {
            Run-Api {
                Remove-Item $startupLink -ErrorAction SilentlyContinue
                Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object CommandLine -like '*watch-iso.ps1*' | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
                Finish 'done' 'Folder watcher is off.'
            }
        }
        default { Finish 'failed' "Unknown action $Api" }
    }
    exit 0
}

# ---------------------------------------------------------------- home screen
# Safety net: anything unexpected is logged and shown on the home screen instead of closing the window.
trap { Log "ERROR: $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))"; $script:note = "Something went wrong: $($_.Exception.Message) (see the log)"; continue }
$script:IsoPick = if ($Iso -and (Test-Path -LiteralPath $Iso)) { (Get-Item -LiteralPath $Iso).FullName } else { $null }
$script:StickPick = $null
$sel = 1; $note = ''; $lastScan = [datetime]::MinValue
$autoStart = [bool]$script:IsoPick
$isCustomPc = Test-Path 'C:\Windows\Setup\Scripts\firstlogon.ps1'
while ($true) {
    if (((Get-Date) - $lastScan).TotalSeconds -ge 3) {
        $isos = Get-Isos
        if ($script:IsoPick -and -not (Test-Path -LiteralPath $script:IsoPick)) { $script:IsoPick = $null }
        $isoItem = if ($script:IsoPick) { Get-Item -LiteralPath $script:IsoPick } elseif ($isos.Count) { $isos[0] } else { $null }
        $rep = @(Get-UsbReport $(if ($isoItem) { $isoItem.FullName })); Log-Disks $rep
        $sticks = @($rep | Where-Object { -not $_.Why } | ForEach-Object { $_.Disk })
        $disk = $null
        if ($null -ne $script:StickPick) { $disk = $sticks | Where-Object { $_.Number -eq $script:StickPick } | Select-Object -First 1 }
        if (-not $disk -and $sticks.Count -ge 1) { $disk = $sticks[0] }
        $builtStick = Get-BuiltStick
        $watch = Watcher-On
        $onUsb = Folder-OnUsb
        $nInst = (Get-Installers).Count; $nWing = (Get-WingetIds).Count
        $reuse = $isoItem -and (Test-Path "$Work\stage.built") -and ((Get-Content "$Work\stage.built" -Raw).Trim() -eq (Iso-Key $isoItem)) -and (Test-Path "$Stage\sources\install.swm")
        $lastScan = Get-Date
    }
    # menu: @(action, label); action '' = a section heading (not selectable)
    $menu = New-Object System.Collections.Generic.List[object]
    $menu.Add(@('', 'USB stick'))
    $menu.Add(@('build', 'Build the USB stick'))
    $menu.Add(@('getiso', $(if ($isos.Count) { 'Download the newest Windows 11 from Microsoft' } else { 'Download Windows 11 from Microsoft (no ISO here yet)' })))
    if ($isos.Count -gt 1) { $menu.Add(@('iso', 'Choose the ISO')) }
    if ($sticks.Count -gt 1) { $menu.Add(@('stick', 'Choose the USB stick')) }
    if ($builtStick) { $menu.Add(@('reboot', 'Restart this PC into the installer')) }
    $menu.Add(@('format', 'Format a USB stick (clean, empty, exFAT)'))
    if ($onUsb) { $menu.Insert(1, @('move', 'Copy this folder off the USB stick (needed to build)')) }
    $menu.Add(@('', 'Your apps'))
    $menu.Add(@('add', 'Add installers (.exe, .msi, .msix)...'))
    $menu.Add(@('winget', 'Edit the extra winget apps list'))
    $menu.Add(@('apps', 'Open the Apps folder'))
    $menu.Add(@('', 'More'))
    $menu.Add(@('watch', $(if ($watch) { 'Turn the folder watcher off' } else { 'Turn the folder watcher on' })))
    if ($isCustomPc) { $menu.Add(@('update', 'Update this PC (quick, keeps your apps)')) }
    if ($isCustomPc) { $menu.Add(@('repair', 'Repair this PC (run setup again)')) }
    $menu.Add(@('readme', 'Read me: everything this does'))
    $menu.Add(@('log', 'Open the log'))
    $menu.Add(@('quit', 'Quit'))
    if ($sel -ge $menu.Count) { $sel = $menu.Count - 1 }
    while ($menu[$sel][0] -eq '') { $sel = ($sel + 1) % $menu.Count }

    $rows = @((Blank), (PanelTop 'Status'))
    $rows += if ($isoItem) { Row -Panel @((Seg ' ISO         ' $cMut), (Seg "$($ch.dot) " $cOk), (Seg $isoItem.Name $cHi), (Seg "  $(Size $isoItem.Length)" $cDim)) }
             else { Row -Panel @((Seg ' ISO         ' $cMut), (Seg "$($ch.ring) " $cWarn), (Seg 'none yet: drag a Windows 11 ISO into this folder' $cFg)) }
    $rows += if ($builtStick) { Row -Panel @((Seg ' USB stick   ' $cMut), (Seg "$($ch.dot) " $cOk), (Seg "$(Stick-Label $builtStick.Disk), already built" $cHi)) }
             elseif ($disk) { Row -Panel @((Seg ' USB stick   ' $cMut), (Seg "$($ch.dot) " $cOk), (Seg (Stick-Label $disk) $cHi)) }
             elseif ($onUsb) { Row -Panel @((Seg ' USB stick   ' $cMut), (Seg "$($ch.ring) " $cWarn), (Seg 'this folder is on it: copy it off first (menu)' $cFg)) }
             else { Row -Panel @((Seg ' USB stick   ' $cMut), (Seg "$($ch.ring) " $cWarn), (Seg 'none: plug one in (8 GB or bigger)' $cFg)) }
    $rows += Row -Panel @((Seg ' Your apps   ' $cMut), (Seg "$(if ($nInst + $nWing) { $ch.dot } else { $ch.ring }) " $(if ($nInst + $nWing) { $cOk } else { $cDim })), (Seg "$nInst installer(s) + $nWing winget app(s) of your own" $cFg))
    $rows += if ($watch) { Row -Panel @((Seg ' Watcher     ' $cMut), (Seg "$($ch.dot) " $cOk), (Seg 'on: dropping an ISO here starts a build' $cFg)) }
             else { Row -Panel @((Seg ' Watcher     ' $cMut), (Seg "$($ch.ring) " $cDim), (Seg 'off' $cFg)) }
    $rows += if ($reuse) { Row -Panel @((Seg ' Last build  ' $cMut), (Seg "$($ch.dot) " $cOk), (Seg 'same ISO, so the next build is quick' $cFg)) }
             else { Row -Panel @((Seg ' Last build  ' $cMut), (Seg "$($ch.ring) " $cDim), (Seg 'none for this ISO (about 10 minutes)' $cFg)) }
    for ($i = 0; $i -lt $menu.Count; $i++) {
        $label = $menu[$i][1]
        if ($menu[$i][0] -eq '') { $rows += (PanelBot); $rows += (PanelTop $label) }
        elseif ($i -eq $sel) { $rows += (Row -Panel -Sel @((Seg "$($ch.ptr) " $cAcc), (Seg $label "$B1$cHi"), (Seg '' $B0))) }
        else { $rows += (Row -Panel @((Seg '  '), (Seg $label $cFg))) }
    }
    $rows += (PanelBot)
    $rows += if ($note) { Row @((Seg "  $note" $cWarn)) } else { Blank }
    Frame 'Win11 Custom' "USB builder $($ch.mid) Nord" $rows "$([char]0x2191)$([char]0x2193) move $($ch.mid) Enter select $($ch.mid) Q quit"

    $k = Key
    $action = $null
    if ($autoStart) { $autoStart = $false; $action = 'build' }
    elseif ($k) {
        $note = ''
        switch ($k.Key) {
            'UpArrow' { do { $sel = ($sel - 1 + $menu.Count) % $menu.Count } while ($menu[$sel][0] -eq '') }
            'DownArrow' { do { $sel = ($sel + 1) % $menu.Count } while ($menu[$sel][0] -eq '') }
            'Enter' { $action = $menu[$sel][0] }
            'Q' { $action = 'quit' }
            'Escape' { $action = 'quit' }
        }
    } else { Start-Sleep -Milliseconds 100; continue }

    switch ($action) {
        'quit' { [Console]::Write("$E[0m"); Clear-Host; [Console]::CursorVisible = $true; Log '---- closed'; exit 0 }
        'log' { if (Test-Path $LogFile) { Start-Process notepad.exe $LogFile } else { $note = 'No log yet.' } }
        'move' { $note = Move-ToPc $isoItem; [Console]::Write("$BG$E[2J") }
        'readme' { Start-Process notepad.exe "`"$Here\README.md`"" }
        'apps' { New-Item -ItemType Directory -Force -Path $AppsDir | Out-Null; Start-Process explorer.exe "`"$AppsDir`"" }
        'add' { $note = Add-Installers; $lastScan = [datetime]::MinValue }
        'winget' { $note = Edit-Winget; $lastScan = [datetime]::MinValue }
        'reboot' { $note = Restart-ToUsb $builtStick; [Console]::Write("$BG$E[2J") }
        'format' {
            $fs = @(Get-Sticks $null)
            if (-not $fs.Count) { $note = 'Plug in a USB stick first. Your PC''s own drives are never offered.'; break }
            $fd = $fs[0]
            if ($fs.Count -gt 1) { $i = Pick 'Format which stick?' @($fs | ForEach-Object { Stick-Label $_ }); if ($i -lt 0) { [Console]::Write("$BG$E[2J"); break }; $fd = $fs[$i] }
            if (Confirm-Erase $fd) {
                try { $note = Format-Stick $fd } catch { $note = "Format stopped: $($_.Exception.Message). The stick $script:StickState." }
            } else { $note = 'Cancelled. Nothing was touched.' }
            [Console]::Write("$BG$E[2J"); $lastScan = [datetime]::MinValue
        }
        'update' { $note = Update-ThisPc; [Console]::Write("$BG$E[2J") }
        'getiso' { $note = Get-Windows11; $lastScan = [datetime]::MinValue; [Console]::Write("$BG$E[2J") }   # sets $autoStart when the download worked
        'repair' { $note = Repair-ThisPc; [Console]::Write("$BG$E[2J") }
        'watch' {
            if ($watch) {
                Remove-Item $startupLink -ErrorAction SilentlyContinue
                Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object CommandLine -like '*watch-iso.ps1*' | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
                $note = 'Folder watcher is off.'
            } else {
                Install-Watcher
                Start-Process explorer.exe -ArgumentList "`"$startupLink`""   # via Explorer, so it runs un-elevated
                Start-Sleep -Seconds 2; $note = 'Folder watcher is on.'
            }
            $lastScan = [datetime]::MinValue
        }
        'iso' {
            $i = Pick 'Choose the ISO' @($isos | ForEach-Object { "$($_.Name)  ($(Size $_.Length))" })
            if ($i -ge 0) { $script:IsoPick = $isos[$i].FullName; $lastScan = [datetime]::MinValue }
            [Console]::Write("$BG$E[2J")
        }
        'stick' {
            $i = Pick 'Choose the USB stick' @($sticks | ForEach-Object { Stick-Label $_ }) 0 'Only USB disks of 8 GB or more are listed. Your PC''s own drives never are.'
            if ($i -ge 0) { $script:StickPick = $sticks[$i].Number; $lastScan = [datetime]::MinValue }
            [Console]::Write("$BG$E[2J")
        }
        'build' {
            if (-not $isoItem) { $note = 'Drag a Windows 11 ISO into this folder first.'; break }
            $rep = @(Get-UsbReport $isoItem.FullName); Log-Disks $rep
            $sticks = @($rep | Where-Object { -not $_.Why } | ForEach-Object { $_.Disk })
            if ($sticks.Count -ge 1 -and -not ($disk -and ($sticks | Where-Object { $_.Number -eq $disk.Number }))) { $disk = $sticks[0] }
            if ($sticks.Count -eq 0) { $disk = $null }
            if (-not $disk) {
                # wait for a stick, live, and say why any USB disk that's plugged in can't be used
                $t0 = Get-Date
                Log "Waiting for a stick. Folder: $Here"
                $lastCache = Get-Date
                while (-not $disk) {
                    if (((Get-Date) - $lastCache).TotalSeconds -ge 5) { try { Update-HostStorageCache -ErrorAction SilentlyContinue } catch { }; $lastCache = Get-Date }
                    $rep = @(Get-UsbReport $isoItem.FullName); Log-Disks $rep
                    $sticks = @($rep | Where-Object { -not $_.Why } | ForEach-Object { $_.Disk })
                    if ($sticks.Count -ge 1) { $disk = $sticks[0]; break }   # what the screen calls usable is what gets used
                    $rows = @((Blank), (Row @((Seg '  Plug in a USB stick (8 GB or bigger).' $cHi))), (Blank),
                        (Row @((Seg "  Looking$('.' * ([int][Math]::Floor(((Get-Date) - $t0).TotalSeconds) % 4))" $cMut))))
                    $blocked = @($rep | Where-Object Why)
                    if ($rep) {
                        $rows += (Blank); $rows += (Row @((Seg '  Disks this PC can see:' $cFg)))
                        foreach ($b in $rep) {
                            $col = if ($b.Usb) { $cWarn } else { $cDim }
                            $rows += (Row @((Seg "  $($ch.ring) " $col), (Seg (Stick-Label $b.Disk) $cHi), (Seg "  $($b.Why)" $col)))
                        }
                        if (-not ($rep | Where-Object Usb)) { $rows += (Blank); $rows += (Row @((Seg '  No USB disk at all: try another port (a back-panel one), then wait 5 s.' $cMut))) }
                    }
                    $canMove = [bool]($blocked | Where-Object { $_.Why -in 'this folder is on it', 'the ISO is on it' })
                    if ($canMove) { $rows += (Blank); $rows += (Row @((Seg '  Press M to copy this folder and the ISO to this PC and carry on.' "$B1$cAcc"), (Seg '' $B0))) }
                    Frame 'Waiting for a USB stick' '' $rows $(if ($canMove) { "M move to this PC $($ch.mid) Esc back" } else { 'Esc back' })
                    $k2 = Key
                    if ($k2 -and $k2.Key -eq 'Escape') { break }
                    if ($k2 -and $k2.Key -eq 'M' -and $canMove) { $note = Move-ToPc $isoItem; [Console]::Write("$BG$E[2J"); break }
                    Start-Sleep -Milliseconds 400
                }
                [Console]::Write("$BG$E[2J")
                if (-not $disk) { break }
                if ($sticks.Count -gt 1) {
                    $i = Pick 'Choose the USB stick' @($sticks | ForEach-Object { Stick-Label $_ }); if ($i -lt 0) { break }; $disk = $sticks[$i]; $script:StickPick = $disk.Number
                }
            }
            if ($sticks.Count -gt 1 -and $script:StickPick -eq $null) {
                $i = Pick 'Which USB stick?' @($sticks | ForEach-Object { Stick-Label $_ }) 0 'More than one stick is plugged in.'
                if ($i -lt 0) { break }; $disk = $sticks[$i]; $script:StickPick = $disk.Number
            }
            if (-not (Confirm-Erase $disk)) { $note = 'Cancelled. Nothing was touched.'; break }
            $r = $null
            try { $r = Build-Usb $isoItem $disk }
            catch {
                $msg = $_.Exception.Message
                if ($msg -like 'STOP|*') { $msg = $msg.Substring(5) } else { $msg = "$msg (line $($_.InvocationInfo.ScriptLineNumber))" }
                Log "STOPPED: $msg"
                $words = @(); $line = ''
                foreach ($w in ($msg -split ' ')) { if (($line + ' ' + $w).Length -gt $Inner - 6) { $words += $line; $line = $w } else { $line = ($line + ' ' + $w).Trim() } }
                $words += $line
                $rows2 = @((Blank), (Row @((Seg '  Stopped' "$B1$cBad"), (Seg '' $B0))), (Blank))
                foreach ($l in $words) { $rows2 += (Row @((Seg "  $l" $cFg))) }
                $rows2 += @((Blank), (Row @((Seg "  The USB stick $script:StickState." $cWarn))))
                $r = if ((Message 'Something went wrong' $rows2 "Enter home $($ch.mid) L log $($ch.mid) Q quit") -eq 'Q') { 'quit' } else { 'home' }
            }
            [Console]::Write("$BG$E[2J")
            if ($r -eq 'quit') { [Console]::Write("$E[0m"); Clear-Host; [Console]::CursorVisible = $true; exit 0 }
            $lastScan = [datetime]::MinValue
        }
    }
}
