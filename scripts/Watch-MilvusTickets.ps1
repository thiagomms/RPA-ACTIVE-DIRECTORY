<#
.SYNOPSIS
    Monitora chamados Milvus de criação de usuário e solicita aprovação da TI antes de criar no AD.

.DESCRIPTION
    Consulta a API Milvus, detecta chamados como "Criação de usuário argus",
    exibe popup de aprovação e executa New-ADUsersFromCsv.ps1 se autorizado.

    Token: variável de ambiente MILVUS_TOKEN (nunca coloque token no código).

.EXAMPLE
    # Definir token (uma vez por sessão ou via Variáveis de Ambiente do Windows)
    $env:MILVUS_TOKEN = 'seu_token_novo'

.EXAMPLE
    # Processar chamados pendentes uma vez
    .\Watch-MilvusTickets.ps1 -Once

.EXAMPLE
    # Monitorar continuamente (Ctrl+C para parar)
    .\Watch-MilvusTickets.ps1

.EXAMPLE
    # Processar chamado específico (ex.: #7263)
    .\Watch-MilvusTickets.ps1 -Once -TicketId 7263
#>

[CmdletBinding()]
param(
    [switch]$Once,

    [string]$TicketId,

    [switch]$SkipApproval,

    [switch]$Diagnostic
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ScriptRootPath = $PSScriptRoot
$ProjectRoot = Split-Path -Parent $ScriptRootPath
$MilvusConfigPath = Join-Path $ProjectRoot 'config\Milvus.psd1'
$SettingsPath = Join-Path $ProjectRoot 'config\Settings.psd1'
$ProvisionScript = Join-Path $ScriptRootPath 'New-ADUsersFromCsv.ps1'
$LogFolder = Join-Path $ProjectRoot 'logs'

. (Join-Path $ScriptRootPath 'MilvusTicketParser.ps1')
. (Join-Path $ScriptRootPath 'MilvusApiClient.ps1')
. (Join-Path $ScriptRootPath 'Show-MilvusTicketApprovalDialog.ps1')
. (Join-Path $ScriptRootPath 'ADUserHelper.ps1')
. (Join-Path $ScriptRootPath 'Write-AccessAuditLog.ps1')

function Write-MilvusLog {
    <#
    .SYNOPSIS
        Grava log no console e em arquivo diário na pasta logs.
    #>
    param(
        [ValidateSet('INFO', 'WARN', 'ERROR', 'SUCCESS')]
        [string]$Level,
        [string]$Message
    )

    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $line = "[$timestamp] [$Level] $Message"

    switch ($Level) {
        'ERROR'   { Write-Host $line -ForegroundColor Red }
        'WARN'    { Write-Host $line -ForegroundColor Yellow }
        'SUCCESS' { Write-Host $line -ForegroundColor Green }
        default   { Write-Host $line }
    }

    if (-not (Test-Path -LiteralPath $LogFolder)) {
        New-Item -ItemType Directory -Path $LogFolder -Force | Out-Null
    }

    $logFile = Join-Path $LogFolder ('milvus-{0}.log' -f (Get-Date -Format 'yyyyMMdd'))
    Add-Content -Path $logFile -Value $line -Encoding UTF8
}

function Get-MilvusProcessedState {
    <#
    .SYNOPSIS
        Carrega lista de chamados já processados ou recusados.
    #>
    param([Parameter(Mandatory = $true)][string]$StateFilePath)

    if (-not (Test-Path -LiteralPath $StateFilePath)) {
        return @{
            processed = @()
            rejected  = @()
            skipped   = @()
        }
    }

    $raw = Get-Content -LiteralPath $StateFilePath -Raw -Encoding UTF8 | ConvertFrom-Json
    return @{
        processed = @($raw.processed)
        rejected  = @($raw.rejected)
        skipped   = @($raw.skipped)
    }
}

function Save-MilvusProcessedState {
    <#
    .SYNOPSIS
        Persiste estado de chamados processados em JSON.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$StateFilePath,
        [Parameter(Mandatory = $true)]$State
    )

    $directory = Split-Path -Parent $StateFilePath
    if (-not (Test-Path -LiteralPath $directory)) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }

    $State | ConvertTo-Json -Depth 4 | Set-Content -Path $StateFilePath -Encoding UTF8
}

