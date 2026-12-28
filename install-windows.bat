@echo off
rem SPDX-License-Identifier: GPL-3.0-or-later
setlocal
cd /d "%~dp0"
where powershell.exe >nul 2>nul
if errorlevel 1 (
  echo Windows PowerShell could not be found. This installer requires Windows PowerShell 5.1.
  pause
  exit /b 1
)
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0windows\Install-EngineX-Stems-Windows.ps1"
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
  echo.
  echo Installer exited with code %RC%.
  pause
)
exit /b %RC%
