$ScriptRootPath = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($ScriptRootPath) -and $MyInvocation.MyCommand.Path) {
    $ScriptRootPath = Split-Path -Parent $MyInvocation.MyCommand.Path
}
. (Join-Path $ScriptRootPath 'ADUserHelper.ps1')

function ConvertTo-TitleCasePt {
    <#
    .SYNOPSIS
        Converte texto para padrão de nome próprio (ex.: Edmilson Marcos Da Silva).
    #>
    param([Parameter(Mandatory = $true)][string]$Text)
    $culture = [System.Globalization.CultureInfo]::GetCultureInfo('pt-BR')
    return $culture.TextInfo.ToTitleCase($Text.Trim().ToLower())
}

function Get-SamAccountNameFromFullName {
    <#
    .SYNOPSIS
        Retorna primeiro candidato de login (primeiro.ultimo significativo).
    #>
    param([Parameter(Mandatory = $true)][string]$FullName)
    return (Get-SamAccountNameCandidatesFromFullName -FullName $FullName)[0]
}

function Get-DefaultPasswordFromFullName {
    <#
    .SYNOPSIS
        Gera senha InicialNome+InicialUltimoSobrenome@ano (ex.: TS@2026).
    #>
    param(
        [Parameter(Mandatory = $true)][string]$FullName,
        [string]$Suffix = '@2024'
    )
    return Get-SuggestedPasswordFromFullName -FullName $FullName -PasswordSuffix $Suffix
}

function Resolve-MilvusPermissionGroup {
    <#
    .SYNOPSIS
        Converte permissão informada no chamado (ex.: ARGUS_POSTO_FIXO) para grupo AD.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$PermissionLabel,
        [Parameter(Mandatory = $true)][hashtable]$PermissaoRhAliases
    )

    $clean = ($PermissionLabel -replace '\s+', ' ').Trim()
    $upper = $clean.ToUpper()

    if ($PermissaoRhAliases.ContainsKey($clean)) {
        return $PermissaoRhAliases[$clean]
    }
    if ($PermissaoRhAliases.ContainsKey($upper)) {
        return $PermissaoRhAliases[$upper]
    }

    $normalized = $upper -replace '[\s\-]+', '_'
    if ($PermissaoRhAliases.ContainsKey($normalized)) {
        return $PermissaoRhAliases[$normalized]
    }

    if ($clean -like 'SG.*') {
        return $clean
    }

    throw "Permissão '$PermissionLabel' não mapeada em config\Milvus.psd1 (PermissaoRhAliases)."
}

function Remove-AccentMarks {
    <#
    .SYNOPSIS
        Remove acentos para comparação flexível de textos do Milvus.
    #>
    param([Parameter(Mandatory = $true)][string]$Text)
    $normalized = $Text.Normalize([Text.NormalizationForm]::FormD)
    $builder = New-Object System.Text.StringBuilder
    foreach ($char in $normalized.ToCharArray()) {
        if ([Globalization.CharUnicodeInfo]::GetUnicodeCategory($char) -ne [Globalization.UnicodeCategory]::NonSpacingMark) {
            [void]$builder.Append($char)
        }
    }
    return $builder.ToString()
}

function Find-MilvusPermissionInText {
    <#
    .SYNOPSIS
        Localiza a permissão/grupo no texto do chamado (RH livre ou Microsoft Forms).
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Text,
        [Parameter(Mandatory = $true)][hashtable]$PermissaoRhAliases
    )

    $regexPatterns = @(
        '(?is)permiss(?:ã|a|Ã|A)o(?:\s*/\s*grupo)?\s*:?\s*([^\r\n,]+?)(?:\r?\n|,|\s+senha|\s+para\s+o|\s+para\s+|$)',
        '(?is)permiss(?:ã|a|Ã|A)o\s+([A-Za-z0-9_\.\-\s]+?)(?:,|\s+senha|\s+para|\r|\n|$)',
        '(?is)grupo\s+(?:de\s+)?acesso\s*:?\s*([^\r\n,]+)',
        '(?is)(SG\.ARGUS\.[A-Z0-9\.]+)',
        '(?is)\b(ARGUS[\s_\-]*(?:POSTO|MOTOR|CLIENTE|INFRA|MESA|SUPERVISOR|USER|CMG|CML)[A-Z0-9_\.\s\-]*)'
    )

    foreach ($pattern in $regexPatterns) {
        if ($Text -match $pattern) {
            $candidate = $Matches[1].Trim().TrimEnd(',')
            if (-not [string]::IsNullOrWhiteSpace($candidate)) {
                return $candidate
            }
        }
    }

    $textNorm = (Remove-AccentMarks -Text $Text).ToLower()
    foreach ($aliasKey in ($PermissaoRhAliases.Keys | Sort-Object { $_.Length } -Descending)) {
        $aliasNorm = (Remove-AccentMarks -Text $aliasKey).ToLower()
        if ($aliasNorm -and $textNorm -like "*$aliasNorm*") {
            return $aliasKey
        }
    }

    return $null
}