function Export-MilvusRequestCsv {
    <#
    .SYNOPSIS
        Gera CSV temporário compatível com New-ADUsersFromCsv.ps1.
    #>
    param(
        [Parameter(Mandatory = $true)]$Request,
        [Parameter(Mandatory = $true)][string]$OutputPath
    )

    $settingsPath = Join-Path $ProjectRoot 'config\Settings.psd1'
    $primaryGroup = if ($Request.Grupos) { [string]$Request.Grupos } else { '' }
    $targetOU = Get-ADOrganizationalUnitForSecurityGroup -SecurityGroup $primaryGroup -SettingsPath $settingsPath

    $row = [pscustomobject]@{
        NomeCompleto     = $Request.NomeCompleto
        PrimeiroNome     = $Request.PrimeiroNome
        Sobrenome        = $Request.Sobrenome
        SamAccountName   = $Request.SamAccountName
        Grupos           = $Request.Grupos
        UsuarioModelo    = ''
        OU               = $targetOU
        Departamento     = ''
        Cargo            = ''
        SenhaTemporaria  = $Request.Senha
    }

    $row | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
    return $OutputPath
}

function Test-ADUserExistsByLogin {
    <#
    .SYNOPSIS
        Verifica se login já existe no Active Directory.
    #>
    param([Parameter(Mandatory = $true)][string]$SamAccountName)

    try {
        $check = Test-ADSamAccountNameExists -SamAccountName $SamAccountName
        return [bool]$check.Exists
    }
    catch {
        return $null
    }
}

function Send-MilvusTicketFeedback {
    <#
    .SYNOPSIS
        Envia texto de retorno (nome, login, senha, permissões) ao chamado Milvus.
    #>
    param(
        [Parameter(Mandatory = $true)]$MilvusConfig,
        [Parameter(Mandatory = $true)][string]$Token,
        [Parameter(Mandatory = $true)][string]$TicketId,
        [Parameter(Mandatory = $true)][string]$Status,
        [Parameter(Mandatory = $true)]$Request
    )

    if (-not $MilvusConfig.TicketReply -or -not $MilvusConfig.TicketReply.Enabled) {
        return
    }

    $message = Format-AccessOperationResult `
        -Status $Status `
        -Nome $Request.NomeCompleto `
        -Login $Request.SamAccountName `
        -Senha $Request.Senha `
        -Permissoes @($Request.Grupos)

    Add-MilvusTicketReply `
        -ApiBaseUrl $MilvusConfig.ApiBaseUrl `
        -Token $Token `
        -TicketId $TicketId `
        -Message $message `
        -Endpoint $MilvusConfig.TicketReply.Endpoint | Out-Null
}

function Invoke-MilvusApprovedProvisioning {
    <#
    .SYNOPSIS
        Executa New-ADUsersFromCsv.ps1 após aprovação da TI.
    #>
    param(
        [Parameter(Mandatory = $true)]$Request,
        [Parameter(Mandatory = $true)][string]$TicketId,
        [switch]$DryRun
    )

    $csvPath = Join-Path $ProjectRoot ("data\milvus-ticket-{0}.csv" -f $TicketId)
    Export-MilvusRequestCsv -Request $Request -OutputPath $csvPath | Out-Null

    Write-MilvusLog -Level 'INFO' -Message "CSV gerado para chamado #$TicketId : $csvPath"

    $params = @{ CsvPath = $csvPath }
    if ($DryRun) {
        $params.DryRun = $true
    }

    & $ProvisionScript @params
    if ((Get-ScriptExitCode) -ne 0) {
        $logLine = Get-LastProvisionErrorForUser -ProjectRoot $ProjectRoot -SamAccountName $Request.SamAccountName
        $detail = if ($logLine) { " $logLine" } else { '' }
        throw "Provisionamento falhou para chamado #$TicketId (exit $(Get-ScriptExitCode)).$detail"
    }

    if (-not $DryRun) {
        $check = Test-ADSamAccountNameExists -SamAccountName $Request.SamAccountName
        if (-not $check.Exists) {
            throw "Login '$($Request.SamAccountName)' nao encontrado no AD apos provisionamento."
        }
    }
}

