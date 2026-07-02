@echo off
title Criar atalho - Solicitar Acesso
color 1F
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Criar-AtalhoAreaTrabalho.ps1" -Modo Solicitar
pause
