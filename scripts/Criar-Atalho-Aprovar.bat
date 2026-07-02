@echo off
title Criar atalho - Aprovar (TI)
color 1F
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Criar-AtalhoAreaTrabalho.ps1" -Modo Aprovar
pause