function Invoke-MilvusTicketWorkflow {
    <#
    .SYNOPSIS
        Processa um chamado: parse, aprovação TI e criação no AD.
    #>
    param(
        [Parameter(Mandatory = $true)]$Ticket,
        [Parameter(Mandatory = $true)]$MilvusConfig,
        [Parameter(Mandatory = $true)]$State,
        [Parameter(Mandatory = $true)][string]$StateFilePath,
        [Parameter(Mandatory = $true)][string]$Token,
        [switch]$SkipApproval
    )

    $ticketId = Get-MilvusTicketField -Ticket $Ticket -FieldNames @('codigo', 'id', 'numero')
    $ticketKey = "$ticketId"

    if ($MilvusConfig.IgnoredTicketIds -contains $ticketKey) {
        Write-MilvusLog -Level 'INFO' -Message "Chamado #$ticketKey ignorado (lista IgnoredTicketIds)."
        return
    }

    if ($State.processed -contains $ticketKey) {
        Write-MilvusLog -Level 'INFO' -Message "Chamado #$ticketKey já processado anteriormente."
        return
    }

    if ($State.rejected -contains $ticketKey) {
        Write-MilvusLog -Level 'INFO' -Message "Chamado #$ticketKey foi recusado anteriormente."
        return
    }

    Write-MilvusLog -Level 'INFO' -Message "Novo chamado de criação detectado: #$ticketKey"

    try {
        $settings = Import-PowerShellDataFile -Path $SettingsPath
        $passwordSuffix = if ($settings.PasswordSuffix) { $settings.PasswordSuffix } else { '@2024' }

        $gruposRhPath = Join-Path $ProjectRoot 'config\Grupos-RH.psd1'
        $gruposRh = @{}
        if (Test-Path -LiteralPath $gruposRhPath) {
            $gruposRhConfig = Import-PowerShellDataFile -Path $gruposRhPath
            if ($gruposRhConfig.Grupos) {
                $gruposRh = $gruposRhConfig.Grupos
            }
        }

        $permissionAliases = Merge-MilvusPermissionAliases `
            -PermissaoRhAliases $MilvusConfig.PermissaoRhAliases `
            -GruposRh $gruposRh

        $request = Convert-MilvusTicketToRequest `
            -Ticket $Ticket `
            -PermissaoRhAliases $permissionAliases `
            -PasswordSuffix $passwordSuffix

        try {
            $request.SamAccountName = Get-AvailableSamAccountNameFromFullName -FullName $request.NomeCompleto
        }
        catch {
            Write-MilvusLog -Level 'WARN' -Message "Chamado #$ticketKey - login automático: $($_.Exception.Message)"
        }
    }
    catch {
        $descPreview = Get-MilvusTicketField -Ticket $Ticket -FieldNames @(
            'descricao', 'descrição', 'servico_solicitado', 'servico_realizado', 'observacao', 'texto'
        )
        if ($descPreview.Length -gt 300) {
            $descPreview = $descPreview.Substring(0, 300) + '...'
        }
        Write-MilvusLog -Level 'ERROR' -Message "Chamado #$ticketKey - falha ao interpretar texto: $($_.Exception.Message)"
        if ($descPreview) {
            Write-MilvusLog -Level 'INFO' -Message "Chamado #$ticketKey - trecho da descrição: $descPreview"
        }
        return
    }

    $existingWarning = ''
    $userExists = Test-ADUserExistsByLogin -SamAccountName $request.SamAccountName
    if ($userExists -eq $true) {
        $existingWarning = "Login '$($request.SamAccountName)' JÁ EXISTE no AD. Edite o login ou rejeite."
    }

    $nameCheck = Test-ADUserExistsByFullName -FullName $request.NomeCompleto
    if ($nameCheck.Exists) {
        $nameWarning = Format-ADFullNameDuplicateWarning -Matches $nameCheck.Matches
        if ($existingWarning) {
            $existingWarning = "$existingWarning`n`n$nameWarning"
        }
        else {
            $existingWarning = $nameWarning
        }
        Write-MilvusLog -Level 'WARN' -Message "Chamado #$ticketKey - nome completo ja existe no AD: $($request.NomeCompleto)"
    }

    $argusGroups = @()
    try { $argusGroups = Get-ADArgusSecurityGroups } catch { }

    $decision = 'Approve'
    $approvedRequest = $request

    if (-not $SkipApproval) {
        $dialogResult = Show-MilvusTicketApprovalDialog `
            -Request $request `
            -TicketId $ticketKey `
            -ExistingUserWarning $existingWarning `
            -AvailableGroups $argusGroups `
            -ProjectRoot $ProjectRoot

        $decision = $dialogResult.Decision
        $approvedRequest = $dialogResult.Request
    }

    switch ($decision) {
        'Reject' {
            $State.rejected = @($State.rejected + $ticketKey | Select-Object -Unique)
            Save-MilvusProcessedState -StateFilePath $StateFilePath -State $State
            Write-MilvusLog -Level 'WARN' -Message "Chamado #$ticketKey recusado pela TI."
            Write-AccessAuditLog -LogFolder $LogFolder -TipoSolicitacao 'Criar Usuario (Milvus)' `
                -Resultado 'Rejeitado' -MilvusTicketId $ticketKey -Nome $request.NomeCompleto -Login $request.SamAccountName
        }
        'Later' {
            Write-MilvusLog -Level 'INFO' -Message "Chamado #$ticketKey adiado (sem alteração no AD)."
        }
        'DryRun' {
            try {
                Invoke-MilvusApprovedProvisioning -Request $approvedRequest -TicketId $ticketKey -DryRun
                Write-MilvusLog -Level 'SUCCESS' -Message "DryRun concluído para chamado #$ticketKey."
            }
            catch {
                Write-MilvusLog -Level 'ERROR' -Message "DryRun falhou #$ticketKey : $($_.Exception.Message)"
            }
        }
        'Approve' {
            try {
                Invoke-MilvusApprovedProvisioning -Request $approvedRequest -TicketId $ticketKey
                $State.processed = @($State.processed + $ticketKey | Select-Object -Unique)
                Save-MilvusProcessedState -StateFilePath $StateFilePath -State $State
                Write-MilvusLog -Level 'SUCCESS' -Message "Usuário criado via chamado #$ticketKey."

                Write-AccessAuditLog -LogFolder $LogFolder -TipoSolicitacao 'Criar Usuario (Milvus)' `
                    -Resultado 'Sucesso' -MilvusTicketId $ticketKey -Nome $approvedRequest.NomeCompleto `
                    -Login $approvedRequest.SamAccountName -SenhaRegistrada $approvedRequest.Senha `
                    -GruposAdicionados @($approvedRequest.Grupos)

                Send-MilvusTicketFeedback -MilvusConfig $MilvusConfig -Token $Token -TicketId $ticketKey `
                    -Status 'Sucesso' -Request $approvedRequest
            }
            catch {
                Write-MilvusLog -Level 'ERROR' -Message "Criação falhou #$ticketKey : $($_.Exception.Message)"
                Write-AccessAuditLog -LogFolder $LogFolder -TipoSolicitacao 'Criar Usuario (Milvus)' `
                    -Resultado 'Erro' -MilvusTicketId $ticketKey -Nome $approvedRequest.NomeCompleto `
                    -Login $approvedRequest.SamAccountName -Observacao $_.Exception.Message
            }
        }
        default {
            Write-MilvusLog -Level 'WARN' -Message "Decisão desconhecida para chamado #$ticketKey."
        }
    }
}

function Write-MilvusDebugReport {
    <#
    .SYNOPSIS
        Lista chamados retornados pela API e motivo de inclusão/exclusão no filtro.
    #>
    param(
        [Parameter(Mandatory = $true)]$MilvusConfig,
        [Parameter(Mandatory = $true)][string]$Token
    )

    $tickets = Get-MilvusTicketList `
        -ApiBaseUrl $MilvusConfig.ApiBaseUrl `
        -Token $Token `
        -StatusIds $MilvusConfig.OpenStatusIds

    Write-MilvusLog -Level 'INFO' -Message ("[DEBUG] Total de chamados na API (status $($MilvusConfig.OpenStatusIds -join ',')): $(@($tickets).Count)")

    foreach ($ticket in $tickets) {
        $eval = Test-MilvusUserCreationTicket `
            -Ticket $ticket `
            -SubjectKeywords $MilvusConfig.SubjectKeywords `
            -CategoryPrimary $MilvusConfig.CategoryPrimary `
            -CategorySecondary $MilvusConfig.CategorySecondary `
            -CategoryCombinedPatterns $MilvusConfig.CategoryCombinedPatterns `
            -IgnoredTicketIds $MilvusConfig.IgnoredTicketIds `
            -ReturnReason

        $flag = if ($eval.Match) { 'CANDIDATO' } else { 'ignorado' }
        Write-MilvusLog -Level 'INFO' -Message (
            "[DEBUG] #$($eval.TicketId) | $flag | assunto='$($eval.Subject)' | categoria='$($eval.CategoryText)' | $($eval.Reason)"
        )

        $props = $ticket.PSObject.Properties.Name -join ', '
        Write-MilvusLog -Level 'INFO' -Message "[DEBUG]   campos API: $props"
    }
}

function Get-MilvusTicketsToProcess {
    <#
    .SYNOPSIS
        Obtém chamados da API e filtra os de criação de usuário.
    #>
    param(
        [Parameter(Mandatory = $true)]$MilvusConfig,
        [Parameter(Mandatory = $true)][string]$Token,
        [string]$TicketId
    )

    if ($TicketId) {
        $statusIds = @($MilvusConfig.OpenStatusIds | Select-Object -First 4)
        if (@($statusIds).Count -eq 0) {
            $statusIds = @(1, 2, 3, 4)
        }

        return Get-MilvusTicketById `
            -ApiBaseUrl $MilvusConfig.ApiBaseUrl `
            -Token $Token `
            -TicketId $TicketId `
            -StatusIds $statusIds
    }

    $tickets = Get-MilvusTicketList `
        -ApiBaseUrl $MilvusConfig.ApiBaseUrl `
        -Token $Token `
        -StatusIds $MilvusConfig.OpenStatusIds

    return @($tickets | Where-Object {
            Test-MilvusUserCreationTicket `
                -Ticket $_ `
                -SubjectKeywords $MilvusConfig.SubjectKeywords `
                -CategoryPrimary $MilvusConfig.CategoryPrimary `
                -CategorySecondary $MilvusConfig.CategorySecondary `
                -CategoryCombinedPatterns $MilvusConfig.CategoryCombinedPatterns `
                -IgnoredTicketIds $MilvusConfig.IgnoredTicketIds
        })
}

# ---------------------------------------------------------------------------
# Execução principal
# ---------------------------------------------------------------------------

try {
    if (-not (Test-Path -LiteralPath $MilvusConfigPath)) {
        throw "Configuração não encontrada: $MilvusConfigPath"
    }

    $milvusConfig = Import-PowerShellDataFile -Path $MilvusConfigPath
    $stateFilePath = Join-Path $ProjectRoot $milvusConfig.StateFile
    $state = Get-MilvusProcessedState -StateFilePath $stateFilePath
    $token = Get-MilvusApiToken -EnvironmentVariableName $milvusConfig.TokenEnvironmentVariable

    Write-MilvusLog -Level 'INFO' -Message 'Monitor Milvus iniciado.'
    Write-MilvusLog -Level 'INFO' -Message "Chamados ignorados: $($milvusConfig.IgnoredTicketIds -join ', ')"

    do {
        if ($Diagnostic) {
            Write-MilvusDebugReport -MilvusConfig $milvusConfig -Token $token
        }

        $candidates = Get-MilvusTicketsToProcess -MilvusConfig $milvusConfig -Token $token -TicketId $TicketId

        if (@($candidates).Count -eq 0) {
            Write-MilvusLog -Level 'INFO' -Message 'Nenhum chamado de criação pendente encontrado.'
        }
        else {
            Write-MilvusLog -Level 'INFO' -Message ("Chamados candidatos: {0}" -f @($candidates).Count)
            foreach ($ticket in $candidates) {
                Invoke-MilvusTicketWorkflow `
                    -Ticket $ticket `
                    -MilvusConfig $milvusConfig `
                    -State $state `
                    -StateFilePath $stateFilePath `
                    -Token $token `
                    -SkipApproval:$SkipApproval
            }
        }

        if ($Once -or $TicketId) {
            break
        }

        Write-MilvusLog -Level 'INFO' -Message ("Aguardando {0}s..." -f $milvusConfig.PollIntervalSeconds)
        Start-Sleep -Seconds $milvusConfig.PollIntervalSeconds
    } while ($true)
}
catch {
    Write-MilvusLog -Level 'ERROR' -Message $_.Exception.Message
    exit 1
}
