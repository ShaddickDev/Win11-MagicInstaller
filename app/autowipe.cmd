@echo off
rem autowipe.cmd - runs inside Windows Setup (WinPE) from the USB stick, before the disk screen.
rem Wipes ONLY the drive you picked in the Win11 Magic Install app ("Install onto", saved in target.txt on the
rem stick), OR if target.txt has MODE=AUTO_NVME, scans internal drives on the target PC and automatically favours
rem NVMe (then RAID/SCSI, then SATA; never USB/SD/MMC or the boot stick), then partitions it (GPT/UEFI), installs
rem Windows 11 Pro onto it and reboots. It goes ahead by itself only when all of these pass:
rem   - PC booted in UEFI mode, and Windows 11 Pro is in the stick's image (otherwise: Windows Setup, nothing erased)
rem   - target.txt is on the stick and this stick hasn't installed Windows already (autowipe.done)
rem   - either MODE=AUTO_NVME finds an eligible internal drive (>= 50 GB, non-USB, non-boot), OR
rem     exactly ONE disk whose model contains the picked model name, on the same bus (NVMe, SATA...),
rem     within 3% of the picked size, that is not the disk Setup booted from
rem Other drives and the USB stick can never match. When one of the last two fails, or you stop the countdown,
rem the installer window (autoinstall.exe) lists the drives (never the stick, nothing under 50 GB) and you
rem choose one yourself, or choose Windows Setup. Without the window it hands over to Windows Setup as before.
rem Diagnostics are always copied to %U%\autowipe-last.log so failures can be inspected after reboot.
rem To skip it once: delete this file from the stick.
setlocal EnableExtensions EnableDelayedExpansion
set "U=%~d0"
set "LOG=X:\autowipe.log"
set "USBLOG=%U%\autowipe-last.log"
set "MODE=" & set "MODEL=" & set "BUS=" & set "SIZEGB="
if exist "%U%\target.txt" for /f "usebackq tokens=1,* delims==" %%a in ("%U%\target.txt") do set "%%a=%%b"
set "ST=X:\aw-status.txt"
set "FAILSTEP=init"
rem AW_GUI=1: started hidden by autoinstall.exe, which shows the window; progress goes to %ST%
echo autowipe started %date% %time% (stick %U%) > "%LOG%"
echo target.txt: MODE=[%MODE%] MODEL=[%MODEL%] BUS=[%BUS%] SIZEGB=[%SIZEGB%] >> "%LOG%"

