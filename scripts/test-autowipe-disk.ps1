# Runs the four disk layouts in app\autowipe.cmd through the real diskpart and format, on a new virtual disk file.
# Needs administrator rights and the letters S:, W: and X: free. CI only: it stops anywhere else unless you pass -Force.
param([switch]$Force)
$ErrorActionPreference = 'Stop'
if (-not $env:GITHUB_ACTIONS -and -not $Force) { throw 'This runs real diskpart commands (on a virtual disk). Pass -Force to run it here.' }
foreach ($d in 'S', 'W', 'X') { if (Test-Path "${d}:\") { throw "Drive letter ${d}: is in use; the test needs it." } }
$src = [IO.File]::ReadAllText("$PSScriptRoot\..\app\autowipe.cmd")
$vhd = "$env:TEMP\autowipe-test-$PID.vhdx"
$txt = "$env:TEMP\autowipe-test-$PID.txt"
$x = "$env:TEMP\autowipe-test-$PID-x"      # stands in for Windows PE's X:
New-Item -ItemType Directory -Force $x | Out-Null; subst X: $x

function Invoke-Diskpart([string]$Text) {
    [IO.File]::WriteAllText($txt, $Text)
    $script:out = (diskpart /s $txt | Where-Object { $_ }) -join "`n"
    $script:code = $LASTEXITCODE
}
# the lines a "( echo ... )> X:\file" block writes, with the letters and disk filled in
function Get-Block([string]$File, [string]$Clean) {
    $m = [regex]::Match($src, "(?s)\r\n\(\r\n((?:echo [^\r\n]*\r\n)+)\)> X:\\$([regex]::Escape($File))")
    if (-not $m.Success) { throw "autowipe.cmd has no block that writes $File" }
    ($m.Groups[1].Value -replace '(?m)^echo ', '').Replace('%TARGET%', "$n").Replace('%SL%', 'S').Replace('%WL%', 'W').Replace('%CLEAN%', $Clean)
}
# runs a layout through autowipe.cmd's own :layout, so its retry when a drive letter is still in use is tested too
function Invoke-Layout([string]$Text) {
    [IO.File]::WriteAllText("$x\layout.txt", $Text)
    $m = [regex]::Match($src, '(?s)\r\n(:layout\r\n.*?)\r\nrem ---- format both partitions')
    if (-not $m.Success) { throw 'autowipe.cmd has no :layout' }
    [IO.File]::WriteAllText("$x\run.cmd", "@echo off`r`nsetlocal EnableExtensions EnableDelayedExpansion`r`nset `"LOG=X:\log.txt`"`r`nset `"SL=S`"`r`nset `"WL=W`"`r`ncall :layout X:\layout.txt `"layout`"`r`nif defined LY exit 0`r`nexit !LE!`r`n" + $m.Groups[1].Value)
    Remove-Item "$x\log.txt" -ErrorAction SilentlyContinue
    cmd /d /c X:\run.cmd
    $script:code = $LASTEXITCODE
    $script:out = [IO.File]::ReadAllText("$x\log.txt")
    if ($out -match 'the same layout runs again') { Write-Host '      a drive letter was still in use; the layout ran again' }
}
# :own_ntfs from autowipe.cmd as it is: our own NTFS, grown by diskpart, checked by chkdsk
function Invoke-OwnNtfs {
    $m = [regex]::Match($src, '(?s)\r\n(:own_ntfs\r\n.*?)\r\nrem ----')
    [IO.File]::WriteAllText("$x\ntfs.cmd", "@echo off`r`nsetlocal EnableExtensions EnableDelayedExpansion`r`nset `"LOG=X:\ntfs.txt`"`r`nset `"WL=W`"`r`nset `"U=$(Split-Path $own)`"`r`ncall :own_ntfs`r`nif defined WIN_OK exit 0`r`nexit 1`r`n" + $m.Groups[1].Value)
    cmd /d /c X:\ntfs.cmd
    if ($LASTEXITCODE) { $script:why += 'our own NTFS formatter failed' }
    Write-Host ([IO.File]::ReadAllText("$x\ntfs.txt"))
}
function Format-Drive([string]$Letter, [string]$Arguments) {
    cmd /c "format ${Letter}: $Arguments <nul >`"$txt.out`" 2>&1"
    if ($LASTEXITCODE) { $script:why += "format ${Letter}: $Arguments ended with $LASTEXITCODE" }
}

$failed = 0
Invoke-Diskpart "create vdisk file=`"$vhd`" maximum=65536 type=expandable`r`nattach vdisk`r`n"
try {
    if ($code) { throw "no virtual disk: $out" }
    Start-Sleep 3
    $disk = Get-DiskImage $vhd | Get-Disk
    if (-not $disk -or $disk.Size -ne 65536MB) { throw 'the virtual disk was not found' }
    $n = $disk.Number
    $own = (Resolve-Path "$PSScriptRoot\..\app\bin\w11m-fat32.exe").Path
    # 5 = layout 4 formatted by w11m-fat32.exe, 6 = the same with the Windows partition formatted by it too
    foreach ($i in 1..6) {
        $why = @()
        Invoke-Layout (Get-Block "aw-lay$([Math]::Min($i, 4)).txt" $(if ($i -eq 1) { 'rem blank drive, nothing to clean' } else { 'clean' }))
        if ($code) { $why += "diskpart ended with $code" }
        if ($i -ge 3) {
            if ($i -ge 5) {
                $o = & $own W: --test; if ($LASTEXITCODE) { $why += "w11m-fat32 W: --test ended with ${LASTEXITCODE}: $o" }
                $o = & $own S:; if ($LASTEXITCODE) { $why += "w11m-fat32 S: ended with ${LASTEXITCODE}: $o" }
                Write-Host ($o -join "`n")
            } else { Format-Drive S '/FS:FAT32 /V:System /Y /Q /X /NoTrim' }
            if ($i -eq 6) { Invoke-OwnNtfs } else { Format-Drive W '/FS:NTFS /V:Windows /Y /Q /X /NoTrim' }
            Invoke-Diskpart (Get-Block 'aw-efiguid.txt' '')
            if ($code) { $why += "setting the EFI type ended with $code" }
        }
        Start-Sleep 2
        $parts = @(Get-Partition -DiskNumber $n)
        $efi = @($parts | Where-Object GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}')
        $win = @($parts | Where-Object GptType -eq '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}')
        if ($efi.Count -ne 1 -or $efi[0].Size -ne 512MB) { $why += 'there is not exactly one 512 MB EFI partition' }
        if ($win.Count -ne 1 -or $win[0].DriveLetter -ne 'W') { $why += 'W: is not the only ordinary partition' }
        foreach ($f in @('S', 'FAT32'), @('W', 'NTFS')) {
            $info = if (Test-Path "$($f[0]):\") { (New-Object IO.DriveInfo $f[0]).DriveFormat } else { 'missing' }
            if ($info -ne $f[1]) { $why += "$($f[0]): is $info, not $($f[1])" }
        }
        if ($i -eq 5 -and -not $why) {
            # Windows' own checker, real boot files and a large file on the FAT32 we wrote
            $o = chkdsk S:; if ($LASTEXITCODE) { $why += "chkdsk ended with ${LASTEXITCODE}: $($o -join ' ')" }
            $o = bcdboot C:\Windows /s S: /f UEFI; if ($LASTEXITCODE) { $why += "bcdboot ended with ${LASTEXITCODE}: $o" }
            if (-not (Test-Path S:\EFI\Microsoft\Boot\bootmgfw.efi)) { $why += 'no boot files on S:' }
            $rnd = New-Object byte[] 104857600; (New-Object Random 1).NextBytes($rnd)
            [IO.File]::WriteAllBytes("$txt.big", $rnd); Copy-Item "$txt.big" S:\big.bin
            if ((Get-FileHash S:\big.bin).Hash -ne (Get-FileHash "$txt.big").Hash) { $why += 'a 100 MB file came back different' }
            $o = chkdsk S:; if ($LASTEXITCODE) { $why += "chkdsk after copying ended with ${LASTEXITCODE}: $($o -join ' ')" }
            & $own W: | Out-Null; if ($LASTEXITCODE -ne 1) { $why += 'w11m-fat32 did not refuse the NTFS partition' }
        }
        if ($i -eq 6 -and -not $why) {
            # it fills the whole partition, holds a real Windows folder, and Windows' checker finds nothing wrong
            if ((Get-Volume -DriveLetter W).Size -lt $win[0].Size - 1MB) { $why += "W: is only $((Get-Volume -DriveLetter W).Size) bytes" }
            robocopy C:\Windows\System32\drivers W:\copy /E /MT:16 /R:1 /W:1 /NFL /NDL /NP | Out-Null
            $big = New-Object byte[] 1048576; (New-Object Random 2).NextBytes($big)
            $f = [IO.File]::Create('W:\big.bin'); foreach ($k in 1..3000) { $f.Write($big, 0, $big.Length) }; $f.Close()
            $dif = @(Get-ChildItem C:\Windows\System32\drivers -Recurse -File -Filter *.sys | Where-Object { (Get-FileHash $_.FullName).Hash -ne (Get-FileHash ($_.FullName -replace '^C:\\Windows\\System32\\drivers', 'W:\copy')).Hash })
            if ($dif) { $why += "$($dif.Count) copied files differ" }
            $o = chkdsk W: /f /x; if ($LASTEXITCODE) { $why += "chkdsk W: ended with ${LASTEXITCODE}: $($o -join ' ')" }
        }
        if ($why) {
            $failed++
            Write-Host "FAIL  layout ${i}: $($why -join '; ')`n$out" -ForegroundColor Red
            $parts | Format-Table PartitionNumber, DriveLetter, Offset, Size, GptType -AutoSize | Out-String -Width 160 | Write-Host
        } else { Write-Host "ok    layout $i" }
    }
} finally {
    Invoke-Diskpart "select vdisk file=`"$vhd`"`r`ndetach vdisk`r`n"
    subst X: /d
    Remove-Item $x -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item $vhd, $txt, "$txt.out", "$txt.big" -Force -ErrorAction SilentlyContinue
}
if ($failed) { exit 1 }
Write-Host 'All four layouts and our own formatter work with the real diskpart.' -ForegroundColor Green
exit 0
