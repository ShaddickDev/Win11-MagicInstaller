# Next-Wallpaper.ps1 - the theme dropdown's "Next wallpaper": shows the next of the current theme's
# wallpapers (Pictures\Wallpapers\<theme>-*) on the desktop, the lock screen and the sign-in screen.
$ErrorActionPreference = 'Continue'
$state = Join-Path $env:USERPROFILE '.config\desktop-theme'
$theme = (Get-Content (Join-Path $state 'current-theme') -ErrorAction SilentlyContinue | Select-Object -First 1)
if (-not $theme) { $theme = 'nord' }
$dir = Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Wallpapers'
# "catppuccin-*" must not pick up "catppuccin-latte-*": skip files of themes whose name starts with this one's
$longer = @((Get-Content (Join-Path $PSScriptRoot 'themes.json') -Raw | ConvertFrom-Json).PSObject.Properties.Name | Where-Object { $_ -like "$theme-*" })
function Mine($f) { $f.Name -like "$theme-*" -and $f.Extension -match '^\.(png|jpe?g)$' -and -not ($longer | Where-Object { $f.Name -like "$_-*" }) }
$walls = @(Get-ChildItem $dir -File -ErrorAction SilentlyContinue | Where-Object { Mine $_ } | Sort-Object Name)
if ($walls.Count -eq 0) {
    & (Join-Path $PSScriptRoot 'Get-Wallpapers.ps1') $theme | Out-Null
    $walls = @(Get-ChildItem $dir -File -ErrorAction SilentlyContinue | Where-Object { Mine $_ } | Sort-Object Name)
}
$gen = Join-Path $dir "theme-$theme.png"
if (Test-Path $gen) { $walls += Get-Item $gen }      # the one made in the theme's colours is in the rotation too
if ($walls.Count -eq 0) { return }
$now = (Get-ItemProperty 'HKCU:\Control Panel\Desktop' -Name WallPaper -ErrorAction SilentlyContinue).WallPaper
$i = [Array]::FindIndex([string[]]@($walls.FullName), [Predicate[string]] { param($p) $p -eq $now })
$wall = $walls[($i + 1) % $walls.Count].FullName
Set-ItemProperty 'HKCU:\Control Panel\Desktop' -Name WallpaperStyle -Value '10'
Set-ItemProperty 'HKCU:\Control Panel\Desktop' -Name TileWallpaper -Value '0'
if (-not ('Wall.Native' -as [type])) {
    Add-Type -Namespace Wall -Name Native -MemberDefinition '[DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int SystemParametersInfo(int a, int b, string c, int d);'
}
[Wall.Native]::SystemParametersInfo(20, 0, $wall, 3) | Out-Null
try { $ev = [System.Threading.EventWaitHandle]::OpenExisting('Local\Win11MagicShellReload'); [void]$ev.Set(); $ev.Dispose() } catch { }
try {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $asTaskOp = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
        $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
    $asTaskAct = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
        $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction' } | Select-Object -First 1
    [void][Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime]
    [void][Windows.System.UserProfile.LockScreen, Windows.System.UserProfile, ContentType = WindowsRuntime]
    $fileTask = $asTaskOp.MakeGenericMethod([Windows.Storage.StorageFile]).Invoke($null, @([Windows.Storage.StorageFile]::GetFileFromPathAsync($wall)))
    [void]$fileTask.Wait(15000)
    $setTask = $asTaskAct.Invoke($null, @([Windows.System.UserProfile.LockScreen]::SetImageFileAsync($fileTask.Result)))
    [void]$setTask.Wait(15000)
} catch { }
