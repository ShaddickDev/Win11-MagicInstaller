# Next-Wallpaper.ps1 - the theme dropdown's "Next wallpaper": shows the next of the current theme's
# wallpapers (Pictures\Wallpapers\<theme>-*) on the desktop, the lock screen and the sign-in screen, and recolours to match.
# The work is in ThemeSwitch.cs; programs that can should run "Win11 Magic Install ThemeSwitch.exe" -Next directly.
$exe = Join-Path $PSScriptRoot 'Win11 Magic Install ThemeSwitch.exe'
if (Test-Path -LiteralPath $exe) { Start-Process -FilePath $exe -ArgumentList '-Next' -Wait }
else { & (Join-Path $PSScriptRoot 'Set-Theme.ps1') -Next -NoSpotify }
