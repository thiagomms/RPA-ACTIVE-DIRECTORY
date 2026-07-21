<#
.SYNOPSIS
    Testa PortalAdmin.psd1 e autenticacao AD (diagnostico Operacional).

.EXAMPLE
    .\Test-PortalAdminAuth.ps1

.EXAMPLE
    .\Test-PortalAdminAuth.ps1 -ScriptRoot 'G:\BRASILIA\OPERACIONAL\ARGUS\scripts'
#>

[CmdletBinding()]
param(
    [string]$ScriptRoot = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($ScriptRoot)) {
    $ScriptRoot = $PSScriptRoot
}

. (Join-Path $ScriptRoot 'ADUserHelper.ps1')
. (Join-Path $ScriptRoot 'PortalAuth.ps1')

Write-Host '=== Teste PortalAdmin + AD ===' -ForegroundColor Cyan
Write-Host "ScriptRoot: $ScriptRoot" -ForegroundColor DarkGray
Write-Host "Usuario Windows: $env:USERDOMAIN\$env:USERNAME" -ForegroundColor DarkGray
Write-Host ''

$configPath = Find-PortalAdminConfigFile -ScriptRootPath $ScriptRoot
if (-not $configPath) {
    Write-Host 'ERRO: config\PortalAdmin.psd1 nao encontrado.' -ForegroundColor Red
    Write-Host 'Republicar: Publish-PortalParaOperacional.ps1' -ForegroundColor Yellow
    exit 1
}

Write-Host "PortalAdmin.psd1: $configPath" -ForegroundColor Green

if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
    Write-Host 'ERRO: modulo ActiveDirectory (RSAT) nao instalado neste PC.' -ForegroundColor Red
    exit 1
}

Write-Host 'RSAT Active Directory: OK' -ForegroundColor Green

try {
    $projectRoot = Split-Path -Parent $ScriptRoot
    $session = Initialize-PortalAdSession -ProjectRoot $projectRoot -ScriptRootPath $ScriptRoot
    Write-Host ''
    Write-Host "Autenticacao AD OK: $($session.UserName)" -ForegroundColor Green
    exit 0
}
catch {
    Write-Host ''
    Write-Host 'FALHA na autenticacao AD:' -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Yellow
    exit 1
}
