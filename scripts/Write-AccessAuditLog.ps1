# Registro de auditoria das operações de acesso (criação, senha, permissões).

function Write-AccessAuditLog {
    <#
    .SYNOPSIS
        Grava entrada de auditoria em JSONL (uma linha JSON por operação).
    #>
    param(
        [Parameter(Mandatory = $true)][string]$LogFolder,
        [Parameter(Mandatory = $true)][string]$TipoSolicitacao,
        [Parameter(Mandatory = $true)][string]$Resultado,
        [string]$Solicitante = '',
        [string]$Aprovador = $env:USERNAME,
        [string]$Nome = '',
        [string]$Login = '',
        [string]$SenhaRegistrada = '(mascarada)',
        [string[]]$GruposAdicionados = @(),
        [string[]]$GruposRemovidos = @(),
        [string]$MilvusTicketId = '',
        [string]$Observacao = ''
    )

    if (-not (Test-Path -LiteralPath $LogFolder)) {
        New-Item -ItemType Directory -Path $LogFolder -Force | Out-Null
    }

    $entry = [ordered]@{
        DataHora           = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        TipoSolicitacao    = $TipoSolicitacao
        Solicitante        = $Solicitante
        Aprovador          = $Aprovador
        Nome               = $Nome
        Login              = $Login
        SenhaRegistrada    = $SenhaRegistrada
        GruposAdicionados  = @($GruposAdicionados)
        GruposRemovidos    = @($GruposRemovidos)
        MilvusTicketId     = $MilvusTicketId
        Resultado          = $Resultado
        Observacao         = $Observacao
    }

    $auditFile = Join-Path $LogFolder ('auditoria-{0}.jsonl' -f (Get-Date -Format 'yyyyMMdd'))
    ($entry | ConvertTo-Json -Compress -Depth 4) | Add-Content -Path $auditFile -Encoding UTF8
}
