# Setup-OBS.ps1 - Zero-wizard, GPU-aware OBS Studio streamer & instant-replay setup for Win11 Magic Install.
# Auto-detects NVIDIA (NVENC) / AMD (AMF) / Intel (QuickSync) / CPU (x264) + primary monitor resolution,
# configures crash-proof MKV + auto-remux to MP4, 60s Replay Buffer (512 MB cap), 48 kHz audio + RNNoise mic
# suppression, and a clean 3-scene starter collection (Gaming / Desktop / BRB).
# Applied once via marker so user tweaks in OBS are preserved afterwards (pass -Force to re-apply).
# -Upgrade: only swaps CPU encoding for the graphics card's, when its driver arrived after the first run and OBS is untouched.
param([switch]$Force, [switch]$Upgrade)
$ErrorActionPreference = 'Continue'

$obsExe = @(
    "$env:ProgramFiles\obs-studio\bin\64bit\obs64.exe",
    "${env:ProgramFiles(x86)}\obs-studio\bin\64bit\obs64.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1

$obsDir = Join-Path $env:APPDATA 'obs-studio'
$marker = Join-Path $obsDir '.win11magic-obs-defaults'
if ($Upgrade) {
    $ini = Join-Path $obsDir 'basic\profiles\MagicStream\basic.ini'
    if (-not (Test-Path $marker) -or -not (Test-Path $ini) -or (Get-Content $marker -Raw) -notmatch 'GPU=cpu') { exit 0 }
    if ((Get-Item $ini).LastWriteTime -gt (Get-Item $marker).LastWriteTime.AddSeconds(5)) { exit 0 }     # changed since: yours now
    if (Get-Process obs64 -ErrorAction SilentlyContinue) { exit 0 }
}
elseif (-not $Force -and (Test-Path $marker)) { exit 0 }

# Ensure recording folder exists
$videosDir = [Environment]::GetFolderPath('MyVideos')
if (-not $videosDir) { $videosDir = Join-Path $env:USERPROFILE 'Videos' }
$recDir = Join-Path $videosDir 'OBS'
New-Item -ItemType Directory -Force -Path $recDir | Out-Null

# Detect discrete / best hardware encoder GPU
$gpuVendor = 'cpu'
try {
    $gpus = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Name) $($_.AdapterCompatibility)" })
    $allGpu = ($gpus -join ' ').ToUpperInvariant()
    if ($allGpu -match 'NVIDIA|GEFORCE|RTX|GTX|QUADRO') { $gpuVendor = 'nvidia' }
    elseif ($allGpu -match 'AMD|RADEON') { $gpuVendor = 'amd' }
    elseif ($allGpu -match 'INTEL|ARC|IRIS|UHD') { $gpuVendor = 'intel' }
} catch { }

if ($Upgrade -and $gpuVendor -eq 'cpu') { exit 0 }

switch ($gpuVendor) {
    'nvidia' {
        $streamEnc = 'obs_nvenc_h264_tex'
        $recEnc    = 'obs_nvenc_h264_tex'
        $streamJson = '{"bitrate":6000,"keyint_sec":2,"lookahead":false,"multipass":"qres","preset2":"p5","profile":"high","psycho_aq":true,"rate_control":"CBR","tune":"hq"}'
        $recJson    = '{"cqp":18,"keyint_sec":2,"lookahead":false,"multipass":"qres","preset2":"p5","profile":"high","psycho_aq":true,"rate_control":"CQP","tune":"hq"}'
    }
    'amd' {
        $streamEnc = 'h264_texture_amf'
        $recEnc    = 'h264_texture_amf'
        $streamJson = '{"bitrate":6000,"keyint_sec":2,"preset":"balanced","profile":"high","rate_control":"CBR"}'
        $recJson    = '{"cqp":18,"keyint_sec":2,"preset":"quality","profile":"high","rate_control":"CQP"}'
    }
    'intel' {
        $streamEnc = 'obs_qsv11_v2'
        $recEnc    = 'obs_qsv11_v2'
        $streamJson = '{"bitrate":6000,"keyint_sec":2,"profile":"high","rate_control":"CBR","target_usage":"TU4"}'
        $recJson    = '{"icq_quality":18,"keyint_sec":2,"profile":"high","rate_control":"ICQ","target_usage":"TU4"}'
    }
    default {
        $streamEnc = 'obs_x264'
        $recEnc    = 'obs_x264'
        $streamJson = '{"bitrate":6000,"keyint_sec":2,"preset":"veryfast","profile":"high","rate_control":"CBR"}'
        $recJson    = '{"crf":20,"keyint_sec":2,"preset":"veryfast","profile":"high","rate_control":"CRF"}'
    }
}

