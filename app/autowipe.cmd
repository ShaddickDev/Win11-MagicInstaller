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
rem Every failure has a code (W11M-Exxx, listed in :explain below and in ERROR-CODES.md). The code is shown in the
rem window, and autowipe-error.txt on the stick is a short report to paste to an AI or a bug report.
rem EDITING: inside a ( ) block, an unquoted ")" in an echo ends the block early and cmd.exe stops the whole script.
rem scripts/test-autowipe.ps1 runs every path on real Windows with fake disk tools; it erases nothing.
rem To skip it once: delete this file from the stick.
setlocal EnableExtensions EnableDelayedExpansion
set "U=%~d0"
set "LOG=X:\autowipe.log"
set "USBLOG=%U%\autowipe-last.log"
set "MODE=" & set "MODEL=" & set "BUS=" & set "SIZEGB="
if exist "%U%\target.txt" for /f "usebackq tokens=1,* delims==" %%a in ("%U%\target.txt") do set "%%a=%%b"
set "ST=X:\aw-status.txt"
set "ERRTXT=X:\autowipe-error.txt"
set "USBERR=%U%\autowipe-error.txt"
set "FAILSTEP=starting" & set "ERASED=no" & set "DSTATE=not checked" & set "DMODEL=" & set "TSIZE=" & set "TARGET="
set "EC=" & set "WHY=" & set "ERRDETAIL="

rem ---- the real work runs in a second cmd.exe. If that one dies (a script mistake, a crash), this one is still here
rem to say where it stopped and why; without it the window can only say "stopped unexpectedly".
if defined AW_CHILD goto child
set "AW_CHILD=1"
del X:\aw-finished X:\aw-phase.txt X:\aw-erased "%ERRTXT%" "%USBERR%" 2>nul
cmd /d /c ""%~f0"" 2>X:\aw-stderr.txt
if exist X:\aw-finished exit /b 0
goto crashed
:child
call :main
echo.> X:\aw-finished
exit /b 0

:main
rem AW_GUI=1: started hidden by autoinstall.exe, which shows the window; progress goes to %ST%
echo autowipe started %date% %time% (stick %U%) > "%LOG%"
echo target.txt: MODE=[%MODE%] MODEL=[%MODEL%] BUS=[%BUS%] SIZEGB=[%SIZEGB%] >> "%LOG%"

reg query HKLM\System\CurrentControlSet\Control /v PEFirmwareType | find "0x2" >nul || ( echo Not UEFI: skipping. >> "%LOG%" & set "EC=W11M-E101" & goto skip )

call :step "loading storage drivers"
rem ---- load any WinPE storage drivers on the stick right away so NVMe/RAID/VMD drives appear in diskpart
if exist "%U%\$WinPEDriver$" (
    echo Loading WinPE storage drivers from %U%\$WinPEDriver$ >> "%LOG%"
    for /r "%U%\$WinPEDriver$" %%f in (*.inf) do (
        echo   drvload "%%f" >> "%LOG%"
        drvload "%%f" >> "%LOG%" 2>&1
    )
)

call :step "finding the Windows image"
rem ---- find the Windows image and the Pro edition
set "IMG=" & set "SWM="
if exist "%U%\sources\install.swm" ( set "IMG=%U%\sources\install.swm" & set "SWM=/SWMFile:%U%\sources\install*.swm" )
if not defined IMG if exist "%U%\sources\install.wim" set "IMG=%U%\sources\install.wim"
if not defined IMG if exist "%U%\sources\install.esd" set "IMG=%U%\sources\install.esd"
if not defined IMG ( echo No install image: skipping. >> "%LOG%" & set "EC=W11M-E102" & goto skip )
set "IDX=" & set "CUR="
for /f "tokens=1,* delims=:" %%a in ('dism /English /Get-WimInfo /WimFile:"%IMG%"') do (
    set "K=%%a" & set "V=%%b"
    if "!K:~0,5!"=="Index" set "CUR=!V: =!"
    if "!K:~0,4!"=="Name" if /i "!V:~1!"=="Windows 11 Pro" set "IDX=!CUR!"
)
if not defined IDX ( echo Windows 11 Pro not found in %IMG%: skipping. >> "%LOG%" & set "EC=W11M-E103" & goto skip )

