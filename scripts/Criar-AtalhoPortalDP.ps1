<#
.SYNOPSIS
    Redireciona para Criar-AtalhoPortalOperacional.ps1 (caminho antigo DP).
#>
param(
  [string]$PastaDp = 'G:\BRASILIA\OPERACIONAL\ARGUS',
  [string]$ProjectRoot = 'G:\BRASILIA\SUPORTE\RPA-AD',
  [switch]$CopiarAreaTrabalho
)
Write-Warning 'Use Criar-AtalhoPortalOperacional.ps1 (pasta G:\BRASILIA\OPERACIONAL\ARGUS).'
& (Join-Path $PSScriptRoot 'Criar-AtalhoPortalOperacional.ps1') `
    -PastaOperacional $PastaDp `
    -PortalSuporte $ProjectRoot `
    -CopiarAreaTrabalho:$CopiarAreaTrabalho
