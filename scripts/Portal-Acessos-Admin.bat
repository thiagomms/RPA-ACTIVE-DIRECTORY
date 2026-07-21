@echo off
REM Portal de Acessos (RH/TI) - abre interface grafica sem console visivel
setlocal

cd /d "%~dp0"

powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0Start-AccessPortal-AsAdmin.ps1"

exit /b %errorlevel%