call :step "looking for drives"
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
if exist "%U%\autowipe.done" ( echo autowipe.done found on the stick: no automatic install. >> "%LOG%" & set "EC=W11M-E206" & set "WHY=This stick has installed Windows once already, so it won't erase a drive by itself again. Choose one to install again." & goto pick )
if /i "%MODE%"=="AUTO_NVME" goto auto_nvme
if not defined MODEL ( echo No drive picked in the app. >> "%LOG%" & set "EC=W11M-E205" & set "WHY=No drive was picked in the app. Choose where Windows goes." & goto pick )
if not defined SIZEGB ( echo target.txt has no size. >> "%LOG%" & set "EC=W11M-E205" & set "WHY=The drive picked in the app has incomplete details. Choose where Windows goes." & goto pick )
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
set "EC=W11M-E203"
if %COUNT% GTR 1 set "EC=W11M-E204"
if not "%COUNT%"=="1" ( echo Found %COUNT% matching disks, need exactly 1. >> "%LOG%" & set "WHY=Found %COUNT% drives matching %MODEL% (%BUS%, about %SIZEGB% GB), and it needs exactly one. Choose where Windows goes." & goto pick )

set "EC="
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
    set "EC=W11M-E202"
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
if not defined ANSWER ( echo Empty answer file: showing drive list for safety. >> "%LOG%" & set "EC=" & set "WHY=" & goto pick )
set "ANSWER=%ANSWER: =%"
if /i not "%ANSWER:~0,1%"=="Y" ( echo Stopped the automatic install [%ANSWER%]: showing the drive list. >> "%LOG%" & set "EC=" & set "WHY=" & goto pick )
:go

echo Wiping disk %TARGET%, Pro index %IDX%, letters %SL% %WL% >> "%LOG%"
call :step "STEP 1 - checking what is on the drive"
>>"%ST%" echo STEP 1
set "EC="

rem What is on the drive now? A new or wiped drive has no partition table, so there is nothing to clean, only a
rem new layout to create. Every drive gets the same new layout; the result decides how a failed clean is treated.
(
echo select disk %TARGET%
echo online disk noerr
echo list partition
)> X:\aw-state.txt
diskpart /s X:\aw-state.txt > X:\aw-dp.txt 2>&1
type X:\aw-dp.txt >> "%LOG%"
set "DSTATE=unknown - diskpart could not list its partitions"
type X:\aw-dp.txt | find "###" >nul && set "DSTATE=has partitions - they are replaced"
type X:\aw-dp.txt | find /i "no partitions" >nul && set "DSTATE=blank - no partitions, a new layout is created"
echo Disk %TARGET% before install: %DSTATE% >> "%LOG%"

rem Disable TRIM/Deallocate inside WinPE during formatting: prevents "Incorrect function." at 0% on NVMe SSDs (24H2/26100 bug)
fsutil behavior set DisableDeleteNotify 1 >> "%LOG%" 2>&1

call :step "STEP 1 - cleaning the drive"
set "ERASED=yes"
echo.> X:\aw-erased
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
    diskpart /s X:\aw-clean.txt > X:\aw-dp.txt 2>&1 && set "CL_OK=1"
    type X:\aw-dp.txt >> "%LOG%"
    if not defined CL_OK (
        echo   clean attempt %%T failed, retrying after settle... >> "%LOG%"
        ping -n 3 127.0.0.1 >nul
    )
)
rem a blank drive has nothing to clean, so go on and let the partitioning decide
if not defined CL_OK if "%DSTATE:~0,5%"=="blank" ( echo   clean failed on a blank drive, going on to partition it >> "%LOG%" & set "CL_OK=1" )
if not defined CL_OK ( set "EC=W11M-E301" & goto fail_disk )
ping -n 3 127.0.0.1 >nul

