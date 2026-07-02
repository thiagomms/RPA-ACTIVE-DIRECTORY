function Get-MilvusApiToken {
    <#
    .SYNOPSIS
        Obtém token da API Milvus a partir de variável de ambiente configurada.
    #>
    param([Parameter(Mandatory = $true)][string]$EnvironmentVariableName)

    $variableNames = @($EnvironmentVariableName, 'API_KEY', 'MILVUS_API_KEY') | Select-Object -Unique
    $token = $null

    foreach ($varName in $variableNames) {
        foreach ($scope in @('Process', 'User', 'Machine')) {
            $candidate = [Environment]::GetEnvironmentVariable($varName, $scope)
            if (-not [string]::IsNullOrWhiteSpace($candidate)) {
                $token = $candidate
                break
            }
        }
        if ($token) { break }
    }

    if ([string]::IsNullOrWhiteSpace($token)) {
        throw @"
Token Milvus não encontrado.
Defina a variável de ambiente '$EnvironmentVariableName' antes de executar:
  [Environment]::SetEnvironmentVariable('$EnvironmentVariableName', 'SEU_TOKEN', 'User')
"@
    }

    return $token.Trim()
}

function Normalize-MilvusCompareText {
    <#
    .SYNOPSIS
        Normaliza texto para comparação (remove acentos, minúsculas, espaços extras).
    #>
    param([AllowNull()][string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return ''
    }

    $normalized = $Text.Normalize([Text.NormalizationForm]::FormD)
    $builder = New-Object System.Text.StringBuilder

    foreach ($char in $normalized.ToCharArray()) {
        if ([Globalization.CharUnicodeInfo]::GetUnicodeCategory($char) -ne [Globalization.UnicodeCategory]::NonSpacingMark) {
            [void]$builder.Append($char)
        }
    }

    return ($builder.ToString() -replace '\s+', ' ').Trim().ToLower()
}

function Invoke-MilvusApi {
    <#
    .SYNOPSIS
        Executa requisição POST na API de integração Milvus (com retry em 502/503).
    #>
    param(
        [Parameter(Mandatory = $true)][string]$ApiBaseUrl,
        [Parameter(Mandatory = $true)][string]$Endpoint,
        [Parameter(Mandatory = $true)][string]$Token,
        [hashtable]$Body = @{},
        [int]$TotalRegistros = 1000,
        [int]$MaxRetries = 3
    )

    $uri = '{0}/{1}?total_registros={2}' -f $ApiBaseUrl.TrimEnd('/'), $Endpoint.TrimStart('/'), $TotalRegistros
    $jsonBody = if ($Body.Count -gt 0) { $Body | ConvertTo-Json -Depth 6 -Compress } else { '{}' }

    $previousErrorAction = $ErrorActionPreference
    $ErrorActionPreference = 'Stop'
    $lastError = $null

    try {
        for ($attempt = 1; $attempt -le $MaxRetries; $attempt++) {
            try {
                return Invoke-RestMethod -Method Post -Uri $uri -Headers @{
                    'Authorization' = $Token
                    'Content-Type'  = 'application/json'
                    'Accept'        = 'application/json'
                } -Body $jsonBody -ErrorAction Stop
            }
            catch {
                $lastError = $_
                $message = $_.Exception.Message
                $isTransient = $message -match '502|503|504|Gateway|Timeout|timed out'

                if ($isTransient -and $attempt -lt $MaxRetries) {
                    Start-Sleep -Seconds (5 * $attempt)
                    continue
                }

                throw "Falha na API Milvus ($Endpoint): $message"
            }
        }

        throw "Falha na API Milvus ($Endpoint): $($lastError.Exception.Message)"
    }
    finally {
        $ErrorActionPreference = $previousErrorAction
    }
}

function Get-MilvusTicketList {
    <#
    .SYNOPSIS
        Lista chamados Milvus com filtros de status (continua mesmo se um status falhar).
    #>
    param(
        [Parameter(Mandatory = $true)][string]$ApiBaseUrl,
        [Parameter(Mandatory = $true)][string]$Token,
        [int[]]$StatusIds = @(1, 2, 3, 4)
    )

    $allTickets = @()

    foreach ($statusId in $StatusIds) {
        try {
            $response = Invoke-MilvusApi `
                -ApiBaseUrl $ApiBaseUrl `
                -Endpoint 'chamado/listagem' `
                -Token $Token `
                -Body @{ filtro_body = @{ status = $statusId } }

            $listProperty = $response.PSObject.Properties.Name | Where-Object { $_ -match 'lista|data|chamados' } | Select-Object -First 1
            if (-not $listProperty) {
                continue
            }

            $items = @($response.$listProperty)
            if ($items.Count -gt 0) {
                $allTickets += $items
            }
        }
        catch {
            Write-Warning "Milvus: status $statusId ignorado nesta consulta ($($_.Exception.Message))"
        }

        if ($StatusIds.Count -gt 1) {
            Start-Sleep -Seconds 3
        }
    }

    return @($allTickets | Sort-Object { [string]$_.codigo } -Unique)
}

function Get-MilvusTicketById {
    <#
    .SYNOPSIS
        Busca um chamado específico por código, consultando status um a um (menos carga na API).
    #>
    param(
        [Parameter(Mandatory = $true)][string]$ApiBaseUrl,
        [Parameter(Mandatory = $true)][string]$Token,
        [Parameter(Mandatory = $true)][string]$TicketId,
        [int[]]$StatusIds = @(1, 2, 3, 4)
    )

    foreach ($statusId in $StatusIds) {
        try {
            $response = Invoke-MilvusApi `
                -ApiBaseUrl $ApiBaseUrl `
                -Endpoint 'chamado/listagem' `
                -Token $Token `
                -Body @{ filtro_body = @{ status = $statusId } }

            $listProperty = $response.PSObject.Properties.Name | Where-Object { $_ -match 'lista|data|chamados' } | Select-Object -First 1
            if (-not $listProperty) {
                continue
            }

            $match = @($response.$listProperty) | Where-Object {
                (Get-MilvusTicketField -Ticket $_ -FieldNames @('codigo', 'id', 'numero')) -eq "$TicketId"
            } | Select-Object -First 1

            if ($match) {
                return @($match)
            }
        }
        catch {
            Write-Warning "Milvus: busca #$TicketId no status $statusId falhou ($($_.Exception.Message))"
        }

        if ($StatusIds.Count -gt 1) {
            Start-Sleep -Seconds 3
        }
    }

    return @()
}

function Get-MilvusTicketField {
    <#
    .SYNOPSIS
        Lê campo do chamado Milvus tentando nomes alternativos (API varia por versão).
    #>
    param(
        [Parameter(Mandatory = $true)]$Ticket,
        [Parameter(Mandatory = $true)][string[]]$FieldNames
    )

    foreach ($field in $FieldNames) {
        if ($Ticket.PSObject.Properties.Name -contains $field -and $null -ne $Ticket.$field -and "$($Ticket.$field)".Trim()) {
            return "$($Ticket.$field)".Trim()
        }
    }

    return ''
}

function Get-MilvusTicketCategoryText {
    <#
    .SYNOPSIS
        Obtém categoria do chamado (campo único "Usuário/ARGUS" ou primária/secundária separados).
    #>
    param([Parameter(Mandatory = $true)]$Ticket)

    $combined = Get-MilvusTicketField -Ticket $Ticket -FieldNames @(
        'categorias', 'categoria_completa', 'categoria_label', 'categoria_texto'
    )
    if ($combined) {
        return $combined
    }

    $primary = Get-MilvusTicketField -Ticket $Ticket -FieldNames @(
        'categoria_primaria', 'categoria', 'categoria_nome', 'categoria_primary'
    )
    $secondary = Get-MilvusTicketField -Ticket $Ticket -FieldNames @(
        'categoria_secundaria', 'subcategoria', 'categoria_secundaria_nome', 'categoria_secondary'
    )

    if ($primary -and $secondary) {
        return '{0}/{1}' -f $primary, $secondary
    }

    if ($primary) { return $primary }
    return $secondary
}

function Test-MilvusUserCreationTicket {
    <#
    .SYNOPSIS
        Verifica se o chamado é solicitação de criação de usuário ARGUS.
    #>
    param(
        [Parameter(Mandatory = $true)]$Ticket,
        [Parameter(Mandatory = $true)][string[]]$SubjectKeywords,
        [Parameter(Mandatory = $true)][string[]]$CategoryPrimary,
        [Parameter(Mandatory = $true)][string[]]$CategorySecondary,
        [Parameter(Mandatory = $true)][string[]]$IgnoredTicketIds,
        [string[]]$CategoryCombinedPatterns = @(),

        [switch]$ReturnReason
    )

    $ticketId = Get-MilvusTicketField -Ticket $Ticket -FieldNames @('codigo', 'id', 'numero')
    if ($IgnoredTicketIds -contains "$ticketId") {
        if ($ReturnReason) { return @{ Match = $false; Reason = 'Chamado na lista IgnoredTicketIds' } }
        return $false
    }

    $subject = Get-MilvusTicketField -Ticket $Ticket -FieldNames @('assunto', 'titulo', 'subject')
    $description = Get-MilvusTicketField -Ticket $Ticket -FieldNames @(
        'descricao', 'descrição', 'servico_solicitado', 'observacao', 'texto'
    )
    $categoryText = Get-MilvusTicketCategoryText -Ticket $Ticket
    $catPrimary = Get-MilvusTicketField -Ticket $Ticket -FieldNames @('categoria_primaria', 'categoria', 'categoria_nome')
    $catSecondary = Get-MilvusTicketField -Ticket $Ticket -FieldNames @('categoria_secundaria', 'subcategoria')

    $searchTextNorm = Normalize-MilvusCompareText ('{0} {1}' -f $subject, $description)
    $subjectMatch = $false
    foreach ($keyword in $SubjectKeywords) {
        $keywordNorm = Normalize-MilvusCompareText $keyword
        if ($keywordNorm -and $searchTextNorm -like "*$keywordNorm*") {
            $subjectMatch = $true
            break
        }
    }

    if (-not $subjectMatch -and $searchTextNorm -match 'cria.*usu') {
        $subjectMatch = $true
    }

    if (-not $subjectMatch) {
        if ($ReturnReason) {
            return @{
                Match        = $false
                Reason       = "Assunto/descrição não bate: '$subject'"
                TicketId     = $ticketId
                Subject      = $subject
                CategoryText = $categoryText
            }
        }
        return $false
    }

    $categoryHaystackNorm = Normalize-MilvusCompareText ('{0} {1} {2}' -f $categoryText, $catPrimary, $catSecondary)
    $categoryCompact = ($categoryHaystackNorm -replace '\s+', '')

    $primaryOk = ($CategoryPrimary.Count -eq 0)
    if (-not $primaryOk) {
        foreach ($cat in $CategoryPrimary) {
            $catNorm = Normalize-MilvusCompareText $cat
            if ($catNorm -and $categoryHaystackNorm -like "*$catNorm*") {
                $primaryOk = $true
                break
            }
        }
    }

    $secondaryOk = ($CategorySecondary.Count -eq 0)
    if (-not $secondaryOk) {
        foreach ($cat in $CategorySecondary) {
            $catNorm = Normalize-MilvusCompareText $cat
            if ($catNorm -and $categoryHaystackNorm -like "*$catNorm*") {
                $secondaryOk = $true
                break
            }
        }
    }

    if (-not ($primaryOk -and $secondaryOk) -and @($CategoryCombinedPatterns).Count -gt 0) {
        foreach ($pattern in $CategoryCombinedPatterns) {
            $patternCompact = (Normalize-MilvusCompareText $pattern) -replace '\s+', ''
            if ($patternCompact -and $categoryCompact -like "*$patternCompact*") {
                $primaryOk = $true
                $secondaryOk = $true
                break
            }
        }
    }

    if (-not $secondaryOk -and $searchTextNorm -match 'argus' -and $primaryOk) {
        $secondaryOk = $true
    }

    $matched = ($primaryOk -and $secondaryOk)
    if ($ReturnReason) {
        return @{
            Match        = $matched
            Reason       = if ($matched) { 'OK' } else { "Categoria não bate: '$categoryText' (esperado Usuário + ARGUS)" }
            TicketId     = $ticketId
            Subject      = $subject
            CategoryText = $categoryText
        }
    }

    return $matched
}

function Convert-MilvusTicketToRequest {
    <#
    .SYNOPSIS
        Converte objeto de chamado Milvus em dados parseados para criação no AD.
    #>
    param(
        [Parameter(Mandatory = $true)]$Ticket,
        [Parameter(Mandatory = $true)][hashtable]$PermissaoRhAliases,
        [string]$PasswordSuffix = '@2024'
    )

    $ticketId = Get-MilvusTicketField -Ticket $Ticket -FieldNames @('codigo', 'id', 'numero')
    $subject = Get-MilvusTicketField -Ticket $Ticket -FieldNames @('assunto', 'titulo', 'subject')
    $description = Get-MilvusTicketField -Ticket $Ticket -FieldNames @(
        'descricao', 'descrição', 'servico_solicitado', 'servico_realizado', 'observacao', 'observações', 'texto'
    )

    if ([string]::IsNullOrWhiteSpace($description)) {
        $description = $subject
    }

    $parsed = Parse-MilvusUserCreationRequest `
        -Subject $subject `
        -Description $description `
        -PermissaoRhAliases $PermissaoRhAliases `
        -PasswordSuffix $PasswordSuffix

    $parsed | Add-Member -NotePropertyName TicketId -NotePropertyValue $ticketId -Force
    $parsed | Add-Member -NotePropertyName Assunto -NotePropertyValue $subject -Force
    $parsed | Add-Member -NotePropertyName Descricao -NotePropertyValue $description -Force

    return $parsed
}

function Add-MilvusTicketReply {
    <#
    .SYNOPSIS
        Registra retorno no chamado Milvus (serviço realizado / interação) após execução no AD.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$ApiBaseUrl,
        [Parameter(Mandatory = $true)][string]$Token,
        [Parameter(Mandatory = $true)][string]$TicketId,
        [Parameter(Mandatory = $true)][string]$Message,
        [string]$Endpoint = 'chamado/interacao'
    )

    $body = @{
        filtro_body = @{
            codigo             = [int]$TicketId
            servico_realizado  = $Message
            descricao          = $Message
        }
    }

    try {
        Invoke-MilvusApi -ApiBaseUrl $ApiBaseUrl -Endpoint $Endpoint -Token $Token -Body $body | Out-Null
        return $true
    }
    catch {
        Write-Warning "Milvus: não foi possível registrar retorno no chamado #$TicketId ($($_.Exception.Message))"
        return $false
    }
}
