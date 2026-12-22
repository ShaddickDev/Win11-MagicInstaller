# Set-Bar.ps1 - switch between all 10 YASB and native Win32 AppBar layouts, toggle visibility, reload, or relaunch desktop.
param(
    [string]$Layout,
    [switch]$List,
    [switch]$Toggle,
    [switch]$Next,
    [switch]$Reload,
    [switch]$RelaunchDesktop
)

$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

$layouts = @(
    [pscustomobject]@{ Name = 'omarchy-top';    Desc = 'Flat full-width strip (Top)' }
    [pscustomobject]@{ Name = 'omarchy-bottom'; Desc = 'Flat full-width strip (Bottom)' }
    [pscustomobject]@{ Name = 'shibumi-top';    Desc = 'Floating pills (Top)' }
    [pscustomobject]@{ Name = 'shibumi-bottom'; Desc = 'Floating pills (Bottom)' }
    [pscustomobject]@{ Name = 'islands-top';    Desc = 'Three capsule islands (Top)' }
    [pscustomobject]@{ Name = 'dock-bottom';    Desc = 'Compact centered floating dock (Bottom)' }
    [pscustomobject]@{ Name = 'native-top';     Desc = 'Minimal native AppBar (Top)' }
    [pscustomobject]@{ Name = 'native-bottom';  Desc = 'Minimal native AppBar (Bottom)' }
    [pscustomobject]@{ Name = 'native-left';    Desc = 'Minimal native AppBar (Left)' }
    [pscustomobject]@{ Name = 'native-right';   Desc = 'Minimal native AppBar (Right)' }
)
$validNames = @($layouts | ForEach-Object { $_.Name })

$stateDir = Join-Path $env:USERPROFILE '.config\desktop-theme'
$stateFile = Join-Path $stateDir 'bar-layout'
$yasbDir = Join-Path $env:USERPROFILE '.config\yasb'
$hiddenFlag = Join-Path $env:LOCALAPPDATA 'CustomDesktop\bar-hidden'
$autoDir = Join-Path $env:LOCALAPPDATA 'CustomDesktop\Autostart'
$yasbLnk = Join-Path $autoDir 'yasb.lnk'

function Get-CurrentLayout {
    try {
        if (Test-Path -LiteralPath $stateFile) {
            $v = ([IO.File]::ReadAllText($stateFile)).Trim().ToLowerInvariant()
            if ($validNames -contains $v) { return $v }
        }
    } catch { }
    return 'shibumi-top'
}

function Save-CurrentLayout([string]$name) {
    try {
        if (-not (Test-Path -LiteralPath $stateDir)) { New-Item -ItemType Directory -Force -Path $stateDir | Out-Null }
        [IO.File]::WriteAllText($stateFile, $name, $utf8NoBom)
    } catch { }
}

function Get-Komorebic {
    $cmd = Get-Command komorebic.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $cand = Join-Path $env:ProgramFiles 'komorebi\bin\komorebic.exe'
    if (Test-Path -LiteralPath $cand) { return $cand }
    return $null
}

function Get-YasbExe {
    $cmd = Get-Command yasb.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $cands = @(
        (Join-Path $env:ProgramFiles 'YASB\yasb.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\YASB\yasb.exe')
    )
    foreach ($c in $cands) { if (Test-Path -LiteralPath $c) { return $c } }
    return $null
}

function Get-YasbcExe {
    $cmd = Get-Command yasbc.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $cands = @(
        (Join-Path $env:ProgramFiles 'YASB\yasbc.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\YASB\yasbc.exe')
    )
    foreach ($c in $cands) { if (Test-Path -LiteralPath $c) { return $c } }
    return $null
}

function Signal-NamedEvent([string]$eventName) {
    try {
        $ev = [System.Threading.EventWaitHandle]::OpenExisting($eventName)
        [void]$ev.Set()
        $ev.Dispose()
        return $true
    } catch {
        return $false
    }
}

function Stop-NativeBar {
    $signaled = Signal-NamedEvent 'Local\Win11MagicBarQuit'
    if ($signaled) { Start-Sleep -Milliseconds 350 }
    Get-Process | Where-Object { $_.ProcessName -eq 'Win11 Magic Install Bar' } | Stop-Process -Force -ErrorAction SilentlyContinue
}

function Stop-Yasb {
    $procs = @(Get-Process -Name 'yasb' -ErrorAction SilentlyContinue)
    if ($procs.Count -gt 0) {
        $procs | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 150
    }
}

function Clear-HiddenFlag {
    try {
        if (Test-Path -LiteralPath $hiddenFlag) { Remove-Item -LiteralPath $hiddenFlag -Force -ErrorAction SilentlyContinue }
    } catch { }
}