# Detect primary monitor resolution for Base Canvas -> 1080p60 Output
$baseW = 1920; $baseH = 1080
try {
    Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
    $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    if ($b.Width -ge 1280 -and $b.Height -ge 720) {
        $baseW = [int]$b.Width
        $baseH = [int]$b.Height
    }
} catch { }
$outW = if ($baseW -gt 1920) { 1920 } else { $baseW }
$outH = if ($baseH -gt 1080) { [int][Math]::Round($outW * ($baseH / [double]$baseW)) } else { $baseH }
# Ensure even dimensions required by hardware video encoders
$outW = $outW - ($outW % 2)
$outH = $outH - ($outH % 2)

$profDir   = Join-Path $obsDir 'basic\profiles\MagicStream'
$scenesDir = Join-Path $obsDir 'basic\scenes'
New-Item -ItemType Directory -Force -Path $profDir, $scenesDir | Out-Null
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# Avoid clobbering if OBS is currently open
Get-Process obs64 -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

# 1. Global / user config (skip first-run wizard, dark theme, minimize to tray, activate MagicStream)
$globalIni = @"
[General]
FirstRun=true
EnableAutoUpdates=false
PreReleases=false
LastVersion=503316480
ConfirmOnExit=false

[BasicWindow]
SysTrayEnabled=true
SysTrayWhenStarted=false
SysTrayMinimizeToTray=true
SnappingEnabled=true
ScreenSnapping=true
SourceSnapping=true
CenterSnapping=true

[Basic]
Profile=MagicStream
ProfileDir=MagicStream
SceneCollection=MagicStream
SceneCollectionFile=MagicStream

[Appearance]
Theme=com.obsproject.Yami.Classic
"@
[IO.File]::WriteAllText((Join-Path $obsDir 'user.ini'), ($globalIni -replace "`r?`n", "`r`n") + "`r`n", $utf8NoBom)
[IO.File]::WriteAllText((Join-Path $obsDir 'global.ini'), ($globalIni -replace "`r?`n", "`r`n") + "`r`n", $utf8NoBom)

# 2. Profile basic.ini + hardware encoder configs
$recDirIni = $recDir -replace '\\', '/'
$basicIni = @"
[General]
Name=MagicStream
AutoRemux=true
ProcessPriority=AboveNormal
DisableAudioDucking=true

[Video]
BaseCX=$baseW
BaseCY=$baseH
OutputCX=$outW
OutputCY=$outH
FPSType=0
FPSCommon=60
ScaleType=lanczos
ColorFormat=NV12
ColorSpace=709
ColorRange=Partial

[Audio]
SampleRate=48000
ChannelSetup=Stereo

[Output]
Mode=Advanced

[AdvOut]
TrackIndex=1
RecType=Standard
RecFilePath=$recDirIni
RecFormat2=mkv
RecEncoder=$recEnc
RecTracks=1
RecRB=true
RecRBTime=60
RecRBSize=512
RecRBPrefix=Replay
Encoder=$streamEnc
ApplyServiceSettings=true
AudioTrack1Bitrate=160
AudioTrack2Bitrate=160

[SimpleOutput]
FilePath=$recDirIni
RecFormat2=mkv
RecQuality=HQ
RecRB=true
RecRBTime=60
RecRBSize=512
VBitrate=6000
ABitrate=160

[Hotkeys]
OBSBasic.SaveReplay={"bindings":[{"key":"OBS_KEY_F9","control":true,"alt":true}]}
"@
[IO.File]::WriteAllText((Join-Path $profDir 'basic.ini'), ($basicIni -replace "`r?`n", "`r`n") + "`r`n", $utf8NoBom)
[IO.File]::WriteAllText((Join-Path $profDir 'streamEncoder.json'), $streamJson + "`r`n", $utf8NoBom)
[IO.File]::WriteAllText((Join-Path $profDir 'recordEncoder.json'), $recJson + "`r`n", $utf8NoBom)

