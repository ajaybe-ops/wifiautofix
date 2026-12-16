@echo off
setlocal EnableExtensions
title WiFiAutoFix - Install auto-run

echo ============================================================
echo  WiFiAutoFix : install automatic run at sign-in
echo ============================================================
echo.

if not exist "%~dp0WiFiAutoFix.ps1" goto missing

rem schtasks needs administrator rights for /RL HIGHEST, so re-launch if needed.
net session >nul 2>&1
if errorlevel 1 goto elevate

set "APPDIR=%~dp0"
if "%APPDIR:~-1%"=="\" set "APPDIR=%APPDIR:~0,-1%"
set "PS1=%APPDIR%\WiFiAutoFix.ps1"

if not exist "%PS1%" goto missing

echo Script that will run at every sign-in:
echo   %PS1%
echo.

schtasks /Create /SC ONLOGON /TN "WiFiAutoFix" /TR "powershell -ExecutionPolicy Bypass -WindowStyle Hidden -File \"%PS1%\"" /RL HIGHEST /F
if errorlevel 1 goto failed

echo.
echo [OK] Scheduled task "WiFiAutoFix" created.
echo      It runs once at every sign-in, with highest privileges, in a hidden window.
echo.
echo Task details:
schtasks /Query /TN "WiFiAutoFix"
echo.
echo Check later :  schtasks /Query /TN "WiFiAutoFix"
echo Undo        :  double-click Uninstall-AutoRun.bat
echo.
pause
exit /b 0

:missing
echo [FAIL] WiFiAutoFix.ps1 was not found next to this file.
echo        Keep all four files in the same folder and try again.
echo.
pause
exit /b 1

:failed
echo [FAIL] schtasks could not create the task (see the message above).
echo        Right-click this file and choose "Run as administrator", then try again.
echo.
pause
exit /b 1

:elevate
echo [INFO] Administrator rights are required to create a task with highest privileges.
echo [INFO] Approve the Windows prompt; the installer continues in a new window.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
exit /b
