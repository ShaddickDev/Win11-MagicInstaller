# Installs every pending Windows update (security, cumulative, .NET, Defender, drivers) in the background.
# Runs as SYSTEM from a scheduled task while the rest of setup carries on, so the one restart at the end
# of setup applies them all, and later update restarts only have small monthly changes to do.
$log = 'C:\Windows\Setup\Scripts\update.log'
$done = 'C:\Windows\Setup\Scripts\update.done'
Remove-Item $done -ErrorAction SilentlyContinue
function Log($m) { Add-Content $log "$(Get-Date -Format s)  $m" }
try {
    $session = New-Object -ComObject Microsoft.Update.Session
    $session.ClientApplicationID = 'CustomSetup'
    $searcher = $session.CreateUpdateSearcher()
    $intelGpu = [bool](Get-CimInstance Win32_VideoController | Where-Object Name -match 'Intel')
    for ($round = 1; $round -le 3; $round++) {
        # BrowseOnly = optional/preview updates: skipped. Drivers are included, except the Intel GPU driver
        # (the newest one comes from intel.com). Edge itself is skipped (WebView2 is allowed).
        $found = $searcher.Search("IsInstalled=0 and IsHidden=0 and BrowseOnly=0").Updates
        $todo = New-Object -ComObject Microsoft.Update.UpdateColl
        foreach ($u in $found) {
            if ($u.Title -match 'Microsoft Edge' -and $u.Title -notmatch 'WebView2') { Log "skip  $($u.Title)"; continue }
            if ($intelGpu -and $u.Type -eq 2 -and $u.DriverClass -eq 'Display' -and $u.Title -match 'Intel') { Log "skip  $($u.Title)"; continue }
            if (-not $u.EulaAccepted) { $u.AcceptEula() }
            [void]$todo.Add($u); Log "queue $($u.Title)"
        }
        if ($todo.Count -eq 0) { Log 'Nothing left to install.'; break }
        $dl = $session.CreateUpdateDownloader(); $dl.Updates = $todo; $dl.Priority = 3; [void]$dl.Download()
        $inst = $session.CreateUpdateInstaller(); $inst.Updates = $todo; $inst.ForceQuiet = $true
        $res = $inst.Install()
        Log "Round $round installed $($todo.Count), result $($res.ResultCode), reboot needed: $($res.RebootRequired)"
        if ($res.RebootRequired) { break }   # the rest comes after the restart
    }
    Set-Content $done 'ok'
} catch {
    Log "Failed: $_"
    Set-Content $done "failed: $_"
}
