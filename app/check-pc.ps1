# check-pc.ps1 - run on the PC that Windows is going to be installed on, BEFORE you build the stick
# somewhere else (for example on a Linux laptop). It changes nothing. It writes pc-check.json with what
# the stick needs to know about this PC, so it works first time:
#   - its drives, named exactly as the installer on the stick sees them (for "Install onto")
#   - the hardware IDs of its network, Wi-Fi, Bluetooth and storage controllers (their Windows drivers
#     are then downloaded from the Microsoft Update Catalog and put on the stick)
#   - Secure Boot: whether its firmware trusts the 2023 Microsoft certificate and whether the old 2011
#     one has been revoked (decides which signed boot manager the stick starts with)
#   - its monitors, licence edition, firmware mode, BitLocker on other drives, RAID/VMD
# pc-check.json is saved next to this kit and on every USB stick that is plugged in.
param([string]$Out = '')
$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)

# Reading Secure Boot variables and BitLocker needs admin: ask once
try { $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } catch { $admin = $true }
if (-not $admin) {
    try {
        Start-Process powershell.exe -Verb RunAs -Wait -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$($MyInvocation.MyCommand.Path)`"", '-Out', "`"$Out`"")
        exit 0
    } catch { Write-Host 'Carrying on without admin rights: Secure Boot and BitLocker are not checked.' -ForegroundColor Yellow }
}

$r = [ordered]@{ version = 1; source = 'windows'; checked = (Get-Date).ToString('s'); pc = $env:COMPUTERNAME }
$warn = New-Object System.Collections.Generic.List[string]

# ---- firmware and Secure Boot
$r.firmware = if ($env:firmware_type) { $env:firmware_type } else { 'unknown' }
try { $r.secureBoot = [bool](Confirm-SecureBootUEFI -ErrorAction Stop) } catch { $r.secureBoot = $null }
function VarText([string]$name) {
    try { $b = (Get-SecureBootUEFI -Name $name -ErrorAction Stop).Bytes; return [Text.Encoding]::ASCII.GetString($b) } catch { return $null }
}
$db = VarText 'db'; $dbx = VarText 'dbx'
$r.db2023 = if ($null -ne $db) { $db -match 'Windows UEFI CA 2023' } else { $null }
$r.dbx2011Revoked = if ($null -ne $dbx) { $dbx -match 'Windows Production PCA 2011' } else { $null }
if ($r.firmware -ne 'UEFI') { $warn.Add('This PC started Windows in legacy BIOS mode. Switch the firmware to UEFI (turn off CSM) before booting the stick.') }
if ($r.dbx2011Revoked) { $warn.Add('This PC has revoked the 2011 Microsoft boot certificate, so the stick must start with the 2023-signed boot manager (the app picks it automatically).') }

# ---- drives, named the way the installer on the stick sees them (diskpart: model, Type = bus, size)
$disks = @()
foreach ($d in (Get-Disk | Sort-Object Number)) {
    if ($d.BusType -in 'USB', 'SD', 'MMC', 'File Backed Virtual') { continue }
    $disks += [ordered]@{
        model  = ($d.FriendlyName -replace '\s+', ' ').Trim()
        bus    = [string]$d.BusType
        sizeGB = [int][math]::Round($d.Size / 1GB)
        number = $d.Number
        windows = [bool]($d.IsBoot -or $d.IsSystem)
        style  = [string]$d.PartitionStyle
    }
}
$r.disks = $disks
$dupes = $disks | Group-Object { "$($_.model)|$($_.bus)" } | Where-Object Count -gt 1
if ($dupes) { $warn.Add('Two drives have the same model, so the installer can''t tell them apart: you pick the drive in Windows Setup.') }

# ---- BitLocker on drives that are NOT erased (their data stays, but you need the recovery key after reinstalling)
try {
    $bl = @(Get-BitLockerVolume -ErrorAction Stop | Where-Object { $_.ProtectionStatus -eq 'On' -or $_.VolumeStatus -ne 'FullyDecrypted' })
    $r.bitlocker = @($bl | ForEach-Object { [string]$_.MountPoint })
    if ($bl) { $warn.Add("BitLocker is on for $($r.bitlocker -join ', '). Back up the recovery keys (manage-bde -protectors -get $($r.bitlocker[0])) before reinstalling, or drives you keep will stay locked.") }
} catch { $r.bitlocker = $null }

