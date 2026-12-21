# Toggle-Transparency.ps1 - toggles window transparency in komorebi.json and reloads komorebi.
$ErrorActionPreference = 'Stop'
$cfg = Join-Path $env:USERPROFILE '.config\komorebi\komorebi.json'
if (-not (Test-Path -LiteralPath $cfg)) {
    Write-Host "komorebi.json not found at $cfg" -ForegroundColor Yellow
    exit 1
}

$raw = [IO.File]::ReadAllText($cfg)
$json = $raw | ConvertFrom-Json
$current = $false
if ($null -ne $json.PSObject.Properties['transparency']) {
    $current = [bool]$json.transparency
}
$next = -not $current
$json | Add-Member -NotePropertyName transparency -NotePropertyValue $next -Force

# Write UTF-8 without BOM (komorebi rejects a leading BOM)
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText($cfg, ($json | ConvertTo-Json -Depth 20), $utf8NoBom)

$kc = (Get-Command komorebic.exe -ErrorAction SilentlyContinue).Source
if (-not $kc) {
    $cand = Join-Path $env:ProgramFiles 'komorebi\bin\komorebic.exe'
    if (Test-Path -LiteralPath $cand) { $kc = $cand }
}
if ($kc -and (Get-Process komorebi -ErrorAction SilentlyContinue)) {
    & $kc reload-configuration | Out-Null
}
