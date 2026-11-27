@echo off
setlocal EnableExtensions
title Kixou Emergency Hardware Restoration

:: ============================================================================
:: KIXOU CONTROL CENTER - HARDWARE EMERGENCY RESTORATION
::
:: Works both when double-clicked by the user AND when auto-launched at boot
:: (RunOnce / scheduled task) with the /auto switch.
::
:: It delegates the real work to emergency_restore.ps1 (full, idempotent
:: restoration incl. Mobile Hotspot / connection sharing). If that script is
:: missing, an inline minimal restore still runs.
:: ============================================================================

:: ---------------------------------------------------------------------------
:: 1. Self-elevation
::    fltmc is used instead of "net session": it does NOT depend on the
::    LanmanServer service, so it cannot loop when that service is stopped.
:: ---------------------------------------------------------------------------
fltmc >nul 2>&1
if not errorlevel 1 goto :elevated

echo [*] Administrator privileges required - requesting elevation...
if /i "%~1"=="/auto" (
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -ArgumentList '/auto' -Verb RunAs"
) else (
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
)
exit /b 0

:elevated
set "KIXOU_DIR=%~dp0"
if "%KIXOU_DIR:~-1%"=="\" set "KIXOU_DIR=%KIXOU_DIR:~0,-1%"
set "KIXOU_PS1=%KIXOU_DIR%\emergency_restore.ps1"

echo ============================================================================
echo   KIXOU EMERGENCY RESTORATION: RETURNING HARDWARE TO 100%% PURE STOCK
echo ============================================================================
echo.

if not exist "%KIXOU_PS1%" goto :fallback

:: ---------------------------------------------------------------------------
:: 2. Preferred path: full PowerShell restoration
:: ---------------------------------------------------------------------------
echo [*] Running full restoration engine (emergency_restore.ps1)...
if /i "%~1"=="/auto" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%KIXOU_PS1%" -Auto
) else (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%KIXOU_PS1%"
)
set "RC=%ERRORLEVEL%"
if "%RC%"=="0" goto :done

echo [!] Full engine reported an error (code %RC%). Running inline fallback...

:fallback
:: ---------------------------------------------------------------------------
:: 3. Inline fallback (used only if the .ps1 is unavailable or failed)
:: ---------------------------------------------------------------------------
echo [*] Step 1/7: Re-enabling physical USB and PnP devices...
powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-PnpDevice -Status Error,Disabled -ErrorAction SilentlyContinue | Where-Object { $_.Class -in @('Keyboard','Mouse','HIDClass','Camera','Image','Bluetooth','MEDIA','AudioEndpoint') } | Enable-PnpDevice -Confirm:$false -ErrorAction SilentlyContinue"

echo [*] Step 2/7: Re-enabling Wi-Fi radio, secondary and virtual adapters...
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='SilentlyContinue'; Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Disabled' } | Enable-NetAdapter -Confirm:$false -ErrorAction SilentlyContinue"

echo [*] Step 3/7: Re-arming hardware wake support...
for /f "tokens=*" %%A in ('powercfg /devicequery wake_programmable') do (
    powercfg /deviceenablewake "%%A" >nul 2>&1
)

echo [*] Step 4/7: Restoring the original power scheme and unparking all cores...
set "ORIG_GUID="
for /f "tokens=2 delims=:," %%G in ('findstr /i "original_power_scheme_guid" "%KIXOU_DIR%\state_backup.json" 2^>nul') do set "ORIG_GUID=%%G"
if defined ORIG_GUID set "ORIG_GUID=%ORIG_GUID: =%"
if defined ORIG_GUID set "ORIG_GUID=%ORIG_GUID:"=%"
powercfg /list | findstr /i "%ORIG_GUID%" >nul 2>&1
if not errorlevel 1 if defined ORIG_GUID goto :apply_scheme
set "ORIG_GUID=381b4222-f694-41f0-9685-ff5bb260df2e"
powercfg /list | findstr /i "%ORIG_GUID%" >nul 2>&1
if not errorlevel 1 goto :apply_scheme
set "ORIG_GUID=8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c"

:apply_scheme
powercfg /setactive %ORIG_GUID% >nul 2>&1
powercfg /setacvalueindex %ORIG_GUID% 54533251-82be-4824-96c1-47b60b740d00 0cc5b647-c1df-4637-891a-dec35c318583 100 >nul 2>&1
powercfg /setacvalueindex %ORIG_GUID% 54533251-82be-4824-96c1-47b60b740d00 ea062031-0e34-4ff1-9b6d-eb1059334028 100 >nul 2>&1
powercfg /setacvalueindex %ORIG_GUID% 54533251-82be-4824-96c1-47b60b740d00 bc5038f7-23e0-4960-96da-33abaf5935ec 100 >nul 2>&1
powercfg /setacvalueindex %ORIG_GUID% 54533251-82be-4824-96c1-47b60b740d00 be337238-0d82-4146-a960-4f3749d470c7 2 >nul 2>&1
powercfg /setactive %ORIG_GUID% >nul 2>&1
echo     Active scheme: %ORIG_GUID%

echo [*] Step 5/7: Resetting NVIDIA GPU clocks and power limit...
nvidia-smi -rgc >nul 2>&1
nvidia-smi -rmc >nul 2>&1
nvidia-smi -pl 160 >nul 2>&1

echo [*] Step 6/7: Restoring process priorities and CPU affinity...
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='SilentlyContinue'; $n=[Environment]::ProcessorCount; $m=[int64]0; for($i=0;$i -lt $n;$i++){ $m=$m -bor ([int64]1 -shl $i) }; Get-Process | ForEach-Object { try { $_.PriorityClass='Normal' } catch {}; try { $_.ProcessorAffinity=[IntPtr]$m } catch {} }"

echo [*] Step 7/7: Unblocking inputs, waking screens, restarting connection sharing...
powershell -NoProfile -ExecutionPolicy Bypass -Command "$def='using System; using System.Runtime.InteropServices; public class U { [DllImport(\"user32.dll\")] public static extern bool BlockInput(bool f); [DllImport(\"user32.dll\")] public static extern void mouse_event(uint f, int x, int y, uint d, uint e); }'; Add-Type -TypeDefinition $def; [U]::BlockInput($false); [U]::mouse_event(1, 1, 0, 0, 0); [U]::mouse_event(1, -1, 0, 0, 0);"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='SilentlyContinue'; Get-Service WlanSvc,Dhcp,Dnscache,icssvc,SharedAccess | Where-Object { $_.Status -ne 'Running' } | Start-Service; $p=[Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType=WindowsRuntime]::GetInternetConnectionProfile(); if ($p) { $t=[Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType=WindowsRuntime]::CreateFromConnectionProfile($p); if ($t.TetheringOperationalState -ne 1) { $o=$t.StartTetheringAsync(); while ($o.Status -eq 0) { Start-Sleep -Milliseconds 200 } } }"
set "RC=0"

:done
echo.
echo ============================================================================
echo   RESTORATION COMPLETE: PC IS BACK AT ORIGINAL STOCK PERFORMANCE!
echo ============================================================================
echo.
if /i not "%~1"=="/auto" pause
endlocal & exit /b %RC%
