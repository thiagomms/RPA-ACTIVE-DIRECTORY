<#
.SYNOPSIS
    Redireciona para Publish-PortalParaOperacional.ps1 (caminho antigo DP).
#>
Write-Warning 'Use Publish-PortalParaOperacional.ps1 (pasta G:\BRASILIA\OPERACIONAL\ARGUS).'
& (Join-Path $PSScriptRoot 'Publish-PortalParaOperacional.ps1') @PSBoundParameters
