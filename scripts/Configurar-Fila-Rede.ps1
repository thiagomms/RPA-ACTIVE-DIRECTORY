<#
.SYNOPSIS
    Define o caminho da fila compartilhada em config\Solicitacoes.psd1 (ex.: G:\RPA-AD\solicitacoes).

.EXAMPLE
    .\Configurar-Fila-Rede.ps1
    .\Configurar-Fila-Rede.ps1 -QueueRoot 'G:\RPA-AD\solicitacoes'
#>

[CmdletBinding()]
param(
    [string]$QueueRoot
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Parent $PSScriptRoot
$configPath = Join-Path $ProjectRoot 'config\Solicitacoes.psd1'

if (-not $QueueRoot) {
    $QueueRoot = Read-Host 'Caminho da fila compartilhada (ex.: G:\RPA-AD\solicitacoes)'
}

$QueueRoot = $QueueRoot.Trim()
if ([string]::IsNullOrWhiteSpace($QueueRoot)) {
    throw 'Informe o caminho da pasta compartilhada.'
}

$content = @"
@{
    # Gerado por Configurar-Fila-Rede.ps1 em $(Get-Date -Format 'yyyy-MM-dd HH:mm')
    QueueRoot = '$($QueueRoot -replace "'", "''")'

    PendenteFolder    = 'pendentes'
    ProcessadaFolder  = 'processadas'
    RejeitadaFolder   = 'rejeitadas'
    RequestLogFolder  = 'logs'
}
"@

Set-Content -LiteralPath $configPath -Value $content -Encoding UTF8
Write-Host "Config atualizado: $configPath" -ForegroundColor Green
Write-Host "QueueRoot = $QueueRoot" -ForegroundColor Cyan
Write-Host ''
Write-Host 'Execute Test-FilaSolicitacoes.ps1 nesta maquina e na do colega.' -ForegroundColor Yellow
