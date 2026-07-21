<#
.SYNOPSIS
    Cria atalho do Operacional em G:\BRASILIA\OPERACIONAL\ARGUS e opcionalmente na Area de Trabalho.

.EXAMPLE
    .\Criar-AtalhoPortalOperacional.ps1

.EXAMPLE
    .\Criar-AtalhoPortalOperacional.ps1 -CopiarAreaTrabalho
#>

[CmdletBinding()]
param(
  [string]$PastaOperacional = 'G:\BRASILIA\OPERACIONAL\ARGUS',
  [string]$PortalSuporte = 'G:\BRASILIA\SUPORTE\RPA-AD',
  [string]$PortalRoot = '',
  [switch]$CopiarAreaTrabalho
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($PortalRoot)) {
    $exeLocal = Join-Path $PastaOperacional 'scripts\Portal-Acessos-Admin.exe'
    $PortalRoot = if (Test-Path -LiteralPath $exeLocal) { $PastaOperacional } else { $PortalSuporte }
}

$brandingScript = Join-Path $PortalRoot 'scripts\PortalBranding.ps1'
if (-not (Test-Path -LiteralPath $brandingScript)) {
    $brandingScript = Join-Path $PSScriptRoot 'PortalBranding.ps1'
}
. $brandingScript

$lnkOperacional = Join-Path $PastaOperacional 'Portal ARGUS - BSB.lnk'
$null = New-PortalArgusShortcut `
    -ShortcutPath $lnkOperacional `
    -SuporteRoot $PortalRoot `
    -WorkingDirectory $PastaOperacional `
    -Description 'Portal ARGUS / AD - BSB Seguranca (Operacional)'

Write-Host "Atalho Operacional: $lnkOperacional" -ForegroundColor Green

if ($CopiarAreaTrabalho) {
    $desktop = [Environment]::GetFolderPath('Desktop')
    $lnkDesktop = Join-Path $desktop 'Portal ARGUS - Operacional.lnk'
    $null = New-PortalArgusShortcut `
        -ShortcutPath $lnkDesktop `
        -SuporteRoot $PortalRoot `
        -Description 'Portal ARGUS / AD - BSB Seguranca (Operacional)' `
        -UseLocalIcon
    Write-Host "Atalho Area de Trabalho: $lnkDesktop" -ForegroundColor Green
}

Write-Host ''
Write-Host 'Duplo clique em:' -ForegroundColor Cyan
Write-Host "  $lnkOperacional" -ForegroundColor White