call :step "STEP 1 - creating the partitions"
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
    diskpart /s X:\aw-part.txt > X:\aw-dp.txt 2>&1 && set "PT_OK=1"
    type X:\aw-dp.txt >> "%LOG%"
    if not defined PT_OK (
        echo   partition attempt %%T failed, cleaning and retrying... >> "%LOG%"
        diskpart /s X:\aw-clean.txt >> "%LOG%" 2>&1
        ping -n 3 127.0.0.1 >nul
    )
)
if not defined PT_OK ( set "EC=W11M-E311" & goto fail_disk )
ping -n 3 127.0.0.1 >nul

call :step "STEP 1 - formatting the EFI partition"
set "EFI_OK="
set "EFI_PART=1"
set "WIN_PART=3"
echo --- formatting EFI %SL%: (Strategy 1) --- >> "%LOG%"
format %SL%: /FS:FAT32 /Q /V:System /Y > X:\aw-fmt.txt 2>&1 && set "EFI_OK=1"
type X:\aw-fmt.txt >> "%LOG%"
if not defined EFI_OK (
    (echo select volume %SL%& echo format quick fs=fat32 label="System" override)> X:\aw-fefi.txt
    diskpart /s X:\aw-fefi.txt >> "%LOG%" 2>&1 && set "EFI_OK=1"
)

rem Strategy 2: if early NAND / Track 0 failed, shift partitions 64 MB forward (offset=65536 KB)
if not defined EFI_OK (
    echo --- Strategy 1 failed; trying Strategy 2: offset=65536 KB, skipping the first 64 MB --- >> "%LOG%"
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
    format %SL%: /FS:FAT32 /Q /V:System /Y > X:\aw-fmt.txt 2>&1 && set "EFI_OK=1"
    type X:\aw-fmt.txt >> "%LOG%"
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
    echo --- Strategy 3: testing NTFS on %WL%: --- >> "%LOG%"
    format %WL%: /FS:NTFS /Q /V:Windows /Y > X:\aw-fmt.txt 2>&1 && set "WIN_OK=1"
    type X:\aw-fmt.txt >> "%LOG%"
    echo --- Strategy 3: testing FAT32 on end-of-disk EFI %SL%: --- >> "%LOG%"
    format %SL%: /FS:FAT32 /Q /V:System /Y > X:\aw-fmt.txt 2>&1 && set "EFI_OK=1"
    type X:\aw-fmt.txt >> "%LOG%"
)

if not defined EFI_OK (
    echo --- ALL 3 strategies failed on disk %TARGET%; logging sectorinfo + NTFS diagnostic --- >> "%LOG%"
    fsutil fsinfo sectorinfo %WL%: >> "%LOG%" 2>&1
    copy /y X:\aw-fmt.txt X:\aw-fmt-efi.txt >nul
    if not defined WIN_OK (
        echo --- diagnostic NTFS test on %WL%: --- >> "%LOG%"
        format %WL%: /FS:NTFS /Q /V:Windows /Y > X:\aw-fmt.txt 2>&1
        type X:\aw-fmt.txt >> "%LOG%"
    )
    diskpart /s X:\aw-vlist.txt > X:\aw-dp.txt 2>&1
    type X:\aw-dp.txt >> "%LOG%"
    copy /y X:\aw-fmt-efi.txt X:\aw-fmt.txt >nul
    set "EC=W11M-E312"
    type X:\aw-dp.txt | find /i "   %SL%   " >nul && set "EC=W11M-E313"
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
    call :step "STEP 1 - formatting the Windows partition"
    echo --- formatting Windows %WL%: --- >> "%LOG%"
    format %WL%: /FS:NTFS /Q /V:Windows /Y > X:\aw-fmt.txt 2>&1 && set "WIN_OK=1"
    type X:\aw-fmt.txt >> "%LOG%"
    if not defined WIN_OK (
        echo   quick NTFS failed, trying 4K cluster NTFS... >> "%LOG%"
        format %WL%: /FS:NTFS /Q /A:4096 /V:Windows /Y > X:\aw-fmt.txt 2>&1 && set "WIN_OK=1"
        type X:\aw-fmt.txt >> "%LOG%"
    )
    if not defined WIN_OK (
        echo   format.com failed, trying diskpart format quick ntfs override... >> "%LOG%"
        (echo select volume %WL%& echo format quick fs=ntfs label="Windows" override)> X:\aw-fwin.txt
        diskpart /s X:\aw-fwin.txt >> "%LOG%" 2>&1 && set "WIN_OK=1"
    )
)
if not defined WIN_OK ( set "EC=W11M-E314" & goto fail )

