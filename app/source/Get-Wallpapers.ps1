# Get-Wallpapers.ps1 - downloads the wallpapers listed for a theme in wallpapers.json (a few per theme,
# from popular GitHub wallpaper collections) into Pictures\Wallpapers as <theme>-<name>.
# Files already there are skipped, so it's quick to run again.
#   Get-Wallpapers.ps1 nord     one theme
#   Get-Wallpapers.ps1 -All     every theme (setup does this in the background)
param([string]$Theme, [switch]$All)
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$list = Get-Content (Join-Path $PSScriptRoot 'wallpapers.json') -Raw -ErrorAction SilentlyContinue | ConvertFrom-Json
if (-not $list) { return 0 }
$dir = Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Wallpapers'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$names = if ($All) { @($list.PSObject.Properties.Name | Where-Object { $_ -notlike '_*' }) } else { @($Theme) }
[Net.ServicePointManager]::DefaultConnectionLimit = 16
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$jobs = foreach ($t in $names) {
    foreach ($u in @($list.$t)) {
        if (-not $u) { continue }
        $dest = Join-Path $dir ("$t-" + [IO.Path]::GetFileName(([uri]$u).AbsolutePath))
        if (Test-Path $dest) { continue }
        $wc = New-Object System.Net.WebClient
        $wc.Headers['User-Agent'] = 'win11-setup'
        [pscustomobject]@{ Dest = $dest; Task = $wc.DownloadFileTaskAsync($u, "$dest.part") }
    }
}
$got = 0
foreach ($j in @($jobs)) {
    try { [void]$j.Task.Wait(180000) } catch { }
    if ($j.Task.Status -eq 'RanToCompletion' -and (Get-Item "$($j.Dest).part" -ErrorAction SilentlyContinue).Length -gt 10KB) {
        Move-Item "$($j.Dest).part" $j.Dest -Force; $got++
    } else { Remove-Item "$($j.Dest).part" -Force -ErrorAction SilentlyContinue }
}
$got