reg query HKLM\System\CurrentControlSet\Control /v PEFirmwareType | find "0x2" >nul || ( echo Not UEFI: skipping. >> "%LOG%" & copy /y "%LOG%" "%USBLOG%" >nul 2>&1 & >>"%ST%" echo SKIP This PC started the stick in legacy BIOS mode, not UEFI. Restart, open the boot menu and pick the stick's UEFI: entry. Nothing was erased.& exit /b 0 )

rem ---- load any WinPE storage drivers on the stick right away so NVMe/RAID/VMD drives appear in diskpart
if exist "%U%\$WinPEDriver$" (
    echo Loading WinPE storage drivers from %U%\$WinPEDriver$ >> "%LOG%"
    for /r "%U%\$WinPEDriver$" %%f in (*.inf) do (
        echo   drvload "%%f" >> "%LOG%"
        drvload "%%f" >> "%LOG%" 2>&1
    )
)

rem ---- find the Windows image and the Pro edition
set "IMG=" & set "SWM="
if exist "%U%\sources\install.swm" ( set "IMG=%U%\sources\install.swm" & set "SWM=/SWMFile:%U%\sources\install*.swm" )
if not defined IMG if exist "%U%\sources\install.wim" set "IMG=%U%\sources\install.wim"
if not defined IMG if exist "%U%\sources\install.esd" set "IMG=%U%\sources\install.esd"
if not defined IMG ( echo No install image: skipping. >> "%LOG%" & copy /y "%LOG%" "%USBLOG%" >nul 2>&1 & >>"%ST%" echo SKIP The stick has no Windows image on it. Rebuild the stick in the Win11 Magic Install app. Nothing was erased.& exit /b 0 )
set "IDX=" & set "CUR="
for /f "tokens=1,* delims=:" %%a in ('dism /English /Get-WimInfo /WimFile:"%IMG%"') do (
    set "K=%%a" & set "V=%%b"
    if "!K:~0,5!"=="Index" set "CUR=!V: =!"
    if "!K:~0,4!"=="Name" if /i "!V:~1!"=="Windows 11 Pro" set "IDX=!CUR!"
)
if not defined IDX ( echo Windows 11 Pro not found in %IMG%: skipping. >> "%LOG%" & copy /y "%LOG%" "%USBLOG%" >nul 2>&1 & >>"%ST%" echo SKIP Windows 11 Pro isn't in the stick's image. Rebuild the stick in the Win11 Magic Install app. Nothing was erased.& exit /b 0 )

rem ---- free drive letters for the new partitions (check BOTH filesystem AND diskpart list volume so RAW/unmounted volumes never collide)
echo list volume> X:\aw-vlist.txt
diskpart /s X:\aw-vlist.txt > X:\aw-vols.txt 2>&1
set "SL=" & set "WL="
for %%L in (S R Q P O N Z Y) do if not defined SL if /i not "%%L:"=="%U%" if not exist %%L:\ (
    type X:\aw-vols.txt | find /i "   %%L   " >nul || set "SL=%%L"
)
for %%L in (W V T M L K J I) do if not defined WL if /i not "%%L:"=="%U%" if /i not "%%L"=="%SL%" if not exist %%L:\ (
    type X:\aw-vols.txt | find /i "   %%L   " >nul || set "WL=%%L"
)
if not defined SL set "SL=S"
if not defined WL set "WL=W"

rem ---- every drive, with its details (diskpart's own words: model, Type, Boot Disk)
echo list disk> X:\aw-list.txt
diskpart /s X:\aw-list.txt > X:\aw-disks.txt
type X:\aw-disks.txt >> "%LOG%"
for /f "tokens=2" %%a in ('type X:\aw-disks.txt ^| find "  Disk "') do (
    set "NUM=%%a"
    for /f "delims=0123456789" %%z in ("%%a") do set "NUM="
    if defined NUM (
        (echo select disk %%a& echo detail disk)> X:\aw-sel.txt
        diskpart /s X:\aw-sel.txt > X:\aw-d%%a.txt
        echo --- detail disk %%a --- >> "%LOG%"
        type X:\aw-d%%a.txt >> "%LOG%"
    )
)

rem In the window, every case that used to hand over to Windows Setup's own disk screen shows the
rem drive list instead (WHY says why), so the blue Setup screens never show. Without the window: as before.
if exist "%U%\autowipe.done" ( echo autowipe.done found on the stick: no automatic install. >> "%LOG%" & set "WHY=This stick has installed Windows once already, so it won't erase a drive by itself again. Choose one to install again." & goto pick )
if /i "%MODE%"=="AUTO_NVME" goto auto_nvme
if not defined MODEL ( echo No drive picked in the app. >> "%LOG%" & set "WHY=No drive was picked in the app. Choose where Windows goes." & goto pick )
if not defined SIZEGB ( echo target.txt has no size. >> "%LOG%" & set "WHY=The drive picked in the app has incomplete details. Choose where Windows goes." & goto pick )
set /a MINGB=SIZEGB*97/100
set /a MAXGB=SIZEGB*103/100+1
rem ---- find the target disk
set "TARGET="
set /a COUNT=0
rem Only Windows' own tools that are inside Windows Setup's start-up system: it has find.exe, not findstr.exe
for /f "tokens=2,4,5" %%a in ('type X:\aw-disks.txt ^| find "  Disk "') do (
    set "NUM=%%a"
    for /f "delims=0123456789" %%z in ("%%a") do set "NUM="
    if defined NUM (
        set "OK=1"
        type X:\aw-d%%a.txt | find /i "%MODEL%" >nul || set "OK="
        rem the bus as the app saw it (NVMe, SATA...), or RAID/SCSI: drives behind Intel VMD/RST or NVMe HBAs can show as RAID or SCSI in WinPE
        set "BOK="
        type X:\aw-d%%a.txt | find /i "Type" | find /i ": %BUS%" >nul && set "BOK=1"
        type X:\aw-d%%a.txt | find /i "Type" | find /i ": RAID" >nul && set "BOK=1"
        if /i "%BUS%"=="NVMe" type X:\aw-d%%a.txt | find /i "Type" | find /i ": SCSI" >nul && set "BOK=1"
        if not defined BOK set "OK="
        type X:\aw-d%%a.txt | find /i "Boot Disk" | find /i ": Yes" >nul && set "OK="
        type X:\aw-d%%a.txt | find /i "WIN11CUSTOM" >nul && set "OK="
        type X:\aw-d%%a.txt | find /i "Type" | find /i ": USB" >nul && set "OK="
        set /a GB=%%b
        if /i "%%c"=="TB" set /a GB=%%b*1024
        if /i not "%%c"=="GB" if /i not "%%c"=="TB" set "OK="
        if !GB! LSS %MINGB% set "OK="
        if !GB! GTR %MAXGB% set "OK="
        if defined OK ( set "TARGET=%%a" & set "TSIZE=%%b %%c" & set /a COUNT+=1 )
        echo disk %%a size %%b %%c match=!OK! >> "%LOG%"
    )
)
if not "%COUNT%"=="1" ( echo Found %COUNT% matching disks, need exactly 1. >> "%LOG%" & set "WHY=Found %COUNT% drives matching %MODEL% (%BUS%, about %SIZEGB% GB), and it needs exactly one. Choose where Windows goes." & goto pick )

rem ---- last chance to stop (N cancels)
set "DMODEL=%MODEL% %BUS%"
for /f "delims=" %%m in ('type X:\aw-d%TARGET%.txt ^| find /i "%MODEL%"') do if "!DMODEL!"=="%MODEL% %BUS%" set "DMODEL=%%m"
goto confirm_target

:auto_nvme
echo Auto-pick mode (MODE=AUTO_NVME): scanning internal drives and favouring NVMe... >> "%LOG%"
set "TARGET="
set "TSIZE="
set "DMODEL="
set /a BESTTIER=0
set /a ELIG=0
for /f "tokens=2,4,5" %%a in ('type X:\aw-disks.txt ^| find "  Disk "') do (
    set "NUM=%%a"
    for /f "delims=0123456789" %%z in ("%%a") do set "NUM="
    if defined NUM if exist X:\aw-d%%a.txt call :auto_check_disk %%a %%b %%c
)
if not defined TARGET (
    echo Auto-pick found 0 eligible internal drives. >> "%LOG%"
    set "WHY=No internal drive of 64 GB or more was found apart from the USB stick. Check Intel VMD/RAID in BIOS or pick a drive below."
    goto pick
)
echo Auto-picked disk !TARGET! [!DMODEL!, !TSIZE!, tier !BESTTIER! of !ELIG! eligible internal drives]. >> "%LOG%"

:confirm_target
if defined AW_GUI goto ask_gui
type X:\aw-d%TARGET%.txt
echo.
echo   Erasing disk %TARGET% (!DMODEL!, %TSIZE%) and installing Windows 11 Pro onto it in 10 seconds.
echo   Press N to cancel and choose the disk yourself.
if exist X:\Windows\System32\choice.exe ( choice /c YN /t 10 /d Y /n >nul & if errorlevel 2 ( echo Cancelled by user. >> "%LOG%" & copy /y "%LOG%" "%USBLOG%" >nul 2>&1 & exit /b 0 ) ) else ( ping -n 11 127.0.0.1 >nul )
goto go
:ask_gui
rem the window shows the countdown and writes Y or N; if it never answers, go ahead after 90 s like the 10 s countdown would
>>"%ST%" echo ASK !DMODEL!  -  %TSIZE%  (disk %TARGET%)
set /a WAITED=0
:ask_wait
if exist X:\aw-answer.txt goto ask_read
set /a WAITED+=1
if %WAITED% GEQ 90 goto go
ping -n 2 127.0.0.1 >nul
goto ask_wait
:ask_read
ping -n 2 127.0.0.1 >nul
set "ANSWER=" & set /p ANSWER=<X:\aw-answer.txt
if not defined ANSWER ( ping -n 2 127.0.0.1 >nul & set /p ANSWER=<X:\aw-answer.txt )
if not defined ANSWER ( echo Empty answer file: showing drive list for safety. >> "%LOG%" & set "WHY=" & goto pick )
set "ANSWER=%ANSWER: =%"
if /i not "%ANSWER:~0,1%"=="Y" ( echo Stopped the automatic install [%ANSWER%]: showing the drive list. >> "%LOG%" & set "WHY=" & goto pick )
:go

echo Wiping disk %TARGET%, Pro index %IDX%, letters %SL% %WL% >> "%LOG%"
set "FAILSTEP=STEP 1 (diskpart)"
>>"%ST%" echo STEP 1

rem Disable TRIM/Deallocate inside WinPE during formatting: prevents "Incorrect function." at 0% on NVMe SSDs (24H2/26100 bug)
fsutil behavior set DisableDeleteNotify 1 >> "%LOG%" 2>&1

rem Phase 1A: clear readonly/offline and clean disk (with settle + retry for fast NVMe / VDS locks)
(
echo select disk %TARGET%
echo online disk noerr
echo attributes disk clear readonly noerr
echo clean
echo rescan
)> X:\aw-clean.txt
set "CL_OK="
for %%T in (1 2 3) do if not defined CL_OK (
    echo --- diskpart clean attempt %%T --- >> "%LOG%"
    diskpart /s X:\aw-clean.txt >> "%LOG%" 2>&1 && set "CL_OK=1"
    if not defined CL_OK (
        echo   clean attempt %%T failed, retrying after settle... >> "%LOG%"
        ping -n 3 127.0.0.1 >nul
    )
)
if not defined CL_OK goto fail
ping -n 3 127.0.0.1 >nul

rem Phase 1B: Strategy 1 - create 512 MB Primary (NOT hidden EFI yet), format FAT32 first, THEN set EFI System Partition GUID
echo --- Strategy 1: Primary-then-EFI at default offset --- >> "%LOG%"
(
echo select disk %TARGET%
echo online disk noerr
echo attributes disk clear readonly noerr
echo convert gpt noerr
echo create partition primary size=512
echo assign letter=%SL%
echo create partition msr size=16
echo create partition primary
echo assign letter=%WL%
echo rescan
)> X:\aw-part.txt
set "PT_OK="
for %%T in (1 2) do if not defined PT_OK (
    echo --- diskpart partition attempt %%T --- >> "%LOG%"
    diskpart /s X:\aw-part.txt >> "%LOG%" 2>&1 && set "PT_OK=1"
    if not defined PT_OK (
        echo   partition attempt %%T failed, cleaning and retrying... >> "%LOG%"
        diskpart /s X:\aw-clean.txt >> "%LOG%" 2>&1
        ping -n 3 127.0.0.1 >nul
    )
)
if not defined PT_OK goto fail
ping -n 3 127.0.0.1 >nul

set "FAILSTEP=STEP 1 (format EFI %SL%:)"
set "EFI_OK="
set "EFI_PART=1"
set "WIN_PART=3"
echo --- formatting EFI %SL%: (Strategy 1) --- >> "%LOG%"
format %SL%: /FS:FAT32 /Q /V:System /Y >> "%LOG%" 2>&1 && set "EFI_OK=1"
if not defined EFI_OK (
    (echo select volume %SL%& echo format quick fs=fat32 label="System" override)> X:\aw-fefi.txt
    diskpart /s X:\aw-fefi.txt >> "%LOG%" 2>&1 && set "EFI_OK=1"
)

rem Strategy 2: if early NAND / Track 0 failed, shift partitions 64 MB forward (offset=65536 KB)
if not defined EFI_OK (
    echo --- Strategy 1 failed; trying Strategy 2: offset=65536 KB (skip first 64 MB) --- >> "%LOG%"
    diskpart /s X:\aw-clean.txt >> "%LOG%" 2>&1
    ping -n 3 127.0.0.1 >nul
    (
    echo select disk %TARGET%
    echo convert gpt noerr
    echo create partition primary size=512 offset=65536
    echo assign letter=%SL%
    echo create partition msr size=16
    echo create partition primary
    echo assign letter=%WL%
    echo rescan
    )> X:\aw-part2.txt
    diskpart /s X:\aw-part2.txt >> "%LOG%" 2>&1
    ping -n 3 127.0.0.1 >nul
    format %SL%: /FS:FAT32 /Q /V:System /Y >> "%LOG%" 2>&1 && set "EFI_OK=1"
)

rem Strategy 3: test NTFS first and place 512 MB EFI at the END of the drive (valid per UEFI spec!)
set "WIN_OK="
if not defined EFI_OK (
    echo --- Strategy 2 failed; trying Strategy 3: NTFS first + EFI at end of drive --- >> "%LOG%"
    diskpart /s X:\aw-clean.txt >> "%LOG%" 2>&1
    ping -n 3 127.0.0.1 >nul
    (
    echo select disk %TARGET%
    echo convert gpt noerr
    echo create partition msr size=16
    echo create partition primary
    echo shrink desired=520
    echo assign letter=%WL%
    echo create partition primary size=512
    echo assign letter=%SL%
    echo rescan
    )> X:\aw-part3.txt
    diskpart /s X:\aw-part3.txt >> "%LOG%" 2>&1
    ping -n 3 127.0.0.1 >nul
    set "EFI_PART=3"
    set "WIN_PART=2"
    echo --- testing NTFS on %WL%: (Strategy 3) --- >> "%LOG%"
    format %WL%: /FS:NTFS /Q /V:Windows /Y >> "%LOG%" 2>&1 && set "WIN_OK=1"
    echo --- testing FAT32 on end-of-disk EFI %SL%: (Strategy 3) --- >> "%LOG%"
    format %SL%: /FS:FAT32 /Q /V:System /Y >> "%LOG%" 2>&1 && set "EFI_OK=1"
)

if not defined EFI_OK (
    echo --- ALL 3 strategies failed on disk %TARGET%; logging sectorinfo + NTFS diagnostic --- >> "%LOG%"
    fsutil fsinfo sectorinfo %WL%: >> "%LOG%" 2>&1
    if not defined WIN_OK (
        echo --- diagnostic NTFS test on %WL%: --- >> "%LOG%"
        format %WL%: /FS:NTFS /Q /V:Windows /Y >> "%LOG%" 2>&1
    )
    set "FAILSTEP=STEP 1 (Disk %TARGET% rejected all FAT32/NTFS format strategies - try another drive or check BIOS/NVMe)"
    goto fail
)

rem Convert formatted FAT32 partition into proper UEFI System Partition GUID (c12a7328-f81f-11d2-ba4b-00a0c93ec93b)
echo --- setting EFI System Partition GUID on partition %EFI_PART% --- >> "%LOG%"
(
echo select disk %TARGET%
echo select partition %EFI_PART%
echo set id=c12a7328-f81f-11d2-ba4b-00a0c93ec93b override
echo assign letter=%SL% noerr
echo rescan
)> X:\aw-efiguid.txt
diskpart /s X:\aw-efiguid.txt >> "%LOG%" 2>&1

rem Phase 1D: format Windows NTFS (%WL%:) if not already formatted in Strategy 3
if not defined WIN_OK (
    set "FAILSTEP=STEP 1 (format Windows %WL%:)"
    echo --- formatting Windows %WL%: --- >> "%LOG%"
    format %WL%: /FS:NTFS /Q /V:Windows /Y >> "%LOG%" 2>&1 && set "WIN_OK=1"
    if not defined WIN_OK (
        echo   quick NTFS failed, trying 4K cluster NTFS... >> "%LOG%"
        format %WL%: /FS:NTFS /Q /A:4096 /V:Windows /Y >> "%LOG%" 2>&1 && set "WIN_OK=1"
    )
    if not defined WIN_OK (
        echo   format.com failed, trying diskpart format quick ntfs override... >> "%LOG%"
        (echo select volume %WL%& echo format quick fs=ntfs label="Windows" override)> X:\aw-fwin.txt
        diskpart /s X:\aw-fwin.txt >> "%LOG%" 2>&1 && set "WIN_OK=1"
    )
)
if not defined WIN_OK goto fail

rem Wait up to 6s for WinPE to expose newly formatted %WL%:\ and %SL%:\ volumes
for %%W in (1 2 3) do if not exist %WL%:\ ping -n 2 127.0.0.1 >nul
if not exist %WL%:\ (
    echo   %WL%:\ not visible after format, retrying assign... >> "%LOG%"
    (echo select disk %TARGET%& echo select partition %WIN_PART%& echo assign letter=%WL% noerr& echo select partition %EFI_PART%& echo assign letter=%SL% noerr)> X:\aw-assign.txt
    diskpart /s X:\aw-assign.txt >> "%LOG%" 2>&1
    ping -n 3 127.0.0.1 >nul
)
if not exist %WL%:\ goto fail
if not exist %SL%:\ goto fail

set "FAILSTEP=STEP 2 (DISM Apply-Image)"
>>"%ST%" echo STEP 2
dism /English /Apply-Image /ImageFile:"%IMG%" %SWM% /Index:%IDX% /ApplyDir:%WL%:\ > X:\aw-dism.txt 2>&1
set "DERR=%errorlevel%"
type X:\aw-dism.txt >> "%LOG%"
if not "%DERR%"=="0" goto fail

set "FAILSTEP=STEP 3 (drivers, unattend, apps)"
>>"%ST%" echo STEP 3
if exist "%U%\$WinPEDriver$" (
    echo Injecting storage drivers from %U%\$WinPEDriver$ into %WL%:\ >> "%LOG%"
    dism /English /Image:%WL%:\ /Add-Driver /Driver:"%U%\$WinPEDriver$" /Recurse >> "%LOG%" 2>&1
    if errorlevel 1 (
        echo DISM Add-Driver returned errorlevel !errorlevel!; retrying with /ForceUnsigned >> "%LOG%"
        dism /English /Image:%WL%:\ /Add-Driver /Driver:"%U%\$WinPEDriver$" /Recurse /ForceUnsigned >> "%LOG%" 2>&1
    )
)
rem Copy post-setup Drivers\ and Apps\ onto the Windows drive NOW, so unplugging the USB stick on reboot never loses them!
if exist "%U%\Drivers" (
    echo Copying %U%\Drivers to %WL%:\Windows\Setup\Drivers >> "%LOG%"
    mkdir %WL%:\Windows\Setup\Drivers 2>nul
    xcopy "%U%\Drivers\*" "%WL%:\Windows\Setup\Drivers\" /E /I /Y /Q >> "%LOG%" 2>&1
)
if exist "%U%\$WinPEDriver$" (
    mkdir %WL%:\Windows\Setup\Drivers 2>nul
    xcopy "%U%\$WinPEDriver$\*" "%WL%:\Windows\Setup\Drivers\" /E /I /Y /Q >> "%LOG%" 2>&1
)
if exist "%U%\Apps" (
    echo Copying %U%\Apps to %WL%:\Windows\Setup\Apps >> "%LOG%"
    mkdir %WL%:\Windows\Setup\Apps 2>nul
    xcopy "%U%\Apps\*" "%WL%:\Windows\Setup\Apps\" /E /I /Y /Q >> "%LOG%" 2>&1
)
if exist "%U%\Setup\Win11 Magic Install WM.exe" (
    echo Copying Rust Safe WM to %WL%:\Windows\Setup\Scripts >> "%LOG%"
    mkdir %WL%:\Windows\Setup\Scripts 2>nul
    copy /y "%U%\Setup\Win11 Magic Install WM.exe" "%WL%:\Windows\Setup\Scripts\Win11 Magic Install WM.exe" >> "%LOG%" 2>&1
)
set "FAILSTEP=STEP 3 (copy autounattend.xml)"
mkdir %WL%:\Windows\Panther 2>nul
copy /y "%U%\autounattend.xml" %WL%:\Windows\Panther\unattend.xml >> "%LOG%" || goto fail
if not exist "%WL%:\Windows\Panther\unattend.xml" goto fail
rem The Wi-Fi the USB builder saved: moved into the new Windows (imported at first sign-in, then deleted)
if exist "%U%\Wifi\*.xml" ( mkdir %WL%:\Windows\Setup\Wifi 2>nul & copy /y "%U%\Wifi\*.xml" %WL%:\Windows\Setup\Wifi\ >nul & rmdir /s /q "%U%\Wifi" )
rem The board's firmware (MSI/ASUS) carries its own "Recommended Installer" that Windows would start on every
rem boot (WPBT). Switched off before Windows first starts; setup installs the parts you want silently.
reg load HKLM\AWSYS %WL%:\Windows\System32\config\SYSTEM >> "%LOG%" 2>&1
reg add "HKLM\AWSYS\ControlSet001\Control\Session Manager" /v DisableWpbtExecution /t REG_DWORD /d 1 /f >> "%LOG%" 2>&1
rem Cap NVMe HMB allocation to 64 MB (fixes Windows 11 24H2 BSODs on DRAM-less NVMe SSDs like Digiera/WD/Phison)
reg add "HKLM\AWSYS\ControlSet001\Control\StorPort" /v HmbAllocationPolicy /t REG_DWORD /d 2 /f >> "%LOG%" 2>&1
reg unload HKLM\AWSYS >> "%LOG%" 2>&1

set "FAILSTEP=STEP 4 (bcdboot)"
>>"%ST%" echo STEP 4
rem A stick built with the 2023-signed boot manager (the PC trusts Microsoft's 2023 certificate, maybe revoked the 2011 one)
rem installs the 2023-signed boot manager too, so the new Windows starts on that PC (bcdboot /bootex, KB5025885)
set "BEX="
if exist "%U%\efi\boot\w11c-boot2023.txt" set "BEX=/bootex"
bcdboot %WL%:\Windows /s %SL%: /f UEFI %BEX% >> "%LOG%" 2>&1
if errorlevel 1 if defined BEX ( echo bcdboot /bootex failed, trying without it >> "%LOG%" & bcdboot %WL%:\Windows /s %SL%: /f UEFI >> "%LOG%" 2>&1 )
if errorlevel 1 goto fail

echo autowipe finished OK %date% %time% >> "%LOG%"
copy /y "%LOG%" %WL%:\Windows\Panther\autowipe.log >nul 2>&1
copy /y "%LOG%" "%USBLOG%" >nul 2>&1
echo %date% %time% > "%U%\autowipe.done"
echo.> X:\aw-done
rem the window restarts the PC itself once it has shown that it's done
if defined AW_GUI ( >>"%ST%" echo DONE& exit /b 0 )
wpeutil reboot
exit /b 0

rem ---- the drive list in the window: you choose, the window writes the disk number (or N) to X:\aw-pick.txt
:pick
if not defined AW_GUI ( copy /y "%LOG%" "%USBLOG%" >nul 2>&1 & >>"%ST%" echo SKIP !WHY! Nothing was erased.& exit /b 0 )
del X:\aw-pick.txt 2>nul
if defined WHY >>"%ST%" echo NOTE !WHY!
set "LIST= "
for /f "tokens=2,4,5" %%a in ('type X:\aw-disks.txt ^| find "  Disk "') do (
    set "NUM=%%a"
    for /f "delims=0123456789" %%z in ("%%a") do set "NUM="
    if defined NUM if exist X:\aw-d%%a.txt (
        set "OK=1"
        type X:\aw-d%%a.txt | find /i "Boot Disk" | find /i ": Yes" >nul && set "OK="
        type X:\aw-d%%a.txt | find /i "WIN11CUSTOM" >nul && set "OK="
        type X:\aw-d%%a.txt | find /i "Type" | find /i ": USB" >nul && set "OK="
        set /a GB=%%b
        if /i "%%c"=="TB" set /a GB=%%b*1024
        if /i not "%%c"=="GB" if /i not "%%c"=="TB" set "OK="
        rem Windows 11 needs 64 GB; smaller drives (and card readers with no card) aren't offered
        if !GB! LSS 50 set "OK="
        if defined OK (
            set "PM=" & set "PB=" & set "PREV="
            for /f "usebackq delims=" %%l in ("X:\aw-d%%a.txt") do (
                set "L=%%l"
                if "!L:~0,7!"=="Disk ID" if not defined PM set "PM=!PREV!"
                if "!L:~0,4!"=="Type" if not defined PB for /f "tokens=2 delims=:" %%t in ("%%l") do set "PB=%%t"
                set "PREV=%%l"
            )
            if defined PB set "PB=!PB:~1!"
            if not defined PM set "PM=Disk %%a"
            >>"%ST%" echo DISK %%a^|!PM!^|!PB!^|%%b %%c
            set "LIST=!LIST!%%a "
            echo offered disk %%a: !PM! !PB! %%b %%c >> "%LOG%"
        )
    )
)
if "%LIST%"==" " ( echo No drive to offer. >> "%LOG%" & copy /y "%LOG%" "%USBLOG%" >nul 2>&1 & >>"%ST%" echo SKIP No drive of 64 GB or more was found apart from the USB stick. Check Intel VMD/RAID in BIOS or rebuild with Check This PC.cmd so storage drivers are included. Nothing was erased.& exit /b 0 )
>>"%ST%" echo PICK
:pick_wait
if exist X:\aw-pick.txt goto pick_read
ping -n 2 127.0.0.1 >nul
goto pick_wait
:pick_read
ping -n 2 127.0.0.1 >nul
set "PICK=" & set /p PICK=<X:\aw-pick.txt
if not defined PICK ( ping -n 3 127.0.0.1 >nul & set /p PICK=<X:\aw-pick.txt )
if not defined PICK set "PICK=N"
set "PICK=%PICK: =%"
if /i "%PICK:~0,1%"=="N" ( echo Chose Windows Setup instead. >> "%LOG%" & copy /y "%LOG%" "%USBLOG%" >nul 2>&1 & >>"%ST%" echo SKIP You chose Windows Setup. Nothing was erased.& exit /b 0 )
set "NUM=%PICK%"
for /f "delims=0123456789" %%z in ("%PICK%") do set "NUM="
if not defined NUM ( echo Bad pick "%PICK%". >> "%LOG%" & copy /y "%LOG%" "%USBLOG%" >nul 2>&1 & >>"%ST%" echo SKIP Nothing was erased.& exit /b 0 )
if "!LIST: %PICK% =!"=="!LIST!" ( echo Pick %PICK% wasn't offered. >> "%LOG%" & copy /y "%LOG%" "%USBLOG%" >nul 2>&1 & >>"%ST%" echo SKIP Nothing was erased.& exit /b 0 )
set "TARGET=%PICK%"
echo You chose disk %TARGET%. >> "%LOG%"
goto go

:fail
echo FAILED at %FAILSTEP%. >> "%LOG%"
set "ERRDETAIL="
for /f "delims=" %%e in ('type "%LOG%" ^| find /i "error"') do set "ERRDETAIL=%%e"
if not defined ERRDETAIL for /f "delims=" %%e in ('type "%LOG%" ^| find /i "Virtual Disk Service"') do set "ERRDETAIL=%%e"
copy /y "%LOG%" "%USBLOG%" >nul 2>&1
if defined ERRDETAIL >>"%ST%" echo FAIL Something went wrong at %FAILSTEP% [!ERRDETAIL!] after the drive was erased, so Windows needs installing again: choose Try again. Full log saved to X:\autowipe.log and %USBLOG% (Shift+F10 opens a command prompt).
if not defined ERRDETAIL >>"%ST%" echo FAIL Something went wrong at %FAILSTEP% after the drive was erased, so Windows needs installing again: choose Try again. Full log saved to X:\autowipe.log and %USBLOG% (Shift+F10 opens a command prompt).
type "%LOG%"
exit /b 0

rem ---- helper subroutine for MODE=AUTO_NVME: evaluates one disk (%1=num, %2=size, %3=unit)
:auto_check_disk
set "AD_NUM=%~1"
set "AD_SZ=%~2"
set "AD_UNIT=%~3"
set "AD_OK=1"
type X:\aw-d%AD_NUM%.txt | find /i "Boot Disk" | find /i ": Yes" >nul && set "AD_OK="
type X:\aw-d%AD_NUM%.txt | find /i "WIN11CUSTOM" >nul && set "AD_OK="
set /a AD_GB=%AD_SZ% 2>nul
if /i "%AD_UNIT%"=="TB" set /a AD_GB=%AD_SZ%*1024
if /i not "%AD_UNIT%"=="GB" if /i not "%AD_UNIT%"=="TB" set "AD_OK="
if !AD_GB! LSS 50 set "AD_OK="
if not defined AD_OK (
    echo   auto-scan disk %AD_NUM% [%AD_SZ% %AD_UNIT%]: skipped - boot/stick/too small >> "%LOG%"
    exit /b 0
)
set "PM=" & set "PB=" & set "PREV="
for /f "usebackq delims=" %%l in ("X:\aw-d%AD_NUM%.txt") do (
    set "L=%%l"
    if "!L:~0,7!"=="Disk ID" if not defined PM set "PM=!PREV!"
    if "!L:~0,4!"=="Type" if not defined PB for /f "tokens=2 delims=:" %%t in ("%%l") do set "PB=%%t"
    set "PREV=%%l"
)
if defined PB for /f "tokens=*" %%t in ("!PB!") do set "PB=%%t"
if not defined PM set "PM=Disk %AD_NUM%"
if not defined PB set "PB=Unknown"
rem Never auto-pick removable external buses (USB, SD, MMC, 1394)
if /i "!PB!"=="USB" set "AD_OK="
if /i "!PB!"=="SD" set "AD_OK="
if /i "!PB!"=="MMC" set "AD_OK="
if /i "!PB!"=="1394" set "AD_OK="
if not defined AD_OK (
    echo   auto-scan disk %AD_NUM% [!PM!, bus=!PB!, %AD_SZ% %AD_UNIT%]: skipped - external bus >> "%LOG%"
    exit /b 0
)
set /a ELIG+=1
rem Tier ranking: 3 = NVMe (direct or NVME location path / model), 2 = RAID/SCSI (often Intel VMD / NVMe HBA), 1 = SATA/ATA/SAS/other internal
set /a TIER=1
if /i "!PB!"=="RAID" set /a TIER=2
if /i "!PB!"=="SCSI" set /a TIER=2
if /i "!PB!"=="NVMe" set /a TIER=3
type X:\aw-d%AD_NUM%.txt | find /i "NVME" >nul && set /a TIER=3
echo   auto-scan disk %AD_NUM% (!PM!, bus=!PB!, %AD_SZ% %AD_UNIT%): eligible tier !TIER! >> "%LOG%"
if !TIER! GTR !BESTTIER! (
    set "TARGET=%AD_NUM%"
    set "TSIZE=%AD_SZ% %AD_UNIT%"
    set "DMODEL=!PM! [!PB!, auto-picked]"
    set /a BESTTIER=!TIER!
)
exit /b 0