rem Wait up to 6s for WinPE to expose newly formatted %WL%:\ and %SL%:\ volumes
for %%W in (1 2 3) do if not exist %WL%:\ ping -n 2 127.0.0.1 >nul
if not exist %WL%:\ (
    echo   %WL%:\ not visible after format, retrying assign... >> "%LOG%"
    (echo select disk %TARGET%& echo select partition %WIN_PART%& echo assign letter=%WL% noerr& echo select partition %EFI_PART%& echo assign letter=%SL% noerr)> X:\aw-assign.txt
    diskpart /s X:\aw-assign.txt >> "%LOG%" 2>&1
    ping -n 3 127.0.0.1 >nul
)
set "EC=W11M-E315"
if not exist %WL%:\ goto fail
if not exist %SL%:\ goto fail
set "EC="

call :step "STEP 2 - copying Windows onto the drive"
>>"%ST%" echo STEP 2
dism /English /Apply-Image /ImageFile:"%IMG%" %SWM% /Index:%IDX% /ApplyDir:%WL%:\ > X:\aw-dism.txt 2>&1
set "DERR=%errorlevel%"
type X:\aw-dism.txt >> "%LOG%"
if not "%DERR%"=="0" (
    echo DISM ended with code %DERR% >> "%LOG%"
    set "EC=W11M-E401"
    for %%c in (13 1392 0x8007000d 0x80070570) do call :dism_is %%c W11M-E402
    for %%c in (112 0x80070070) do call :dism_is %%c W11M-E403
    for %%c in (21 23 55 1117 1167 0x80070015 0x80070017 0x80070037 0x8007045d 0x8007048f) do call :dism_is %%c W11M-E404
    goto fail
)

call :step "STEP 3 - adding drivers and apps"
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
call :step "STEP 3 - copying autounattend.xml"
set "EC=W11M-E501"
mkdir %WL%:\Windows\Panther 2>nul
copy /y "%U%\autounattend.xml" %WL%:\Windows\Panther\unattend.xml >> "%LOG%" || goto fail
if not exist "%WL%:\Windows\Panther\unattend.xml" goto fail
set "EC="
rem The Wi-Fi the USB builder saved: moved into the new Windows (imported at first sign-in, then deleted)
if exist "%U%\Wifi\*.xml" ( mkdir %WL%:\Windows\Setup\Wifi 2>nul & copy /y "%U%\Wifi\*.xml" %WL%:\Windows\Setup\Wifi\ >nul & rmdir /s /q "%U%\Wifi" )
rem The board's firmware (MSI/ASUS) carries its own "Recommended Installer" that Windows would start on every
rem boot (WPBT). Switched off before Windows first starts; setup installs the parts you want silently.
reg load HKLM\AWSYS %WL%:\Windows\System32\config\SYSTEM >> "%LOG%" 2>&1
reg add "HKLM\AWSYS\ControlSet001\Control\Session Manager" /v DisableWpbtExecution /t REG_DWORD /d 1 /f >> "%LOG%" 2>&1
rem Cap NVMe HMB allocation to 64 MB (fixes Windows 11 24H2 BSODs on DRAM-less NVMe SSDs like Digiera/WD/Phison)
reg add "HKLM\AWSYS\ControlSet001\Control\StorPort" /v HmbAllocationPolicy /t REG_DWORD /d 2 /f >> "%LOG%" 2>&1
reg unload HKLM\AWSYS >> "%LOG%" 2>&1

