# Scan-Hardware.ps1 - Scans connected USB peripherals and motherboard to recommend
# verified WinGet companion apps and unified RGB controllers.
#   Scan-Hardware.ps1 -Json                         output JSON array of recommendations
#   Scan-Hardware.ps1 -Interactive                  interactive hardware scan & installer
#   Scan-Hardware.ps1 -CheckFile pc-check.json      use pre-captured hardware check JSON
param(
    [switch]$Json,
    [switch]$Interactive,
    [string]$CheckFile = ''
)

$ErrorActionPreference = 'Continue'

# If neither -Json nor -Interactive is specified, default to interactive when run directly
if (-not $Json -and -not $Interactive) {
    $Interactive = $true
}

if ($Interactive -and -not $Json) {
    $ans = Read-Host 'Scan connected desktop hardware to pick the best peripheral apps? [Y/n]'
    if ($ans -and $ans.Trim() -match '^(n|no|q|quit)$') {
        return
    }
}

# Vendor ID -> metadata & app catalog
$vendorCatalog = @{
    '046D' = @{
        Vendor = 'Logitech'
        Rgb    = $true
        Apps   = @(
            @{ id = 'Logitech.GHUB'; name = 'Logitech G HUB'; desc = 'Logitech G HUB — gaming mice/keyboards/headsets'; source = 'winget'; recommended = $true },
            @{ id = 'Logitech.OptionsPlus'; name = 'Logitech Options+'; desc = 'Logitech Options+ — MX mice & keyboards'; source = 'winget'; recommended = $false },
            @{ id = 'Logitech.OnboardMemoryManager'; name = 'Logitech Onboard Memory Manager'; desc = 'Logitech Onboard Memory Manager — lightweight, no background bloat'; source = 'winget'; recommended = $false }
        )
    }
    '1532' = @{
        Vendor = 'Razer'
        Rgb    = $true
        Apps   = @(
            @{ id = 'RazerInc.RazerInstaller.Synapse4'; name = 'Razer Synapse 4'; desc = 'Razer Synapse 4 — Razer mice, keyboards & headsets'; source = 'winget'; recommended = $true }
        )
    }
    '1B1C' = @{
        Vendor = 'Corsair'
        Rgb    = $true
        Apps   = @(
            @{ id = 'Corsair.iCUE.5'; name = 'Corsair iCUE 5'; desc = 'Corsair iCUE 5 — Corsair peripherals, coolers & RGB'; source = 'winget'; recommended = $true }
        )
    }
    '1038' = @{
        Vendor = 'SteelSeries'
        Rgb    = $true
        Apps   = @(
            @{ id = 'SteelSeries.GG'; name = 'SteelSeries GG'; desc = 'SteelSeries GG — SteelSeries audio, mice & keyboards'; source = 'winget'; recommended = $true }
        )
    }
    '31E3' = @{
        Vendor = 'Wooting'
        Rgb    = $true
        Apps   = @(
            @{ id = 'Wooting.Wootility'; name = 'Wootility'; desc = 'Wootility — Wooting analog keyboards'; source = 'winget'; recommended = $true }
        )
    }
    '0FD9' = @{
        Vendor = 'Elgato'
        Rgb    = $false
        Apps   = @(
            @{ id = 'Elgato.StreamDeck'; name = 'Elgato Stream Deck'; desc = 'Elgato Stream Deck — Stream Deck & studio controls'; source = 'winget'; recommended = $true }
        )
    }
    '1E71' = @{
        Vendor = 'NZXT'
        Rgb    = $true
        Apps   = @(
            @{ id = 'NZXT.CAM'; name = 'NZXT CAM'; desc = 'NZXT CAM — NZXT coolers, fans & lighting'; source = 'winget'; recommended = $true }
        )
    }
    '0B05' = @{
        Vendor = 'ASUS ROG/TUF'
        Rgb    = $true
        Apps   = @(
            @{ id = 'seerge.g-helper'; name = 'G-Helper'; desc = 'G-Helper — lightweight ASUS ROG/TUF control'; source = 'winget'; recommended = $true }
        )
    }
    '0951' = @{
        Vendor = 'HyperX'
        Rgb    = $true
        Apps   = @(
            @{ id = '9P1TBXR6QDCX'; name = 'HyperX NGENUITY'; desc = 'HyperX NGENUITY — HyperX headsets, mics & keyboards'; source = 'msstore'; recommended = $true }
        )
    }
    '03F0' = @{
        Vendor = 'HyperX'
        Rgb    = $true
        Apps   = @(
            @{ id = '9P1TBXR6QDCX'; name = 'HyperX NGENUITY'; desc = 'HyperX NGENUITY — HyperX headsets, mics & keyboards'; source = 'msstore'; recommended = $true }
        )
    }
}

