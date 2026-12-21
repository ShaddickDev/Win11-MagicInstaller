# Open-Path.ps1 - opens folders in Files (or Terminal/Yazi fallback) and URIs directly without explorer.exe.
param([Parameter(Mandatory)][string]$Path)
$ErrorActionPreference = 'Continue'
$S = 'C:\Windows\Setup\Scripts'
$expanded = [Environment]::ExpandEnvironmentVariables($Path)

# URI (ms-settings:, https:, ms-clock:, etc.) -> launch directly via ShellExecute / Shell.exe
if ($expanded -match '^[a-zA-Z][a-zA-Z0-9+.-]*:' -and $expanded -notmatch '^[a-zA-Z]:\\') {
    if (Test-Path "$S\Launch-AsUser.ps1") { & "$S\Launch-AsUser.ps1" -Target $expanded }
    else { Start-Process $expanded }
    exit 0
}

# Prevent trailing backslash from escaping closing double quote in CLI arguments (e.g. "C:\")
if ($expanded -match '^[a-zA-Z]:\\$') { $expanded = $expanded + '.' }
elseif ($expanded.Length -gt 3) { $expanded = $expanded.TrimEnd('\') }

# Folder -> prefer Files app (zero explorer.exe)
$filesExe = Join-Path $env:LOCALAPPDATA 'Files\Files.App.Launcher.exe'
if (Test-Path -LiteralPath $filesExe) {
    if (Test-Path "$S\Launch-AsUser.ps1") { & "$S\Launch-AsUser.ps1" -Target $filesExe -Arguments "`"$expanded`"" }
    else { Start-Process -FilePath $filesExe -ArgumentList "`"$expanded`"" }
    exit 0
}

# Fallback before Files finishes installing: Windows Terminal at that directory (with yazi if present)
$wt = (Get-Command wt.exe -ErrorAction SilentlyContinue).Source
if ($wt -and (Test-Path -LiteralPath $expanded -PathType Container)) {
    $yazi = (Get-Command yazi.exe -ErrorAction SilentlyContinue).Source
    $args = if ($yazi) { "-d `"$expanded`" yazi" } else { "-d `"$expanded`"" }
    if (Test-Path "$S\Launch-AsUser.ps1") { & "$S\Launch-AsUser.ps1" -Target $wt -Arguments $args }
    else { Start-Process -FilePath $wt -ArgumentList $args }
    exit 0
}

if (Test-Path "$S\Launch-AsUser.ps1") { & "$S\Launch-AsUser.ps1" -Target $expanded }
else { Start-Process $expanded }
