# Build-Tools.ps1 - builds the small Win11 Magic Install programs from their C# source with the compiler
# that comes with Windows (.NET Framework csc.exe), so no ready-made .exe files are shipped:
#   SetupUI.cs       -> Win11 Magic Install Setup.exe    (the setup progress window)
#   Menu.cs          -> Win11 Magic Install Menu.exe     (the Omarchy system menu on Super+Alt+Space)
#   ThemeMenu.cs     -> Win11 Magic Install Themes.exe   (the theme dropdown under the bar's palette icon)
#   ThemeSwitch.cs   -> Win11 Magic Install ThemeSwitch.exe (changes the theme on everything you can see)
#   FullscreenKey.cs -> Win11 Magic Install F11.exe      (the fullscreen hotkey helper)
#   Launcher.cs      -> Win11 Magic Install Launcher.exe (the native app launcher on Super+Space / Super tap)
#   Keybinds.cs      -> Win11 Magic Install Keybinds.exe (the searchable keybindings menu on Super+K)
#   Bar.cs           -> Win11 Magic Install Bar.exe           (the native multi-edge status bar)
#   Dock.cs          -> Win11 Magic Install Dock.exe          (the dock, Alt+Tab switcher and desktop widgets)
#   QuickSettings.cs -> Win11 Magic Install QuickSettings.exe (the integrated Wi-Fi/BT/Notifications Control Center)
#   Shell.cs         -> Win11 Magic Install Shell.exe         (lean custom desktop shell replacing explorer.exe)
#   AppStore.cs      -> Win11 Magic Install Apps.exe          (winstall-style bulk winget app store)
#   Ready.cs         -> Win11 Magic Install Ready.exe         (keeps the launcher and menus loaded, so they open at once)
#   Capture.cs       -> Win11 Magic Install Capture.exe       (0-MB-idle screenshot, annotate, pin, OCR & color picker)
# Rebuilds only when the source is newer than the program. Safe to run any number of times.
$ErrorActionPreference = 'Continue'
$S = 'C:\Windows\Setup\Scripts'
$csc = Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'csc.exe'
if (-not (Test-Path $csc)) { $csc = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" }
$built = @()
$targets = @(
    @{ Src = 'SetupUI.cs';       Out = 'Win11 Magic Install Setup.exe';    Refs = @('System.Windows.Forms.dll', 'System.Drawing.dll', 'System.DirectoryServices.AccountManagement.dll') },
    @{ Src = 'Menu.cs';          Out = 'Win11 Magic Install Menu.exe';     Refs = @('System.Windows.Forms.dll', 'System.Drawing.dll') },
    @{ Src = 'ThemeMenu.cs';     Out = 'Win11 Magic Install Themes.exe';   Refs = @('System.Windows.Forms.dll', 'System.Drawing.dll') },
    @{ Src = 'ThemeSwitch.cs';   Out = 'Win11 Magic Install ThemeSwitch.exe'; Refs = @('System.Windows.Forms.dll', 'System.Drawing.dll') },
    @{ Src = 'FullscreenKey.cs'; Out = 'Win11 Magic Install F11.exe';      Refs = @('System.Windows.Forms.dll', 'System.Drawing.dll') },
    @{ Src = 'Launcher.cs';      Out = 'Win11 Magic Install Launcher.exe'; Refs = @('System.Windows.Forms.dll', 'System.Drawing.dll') },
    @{ Src = 'Keybinds.cs';      Out = 'Win11 Magic Install Keybinds.exe'; Refs = @('System.Windows.Forms.dll', 'System.Drawing.dll') },
    @{ Src = 'Bar.cs';           Out = 'Win11 Magic Install Bar.exe';           Refs = @('System.Windows.Forms.dll', 'System.Drawing.dll') },
    @{ Src = 'Dock.cs';          Out = 'Win11 Magic Install Dock.exe';          Refs = @('System.Windows.Forms.dll', 'System.Drawing.dll') },
    @{ Src = 'QuickSettings.cs'; Out = 'Win11 Magic Install QuickSettings.exe'; Refs = @('System.Windows.Forms.dll', 'System.Drawing.dll') },
    @{ Src = 'Shell.cs';         Out = 'Win11 Magic Install Shell.exe';         Refs = @('System.Windows.Forms.dll', 'System.Drawing.dll') },
    @{ Src = 'AppStore.cs';      Out = 'Win11 Magic Install Apps.exe';          Refs = @('System.Windows.Forms.dll', 'System.Drawing.dll') },
    @{ Src = 'Ready.cs';         Out = 'Win11 Magic Install Ready.exe';         Refs = @('System.Windows.Forms.dll', 'System.Drawing.dll') },
    @{ Src = 'Capture.cs';       Out = 'Win11 Magic Install Capture.exe';       Refs = @('System.Windows.Forms.dll', 'System.Drawing.dll') }
)
$jobs = @()
foreach ($t in $targets) {
    $cs = Join-Path $S $t.Src; $exe = Join-Path $S $t.Out
    if (-not (Test-Path $cs)) { continue }
    if ((Test-Path $exe) -and (Get-Item $exe).LastWriteTime -ge (Get-Item $cs).LastWriteTime) { continue }
    $tmp = "$exe.new"
    Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    $refStr = ($t.Refs | ForEach-Object { "/r:$_" }) -join ' '
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $csc
    $psi.Arguments = "/nologo /codepage:65001 /target:winexe /optimize+ `"/out:$tmp`" $refStr `"$cs`""
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $jobs += [pscustomobject]@{ Target = $t; Exe = $exe; Tmp = $tmp; Proc = $p }
}
foreach ($j in $jobs) {
    $errTask = $j.Proc.StandardError.ReadToEndAsync()
    $stdOut = $j.Proc.StandardOutput.ReadToEnd()
    $j.Proc.WaitForExit()
    $stdErr = if ($errTask.Wait(5000)) { $errTask.Result } else { '' }
    $outText = $stdOut + "`n" + $stdErr
    $code = $j.Proc.ExitCode
    $j.Proc.Dispose()
    $t = $j.Target; $exe = $j.Exe; $tmp = $j.Tmp
    if ($code -eq 0 -and (Test-Path $tmp)) {
        $running = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe })
        if ($running.Count -gt 0) {
            $running | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 150
        }
        $moved = $false
        $moveErr = $null
        for ($try = 0; $try -lt 10 -and -not $moved; $try++) {
            try {
                Move-Item $tmp $exe -Force -ErrorAction Stop
                $moved = $true
            } catch {
                $moveErr = $_
                if ($try -eq 0) {
                    $procName = [IO.Path]::GetFileNameWithoutExtension($t.Out)
                    Get-Process -Name $procName -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
                }
                Start-Sleep -Milliseconds 200
            }
        }
        if ($moved) {
            $built += $t.Out
        } else {
            Remove-Item $tmp -Force -ErrorAction SilentlyContinue
            Write-Host "Could not replace $($t.Out) (file in use?): $moveErr" -ForegroundColor Yellow
        }
    } else {
        Remove-Item $tmp -Force -ErrorAction SilentlyContinue
        Write-Host "Could not build $($t.Out):" -ForegroundColor Yellow
        foreach ($line in ($outText -split "`r?`n")) { if ("$line".Trim()) { Write-Host "  $line" -ForegroundColor DarkYellow } }
    }
}
if ($built) { "Built: $($built -join ', ')" }