# Detected VID -> list of device names
$detectedVids = @{}
function Add-DetectedVid {
    param([string]$Vid, [string]$DeviceName)
    if (-not $Vid) { return }
    $v = $Vid.Trim().ToUpperInvariant()
    if (-not $vendorCatalog.ContainsKey($v)) { return }
    if (-not $detectedVids.ContainsKey($v)) {
        $detectedVids[$v] = New-Object System.Collections.Generic.List[string]
    }
    $cleanName = if ($DeviceName) { $DeviceName.Trim() } else { $vendorCatalog[$v].Vendor + ' USB device' }
    if (-not $detectedVids[$v].Contains($cleanName)) {
        $detectedVids[$v].Add($cleanName)
    }
}

function Match-BoardText {
    param([string]$Text)
    if (-not $Text) { return }
    if ($Text -match 'ASUS|ASUSTeK|ROG|TUF') {
        Add-DetectedVid -Vid '0B05' -DeviceName $Text
    }
    if ($Text -match 'NZXT') {
        Add-DetectedVid -Vid '1E71' -DeviceName $Text
    }
}

if ($CheckFile -and (Test-Path -LiteralPath $CheckFile)) {
    try {
        $checkData = Get-Content -LiteralPath $CheckFile -Raw | ConvertFrom-Json
        if ($checkData) {
            if ($checkData.peripherals) {
                foreach ($p in @($checkData.peripherals)) {
                    if ($p -is [string]) {
                        if ($p -match 'VID_([0-9A-Fa-f]{4})') {
                            Add-DetectedVid -Vid $Matches[1] -DeviceName $p
                        }
                    }
                    else {
                        $vid = ''
                        if ($p.vid) { $vid = "$($p.vid)" }
                        elseif ($p.PNPDeviceID -and ($p.PNPDeviceID -match 'VID_([0-9A-Fa-f]{4})')) { $vid = $Matches[1] }
                        elseif ($p.pnpId -and ($p.pnpId -match 'VID_([0-9A-Fa-f]{4})')) { $vid = $Matches[1] }
                        elseif ($p.id -and ($p.id -match 'VID_([0-9A-Fa-f]{4})')) { $vid = $Matches[1] }

                        $dname = ''
                        if ($p.device) { $dname = "$($p.device)" }
                        elseif ($p.name) { $dname = "$($p.name)" }
                        elseif ($p.Name) { $dname = "$($p.Name)" }

                        if ($vid) {
                            Add-DetectedVid -Vid $vid -DeviceName $dname
                        }
                    }
                }
            }
            if ($checkData.baseboard) { Match-BoardText "$($checkData.baseboard)" }
            if ($checkData.motherboard) { Match-BoardText "$($checkData.motherboard)" }
            if ($checkData.board) { Match-BoardText "$($checkData.board)" }
            if ($checkData.system -and $checkData.system.board) { Match-BoardText "$($checkData.system.board)" }
        }
    }
    catch {
        if (-not $Json) {
            Write-Warning "Could not read check file '$CheckFile': $_"
        }
    }
}
else {
    # Live hardware scan: connected USB peripherals + motherboard
    try {
        $usbDevices = Get-CimInstance -ClassName Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object {
            $_.PNPDeviceID -and ($_.PNPDeviceID -match 'USB\\VID_([0-9A-Fa-f]{4})&PID_([0-9A-Fa-f]{4})')
        }
        foreach ($dev in $usbDevices) {
            if ($dev.PNPDeviceID -match 'USB\\VID_([0-9A-Fa-f]{4})&PID_([0-9A-Fa-f]{4})') {
                $vid = $Matches[1].ToUpperInvariant()
                $label = if ($dev.Name) { $dev.Name } else { $dev.Description }
                Add-DetectedVid -Vid $vid -DeviceName $label
            }
        }
    }
    catch { }

    try {
        $boards = Get-CimInstance -ClassName Win32_BaseBoard -ErrorAction SilentlyContinue
        foreach ($b in $boards) {
            $bt = ("$($b.Manufacturer) $($b.Product)").Trim()
            Match-BoardText $bt
        }
    }
    catch { }
}

# Build deduplicated recommendation list
$results = New-Object System.Collections.Generic.List[object]
$seenIds = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$anyRgb = $false

