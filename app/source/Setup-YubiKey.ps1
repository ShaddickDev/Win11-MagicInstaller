# Setup-YubiKey.ps1 - right-click > Run with PowerShell, with your YubiKey plugged in.
# Makes an SSH key that lives on the YubiKey (FIDO2) and sets git to sign commits with it.
# You'll be asked to touch the key and enter its FIDO2 PIN. If the key has no PIN yet,
# set one first in Yubico Authenticator > Passkeys.

$ssh = 'C:\Windows\System32\OpenSSH'
$keyDir = Join-Path $env:USERPROFILE '.ssh'
$key = Join-Path $keyDir 'id_ed25519_sk'
New-Item -ItemType Directory -Force -Path $keyDir | Out-Null

Write-Host "`n1) SSH key on the YubiKey" -ForegroundColor Cyan
if (Test-Path $key) {
    Write-Host "$key already exists, keeping it."
} else {
    $comment = Read-Host 'Label for the key (for example your email)'
    # resident: the key can be re-downloaded to any PC with `ssh-keygen -K`
    # verify-required: every use needs your PIN as well as a touch
    & "$ssh\ssh-keygen.exe" -t ed25519-sk -O resident -O verify-required -C $comment -f $key
}
if (-not (Test-Path "$key.pub")) { Write-Host 'No key was made. Is the YubiKey plugged in?' -ForegroundColor Red; Read-Host 'Press Enter to close'; exit 1 }

Write-Host "`n2) Git commit signing" -ForegroundColor Cyan
$git = (Get-Command git.exe -ErrorAction SilentlyContinue).Source
if ($git) {
    $name = Read-Host 'Your name for git commits (blank = keep current)'
    $email = Read-Host 'Your email for git commits (blank = keep current)'
    if ($name) { & $git config --global user.name $name }
    if ($email) { & $git config --global user.email $email }
    & $git config --global core.sshCommand 'C:/Windows/System32/OpenSSH/ssh.exe'
    & $git config --global gpg.format ssh
    & $git config --global gpg.ssh.program 'C:/Windows/System32/OpenSSH/ssh-keygen.exe'
    & $git config --global user.signingkey ($key -replace '\\', '/')
    & $git config --global commit.gpgsign true
    & $git config --global tag.gpgsign true
    Write-Host 'Git will sign commits and tags with the YubiKey.'
} else {
    Write-Host 'Git is not installed, skipping.' -ForegroundColor Yellow
}

Write-Host "`n3) Your public key" -ForegroundColor Cyan
Get-Content "$key.pub" | Set-Clipboard
Get-Content "$key.pub"
Write-Host @'

It's on your clipboard. Add it to GitHub twice: once as an "Authentication key"
and once as a "Signing key" (GitHub > Settings > SSH and GPG keys > New SSH key).

For website logins (GitHub, Google, Microsoft, Discord...), add the YubiKey as a
passkey / security key in each site's security settings using Chrome.
'@ -ForegroundColor Green
Read-Host 'Press Enter to close'
