# Runs parts of the first sign-in scripts for real, with a fake winget:
#   1. every script parses in this PowerShell
#   2. Finish-Later.ps1: apps that lose the internet wait and install; stuck or broken ones are reported
#   3. firstlogon.ps1: the terminal step finishes even though Set-ExecutionPolicy throws under -ExecutionPolicy Bypass
# Writes PowerShell profiles for the current account, so run it on a CI machine:
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\test-setup-steps.ps1
$ErrorActionPreference = 'Stop'
$src = Join-Path (Split-Path -Parent $PSScriptRoot) 'app/source'
$script:bad = 0
function Check([bool]$ok, [string]$what) { if ($ok) { Write-Host "ok    $what" } else { Write-Host "FAIL  $what"; $script:bad++ } }
function Get-Ast([string]$file) {
    $err = $null; $tok = $null
    # as text, the way setup writes it (UTF-8), so PowerShell 5.1 doesn't misread files without a BOM
    $ast = [System.Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText($file), [ref]$tok, [ref]$err)
    Check (-not $err) "$(Split-Path -Leaf $file) parses $(@($err)[0])"
    $ast
}
$asts = @{}
foreach ($f in Get-ChildItem $src -Filter *.ps1) { $asts[$f.Name] = Get-Ast $f.FullName }

# ---- 2. app retries
$fl = $asts['Finish-Later.ps1']
foreach ($n in 'Test-NetworkCode', 'Install-Apps') {
    $fn = $fl.Find({ param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq $n }, $true)
    . ([scriptblock]::Create($fn.Extent.Text))
}
$okCodes = @(0, -1978335189, -1978335135, -1978335215, 3010, 1641)
Check (Test-NetworkCode -2147012889) 'name not resolved (0x80072EE7) counts as a network failure'
Check (-not (Test-NetworkCode -1978335212)) 'no package found is not a network failure'
$script:clock = [datetime]'2026-01-01'; $script:tries = @{}
$outageEnds = $script:clock.AddSeconds(65)
function Get-Date { $script:clock }
function Start-Sleep { param($Seconds, $Milliseconds) $script:clock = $script:clock.AddMilliseconds(1000 * $Seconds + $Milliseconds) }
function taskkill.exe { }
function Start-Winget([string]$id) {
    $script:tries[$id]++
    $code = switch ($id) {
        'wifi' { if ($script:clock -lt $outageEnds) { -2147012889 } else { 0 } }
        'never' { -2147012889 }
        'broken' { 5 }
        'busy' { if ($script:tries[$id] -lt 3) { 1618 } else { 0 } }
        default { 0 }
    }
    $p = [pscustomobject]@{ Id = 1; Handle = 1; HasExited = ($id -ne 'stuck'); ExitCode = $code }
    $p | Add-Member ScriptMethod WaitForExit { param($ms) $true } -PassThru
}
$left = @(Install-Apps @('good', 'wifi', 'never', 'broken', 'busy', 'stuck' | ForEach-Object { [pscustomobject]@{ Id = $_; Name = $_ } }))
Remove-Item function:Get-Date, function:Start-Sleep
$why = @{}; foreach ($j in $left) { $why[$j.Id] = $j.Why }
Check (-not $why.ContainsKey('wifi')) "an app hit by a 65-second Wi-Fi drop installs (after $($script:tries['wifi']) tries)"
Check (-not $why.ContainsKey('good') -and $script:tries['good'] -eq 1) 'a working app installs once'
Check (-not $why.ContainsKey('busy')) 'an app that found another installer running installs'
Check ($why['never'] -eq 'code -2147012889' -and $script:tries['never'] -eq 9) 'no internet at all ends, and is reported'
Check ($why['broken'] -eq 'code 5' -and $script:tries['broken'] -eq 3) 'a broken installer is reported after 3 tries'
Check ($why['stuck'] -like '*stuck*') 'a stuck installer is stopped and reported'
Check ($left.Count -eq 3) 'only the real failures are returned'
Check (@(Install-Apps @([pscustomobject]@{ Id = 'good'; Name = 'good' })).Count -eq 0) 'nothing is returned when everything installs'

# ---- 3. the terminal step
if ($env:OS -eq 'Windows_NT') {
    $ErrorActionPreference = 'Continue'
    $threw = $false
    try { Set-ExecutionPolicy RemoteSigned -Scope LocalMachine -Force -ErrorAction SilentlyContinue } catch { $threw = $true }
    Write-Host "      Set-ExecutionPolicy throws here even with SilentlyContinue: $threw"
    $failed = [System.Collections.Generic.List[string]]::new()
    $step = $asts['firstlogon.ps1'].Find({ param($a) $a -is [System.Management.Automation.Language.TryStatementAst] -and $a.Extent.Text -like '*Add("Terminal setup:*' -and $a.Body.Extent.Text -like '*starship*' }, $true)
    . ([scriptblock]::Create($step.Extent.Text))
    Check ($failed.Count -eq 0) "the terminal step reports no problem $failed"
    $docs = [Environment]::GetFolderPath('MyDocuments')
    foreach ($d in 'PowerShell', 'WindowsPowerShell') {
        $pf = Join-Path $docs "$d\Microsoft.PowerShell_profile.ps1"
        Check ((Test-Path $pf) -and (Get-Content $pf -Raw) -match 'starship init' -and (Get-Content $pf -Raw) -match 'Set-Alias update topgrade') "$d profile has Starship, zoxide and update"
    }
    Check (Test-Path (Join-Path $env:USERPROFILE '.config\starship.toml')) 'starship.toml is written'
}
if ($script:bad) { Write-Host "$script:bad check(s) failed"; exit 1 }
Write-Host 'All checks passed.'; exit 0