# ---- hardware that may need a driver: network, Wi-Fi, Bluetooth, storage controllers (RAID / Intel VMD / AMD RAID)
$hw = [ordered]@{}
$devs = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object {
    ($_.Class -in 'Net', 'Bluetooth', 'SCSIAdapter', 'HDC' -or ($_.Class -eq 'System' -and $_.FriendlyName -match 'VMD|Volume Management Device|Rapid Storage|RAID')) -and $_.InstanceId -match '^(PCI|USB)\\'
}
foreach ($p in $devs) {
    $id = $null
    if ($p.InstanceId -match '^PCI\\VEN_([0-9A-Fa-f]{4})&DEV_([0-9A-Fa-f]{4})') { $id = "PCI\VEN_$($Matches[1].ToUpper())&DEV_$($Matches[2].ToUpper())" }
    elseif ($p.InstanceId -match '^USB\\VID_([0-9A-Fa-f]{4})&PID_([0-9A-Fa-f]{4})') { $id = "USB\VID_$($Matches[1].ToUpper())&PID_$($Matches[2].ToUpper())" }
    if (-not $id -or $hw.Contains($id)) { continue }
    $kind = switch ($p.Class) { 'Net' { 'network adapter' } 'Bluetooth' { 'bluetooth' } default { 'storage controller (RAID/VMD)' } }
    if ($p.Class -eq 'HDC' -and $p.FriendlyName -notmatch 'RAID|VMD|RST|Rapid Storage') { continue }   # standard AHCI: Windows has those
    if ($p.Class -eq 'SCSIAdapter' -and $p.FriendlyName -match 'Standard NVM Express|Microsoft Storage Spaces|Microsoft Virtual|UAS ') { continue }
    $hw[$id] = "$kind`: $($p.FriendlyName)"
}
$r.hwids = $hw
if ($hw.Values -match 'RAID/VMD') { $r.raidOrVmd = $true; $warn.Add('A RAID / Intel VMD storage controller is on: its driver goes on the stick so the installer can see the drives.') }
if (-not ($hw.Values -match '^network adapter')) { $warn.Add('No network adapter was found. The new Windows will start offline: plug in Ethernet or a USB Wi-Fi adapter Windows supports.') }

# ---- connected USB peripherals & motherboard (for Scan-Hardware / guided onboarding app recommendations)
$periphs = @()
try {
    $seenVid = @{}
    foreach ($u in (Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object { $_.PNPDeviceID -match '^USB\\VID_([0-9A-Fa-f]{4})&PID_([0-9A-Fa-f]{4})' })) {
        if ($u.PNPDeviceID -match '^USB\\VID_([0-9A-Fa-f]{4})&PID_([0-9A-Fa-f]{4})') {
            $k = "$($Matches[1].ToUpper()):$($Matches[2].ToUpper())"
            if (-not $seenVid.ContainsKey($k)) {
                $seenVid[$k] = $true
                $periphs += [ordered]@{ vid = $Matches[1].ToUpper(); pid = $Matches[2].ToUpper(); name = if ($u.Name) { $u.Name } else { $u.Description } }
            }
        }
    }
} catch { }
$r.peripherals = $periphs
try {
    $bb = Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($bb) { $r.motherboard = ("$($bb.Manufacturer) $($bb.Product)").Trim() }
} catch { }

# ---- monitors (names as Windows shows them, for "Main screen")
$mons = @()
try {
    foreach ($m in (Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID -ErrorAction Stop)) {
        $n = (($m.UserFriendlyName | Where-Object { $_ -ne 0 } | ForEach-Object { [char]$_ }) -join '').Trim()
        if ($n -and $mons -notcontains $n) { $mons += $n }
    }
} catch { }
$r.monitors = $mons

# ---- licence: the stick installs Pro; a Home licence won't activate it
try {
    $lic = Get-CimInstance SoftwareLicensingProduct -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL" -ErrorAction Stop | Select-Object -First 1
    $r.edition = (Get-CimInstance Win32_OperatingSystem).Caption
    $r.licensed = ($lic.LicenseStatus -eq 1)
    if ($r.edition -match 'Home') { $warn.Add('This PC has a Windows Home licence. The stick installs Pro, which will not activate without a Pro licence (it still works, with a watermark).') }
} catch { }

$r.memoryGB = [int][math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
try { $t = Get-Tpm -ErrorAction Stop; $r.tpm = [bool]$t.TpmPresent } catch { $r.tpm = $null }
$r.warnings = $warn

# ---- save: next to the kit, and on every USB stick plugged in
$json = $r | ConvertTo-Json -Depth 5
$targets = @()
if ($Out) { $targets += $Out } else { $targets += (Join-Path $here 'pc-check.json') }
foreach ($v in (Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveType -eq 'Removable' -and $_.DriveLetter })) { $targets += "$($v.DriveLetter):\pc-check.json" }
foreach ($t in $targets) { try { [IO.File]::WriteAllText($t, $json, (New-Object Text.UTF8Encoding($false))); Write-Host "Saved $t" -ForegroundColor Green } catch { Write-Host "Couldn't save $t" -ForegroundColor Yellow } }

Write-Host ''
Write-Host "  $($r.pc): $($disks.Count) drive(s), $($hw.Count) device(s) that may need drivers, Secure Boot $(if ($r.secureBoot) {'on'} else {'off'})"
foreach ($d in $disks) { Write-Host ("    {0}  {1} GB  {2}{3}" -f $d.model, $d.sizeGB, $d.bus, $(if ($d.windows) { '  (Windows is on it now)' } else { '' })) }
foreach ($w in $warn) { Write-Host "  ! $w" -ForegroundColor Yellow }
Write-Host ''
Write-Host '  Copy pc-check.json into the win11-custom folder on the PC that builds the stick,'
Write-Host '  or press "Read the other PC''s check" on the Your PC page there.'
Write-Host ''
Read-Host '  Press Enter to close'
