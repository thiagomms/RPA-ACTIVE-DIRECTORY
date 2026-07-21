<#
.SYNOPSIS
    Cria atalho na Area de Trabalho com icone BSB (ico local — G: nao funciona no atalho).

.EXAMPLE
    .\Criar-AtalhoPortalAdmin.ps1
#>

[CmdletBinding()]
param(
  [string]$PastaPortal = 'G:\BRASILIA\SUPORTE\RPA-AD'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$brandingScript = Join-Path $PSScriptRoot 'PortalBranding.ps1'
if (-not (Test-Path -LiteralPath $brandingScript)) {
    $brandingScript = Join-Path $PastaPortal 'scripts\PortalBranding.ps1'
}
. $brandingScript

$desktop = [Environment]::GetFolderPath('Desktop')
$lnkPath = Join-Path $desktop 'Portal ARGUS - BSB.lnk'

$null = New-PortalArgusShortcut `
    -ShortcutPath $lnkPath `
    -SuporteRoot $PastaPortal `
    -Description 'Portal ARGUS / AD - BSB Seguranca' `
    -UseLocalIcon

Write-Host "Atalho criado: $lnkPath" -ForegroundColor Green
Write-Host 'Se o icone antigo aparecer, pressione F5 na Area de Trabalho.' -ForegroundColor Yellow
