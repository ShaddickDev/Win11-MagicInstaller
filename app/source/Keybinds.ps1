# Keybinds.ps1 - Super+K / Super+? (or the ? in the bar): opens the native searchable & executable
# Omarchy keybindings menu (Keybinds.cs -> Win11 Magic Install Keybinds.exe), building it on the spot if needed.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$exe = Join-Path $here 'Win11 Magic Install Keybinds.exe'
if (-not (Test-Path $exe) -and (Test-Path (Join-Path $here 'Build-Tools.ps1'))) {
    & (Join-Path $here 'Build-Tools.ps1') | Out-Null
}
if (Test-Path $exe) { Start-Process -FilePath $exe -ArgumentList $args }
