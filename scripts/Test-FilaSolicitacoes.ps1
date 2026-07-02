<#
.SYNOPSIS
    Testa acesso à fila compartilhada de solicitações (rode na máquina do RH e na da TI).

.EXAMPLE
    .\Test-FilaSolicitacoes.ps1
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'Write-AccessRequestQueue.ps1')

Write-Host ''
Write-Host '=== Teste da fila de solicitacoes ===' -ForegroundColor Cyan
Write-Host "Maquina: $env:COMPUTERNAME | Usuario: $env:USERNAME"
Write-Host ''

if ($env:RPA_AD_QUEUE_ROOT) {
    Write-Host "Variavel RPA_AD_QUEUE_ROOT: $env:RPA_AD_QUEUE_ROOT" -ForegroundColor Yellow
}

try {
    $cfg = Get-AccessRequestQueueConfig -ProjectRoot $ProjectRoot
    Write-Host "Fila (pendentes): $($cfg.PendentePath)"
    Write-Host "Compartilhada/rede: $($cfg.IsSharedPath)"
    Write-Host ''

    $test = Test-AccessRequestQueueConnection -QueueConfig $cfg
    if ($test.Ok) {
        Write-Host $test.Message -ForegroundColor Green
        Write-Host ''
        Write-Host 'OK — esta maquina pode usar Solicitar-Acesso / Aprovar-Solicitacoes.' -ForegroundColor Green
    }
    else {
        Write-Host $test.Message -ForegroundColor Red
        Write-Host ''
        Write-Host 'FALHA — verifique se G: esta mapeado, pasta existe e voce tem permissao de gravacao.' -ForegroundColor Red
        exit 1
    }

    $pendentes = @(Get-PendingAccessRequests -QueueConfig $cfg)
    Write-Host "Pedidos pendentes agora: $(@($pendentes).Count)"
    foreach ($p in $pendentes) {
        Write-Host "  - $($p.Label)"
    }
}
catch {
    Write-Host "ERRO: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

Write-Host ''
