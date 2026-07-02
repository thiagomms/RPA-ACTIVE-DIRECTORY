@echo off
REM Aprovar solicitacoes (TI) — solicita elevacao de Administrador automaticamente
setlocal

>nul 2>&1 "%SYSTEMROOT%\system32\cacls.exe" "%SYSTEMROOT%\system32\config\system"
if not '%errorlevel%'=='0' (
    echo.
    echo  Solicitando permissao de Administrador...
    echo.
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

title Administrador: Aprovar Solicitacoes - TI
color 1F
cd /d "%~dp0"

echo.
echo  ========================================
echo   Aprovar Solicitacoes - TI  [ADMIN]
echo  ========================================
echo.
echo  Abrindo interface...
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Normal -NoExit -File "%~dp0Show-AprovarSolicitacoes.ps1"

if errorlevel 1 (
    echo.
    echo  ERRO ao executar. Verifique a mensagem acima.
    pause
)