# 3. Clean 3-scene starter collection (Gaming / Desktop / BRB) + RNNoise mic suppression
$sceneObj = [ordered]@{
    name = 'MagicStream'
    current_scene = 'Gaming'
    current_program_scene = 'Gaming'
    scene_order = @(
        @{ name = 'Gaming' },
        @{ name = 'Desktop' },
        @{ name = 'BRB' }
    )
    DesktopAudioDevice1 = [ordered]@{
        name = 'Desktop Audio'
        id = 'wasapi_output_capture'
        versioned_id = 'wasapi_output_capture'
        settings = @{ device_id = 'default' }
        mixers = 255
        volume = 1.0
        enabled = $true
    }
    AuxAudioDevice1 = [ordered]@{
        name = 'Mic/Aux'
        id = 'wasapi_input_capture'
        versioned_id = 'wasapi_input_capture'
        settings = @{ device_id = 'default' }
        mixers = 255
        volume = 1.0
        enabled = $true
        filters = @(
            [ordered]@{
                name = 'RNNoise Suppression'
                id = 'noise_suppress_filter_v2'
                versioned_id = 'noise_suppress_filter_v2'
                enabled = $true
                settings = @{ method = 'rnnoise'; intensity = -30 }
            }
        )
    }
    sources = @(
        [ordered]@{
            name = 'Gaming'
            id = 'scene'
            versioned_id = 'scene'
            settings = [ordered]@{
                id_counter = 2
                items = @(
                    [ordered]@{
                        name = 'Game Capture (Auto Fullscreen)'
                        id = 1
                        visible = $true
                        locked = $false
                        bounds_type = 2
                        bounds_align = 0
                        bounds = @{ x = [double]$baseW; y = [double]$baseH }
                        pos = @{ x = 0.0; y = 0.0 }
                        scale = @{ x = 1.0; y = 1.0 }
                    }
                )
            }
        },
        [ordered]@{
            name = 'Game Capture (Auto Fullscreen)'
            id = 'game_capture'
            versioned_id = 'game_capture'
            settings = [ordered]@{
                capture_mode = 'any_fullscreen'
                anti_cheat_hook = $true
                capture_cursor = $true
                limit_framerate = $false
                hook_rate = 1
            }
        },
        [ordered]@{
            name = 'Desktop'
            id = 'scene'
            versioned_id = 'scene'
            settings = [ordered]@{
                id_counter = 2
                items = @(
                    [ordered]@{
                        name = 'Display Capture'
                        id = 1
                        visible = $true
                        locked = $false
                        bounds_type = 2
                        bounds_align = 0
                        bounds = @{ x = [double]$baseW; y = [double]$baseH }
                        pos = @{ x = 0.0; y = 0.0 }
                        scale = @{ x = 1.0; y = 1.0 }
                    }
                )
            }
        },
        [ordered]@{
            name = 'Display Capture'
            id = 'monitor_capture'
            versioned_id = 'monitor_capture'
            settings = [ordered]@{
                capture_cursor = $true
                method = 0
            }
        },
        [ordered]@{
            name = 'BRB'
            id = 'scene'
            versioned_id = 'scene'
            settings = [ordered]@{
                id_counter = 3
                items = @(
                    [ordered]@{
                        name = 'Dark Backdrop'
                        id = 1
                        visible = $true
                        locked = $true
                        pos = @{ x = 0.0; y = 0.0 }
                        scale = @{ x = 1.0; y = 1.0 }
                    },
                    [ordered]@{
                        name = 'BRB Text'
                        id = 2
                        visible = $true
                        locked = $false
                        align = 0
                        pos = @{ x = [double]([int]($baseW / 2)); y = [double]([int]($baseH / 2)) }
                        scale = @{ x = 1.0; y = 1.0 }
                    }
                )
            }
        },
        [ordered]@{
            name = 'Dark Backdrop'
            id = 'color_source_v3'
            versioned_id = 'color_source_v3'
            settings = [ordered]@{
                color = 4280951854
                width = $baseW
                height = $baseH
            }
        },
        [ordered]@{
            name = 'BRB Text'
            id = 'text_gdiplus_v3'
            versioned_id = 'text_gdiplus_v3'
            settings = [ordered]@{
                text = 'Be Right Back'
                align = 'center'
                valign = 'center'
                color = 4294243564
                font = @{ face = 'Segoe UI'; size = 72; style = 'Bold'; flags = 1 }
            }
        }
    )
}

$sceneJson = $sceneObj | ConvertTo-Json -Depth 12
[IO.File]::WriteAllText((Join-Path $scenesDir 'MagicStream.json'), $sceneJson + "`r`n", $utf8NoBom)

# Write marker
Set-Content $marker "OBS Streamer defaults applied by Win11 Magic Install (GPU=$gpuVendor, ${baseW}x${baseH} -> ${outW}x${outH}@60, Replay=60s, Ctrl+Alt+F9)"
Write-Host "  OBS Studio preconfigured (GPU=$gpuVendor, encoder=$recEnc, ${outW}x${outH}@60fps, MKV->MP4 auto-remux, 60s Replay Buffer -> $recDir)"