function Update-BarShortcut([string]$target, [string]$arguments) {
    try {
        if (-not (Test-Path -LiteralPath $autoDir)) { New-Item -ItemType Directory -Force -Path $autoDir | Out-Null }
        $wsh = New-Object -ComObject WScript.Shell
        $lnk = $wsh.CreateShortcut($yasbLnk)
        $lnk.TargetPath = $target
        $lnk.Arguments = $arguments
        $lnk.WindowStyle = 7
        $lnk.Save()
    } catch { }
}

function Is-Elevated {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $pr = New-Object Security.Principal.WindowsPrincipal($id)
        return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Start-Unelevated([string]$exe, [string]$arguments, [string]$lnkPath) {
    $launcher = Join-Path $here 'Launch-AsUser.ps1'
    if (Test-Path -LiteralPath $launcher) {
        if ($lnkPath -and (Test-Path -LiteralPath $lnkPath)) { & $launcher -Target $lnkPath; return }
        & $launcher -Target $exe -Arguments $arguments
        return
    }
    if ($arguments) { Start-Process -FilePath $exe -ArgumentList $arguments }
    else { Start-Process -FilePath $exe }
}

function Invoke-Retile {
    if (Get-Process -Name 'Win11 Magic Install WM' -ErrorAction SilentlyContinue) {
        $setWm = Join-Path $here 'Set-WM.ps1'
        if (Test-Path -LiteralPath $setWm) { Start-Sleep -Milliseconds 250; & $setWm -Cmd 'retile' | Out-Null; return }
    }
    $kc = Get-Komorebic
    if ($kc -and (Get-Process -Name 'komorebi' -ErrorAction SilentlyContinue)) {
        Start-Sleep -Milliseconds 350
        & $kc retile | Out-Null
    }
}

function Find-LayoutDir([string]$name) {
    $cands = @(
        (Join-Path $here "config\yasb\layouts\$name"),
        (Join-Path 'C:\Windows\Setup\Files\yasb\layouts' $name),
        (Join-Path 'C:\Windows\Setup\Scripts\config\yasb\layouts' $name)
    )
    foreach ($c in $cands) {
        if (Test-Path -LiteralPath (Join-Path $c 'config.yaml')) { return $c }
    }
    return $null
}

function Ensure-NativeBarBuilt {
    $exe = Join-Path $here 'Win11 Magic Install Bar.exe'
    if (-not (Test-Path -LiteralPath $exe)) {
        $exe = 'C:\Windows\Setup\Scripts\Win11 Magic Install Bar.exe'
    }
    if (-not (Test-Path -LiteralPath $exe)) {
        $builder = Join-Path $here 'Build-Tools.ps1'
        if (-not (Test-Path -LiteralPath $builder)) { $builder = 'C:\Windows\Setup\Scripts\Build-Tools.ps1' }
        if (Test-Path -LiteralPath $builder) { & $builder | Out-Null }
    }
    return $exe
}

function Start-NativeBar([string]$edge, [switch]$Fallback) {
    $exe = Ensure-NativeBarBuilt
    if (-not (Test-Path -LiteralPath $exe)) {
        Write-Host "Win11 Magic Install Bar.exe not found at $exe" -ForegroundColor Red
        return
    }
    # For native-* layouts, omit --edge so Bar.exe reads bar-layout directly (preserving drag-to-edge across restarts)
    $barArgs = if ($Fallback) { "--edge $edge" } else { '' }
    Update-BarShortcut $exe $barArgs
    Start-Unelevated $exe $barArgs $yasbLnk
}

function Apply-BarLayout([string]$name) {
    $name = $name.Trim().ToLowerInvariant()
    # Backwards-compatible aliases for older configs and shorthand names
    $aliases = @{
        'top'     = 'native-top'
        'bottom'  = 'native-bottom'
        'left'    = 'native-left'
        'right'   = 'native-right'
        'native'  = 'native-top'
        'default' = 'shibumi-top'
        'yasb'    = 'shibumi-top'
        'shibumi' = 'shibumi-top'
        'omarchy' = 'omarchy-top'
        'islands' = 'islands-top'
        'dock'    = 'dock-bottom'
    }
    if ($aliases.ContainsKey($name)) { $name = $aliases[$name] }
    if ($validNames -notcontains $name) {
        Write-Host "Unknown bar layout '$name'. Use -List to see available layouts." -ForegroundColor Red
        exit 1
    }

    Save-CurrentLayout $name
    Clear-HiddenFlag

    if ($name.StartsWith('native-')) {
        $edge = $name.Substring(7)
        Stop-Yasb
        # Already on a native bar: it moves by itself, no need to close and start it again
        if ((Get-Process -Name 'Win11 Magic Install Bar' -ErrorAction SilentlyContinue) -and (Signal-NamedEvent 'Local\Win11MagicBarReload')) {
            Update-BarShortcut (Ensure-NativeBarBuilt) ''
            Invoke-Retile
            Write-Host "Bar switched to $name"
            return
        }
        Stop-NativeBar
        Start-Sleep -Milliseconds 200
        Start-NativeBar $edge
        Invoke-Retile
        Write-Host "Bar switched to $name"
        return
    }

    # YASB layout
    Stop-NativeBar
    $srcDir = Find-LayoutDir $name
    if (-not $srcDir) {
        Write-Host "Layout files for '$name' not found." -ForegroundColor Red
        exit 1
    }
    if (-not (Test-Path -LiteralPath $yasbDir)) { New-Item -ItemType Directory -Force -Path $yasbDir | Out-Null }

    $wallPath = Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Wallpapers'
    $wallEscaped = $wallPath.Replace('\', '\\')
    $cfgText = [IO.File]::ReadAllText((Join-Path $srcDir 'config.yaml'))
    $cfgText = $cfgText.Replace('__WALLPAPERS__', $wallEscaped)
    [IO.File]::WriteAllText((Join-Path $yasbDir 'config.yaml'), $cfgText, $utf8NoBom)

    $cssSrc = Join-Path $srcDir 'styles.css'
    if (Test-Path -LiteralPath $cssSrc) {
        $cssText = [IO.File]::ReadAllText($cssSrc)
        [IO.File]::WriteAllText((Join-Path $yasbDir 'styles.css'), $cssText, $utf8NoBom)
    }

    $setWeather = Join-Path $here 'Set-Weather.ps1'
    if (Test-Path -LiteralPath $setWeather) { & $setWeather | Out-Null }

    $setTheme = Join-Path $here 'Set-Theme.ps1'
    if (Test-Path -LiteralPath $setTheme) { & $setTheme -KeepWallpaper -NoSpotify | Out-Null }

    $yasbExe = Get-YasbExe
    if ($yasbExe) {
        Update-BarShortcut $yasbExe ''
        $yasbc = Get-YasbcExe
        if ((Get-Process -Name 'yasb' -ErrorAction SilentlyContinue) -and $yasbc) {
            & $yasbc reload | Out-Null
        } else {
            Stop-Yasb
            Start-Sleep -Milliseconds 250
            Start-Unelevated $yasbExe '' $yasbLnk
        }
    } else {
        $fallbackEdge = if ($name.EndsWith('-bottom')) { 'bottom' } else { 'top' }
        Write-Host "yasb.exe not found yet; falling back to native-$fallbackEdge (preserving $name for when YASB finishes installing)." -ForegroundColor Yellow
        Stop-NativeBar
        Start-Sleep -Milliseconds 200
        Start-NativeBar $fallbackEdge -Fallback
        Invoke-Retile
        Write-Host "Bar temporarily running on native-$fallbackEdge"
        return
    }
    Invoke-Retile
    Write-Host "Bar switched to $name"
}

if ($List) {
    $cur = Get-CurrentLayout
    foreach ($l in $layouts) {
        $mark = if ($l.Name -eq $cur) { '*' } else { ' ' }
        Write-Host ("{0} {1,-16} {2}" -f $mark, $l.Name, $l.Desc)
    }
    exit 0
}

if ($Toggle) {
    $cur = Get-CurrentLayout
    $nativeRunning = [bool](Get-Process -Name 'Win11 Magic Install Bar' -ErrorAction SilentlyContinue)
    if ($cur.StartsWith('native-') -or $nativeRunning) {
        $hDir = Split-Path -Parent $hiddenFlag
        if (-not (Test-Path -LiteralPath $hDir)) { New-Item -ItemType Directory -Force -Path $hDir | Out-Null }
        if (Test-Path -LiteralPath $hiddenFlag) {
            Remove-Item -LiteralPath $hiddenFlag -Force -ErrorAction SilentlyContinue
        } else {
            [IO.File]::WriteAllText($hiddenFlag, 'toggle', $utf8NoBom)
        }
        Invoke-Retile
    } else {
        $yasbc = Get-YasbcExe
        if ($yasbc) {
            $hDir = Split-Path -Parent $hiddenFlag
            if (-not (Test-Path -LiteralPath $hDir)) { New-Item -ItemType Directory -Force -Path $hDir | Out-Null }
            if (Test-Path -LiteralPath $hiddenFlag) {
                Remove-Item -LiteralPath $hiddenFlag -Force -ErrorAction SilentlyContinue
                & $yasbc show-bar | Out-Null
            } else {
                [IO.File]::WriteAllText($hiddenFlag, 'toggle', $utf8NoBom)
                & $yasbc hide-bar | Out-Null
            }
        }
    }
    exit 0
}

if ($Reload) {
    $cur = Get-CurrentLayout
    $nativeRunning = [bool](Get-Process -Name 'Win11 Magic Install Bar' -ErrorAction SilentlyContinue)
    if ($cur.StartsWith('native-') -or $nativeRunning) {
        if (-not (Signal-NamedEvent 'Local\Win11MagicBarReload')) {
            $edge = if ($cur.StartsWith('native-')) { $cur.Substring(7) } elseif ($cur.EndsWith('-bottom')) { 'bottom' } else { 'top' }
            Start-NativeBar $edge -Fallback:(-not $cur.StartsWith('native-'))
        }
    } else {
        $yasbc = Get-YasbcExe
        if ($yasbc) { & $yasbc reload | Out-Null }
    }
    exit 0
}

if ($Next) {
    $cur = Get-CurrentLayout
    $idx = [Array]::IndexOf($validNames, $cur)
    $nextIdx = if ($idx -lt 0) { 0 } else { ($idx + 1) % $validNames.Count }
    Apply-BarLayout $validNames[$nextIdx]
    exit 0
}

if ($RelaunchDesktop) {
    $cur = Get-CurrentLayout
    Stop-Yasb
    Stop-NativeBar
    $wmExe = Join-Path $here 'Win11 Magic Install WM.exe'
    if (-not (Test-Path -LiteralPath $wmExe)) { $wmExe = 'C:\Windows\Setup\Scripts\Win11 Magic Install WM.exe' }
    $engFile = Join-Path $stateDir 'wm-engine'
    $wmEngine = if (Test-Path -LiteralPath $engFile) { ([IO.File]::ReadAllText($engFile)).Trim().ToLowerInvariant() } else { '' }
    if (-not $wmEngine) { $wmEngine = if (Test-Path -LiteralPath $wmExe) { 'rust' } else { 'komorebi' } }

    if ($wmEngine -eq 'rust' -and (Test-Path -LiteralPath $wmExe)) {
        $setWm = Join-Path $here 'Set-WM.ps1'
        if (Get-Process -Name 'Win11 Magic Install WM' -ErrorAction SilentlyContinue) {
            if (Test-Path -LiteralPath $setWm) { try { & $setWm -Cmd 'quit' | Out-Null } catch { } }
            Start-Sleep -Milliseconds 250
            Get-Process -Name 'Win11 Magic Install WM' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        }
        Start-Unelevated $wmExe '' (Join-Path $autoDir 'wm.lnk')
        Start-Sleep -Milliseconds 350
    } else {
        Get-Process -Name 'whkd' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        $kc = Get-Komorebic
        if ($kc) {
            try { & $kc stop | Out-Null } catch { }
            Start-Sleep -Milliseconds 350
            Start-Unelevated 'conhost.exe' "--headless `"$kc`" start" (Join-Path $autoDir 'komorebi.lnk')
            Start-Sleep -Milliseconds 600
        }
        $whkd = (Get-Command whkd.exe -ErrorAction SilentlyContinue).Source
        if (-not $whkd -and (Test-Path "$env:ProgramFiles\whkd\bin\whkd.exe")) { $whkd = "$env:ProgramFiles\whkd\bin\whkd.exe" }
        if ($whkd) { Start-Unelevated 'conhost.exe' "--headless `"$whkd`"" (Join-Path $autoDir 'whkd.lnk') }

        $shellPs = Join-Path $here 'Desktop-Shell.ps1'
        if (Test-Path -LiteralPath $shellPs) {
            Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
                Where-Object { $_.CommandLine -like '*Desktop-Shell.ps1*' } |
                ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
            Start-Sleep -Milliseconds 150
            $ranTask = $false
            try {
                & schtasks.exe /Run /TN "\Custom\DesktopShell" 2>$null | Out-Null
                if ($LASTEXITCODE -eq 0) { $ranTask = $true }
            } catch { }
            if (-not $ranTask) {
                Start-Process 'conhost.exe' -ArgumentList "--headless powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File `"$shellPs`""
            }
        }
    }

    # Restart Notify-Bar.ps1 (unelevated)
    $notifyPs = Join-Path $here 'Notify-Bar.ps1'
    if (Test-Path -LiteralPath $notifyPs) {
        Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -like '*Notify-Bar.ps1*' } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
        Start-Unelevated 'conhost.exe' "--headless powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File `"$notifyPs`"" (Join-Path $autoDir 'notify.lnk')
    }

    Apply-BarLayout $cur
    exit 0
}

if ($Layout) {
    Apply-BarLayout $Layout
    exit 0
}

# Default: print list if no switch given
$cur = Get-CurrentLayout
foreach ($l in $layouts) {
    $mark = if ($l.Name -eq $cur) { '*' } else { ' ' }
    Write-Host ("{0} {1,-16} {2}" -f $mark, $l.Name, $l.Desc)
}
