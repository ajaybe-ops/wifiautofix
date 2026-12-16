@echo off
setlocal EnableExtensions
title WiFiAutoFix - Remove auto-run

echo ============================================================
echo  WiFiAutoFix : remove the automatic run at sign-in
echo ============================================================
echo.

rem Deleting a task created with highest privileges needs administrator rights.
net session >nul 2>&1
if errorlevel 1 goto elevate

schtasks /Query /TN "WiFiAutoFix" >nul 2>&1
if errorlevel 1 goto notfound

schtasks /Delete /TN "WiFiAutoFix" /F
if errorlevel 1 goto failed

echo.
echo [OK] Scheduled task "WiFiAutoFix" deleted. WiFiAutoFix.ps1 will no longer run at sign-in.
echo      Wi-Fi settings that were already applied are left as they are.
echo.
pause
exit /b 0

:notfound
echo [SKIP] No scheduled task named "WiFiAutoFix" exists, so there is nothing to remove.
echo        Automatic start-up is already off.
echo.
pause
exit /b 0

:failed
echo [FAIL] schtasks could not delete the task (see the message above).
echo        Right-click this file and choose "Run as administrator", then try again.
echo.
pause
exit /b 1

:elevate
echo [INFO] Administrator rights are required to delete this task.
echo [INFO] Approve the Windows prompt; the remover continues in a new window.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
exit /b
