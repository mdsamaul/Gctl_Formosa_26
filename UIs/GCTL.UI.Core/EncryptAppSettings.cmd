@echo off
setlocal
set "ROOT_DIR=%~dp0"
if "%ROOT_DIR:~-1%"=="\" set "ROOT_DIR=%ROOT_DIR:~0,-1%"
powershell -ExecutionPolicy Bypass -NoProfile -File "%~dp0Helpers\EncryptPublishSettings.ps1" -publishDir "%ROOT_DIR%"
echo.
pause