foreach ($vid in ($detectedVids.Keys | Sort-Object)) {
    $entry = $vendorCatalog[$vid]
    if ($entry.Rgb) { $anyRgb = $true }
    $devList = ($detectedVids[$vid] | Select-Object -First 3) -join ', '
    $isMxOnly = ($vid -eq '046D' -and ($devList -match '\bMX\b') -and ($devList -notmatch '\bG\d{2,4}\b|PRO|Lightspeed|Superlight|Gaming'))

    foreach ($app in $entry.Apps) {
        if (-not $seenIds.Add($app.id)) { continue }
        $rec = [bool]$app.recommended
        if ($isMxOnly) {
            if ($app.id -eq 'Logitech.OptionsPlus') { $rec = $true }
            elseif ($app.id -eq 'Logitech.GHUB') { $rec = $false }
        }
        $results.Add([pscustomobject]@{
            vendor      = $entry.Vendor
            device      = $devList
            id          = $app.id
            name        = $app.name
            desc        = $app.desc
            source      = $app.source
            recommended = $rec
        })
    }
}

if ($anyRgb) {
    $rgbApps = @(
        @{ id = 'WhirlwindFX.SignalRgb'; name = 'SignalRGB'; desc = 'SignalRGB — unified RGB control + desktop theme sync'; source = 'winget'; recommended = $true },
        @{ id = 'OpenRGB.OpenRGB'; name = 'OpenRGB'; desc = 'OpenRGB — lightweight open-source RGB control'; source = 'winget'; recommended = $false }
    )
    foreach ($app in $rgbApps) {
        if (-not $seenIds.Add($app.id)) { continue }
        $results.Add([pscustomobject]@{
            vendor      = 'Unified RGB'
            device      = 'RGB peripherals detected'
            id          = $app.id
            name        = $app.name
            desc        = $app.desc
            source      = $app.source
            recommended = [bool]$app.recommended
        })
    }
}

if ($Json) {
    if ($results.Count -eq 0) {
        Write-Output '[]'
    }
    elseif ($results.Count -eq 1) {
        Write-Output ('[' + ($results[0] | ConvertTo-Json -Depth 5) + ']')
    }
    else {
        Write-Output ($results.ToArray() | ConvertTo-Json -Depth 5)
    }
    return
}

# Interactive presentation and installation
Write-Host ''
if ($results.Count -eq 0) {
    Write-Host 'No supported gaming/desktop peripheral vendors were detected.' -ForegroundColor Yellow
    Write-Host 'You can still install any app manually with: winget install --id <PackageId>' -ForegroundColor DarkGray
    return
}

Write-Host 'Detected hardware & recommended peripheral apps:' -ForegroundColor Cyan
Write-Host ''
for ($i = 0; $i -lt $results.Count; $i++) {
    $r = $results[$i]
    $tag = if ($r.recommended) { '[Recommended]' } else { '[Optional]   ' }
    $num = $i + 1
    Write-Host ("  {0,2}. {1} {2}" -f $num, $tag, $r.desc) -ForegroundColor $(if ($r.recommended) { 'White' } else { 'Gray' })
    Write-Host ("      Vendor: {0} | Device: {1} | ID: {2}" -f $r.vendor, $r.device, $r.id) -ForegroundColor DarkGray
}
Write-Host ''
$pick = Read-Host 'Enter numbers to install (e.g. 1,3), "a" for all recommended, or "q" to cancel'
if (-not $pick) { return }
$pick = $pick.Trim()
if ($pick -match '^(q|quit|n|no)$') {
    Write-Host 'Cancelled.' -ForegroundColor Yellow
    return
}

$selected = New-Object System.Collections.Generic.List[object]
if ($pick -match '^(a|all)$') {
    foreach ($r in $results) {
        if ($r.recommended) { $selected.Add($r) }
    }
}
else {
    $tokens = $pick -split '[,\s]+' | Where-Object { $_ -ne '' }
    foreach ($tok in $tokens) {
        $n = 0
        if ([int]::TryParse($tok, [ref]$n) -and $n -ge 1 -and $n -le $results.Count) {
            $item = $results[$n - 1]
            if (-not $selected.Contains($item)) { $selected.Add($item) }
        }
    }
}

if ($selected.Count -eq 0) {
    Write-Host 'No valid apps selected.' -ForegroundColor Yellow
    return
}

$winget = Get-Command winget.exe -ErrorAction SilentlyContinue
if (-not $winget) {
    Write-Host 'winget.exe was not found on PATH.' -ForegroundColor Red
    return
}

foreach ($app in $selected) {
    $src = if ($app.id -match '^[A-Za-z0-9]{12}$') { 'msstore' } else { 'winget' }
    Write-Host ''
    Write-Host ("Installing {0} ({1} from {2})..." -f $app.name, $app.id, $src) -ForegroundColor Cyan
    & $winget.Source install --id $app.id --exact --source $src --accept-package-agreements --accept-source-agreements
}
Write-Host ''
Write-Host 'Hardware peripheral app setup complete.' -ForegroundColor Green