call :step "STEP 4 - making it bootable"
>>"%ST%" echo STEP 4
rem A stick built with the 2023-signed boot manager (the PC trusts Microsoft's 2023 certificate, maybe revoked the 2011 one)
rem installs the 2023-signed boot manager too, so the new Windows starts on that PC (bcdboot /bootex, KB5025885)
set "BEX="
if exist "%U%\efi\boot\w11c-boot2023.txt" set "BEX=/bootex"
bcdboot %WL%:\Windows /s %SL%: /f UEFI %BEX% >> "%LOG%" 2>&1
if errorlevel 1 if defined BEX ( echo bcdboot /bootex failed, trying without it >> "%LOG%" & bcdboot %WL%:\Windows /s %SL%: /f UEFI >> "%LOG%" 2>&1 )
if errorlevel 1 ( set "EC=W11M-E601" & goto fail )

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
if not defined AW_GUI ( if not defined EC exit /b 0
    goto skip )
call :step "waiting for you to choose a drive"
del X:\aw-pick.txt 2>nul
if defined WHY echo NOTE [!EC!] !WHY! >> "%LOG%"
if defined WHY >>"%ST%" echo NOTE [!EC!] !WHY!
set "SEEN="
set "LIST= "
for /f "tokens=2,4,5" %%a in ('type X:\aw-disks.txt ^| find "  Disk "') do (
    set "NUM=%%a"
    for /f "delims=0123456789" %%z in ("%%a") do set "NUM="
    if defined NUM if exist X:\aw-d%%a.txt (
        set "OK=1"
        type X:\aw-d%%a.txt | find /i "Boot Disk" | find /i ": Yes" >nul && set "OK="
        type X:\aw-d%%a.txt | find /i "WIN11CUSTOM" >nul && set "OK="
        type X:\aw-d%%a.txt | find /i "Type" | find /i ": USB" >nul && set "OK="
        if defined OK set "SEEN=1"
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
if "%LIST%"==" " (
    echo No drive to offer. >> "%LOG%"
    set "EC=W11M-E201"
    if defined SEEN set "EC=W11M-E202"
    goto skip
)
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
set "DMODEL=" & set "TSIZE="
for /f "tokens=2,3,4 delims=|" %%a in ('type "%ST%" ^| find "DISK %PICK%|"') do ( set "DMODEL=%%a %%b" & set "TSIZE=%%c" )
echo You chose disk %TARGET%. >> "%LOG%"
goto go

rem ---- nothing was erased: say why and stop
:skip
call :explain
call :report
>>"%ST%" echo SKIP [%EC%] !EMSG! !EFIX! Nothing was erased.
if not defined AW_GUI ( type "%ERRTXT%" & ping -n 31 127.0.0.1 >nul )
exit /b 0

rem ---- diskpart refused: its own words (X:\aw-dp.txt) say which kind of problem it is
:fail_disk
type X:\aw-dp.txt | find /i "write protected" >nul && set "EC=W11M-E302"
for %%m in ("I/O device error" "cyclic redundancy" "fatal device hardware" "device is not ready" "semaphore timeout") do type X:\aw-dp.txt | find /i %%m >nul && set "EC=W11M-E303"
for %%m in ("no disk selected" "disk you specified is not valid" "device which does not exist" "device is not connected") do type X:\aw-dp.txt | find /i %%m >nul && set "EC=W11M-E304"
for /f "delims=" %%e in ('type X:\aw-dp.txt ^| find /v "System Event Log"') do set "ERRDETAIL=%%e"
:fail
if not defined EC set "EC=W11M-E001"
echo FAILED at %FAILSTEP%. >> "%LOG%"
rem the tool's own last words: format's for the format codes, else the last error line in the log
rem ("already online" is diskpart being told twice, not a problem)
if "%EC:~0,8%"=="W11M-E31" if not "%EC%"=="W11M-E315" if not defined ERRDETAIL if exist X:\aw-fmt.txt for /f "delims=" %%e in ('type X:\aw-fmt.txt') do set "ERRDETAIL=%%e"
rem DISM: "Error: 1392" and the sentence after it
set "PREV="
if "%EC:~0,7%"=="W11M-E4" for /f "delims=" %%e in ('type X:\aw-dism.txt') do (
    if defined PREV if not defined ERRDETAIL set "ERRDETAIL=!PREV! %%e"
    set "PREV="
    set "L=%%e"
    if "!L:~0,6!"=="Error:" set "PREV=%%e"
)
if not defined ERRDETAIL for /f "delims=" %%e in ('type "%LOG%" ^| find /i "error" ^| find /v /i "Virtual Disk Service"') do set "ERRDETAIL=%%e"
:fail_show
call :explain
call :report
rem the window keeps at most 511 characters of this line
if defined ERRDETAIL set "ERRDETAIL= Detail: !ERRDETAIL:~0,110!"
if "%ERASED%"=="yes" >>"%ST%" echo FAIL [%EC%] !EMSG! !EFIX! The drive was already being erased, so Windows needs installing again.!ERRDETAIL! Report for AI: autowipe-error.txt on the stick.
if not "%ERASED%"=="yes" >>"%ST%" echo FAIL [%EC%] !EMSG! !EFIX! Nothing was erased.!ERRDETAIL! Report for AI: autowipe-error.txt on the stick.
if not defined AW_GUI ( type "%ERRTXT%" & ping -n 61 127.0.0.1 >nul )
exit /b 0

rem ---- the second cmd.exe ended without reaching the end: a mistake in this script, or cmd.exe itself was stopped
:crashed
set "EC=W11M-E000"
if exist X:\aw-erased ( set "EC=W11M-E001" & set "ERASED=yes" & set "DSTATE=see log" )
if exist X:\aw-phase.txt set /p FAILSTEP=<X:\aw-phase.txt
for /f "usebackq delims=" %%e in ("X:\aw-stderr.txt") do set "ERRDETAIL=%%e"
echo SCRIPT STOPPED UNEXPECTEDLY. FAILED at %FAILSTEP%. >> "%LOG%"
type X:\aw-stderr.txt >> "%LOG%"
goto fail_show

rem ---- remember the step, here and for the first cmd.exe
:step
set "FAILSTEP=%~1"
>X:\aw-phase.txt echo %~1
echo == %~1 >> "%LOG%"
exit /b 0

rem ---- %1 = a Windows code DISM can end with, %2 = our code for it
:dism_is
if "%DERR%"=="%1" set "EC=%2"
for /f "tokens=2" %%x in ('type X:\aw-dism.txt ^| find "Error:"') do if /i "%%x"=="%1" set "EC=%2"
exit /b 0

rem ---- EMSG = what went wrong, EFIX = what to try. Keep in step with ERROR-CODES.md (scripts/test-autowipe.ps1 checks)
:explain
set "EMSG=Unknown code." & set "EFIX="
if "%EC%"=="W11M-E000" set "EMSG=The install script crashed during: %FAILSTEP%." & set "EFIX=This is a bug in autowipe.cmd, not your PC."
if "%EC%"=="W11M-E001" set "EMSG=The install script crashed during: %FAILSTEP%." & set "EFIX=This is a bug in autowipe.cmd, not your PC."
if "%EC%"=="W11M-E101" set "EMSG=This PC started the stick in legacy BIOS mode, not UEFI." & set "EFIX=Restart, open the boot menu and pick the stick's UEFI: entry."
if "%EC%"=="W11M-E102" set "EMSG=The stick has no Windows image on it." & set "EFIX=Rebuild the stick in the Win11 Magic Install app."
if "%EC%"=="W11M-E103" set "EMSG=Windows 11 Pro isn't in the stick's image." & set "EFIX=Rebuild the stick in the Win11 Magic Install app."
if "%EC%"=="W11M-E201" set "EMSG=Windows Setup can't see any drive except the USB stick." & set "EFIX=Turn off Intel VMD/RST or RAID in the BIOS, or rebuild the stick after running Check This PC.cmd so storage drivers are included. Check the drive is seated."
if "%EC%"=="W11M-E202" set "EMSG=The internal drives found are too small or not usable. Windows needs 64 GB." & set "EFIX=Fit a bigger drive, or check Intel VMD/RAID in the BIOS if one is missing."
if "%EC%"=="W11M-E203" set "EMSG=The drive picked in the app isn't in this PC." & set "EFIX=Choose a drive yourself, or rebuild the stick for this PC."
if "%EC%"=="W11M-E204" set "EMSG=More than one drive matches the one picked in the app." & set "EFIX=Choose the drive yourself."
if "%EC%"=="W11M-E205" set "EMSG=No drive, or incomplete drive details, were saved on the stick." & set "EFIX=Choose the drive yourself, or pick one in the app and rebuild the stick."
if "%EC%"=="W11M-E206" set "EMSG=This stick has installed Windows once already." & set "EFIX=Choose the drive yourself, or delete autowipe.done from the stick."
if "%EC%"=="W11M-E301" set "EMSG=The drive could not be cleaned." & set "EFIX=Turn the PC fully off and on, then try again. If it repeats, try another drive."
if "%EC%"=="W11M-E302" set "EMSG=The drive is write protected." & set "EFIX=Remove its write protection or security lock in the BIOS or the maker's tool. A worn-out SSD also locks itself this way."
if "%EC%"=="W11M-E303" set "EMSG=The drive reported a hardware or connection error." & set "EFIX=Reseat the drive or its cable and try again. If it repeats, the drive is probably failing."
if "%EC%"=="W11M-E304" set "EMSG=The drive disappeared during the install." & set "EFIX=Turn the PC fully off, reseat the drive and update the BIOS."
if "%EC%"=="W11M-E311" set "EMSG=The new partitions could not be created on the drive." & set "EFIX=Turn the PC fully off and on, then try again. If it repeats, try another drive."
if "%EC%"=="W11M-E312" set "EMSG=The partitions never showed up as volumes, so they could not be formatted." & set "EFIX=Turn the PC fully off and on, then try again."
if "%EC%"=="W11M-E313" set "EMSG=The drive refused to format the EFI boot partition in all 3 layouts." & set "EFIX=Update the SSD firmware and BIOS, or try another drive."
if "%EC%"=="W11M-E314" set "EMSG=The drive refused to format the Windows partition." & set "EFIX=Update the SSD firmware and BIOS, or try another drive."
if "%EC%"=="W11M-E315" set "EMSG=The partitions were formatted but could not be opened." & set "EFIX=Turn the PC fully off and on, then try again."
if "%EC%"=="W11M-E401" set "EMSG=Copying Windows onto the drive failed." & set "EFIX=Try again. If it repeats, rebuild the stick."
if "%EC%"=="W11M-E402" set "EMSG=The Windows image on the stick is damaged." & set "EFIX=Rebuild the stick, on another USB stick if it repeats."
if "%EC%"=="W11M-E403" set "EMSG=The drive ran out of space while copying Windows." & set "EFIX=Choose a drive of 64 GB or more."
if "%EC%"=="W11M-E404" set "EMSG=The stick or the drive stopped responding while copying Windows." & set "EFIX=Use another USB port, then another stick. If it repeats, the drive may be failing."
if "%EC%"=="W11M-E501" set "EMSG=The settings file autounattend.xml could not be copied from the stick." & set "EFIX=Keep the stick plugged in and rebuild it if the file is missing."
if "%EC%"=="W11M-E601" set "EMSG=Windows was copied but could not be made bootable." & set "EFIX=Try again. If it repeats, update the BIOS and rebuild the stick."
exit /b 0

rem ---- the report to paste to an AI, on the stick and in X:\. Account names, passwords and Wi-Fi details never go in it.
:report
(
echo ===== WIN11 MAGIC INSTALL ERROR REPORT - paste all of this to an AI =====
echo Code: %EC%
echo Problem: !EMSG!
echo Try: !EFIX!
echo Failed during: !FAILSTEP!
echo Erasing had started: %ERASED%
echo Target disk: !TARGET! !DMODEL! !TSIZE!
echo Drive before install: !DSTATE!
echo Last tool message: !ERRDETAIL!
echo Stick mode: MODE=!MODE! picked model=!MODEL! bus=!BUS! size=!SIZEGB! GB
echo Context: app/autowipe.cmd runs in Windows PE. Every code is in ERROR-CODES.md in the win11-magic-install repository.
echo --- drives Windows Setup sees ---
if exist X:\aw-disks.txt type X:\aw-disks.txt
echo --- full log, newest last ---
type "%LOG%"
echo.
echo ===== END OF REPORT =====
)> "%ERRTXT%" 2>&1
echo Error code %EC% >> "%LOG%"
copy /y "%ERRTXT%" "%USBERR%" >nul 2>&1
copy /y "%LOG%" "%USBLOG%" >nul 2>&1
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
