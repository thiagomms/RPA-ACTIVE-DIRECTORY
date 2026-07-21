@echo off
REM Instala RSAT Active Directory (necessario para o portal ARGUS).
REM Clique com o botao direito > Executar como administrador
REM ou informe a conta admin quando o UAC pedir.

setlocal
cd /d "%~dp0"

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-RSATActiveDirectory.ps1"
set ERR=%ERRORLEVEL%

echo.
if %ERR%==0 (
  echo Concluido com sucesso.
) else (
  echo Falhou com codigo %ERR%. Veja a mensagem acima.
)

pause
exit /b %ERR%
