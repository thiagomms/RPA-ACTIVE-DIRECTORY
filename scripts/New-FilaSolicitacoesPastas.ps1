<#
.SYNOPSIS
    Cria a estrutura de pastas da fila na rede (executar UMA VEZ com usuario que tem permissao na pasta G:).

.EXAMPLE
    .\New-FilaSolicitacoesPastas.ps1
    .\New-FilaSolicitacoesPastas.ps1 -QueueRoot 'G:\BRASILIA\SUPORTE\RPA-AD\solicitacoes'
#>

[CmdletBinding()]
param(
    [string]$QueueRoot
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'Write-AccessRequestQueue.ps1')

$cfg = Get-AccessRequestQueueConfig -ProjectRoot $ProjectRoot
if (-not $QueueRoot) {
    $QueueRoot = $cfg.QueueRoot
}

$folders = @(
    $QueueRoot,
    (Join-Path $QueueRoot 'pendentes'),
    (Join-Path $QueueRoot 'processadas'),
    (Join-Path $QueueRoot 'rejeitadas'),
    (Join-Path $QueueRoot 'logs'),
    $cfg.HistoricoPath
)

Write-Host 'Criando estrutura da fila de solicitacoes...' -ForegroundColor Cyan
Write-Host "Raiz: $QueueRoot"
Write-Host ''

foreach ($folder in $folders) {
    if (Test-Path -LiteralPath $folder) {
        Write-Host "  [OK] Ja existe: $folder" -ForegroundColor DarkGray
        continue
    }

    New-Item -ItemType Directory -Path $folder -Force -ErrorAction Stop | Out-Null
    Write-Host "  [+] Criado: $folder" -ForegroundColor Green
}

Write-Host ''
Write-Host 'Concluido. Libere permissao de gravacao:' -ForegroundColor Yellow
Write-Host '  RH -> pendentes\, logs\ e historico\'
Write-Host '  TI -> todas as subpastas'
Write-Host ''
Write-Host "CSV de historico: $($cfg.HistoricoCsvPath)" -ForegroundColor Cyan
Write-Host ''
Write-Host 'Teste: .\Test-FilaSolicitacoes.ps1' -ForegroundColor Cyan