function Find-MilvusEmployeeNameInText {
    <#
    .SYNOPSIS
        Localiza o nome completo do colaborador no texto do chamado.
    #>
    param([Parameter(Mandatory = $true)][string]$Text)

    $namePatterns = @(
        '(?is)(?:nome\s+completo)\s*:?\s*(.+?)(?:\r?\n|$)',
        '(?is)\bnome\s*:?\s*(.+?)(?:\r?\n|$)',
        '(?is)vigilante\s*:?\s*(.+?)(?:\r?\n|$)',
        '(?is)colaborador\s*:?\s*(.+?)(?:\r?\n|$)',
        '(?is)solicitante\s*:?\s*(.+?)(?:\r?\n|$)'
    )

    foreach ($pattern in $namePatterns) {
        if ($Text -match $pattern) {
            $candidate = $Matches[1].Trim().TrimEnd('.')
            if (-not [string]::IsNullOrWhiteSpace($candidate)) {
                return $candidate
            }
        }
    }

    return $null
}

function Merge-MilvusPermissionAliases {
    <#
    .SYNOPSIS
        Une aliases do Milvus.psd1 com mapeamento do Forms (Grupos-RH.psd1).
    #>
    param(
        [Parameter(Mandatory = $true)][hashtable]$PermissaoRhAliases,
        [hashtable]$GruposRh = @{}
    )

    $merged = @{}
    foreach ($key in $PermissaoRhAliases.Keys) {
        $merged[$key] = $PermissaoRhAliases[$key]
    }
    foreach ($key in $GruposRh.Keys) {
        if (-not $merged.ContainsKey($key)) {
            $merged[$key] = $GruposRh[$key]
        }
    }

    return $merged
}

function Parse-MilvusUserCreationRequest {
    <#
    .SYNOPSIS
        Extrai nome, permissão e senha da descrição do chamado Milvus.
    .DESCRIPTION
        Exemplo de texto:
        "solicito criação de usuário com a permissão ARGUS_POSTO_FIXO, senha MT@2024,
         para o seguinte vigilante: NOME: Edmilson Marcos da Silva"
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Subject,
        [Parameter(Mandatory = $true)][string]$Description,
        [Parameter(Mandatory = $true)][hashtable]$PermissaoRhAliases,
        [string]$PasswordSuffix = '@2024'
    )

    $text = "{0}`n{1}" -f $Subject, $Description
    $textCompare = (Remove-AccentMarks -Text $text).ToLower()

    if ($textCompare -notmatch 'cria.*usu') {
        throw 'Texto do chamado não parece ser solicitação de criação de usuário.'
    }

    $permissionRaw = Find-MilvusPermissionInText -Text $text -PermissaoRhAliases $PermissaoRhAliases
    if (-not $permissionRaw) {
        throw 'Permissão não encontrada no texto do chamado.'
    }

    $password = $null
    if ($text -match '(?is)senha\s+(\S+)') {
        $password = $Matches[1].Trim().TrimEnd(',')
    }

    $fullName = Find-MilvusEmployeeNameInText -Text $text
    if (-not $fullName) {
        throw 'Nome do colaborador não encontrado (procure "Nome:", "Nome completo:" ou "NOME:" no chamado).'
    }

    $displayName = ConvertTo-TitleCasePt -Text $fullName
    $parsed = Get-ParsedPersonNameFromFullName -FullName $displayName
    $givenName = $parsed.PrimeiroNome
    $surname = $parsed.Sobrenome

    if (-not $password) {
        $password = Get-DefaultPasswordFromFullName -FullName $displayName -Suffix $PasswordSuffix
    }

    $adGroup = Resolve-MilvusPermissionGroup -PermissionLabel $permissionRaw -PermissaoRhAliases $PermissaoRhAliases
    $samAccountName = Get-SamAccountNameFromFullName -FullName $displayName

    return [pscustomobject]@{
        NomeCompleto   = $displayName
        PrimeiroNome   = $givenName
        Sobrenome      = $surname
        SamAccountName = $samAccountName
        Senha          = $password
        Grupos         = $adGroup
        PermissaoRh    = $permissionRaw
        TextoOrigem    = $text
    }
}
