@echo off

title Solicitar Acesso - ARGUS / AD

color 1F

cd /d "%~dp0"

echo.

echo  ========================================

echo   Solicitar Acesso - ARGUS / AD

echo  ========================================

echo.

echo  Abrindo interface...

echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Normal -NoExit -File "%~dp0Show-SolicitarAcesso.ps1"

if errorlevel 1 (

    echo.

    echo  ERRO ao executar. Verifique a mensagem acima.

    pause

)

