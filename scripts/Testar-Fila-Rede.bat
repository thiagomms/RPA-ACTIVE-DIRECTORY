@echo off

title Testar fila compartilhada G:

color 1F

cd /d "%~dp0"

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Test-FilaSolicitacoes.ps1"

pause

