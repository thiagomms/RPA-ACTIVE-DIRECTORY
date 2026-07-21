<#
.SYNOPSIS
    Abre o Portal de Acessos com autenticacao de dominio (sem UAC local).

.DESCRIPTION
    O RH usa o portal na sessao Windows normal. As operacoes no AD usam a conta
    configurada em config\PortalAdmin.psd1 (ex.: thiagosantosadm) — o RH nao digita senha.
    Mensagens e erros vao para a pasta de logs compartilhada (portal-sessao / portal-erros).

.EXAMPLE
    .\Start-AccessPortal-AsAdmin.ps1
#>

[CmdletBinding()]
param()

$scriptDir = $PSScriptRoot
$projectRoot = Split-Path -Parent $scriptDir
$portalScript = Join-Path $scriptDir 'Show-AccessManagementPortal.ps1'

. (Join-Path $scriptDir 'Write-AccessAuditLog.ps1')
. (Join-Path $scriptDir 'PortalAuth.ps1')

function Show-PortalStartupError {
    <#
    .SYNOPSIS
        Exibe erro de inicializacao em caixa de dialogo (console fica oculto).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,
        [string]$LogFolder = ''
    )

    $detail = if ($LogFolder) {
        "`n`nLogs em:`n$LogFolder"
    }
    else {
        ''
    }

    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show(
            "$Message$detail",
            'Portal de Acessos - Erro',
            'OK',
            'Error'
        ) | Out-Null
    }
    catch {
        # Fallback se WinForms nao estiver disponivel.
    }
}

if (-not (Test-Path -LiteralPath $portalScript)) {
    $msg = "Portal nao encontrado: $portalScript"
    Write-PortalSessionLog -ProjectRoot $projectRoot -Level 'ERROR' -Message $msg
    Show-PortalStartupError -Message $msg
    exit 1
}

$logFolder = $null
try {
    $logFolder = Get-SharedLogFolderPath -ProjectRoot $projectRoot
    if (-not (Test-Path -LiteralPath $logFolder)) {
        New-Item -ItemType Directory -Path $logFolder -Force | Out-Null
        Write-PortalSessionLog -ProjectRoot $projectRoot -Level 'INFO' `
            -Message "Pasta de logs criada: $logFolder"
    }
    else {
        Write-PortalSessionLog -ProjectRoot $projectRoot -Level 'INFO' `
            -Message "Logs compartilhados: $logFolder"
    }
}
catch {
    $fallbackLog = Join-Path $projectRoot 'logs'
    if (-not (Test-Path -LiteralPath $fallbackLog)) {
        New-Item -ItemType Directory -Path $fallbackLog -Force | Out-Null
    }
    $logFolder = $fallbackLog
    Write-PortalSessionLog -ProjectRoot $projectRoot -Level 'WARN' `
        -Message "Nao foi possivel acessar pasta de logs compartilhada; usando local: $fallbackLog. Detalhe: $($_.Exception.Message)"
}

Write-PortalSessionLog -ProjectRoot $projectRoot -Level 'INFO' `
    -Message '=== Portal de Acessos ARGUS / AD - inicializando ==='
Write-PortalSessionLog -ProjectRoot $projectRoot -Level 'INFO' `
    -Message 'Autenticacao: conta de dominio em config\PortalAdmin.psd1 (RH nao informa senha).'
Write-PortalSessionLog -ProjectRoot $projectRoot -Level 'INFO' `
    -Message ("Sessao Windows atual: {0}@{1}" -f $env:USERNAME, $env:COMPUTERNAME)

try {
    & $portalScript
}
catch {
    Write-PortalSessionLog -ProjectRoot $projectRoot -Level 'ERROR' `
        -Message "Falha ao abrir o portal: $($_.Exception.Message)"
    Show-PortalStartupError -Message $_.Exception.Message -LogFolder $logFolder
    exit 1
}
