@echo off
chcp 65001 >nul
set "PORTABLE_DEV_ROOT=%~dp0"
if "%PORTABLE_DEV_ROOT:~-1%"=="\" set "PORTABLE_DEV_ROOT=%PORTABLE_DEV_ROOT:~0,-1%"
set "PORTABLE_DEV_ARGS=%*"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PORTABLE_DEV_ROOT%\_src\ui_launcher.ps1"
if errorlevel 1 pause

