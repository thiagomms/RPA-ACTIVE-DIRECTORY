# Funcoes compartilhadas: consulta AD, login disponivel, senha sugerida e grupos ARGUS.

if (-not (Get-Variable -Name PortalAdCredential -Scope Script -ErrorAction SilentlyContinue)) {
    $script:PortalAdCredential = $null
    $script:PortalAdSamAccountName = $null
    $script:PortalAdDomainServer = $null
}

function Get-PortalAdCredentialSplat {
    <#
    .SYNOPSIS
        Retorna hashtable com -Credential e -Server para cmdlets AD quando autenticado.
    #>
    $splat = @{}
    if ($null -ne $script:PortalAdCredential) {
        $splat.Credential = $script:PortalAdCredential
    }
    if ($script:PortalAdDomainServer -and -not [string]::IsNullOrWhiteSpace($script:PortalAdDomainServer)) {
        $splat.Server = $script:PortalAdDomainServer
    }

    return $splat
}

function Set-PortalAdCredential {
    <#
    .SYNOPSIS
        Define credencial de dominio usada por todas as funcoes AD do portal.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [System.Management.Automation.PSCredential]$Credential,
        [Parameter(Mandatory = $true)]
        [string]$SamAccountName,
        [string]$DomainServer = ''
    )

    $script:PortalAdCredential = $Credential
    $script:PortalAdSamAccountName = $SamAccountName.Trim()
    $script:PortalAdDomainServer = if ($DomainServer) { $DomainServer.Trim() } else { $null }
}

function Get-PortalAdSamAccountName {
    <#
    .SYNOPSIS
        Retorna login da conta de dominio configurada para operacoes AD do portal.
    #>
    return $script:PortalAdSamAccountName
}

function Import-ADModuleRequired {
    <#
    .SYNOPSIS
        Carrega o modulo ActiveDirectory (RSAT) ou lanca erro claro.
    #>
    if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
        throw 'Modulo ActiveDirectory nao encontrado. Instale RSAT: Ferramentas Active Directory.'
    }

    Import-Module ActiveDirectory -ErrorAction Stop
}

function Get-PasswordSuffixFromSettings {
    <#
    .SYNOPSIS
        Retorna sufixo de senha (@2026) a partir de Settings ou ano atual.
    #>
    param([string]$SettingsPath)

    if ($SettingsPath -and (Test-Path -LiteralPath $SettingsPath)) {
        $settings = Import-PowerShellDataFile -Path $SettingsPath
        if ($settings.PasswordSuffix) {
            return [string]$settings.PasswordSuffix
        }
    }

    return '@{0}' -f (Get-Date).Year
}

function Test-ADSamAccountNameExists {
    <#
    .SYNOPSIS
        Verifica se login (sAMAccountName) ja existe no AD - equivalente a "Pesquisar no Diretorio Inteiro".
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SamAccountName
    )

    Import-ADModuleRequired
    $adParams = Get-PortalAdCredentialSplat

    $user = Get-ADUser -Filter "SamAccountName -eq '$SamAccountName'" -Properties DisplayName, Enabled -ErrorAction SilentlyContinue @adParams

    if ($user) {
        return [pscustomobject]@{
            Exists      = $true
            DisplayName = $user.DisplayName
            Enabled     = $user.Enabled
            SamAccountName = $user.SamAccountName
        }
    }

    return [pscustomobject]@{
        Exists      = $false
        DisplayName = $null
        Enabled     = $null
        SamAccountName = $SamAccountName
    }
}

function Get-NormalizedPersonNameKey {
    <#
    .SYNOPSIS
        Gera chave normalizada do nome (tokens significativos, minusculo) para comparacao.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$FullName
    )

    $tokens = Get-MeaningfulNameTokensFromText -Text $FullName
    return (($tokens | ForEach-Object { $_.ToLower() }) -join '|')
}

function Test-ADPersonNamesMatch {
    <#
    .SYNOPSIS
        Compara dois nomes completos ignorando maiusculas, espacos e particulas (de/da/dos).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$NameA,

        [Parameter(Mandatory = $true)]
        [string]$NameB
    )

    return (Get-NormalizedPersonNameKey -FullName $NameA) -eq (Get-NormalizedPersonNameKey -FullName $NameB)
}

function Escape-LdapFilterValue {
    <#
    .SYNOPSIS
        Escapa caracteres especiais para uso em filtro LDAP do Get-ADUser.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Value
    )

    return (($Value -replace '([\\\*\(\)\0])', '\$1') -replace "'", "\'")
}

function Find-ADUsersByFullName {
    <#
    .SYNOPSIS
        Busca usuarios no AD com o mesmo nome completo (DisplayName equivalente).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$FullName
    )

    Import-ADModuleRequired
    $adParams = Get-PortalAdCredentialSplat

    $trimmed = $FullName.Trim()
    if ([string]::IsNullOrWhiteSpace($trimmed)) {
        return @()
    }

    $parsed = Get-ParsedPersonNameFromFullName -FullName $trimmed
    $canonicalDisplay = ('{0} {1}' -f $parsed.PrimeiroNome, $parsed.Sobrenome).Trim()
    $found = @{}

    $searchNames = @($trimmed, $canonicalDisplay) | Select-Object -Unique
    foreach ($searchName in $searchNames) {
        $escaped = Escape-LdapFilterValue -Value $searchName
        $users = @(Get-ADUser -Filter "DisplayName -eq '$escaped'" `
            -Properties DisplayName, SamAccountName, GivenName, Surname, Enabled -ErrorAction SilentlyContinue @adParams)

        foreach ($user in $users) {
            if (Test-ADPersonNamesMatch -NameA $trimmed -NameB $user.DisplayName) {
                $found[$user.SamAccountName] = $user
            }
        }
    }

    if ($found.Count -eq 0) {
        $escapedFirst = Escape-LdapFilterValue -Value $parsed.PrimeiroNome
        $candidates = @(Get-ADUser -Filter "GivenName -eq '$escapedFirst'" `
            -Properties DisplayName, SamAccountName, GivenName, Surname, Enabled -ErrorAction SilentlyContinue @adParams)

        foreach ($user in $candidates) {
            if (Test-ADPersonNamesMatch -NameA $trimmed -NameB $user.DisplayName) {
                $found[$user.SamAccountName] = $user
            }
        }
    }

    return @($found.Values | ForEach-Object {
            [pscustomobject]@{
                SamAccountName = $_.SamAccountName
                DisplayName    = $_.DisplayName
                GivenName      = $_.GivenName
                Surname        = $_.Surname
                Enabled        = $_.Enabled
            }
        })
}

function Get-ADNameSearchTokens {
    <#
    .SYNOPSIS
        Extrai tokens do texto de busca (ignora de/da/dos) com pelo menos 2 caracteres.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SearchText
    )

    $tokens = @(Get-MeaningfulNameTokensFromText -Text $SearchText)
    $filtered = @($tokens | ForEach-Object { $_.Trim() } | Where-Object { $_.Length -ge 2 })

    if (@($filtered).Count -eq 0) {
        $filtered = @($SearchText.Trim() -split '\s+' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    }

    return @($filtered)
}

function Find-ADUsersByPartialName {
    <#
    .SYNOPSIS
        Busca usuarios no AD por correspondencia parcial no DisplayName (nome incompleto).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SearchText,

        [int]$MaxResults = 50
    )

    Import-ADModuleRequired
    $adParams = Get-PortalAdCredentialSplat

    $trimmed = $SearchText.Trim()
    if ([string]::IsNullOrWhiteSpace($trimmed)) {
        return @()
    }

    $tokens = @(Get-ADNameSearchTokens -SearchText $trimmed)
    if (@($tokens).Count -eq 0) {
        return @()
    }

    if (@($tokens).Count -ge 2) {
        try {
            $exact = @(Find-ADUsersByFullName -FullName $trimmed)
            if (@($exact).Count -gt 0) {
                return $exact
            }
        }
        catch { }
    }

    $escapedFirst = Escape-LdapFilterValue -Value $tokens[0]
    $candidates = @(Get-ADUser -Filter "DisplayName -like '*$escapedFirst*'" `
            -Properties DisplayName, SamAccountName, GivenName, Surname, Enabled `
            -ErrorAction SilentlyContinue @adParams)

    $matched = @($candidates | Where-Object {
            $displayLower = [string]$_.DisplayName
            if ([string]::IsNullOrWhiteSpace($displayLower)) { return $false }

            $displayLower = $displayLower.ToLower()
            foreach ($token in $tokens) {
                if ($displayLower -notlike ('*{0}*' -f $token.ToLower())) {
                    return $false
                }
            }

            return $true
        })

    return @($matched | Sort-Object DisplayName | Select-Object -First $MaxResults | ForEach-Object {
            [pscustomobject]@{
                SamAccountName = $_.SamAccountName
                DisplayName    = $_.DisplayName
                GivenName      = $_.GivenName
                Surname        = $_.Surname
                Enabled        = $_.Enabled
            }
        })
}

function Search-ADUsersFromPortalCriteria {
    <#
    .SYNOPSIS
        Busca usuarios no AD por login exato ou por nome parcial/completo.
    #>
    param(
        [string]$SamAccountName,
        [string]$FullName
    )

    $login = if ($SamAccountName) { $SamAccountName.Trim() } else { '' }
    $nome = if ($FullName) { $FullName.Trim() } else { '' }

    if ([string]::IsNullOrWhiteSpace($login) -and [string]::IsNullOrWhiteSpace($nome)) {
        throw 'Informe o login ou parte do nome do usuario.'
    }

    if (-not [string]::IsNullOrWhiteSpace($login)) {
        $details = Get-ADUserDetailsByLogin -SamAccountName $login
        return @([pscustomobject]@{
                SamAccountName = $details.SamAccountName
                DisplayName    = $details.DisplayName
                GivenName      = $details.GivenName
                Surname        = $details.Surname
                Enabled        = $details.Enabled
            })
    }

    return @(Find-ADUsersByPartialName -SearchText $nome)
}

function Test-ADUserExistsByFullName {
    <#
    .SYNOPSIS
        Verifica se ja existe conta no AD com o mesmo nome completo da solicitacao.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$FullName
    )

    $matches = @(Find-ADUsersByFullName -FullName $FullName)

    return [pscustomobject]@{
        Exists  = ($matches.Count -gt 0)
        Matches = $matches
    }
}

function Format-ADFullNameDuplicateWarning {
    <#
    .SYNOPSIS
        Monta texto de alerta quando o nome completo ja existe no AD.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [array]$Matches
    )

    if (-not $Matches -or @($Matches).Count -eq 0) {
        return ''
    }

    $lines = @($Matches | ForEach-Object {
            "- Login: $($_.SamAccountName) | Nome no AD: $($_.DisplayName) | Habilitado: $($_.Enabled)"
        })

    return @(
        'ATENCAO: ja existe conta com o MESMO nome completo no AD.'
        'Esta solicitacao pode ser troca de senha ou outra alteracao, nao criacao de usuario.'
        ''
        'Contas encontradas:'
        ($lines -join [Environment]::NewLine)
    ) -join [Environment]::NewLine
}

# Funcoes compartilhadas: consulta AD, login disponivel, senha sugerida e grupos ARGUS.

# Particulas ignoradas ao montar login/sobrenome significativo (de, da, dos, etc.)
$Script:PortugueseNameParticles = @('de', 'da', 'do', 'dos', 'das', 'e')

function Test-IsPortugueseNameParticle {
    <#
    .SYNOPSIS
        Indica se o token e preposicao/conjuncao (nao entra no login).
    #>
    param([Parameter(Mandatory = $true)][string]$Token)
    return ($Script:PortugueseNameParticles -contains $Token.Trim().ToLower())
}

function Get-MeaningfulNameTokensFromText {
    <#
    .SYNOPSIS
        Extrai tokens significativos do texto, removendo de/da/dos/das/e.
    #>
    param([Parameter(Mandatory = $true)][string]$Text)

    $parts = @($Text.Trim() -split '\s+' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    return @($parts | Where-Object { -not (Test-IsPortugueseNameParticle -Token $_) })
}

function Get-ParsedPersonNameFromFullName {
    <#
    .SYNOPSIS
        Divide nome completo em primeiro nome, sobrenome (AD) e tokens significativos para login.
    #>
    param([Parameter(Mandatory = $true)][string]$FullName)

    $parts = @($FullName.Trim() -split '\s+' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if (@($parts).Count -lt 1) {
        throw 'Informe pelo menos o primeiro nome.'
    }

    $meaningful = Get-MeaningfulNameTokensFromText -Text $FullName
    if (@($meaningful).Count -lt 2) {
        throw 'Nome completo precisa de primeiro nome e sobrenome significativo (ex.: sem "dos/de/da").'
    }

    $culture = [System.Globalization.CultureInfo]::GetCultureInfo('pt-BR')
    $primeiro = $culture.TextInfo.ToTitleCase($parts[0].ToLower())

    $sobrenomeParts = @()
    for ($i = 1; $i -lt @($parts).Count; $i++) {
        if (Test-IsPortugueseNameParticle -Token $parts[$i]) {
            $sobrenomeParts += $parts[$i].ToLower()
        }
        else {
            $sobrenomeParts += $culture.TextInfo.ToTitleCase($parts[$i].ToLower())
        }
    }
    $sobrenome = $sobrenomeParts -join ' '

    return [pscustomobject]@{
        PrimeiroNome                  = $primeiro
        Sobrenome                     = $sobrenome
        MeaningfulTokens              = @($meaningful)
        UltimoSobrenomeSignificativo  = $meaningful[-1]
    }
}

function Get-SamAccountNameCandidatesFromFullName {
    <#
    .SYNOPSIS
        Gera candidatos sempre no formato primeiro.ultimo (2 partes, sem de/da/dos).
        Ex.: Thiago Mateus Mendes dos Santos -> thiago.santos, thiago.mateus, thiago.mendes
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$FullName
    )

    $tokens = Get-MeaningfulNameTokensFromText -Text $FullName
    if (@($tokens).Count -lt 2) { throw 'Nome incompleto.' }

    $first = $tokens[0].ToLower()
    $candidates = @(
        '{0}.{1}' -f $first, $tokens[-1].ToLower()
    )

    for ($i = 1; $i -lt (@($tokens).Count - 1); $i++) {
        $candidates += '{0}.{1}' -f $first, $tokens[$i].ToLower()
    }

    return @($candidates | Select-Object -Unique)
}

function Get-LoginSuggestionsFromFullName {
    <#
    .SYNOPSIS
        Lista candidatos de login com status no AD (estilo sugestoes Gmail/Meta).
    #>
    param(
        [Parameter(Mandatory = $true)][string]$FullName,
        [switch]$SkipADCheck
    )

    $candidates = Get-SamAccountNameCandidatesFromFullName -FullName $FullName
    $results = @()

    foreach ($candidate in $candidates) {
        if ($SkipADCheck) {
            $results += [pscustomobject]@{
                Login               = $candidate
                Available           = $true
                ExistingDisplayName = $null
                Label               = ('{0} - {1}' -f $candidate, 'disponivel')
            }
            continue
        }

        $check = Test-ADSamAccountNameExists -SamAccountName $candidate
        if ($check.Exists) {
            $results += [pscustomobject]@{
                Login               = $candidate
                Available           = $false
                ExistingDisplayName = $check.DisplayName
                Label               = ('{0} - ocupado ({1})' -f $candidate, $check.DisplayName)
            }
        }
        else {
            $results += [pscustomobject]@{
                Login               = $candidate
                Available           = $true
                ExistingDisplayName = $null
                Label               = ('{0} - {1}' -f $candidate, 'disponivel')
            }
        }
    }

    return @($results)
}

function Get-AvailableSamAccountNameFromFullName {
    <#
    .SYNOPSIS
        Escolhe o primeiro login disponivel no AD entre os candidatos (sem sufixo numerico).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$FullName,

        [switch]$SkipADCheck
    )

    $candidates = Get-SamAccountNameCandidatesFromFullName -FullName $FullName

    if ($SkipADCheck) {
        return $candidates[0]
    }

    Import-ADModuleRequired

    foreach ($candidate in $candidates) {
        $check = Test-ADSamAccountNameExists -SamAccountName $candidate
        if (-not $check.Exists) {
            return $candidate
        }
    }

    throw "Nenhum login disponivel para '$FullName'. Candidatos ocupados: $($candidates -join ', ')"
}

function Get-SamAccountNameFromGivenAndSurnameFields {
    <#
    .SYNOPSIS
        G).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$GivenName,

        [Parameter(Mandatory = $true)]
        [string]$Surname
    )

    $givenParts = @($GivenName.Trim() -split '\s+' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $surParts = @($Surname.Trim() -split '\s+' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })

    if (@($givenParts).Count -lt 1 -or @($surParts).Count -lt 1) {
        return ''
    }

    $first = $givenParts[0].ToLower()

    $surToken = $surParts[0]
    if ((Test-IsPortugueseNameParticle -Token $surToken) -and @($surParts).Count -gt 1) {
        $surToken = $surParts[1]
    }
    $surFirst = $surToken.ToLower()

    $login = '{0}.{1}' -f $first, $surFirst
    $login = ($login -replace '\s+', '').Trim().ToLower()
    if ($login -match '[^\w\.\-]') {
        $login = ($login -replace '[^\w\.\-]', '')
    }

    return $login
}

function Get-SuggestedLoginFromPersonName {
    <#
    .SYNOPSIS
        Sugere login nome.primeira_palavra_do_sobrenome; verifica disponibilidade no AD em edicao.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$GivenName,

        [Parameter(Mandatory = $true)]
        [string]$Surname,

        [string]$CurrentSamAccountName = ''
    )

    $given = $GivenName.Trim()
    $sur = $Surname.Trim()
    if ([string]::IsNullOrWhiteSpace($given) -or [string]::IsNullOrWhiteSpace($sur)) {
        return ''
    }

    $primary = Get-SamAccountNameFromGivenAndSurnameFields -GivenName $given -Surname $sur
    if ([string]::IsNullOrWhiteSpace($primary)) {
        return ''
    }

    $fullName = ('{0} {1}' -f $given, $sur).Trim()
    $candidates = @($primary)
    try {
        $candidates += @(Get-SamAccountNameCandidatesFromFullName -FullName $fullName)
    }
    catch { }
    $candidates = @($candidates | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)

    $current = if ($CurrentSamAccountName) { $CurrentSamAccountName.Trim().ToLower() } else { '' }

    Import-ADModuleRequired

    foreach ($candidate in $candidates) {
        $check = Test-ADSamAccountNameExists -SamAccountName $candidate
        if (-not $check.Exists) {
            return $candidate
        }
        if ($current -and $candidate -eq $current) {
            return $candidate
        }
    }

    return $primary
}

function Get-SuggestedPasswordFromFullName {
    <#
    .SYNOPSIS
        Sugere senha: 1a letra nome + 1a letra ultimo sobrenome significativo + @ano (ex.: TS@2026).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$FullName,

        [string]$PasswordSuffix
    )

    if ([string]::IsNullOrWhiteSpace($PasswordSuffix)) {
        $PasswordSuffix = Get-PasswordSuffixFromSettings
    }

    $tokens = Get-MeaningfulNameTokensFromText -Text $FullName
    if (@($tokens).Count -lt 2) {
        throw 'Nome incompleto para gerar senha (informe primeiro e ultimo nome).'
    }

    $initial1 = $tokens[0].Substring(0, 1).ToUpper()
    $initial2 = $tokens[-1].Substring(0, 1).ToUpper()
    return '{0}{1}{2}' -f $initial1, $initial2, $PasswordSuffix
}

function Get-SettingsOptionalKey {
    <#
    .SYNOPSIS
        Le chave opcional de Settings.psd1 sem erro sob Set-StrictMode (propriedade inexistente).
    #>
    param(
        [hashtable]$Settings,
        [Parameter(Mandatory = $true)]
        [string]$Key
    )

    if (-not $Settings) { return $null }
    if (-not $Settings.ContainsKey($Key)) { return $null }
    return $Settings[$Key]
}

function Get-PortalProjectDataFolder {
    <#
    .SYNOPSIS
        Retorna a pasta data\ do projeto e cria se ainda nao existir (ex.: primeiro uso no G:).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )

    $dataFolder = Join-Path $ProjectRoot 'data'
    if (-not (Test-Path -LiteralPath $dataFolder)) {
        New-Item -ItemType Directory -Path $dataFolder -Force | Out-Null
    }

    return $dataFolder
}

function Resolve-ADArgusOuSegmentName {
    <#
    .SYNOPSIS
        Converte nome de pasta exibido na interface (sem acento) para o nome real da OU no AD.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$FolderName,

        [hashtable]$Settings = $null
    )

    $key = $FolderName.Trim()
    $nomeMap = Get-SettingsOptionalKey -Settings $Settings -Key 'PastaOuNomesAd'
    if ($nomeMap -and $nomeMap.ContainsKey($key)) {
        return [string]$nomeMap[$key]
    }

    # Mapeamento interno: evita acentos no psd1 e problemas de encoding na interface.
    $builtin = @{
        'Supervisao' = "Supervis$([char]0x00E3)o"
        'Rodoviaria' = "Rodov$([char]0x00E1)ria"
    }
    if ($builtin.ContainsKey($key)) {
        return $builtin[$key]
    }

    return $key
}

function Get-ADOrganizationalUnitForSecurityGroup {
    <#
    .SYNOPSIS
        Resolve o Distinguished Name da OU de destino conforme o grupo SG.ARGUS selecionado.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SecurityGroup,

        [string]$SettingsPath
    )

    if ([string]::IsNullOrWhiteSpace($SettingsPath)) {
        $projectRoot = Split-Path $PSScriptRoot -Parent
        $SettingsPath = Join-Path $projectRoot 'config\Settings.psd1'
    }

    if (-not (Test-Path -LiteralPath $SettingsPath)) {
        throw "Arquivo de configuracao nao encontrado: $SettingsPath"
    }

    $settings = Import-PowerShellDataFile -Path $SettingsPath
    $defaultOU = [string](Get-SettingsOptionalKey -Settings $settings -Key 'DefaultOU')
    $groupKey = $SecurityGroup.Trim()

    if ([string]::IsNullOrWhiteSpace($groupKey)) {
        return $defaultOU
    }

    $map = Get-SettingsOptionalKey -Settings $settings -Key 'GrupoParaPastaOu'
    if ($map -and $map.ContainsKey($groupKey)) {
        $pasta = Resolve-ADArgusOuSegmentName -FolderName ([string]$map[$groupKey]) -Settings $settings
        $ouParent = Get-SettingsOptionalKey -Settings $settings -Key 'OuArgusParent'
        $parent = if ($ouParent) {
            [string]$ouParent
        }
        else {
            'OU=Argus,OU=_Usuarios,DC=lacerdapar,DC=intranet'
        }
        return "OU=$pasta,$parent"
    }

    return $defaultOU
}

function Get-ADArgusOuFolderOptions {
    <#
    .SYNOPSIS
        Lista nomes de pastas OU disponiveis em _Usuarios\Argus\ para selecao na interface.
    #>
    param([string]$SettingsPath)

    if ([string]::IsNullOrWhiteSpace($SettingsPath)) {
        $projectRoot = Split-Path $PSScriptRoot -Parent
        $SettingsPath = Join-Path $projectRoot 'config\Settings.psd1'
    }

    $settings = Import-PowerShellDataFile -Path $SettingsPath

    $pastas = Get-SettingsOptionalKey -Settings $settings -Key 'PastasOuArgus'
    if ($pastas) {
        return @($pastas | ForEach-Object { [string]$_ } | Sort-Object -Unique)
    }

    $fromMap = @()
    $grupoMap = Get-SettingsOptionalKey -Settings $settings -Key 'GrupoParaPastaOu'
    if ($grupoMap) {
        $fromMap = @($grupoMap.Values | ForEach-Object { [string]$_ })
    }

    return @($fromMap + 'ARGUS' | Sort-Object -Unique)
}

function Get-ADArgusOuFolderForSecurityGroup {
    <#
    .SYNOPSIS
        Retorna o nome da pasta OU sugerida para um grupo SG.ARGUS (nome exibido na interface).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SecurityGroup,

        [string]$SettingsPath
    )

    if ([string]::IsNullOrWhiteSpace($SettingsPath)) {
        $projectRoot = Split-Path $PSScriptRoot -Parent
        $SettingsPath = Join-Path $projectRoot 'config\Settings.psd1'
    }

    if (Test-Path -LiteralPath $SettingsPath) {
        $settings = Import-PowerShellDataFile -Path $SettingsPath
        $groupKey = $SecurityGroup.Trim()
        $map = Get-SettingsOptionalKey -Settings $settings -Key 'GrupoParaPastaOu'
        if ($map -and $map.ContainsKey($groupKey)) {
            return [string]$map[$groupKey]
        }
    }

    $fullOu = Get-ADOrganizationalUnitForSecurityGroup -SecurityGroup $SecurityGroup -SettingsPath $SettingsPath

    if ($fullOu -match '(?i)^OU=([^,]+),') {
        return $Matches[1]
    }

    return 'ARGUS'
}

function Get-ADOrganizationalUnitFromFolderName {
    <#
    .SYNOPSIS
        Monta o Distinguished Name completo da OU a partir do nome da pasta em Argus.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$FolderName,

        [string]$SettingsPath
    )

    if ([string]::IsNullOrWhiteSpace($SettingsPath)) {
        $projectRoot = Split-Path $PSScriptRoot -Parent
        $SettingsPath = Join-Path $projectRoot 'config\Settings.psd1'
    }

    $settings = Import-PowerShellDataFile -Path $SettingsPath
    $pasta = Resolve-ADArgusOuSegmentName -FolderName $FolderName -Settings $settings
    $ouParent = Get-SettingsOptionalKey -Settings $settings -Key 'OuArgusParent'
    $parent = if ($ouParent) {
        [string]$ouParent
    }
    else {
        'OU=Argus,OU=_Usuarios,DC=lacerdapar,DC=intranet'
    }

    return "OU=$pasta,$parent"
}

function Get-ADUserOrganizationalUnitPath {
    <#
    .SYNOPSIS
        Extrai o caminho OU a partir do DistinguishedName do usuario.
    #>
    param([Parameter(Mandatory = $true)][string]$DistinguishedName)

    if ($DistinguishedName -match '(?i)(OU=.+)$') {
        return $Matches[1]
    }

    return $DistinguishedName
}

function Get-ADUserDetailsByLogin {
    <#
    .SYNOPSIS
        Retorna dados do usuario no AD para consulta/localizacao no portal.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SamAccountName
    )

    Import-ADModuleRequired
    $adParams = Get-PortalAdCredentialSplat

    $user = Get-ADUser -Identity $SamAccountName -Properties `
        DisplayName, GivenName, Surname, Enabled, EmailAddress, UserPrincipalName, Department, Title, `
        DistinguishedName, Created, LastLogonDate, Description, LockedOut -ErrorAction Stop @adParams

    $groups = @(Get-ADUserGroupNames -SamAccountName $SamAccountName)

    return [pscustomobject]@{
        SamAccountName    = $user.SamAccountName
        DisplayName       = $user.DisplayName
        GivenName         = $user.GivenName
        Surname           = $user.Surname
        Enabled           = $user.Enabled
        LockedOut         = [bool]$user.LockedOut
        UserPrincipalName = $user.UserPrincipalName
        EmailAddress      = $user.EmailAddress
        Department     = $user.Department
        Title          = $user.Title
        Description    = $user.Description
        OrganizationalUnit = (Get-ADUserOrganizationalUnitPath -DistinguishedName $user.DistinguishedName)
        Created        = $user.Created
        LastLogonDate  = $user.LastLogonDate
        Groups         = $groups
    }
}

function Update-ADUserSecurityGroup {
    <#
    .SYNOPSIS
        Troca cargo/permissao: remove grupo antigo e adiciona o novo (se ainda nao for membro).
    #>
    param(
        [Parameter(Mandatory = $true)][string]$SamAccountName,
        [Parameter(Mandatory = $true)][string]$OldGroupName,
        [Parameter(Mandatory = $true)][string]$NewGroupName
    )

    if ($OldGroupName -eq $NewGroupName) {
        throw 'Cargo de origem e destino sao iguais.'
    }

    Import-ADModuleRequired

    $currentGroups = @(Get-ADUserGroupNames -SamAccountName $SamAccountName)
    if ($currentGroups -notcontains $OldGroupName) {
        throw "Usuario '$SamAccountName' nao pertence ao grupo '$OldGroupName'."
    }

    Remove-ADUserFromSecurityGroup -SamAccountName $SamAccountName -GroupName $OldGroupName

    if ($currentGroups -notcontains $NewGroupName) {
        Add-ADUserToSecurityGroup -SamAccountName $SamAccountName -GroupName $NewGroupName
    }
}

function Update-ADUserDisplayNameByLogin {
    <#
    .SYNOPSIS
        Atualiza DisplayName, GivenName e Surname de usuario existente no AD (login nao muda).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SamAccountName,

        [string]$NewFullName,
        [string]$GivenName,
        [string]$Surname,
        [string]$DisplayName
    )

    Import-ADModuleRequired
    $adParams = Get-PortalAdCredentialSplat

    $useFields = $PSBoundParameters.ContainsKey('GivenName') `
        -or $PSBoundParameters.ContainsKey('Surname') `
        -or $PSBoundParameters.ContainsKey('DisplayName')

    if ($useFields) {
        $given = if ($GivenName) { $GivenName.Trim() } else { '' }
        $sur = if ($Surname) { $Surname.Trim() } else { '' }
        $display = if ($DisplayName) { $DisplayName.Trim() } else { '' }

        if ([string]::IsNullOrWhiteSpace($given)) {
            throw 'Informe o nome (primeiro nome).'
        }
        if ([string]::IsNullOrWhiteSpace($sur)) {
            throw 'Informe o sobrenome.'
        }
        if ([string]::IsNullOrWhiteSpace($display)) {
            $display = ('{0} {1}' -f $given, $sur).Trim()
        }

        Set-ADUser -Identity $SamAccountName `
            -DisplayName $display `
            -GivenName $given `
            -Surname $sur `
            -ErrorAction Stop @adParams

        return [pscustomobject]@{
            SamAccountName = $SamAccountName
            DisplayName    = $display
            GivenName      = $given
            Surname        = $sur
        }
    }

    $trimmedName = $NewFullName.Trim()
    if ([string]::IsNullOrWhiteSpace($trimmedName)) {
        throw 'Informe o novo nome completo.'
    }

    $parsed = Get-ParsedPersonNameFromFullName -FullName $trimmedName
    $displayName = ('{0} {1}' -f $parsed.PrimeiroNome, $parsed.Sobrenome).Trim()

    Set-ADUser -Identity $SamAccountName `
        -DisplayName $displayName `
        -GivenName $parsed.PrimeiroNome `
        -Surname $parsed.Sobrenome `
        -ErrorAction Stop @adParams

    return [pscustomobject]@{
        SamAccountName = $SamAccountName
        DisplayName    = $displayName
        GivenName      = $parsed.PrimeiroNome
        Surname        = $parsed.Sobrenome
    }
}

function Remove-ADUserAccountByLogin {
    <#
    .SYNOPSIS
        Exclui permanentemente o usuario do Active Directory pelo login.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SamAccountName
    )

    Import-ADModuleRequired
    $adParams = Get-PortalAdCredentialSplat
    Remove-ADUser -Identity $SamAccountName -Confirm:$false -ErrorAction Stop @adParams
}

function Resolve-GruposOpConfigPath {
    <#
    .SYNOPSIS
        Localiza config\Grupos-OP.psd1 (preferencial) ou o legado Grupos-RH.psd1.
    #>
    param(
        [string]$ExplicitPath,
        [string]$ProjectRoot
    )

    if ($ExplicitPath -and (Test-Path -LiteralPath $ExplicitPath)) {
        return $ExplicitPath
    }

    if (-not $ProjectRoot) {
        $ProjectRoot = Split-Path -Parent $PSScriptRoot
    }

    $opPath = Join-Path $ProjectRoot 'config\Grupos-OP.psd1'
    if (Test-Path -LiteralPath $opPath) {
        return $opPath
    }

    # Compatibilidade temporaria com instalacoes antigas ainda sem republicar.
    $legacyPath = Join-Path $ProjectRoot 'config\Grupos-RH.psd1'
    if (Test-Path -LiteralPath $legacyPath) {
        return $legacyPath
    }

    return $opPath
}

function Get-ADArgusSecurityGroups {
    <#
    .SYNOPSIS
        Lista grupos para Criar Usuario / Gerenciar Permissao:
        SG.ARGUS* no AD + GruposExtrasPortal (ex.: SG.FS.*, SG.BRASILIA.*).
        Exclui GruposBloqueadosNoPortal de config\Grupos-OP.psd1.
        Por padrao oculta SG.ARGUS.ADMIN; use -IncludeAdmin para libera-lo
        (somente Gerenciar Permissao no portal).
    #>
    param(
        [string]$FilterPrefix = 'SG.ARGUS',
        [string]$GruposOpConfigPath,
        # Quando true, inclui SG.ARGUS.ADMIN na lista (uso exclusivo do portal Gerenciar Permissao).
        [switch]$IncludeAdmin
    )

    Import-ADModuleRequired
    $adParams = Get-PortalAdCredentialSplat

    $groups = @(
        Get-ADGroup -Filter "Name -like '$FilterPrefix*'" -Properties Name @adParams |
            Select-Object -ExpandProperty Name
    )

    $blocked = @()
    $extras = @()
    $configPath = Resolve-GruposOpConfigPath -ExplicitPath $GruposOpConfigPath
    if (Test-Path -LiteralPath $configPath) {
        $gruposOp = Import-PowerShellDataFile -Path $configPath
        if ($gruposOp.GruposBloqueadosNoPortal) {
            $blocked = @($gruposOp.GruposBloqueadosNoPortal)
        }
        elseif ($gruposOp.GruposBloqueadosNoForms) {
            # Chave antiga (legado); mantida so para instalacoes ainda nao atualizadas.
            $blocked = @($gruposOp.GruposBloqueadosNoForms)
        }
        if ($gruposOp.GruposExtrasPortal) {
            $extras = @($gruposOp.GruposExtrasPortal)
        }
    }

    foreach ($extraName in $extras) {
        if ([string]::IsNullOrWhiteSpace($extraName)) { continue }
        if ($groups -contains $extraName) { continue }

        try {
            $found = Get-ADGroup -Filter "Name -eq '$extraName'" -Properties Name @adParams |
                Select-Object -ExpandProperty Name -First 1
            if ($found) {
                $groups += $found
            }
        }
        catch {
            # Grupo extra ausente no AD: ignora e segue com os demais.
        }
    }

    # ADMIN fica oculto por padrao (Criar Usuario e demais telas).
    # Com -IncludeAdmin (Gerenciar Permissao), remove o bloqueio mesmo se estiver em GruposBloqueadosNoPortal.
    if ($IncludeAdmin) {
        $blocked = @($blocked | Where-Object { $_ -ne 'SG.ARGUS.ADMIN' })
    }
    else {
        $blocked += 'SG.ARGUS.ADMIN'
    }
    $blocked = @($blocked | Select-Object -Unique)

    return @($groups | Where-Object { $_ -notin $blocked } | Sort-Object -Unique)
}

function Get-ADUserGroupNames {
    <#
    .SYNOPSIS
        Retorna nomes dos grupos de seguranca de um usuario (exceto Domain Users).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SamAccountName
    )

    Import-ADModuleRequired
    $adParams = Get-PortalAdCredentialSplat
    $membership = Get-ADPrincipalGroupMembership -Identity $SamAccountName -ErrorAction Stop @adParams

    return @($membership | Where-Object { $_.SamAccountName -ne 'Domain Users' } |
        Select-Object -ExpandProperty Name -Unique | Sort-Object)
}

function Add-ADUserToSecurityGroup {
    <#
    .SYNOPSIS
        Adiciona usuario a um grupo de seguranca no AD.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$SamAccountName,
        [Parameter(Mandatory = $true)][string]$GroupName
    )

    Import-ADModuleRequired
    $adParams = Get-PortalAdCredentialSplat

    try {
        Add-ADGroupMember -Identity $GroupName -Members $SamAccountName -ErrorAction Stop @adParams
    }
    catch {
        $group = Get-ADGroup -Filter "Name -eq '$GroupName'" -ErrorAction Stop @adParams
        Add-ADGroupMember -Identity $group.DistinguishedName -Members $SamAccountName -ErrorAction Stop @adParams
    }
}

function Remove-ADUserFromSecurityGroup {
    <#
    .SYNOPSIS
        Remove usuario de um grupo de seguranca no AD.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$SamAccountName,
        [Parameter(Mandatory = $true)][string]$GroupName
    )

    Import-ADModuleRequired
    $adParams = Get-PortalAdCredentialSplat
    Remove-ADGroupMember -Identity $GroupName -Members $SamAccountName -Confirm:$false -ErrorAction Stop @adParams
}

function Unlock-ADUserAccountByLogin {
    <#
    .SYNOPSIS
        Desbloqueia conta de usuario bloqueada no AD (equivalente a "Desbloquear conta" no ADUC).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SamAccountName
    )

    Import-ADModuleRequired
    $adParams = Get-PortalAdCredentialSplat
    Unlock-ADAccount -Identity $SamAccountName -ErrorAction Stop @adParams
}

function Enable-ADUserAccountByLogin {
    <#
    .SYNOPSIS
        Habilita conta desabilitada no AD (equivalente a desmarcar "Conta desabilitada" no ADUC).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SamAccountName
    )

    Import-ADModuleRequired
    $adParams = Get-PortalAdCredentialSplat
    Enable-ADAccount -Identity $SamAccountName -ErrorAction Stop @adParams
}

function Update-ADUserSamAccountNameByLogin {
    <#
    .SYNOPSIS
        Renomeia o login (sAMAccountName) e atualiza UPN quando configurado em Settings.psd1.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SamAccountName,

        [Parameter(Mandatory = $true)]
        [string]$NewSamAccountName,

        [string]$UpnSuffix = ''
    )

    Import-ADModuleRequired
    $adParams = Get-PortalAdCredentialSplat

    $newLogin = ($NewSamAccountName -replace '\s+', '').Trim().ToLower()
    if ([string]::IsNullOrWhiteSpace($newLogin)) {
        throw 'Informe o novo login.'
    }
    if ($newLogin -match '[^\w\.\-]') {
        throw 'Login invalido. Use apenas letras, numeros, ponto e hifen.'
    }
    if ($newLogin -eq $SamAccountName) {
        return [pscustomobject]@{
            OldSamAccountName = $SamAccountName
            NewSamAccountName = $SamAccountName
        }
    }

    $check = Test-ADSamAccountNameExists -SamAccountName $newLogin
    if ($check.Exists) {
        throw "Login '$newLogin' ja existe no AD (usuario: $($check.DisplayName))."
    }

    Set-ADUser -Identity $SamAccountName -SamAccountName $newLogin -ErrorAction Stop @adParams

    if (-not [string]::IsNullOrWhiteSpace($UpnSuffix)) {
        $suffix = if ($UpnSuffix.StartsWith('@')) { $UpnSuffix } else { "@$UpnSuffix" }
        $upn = '{0}{1}' -f $newLogin, $suffix
        Set-ADUser -Identity $newLogin -UserPrincipalName $upn -EmailAddress $upn -ErrorAction Stop @adParams
    }

    return [pscustomobject]@{
        OldSamAccountName = $SamAccountName
        NewSamAccountName = $newLogin
    }
}

function Set-ADUserPasswordPolicyFlags {
    <#
    .SYNOPSIS
        Define ChangePasswordAtLogon e PasswordNeverExpires no AD (mutuamente exclusivos).
    #>
    param(
        [Parameter(Mandatory = $true)][string]$SamAccountName,
        [bool]$ChangePasswordAtLogon = $false,
        [bool]$PasswordNeverExpires = $true
    )

    Import-ADModuleRequired
    $adParams = Get-PortalAdCredentialSplat

    # O AD nao permite exigir troca no proximo logon quando a senha nunca expira.
    $effectiveChangeAtLogon = $ChangePasswordAtLogon -and -not $PasswordNeverExpires

    Set-ADUser -Identity $SamAccountName `
        -PasswordNeverExpires $PasswordNeverExpires `
        -ChangePasswordAtLogon $effectiveChangeAtLogon `
        -ErrorAction Stop @adParams
}

function Set-ADUserAccountPassword {
    <#
    .SYNOPSIS
        Redefine senha de usuario existente; opcionalmente habilita, desbloqueia e aplica flags de politica de senha.
    .DESCRIPTION
        1) Define a nova senha (Reset).
        2) Se EnableAccount: Enable-ADAccount (remove "Conta desabilitada").
        3) Se UnlockAccount: Unlock-ADAccount.
        4) Aplica PasswordNeverExpires / ChangePasswordAtLogon.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$SamAccountName,
        [Parameter(Mandatory = $true)][string]$NewPassword,
        [bool]$ChangePasswordAtLogon = $false,
        [bool]$UnlockAccount = $false,
        [bool]$EnableAccount = $false,
        [bool]$PasswordNeverExpires = $true
    )

    Import-ADModuleRequired
    $adParams = Get-PortalAdCredentialSplat
    $secure = ConvertTo-SecureString $NewPassword -AsPlainText -Force
    Set-ADAccountPassword -Identity $SamAccountName -NewPassword $secure -Reset -ErrorAction Stop @adParams

    # Habilita a conta no AD (equivalente a desmarcar "Conta desabilitada").
    if ($EnableAccount) {
        Enable-ADAccount -Identity $SamAccountName -ErrorAction Stop @adParams
    }

    if ($UnlockAccount) {
        Unlock-ADAccount -Identity $SamAccountName -ErrorAction Stop @adParams
    }

    Set-ADUserPasswordPolicyFlags -SamAccountName $SamAccountName `
        -ChangePasswordAtLogon $ChangePasswordAtLogon `
        -PasswordNeverExpires $PasswordNeverExpires
}

function Get-ScriptExitCode {
    <#
    .SYNOPSIS
        Le $LASTEXITCODE com seguranca (StrictMode: variavel pode nao existir apos script interno).
    #>
    if (Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction SilentlyContinue) {
        return [int]$global:LASTEXITCODE
    }
    return 0
}

function Get-LastProvisionErrorForUser {
    <#
    .SYNOPSIS
        Busca ultima linha de erro do log de provisionamento para o login informado.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [string]$SamAccountName
    )

    $logCandidates = [System.Collections.Generic.List[string]]::new()
    $logCandidates.Add((Join-Path $ProjectRoot ('logs\provisionamento-{0}.log' -f (Get-Date -Format 'yyyyMMdd'))))

    $settingsPath = Join-Path $ProjectRoot 'config\Settings.psd1'
    if (Test-Path -LiteralPath $settingsPath) {
        $cfg = Import-PowerShellDataFile -Path $settingsPath
        if ($cfg.LogFolder) {
            $logCandidates.Add((Join-Path ([string]$cfg.LogFolder) ('provisionamento-{0}.log' -f (Get-Date -Format 'yyyyMMdd'))))
        }
    }

    foreach ($logFile in ($logCandidates | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $logFile)) {
            continue
        }

        $line = Get-Content -LiteralPath $logFile -Encoding UTF8 |
            Where-Object { $_ -match '\[ERROR\]' -and $_ -match [regex]::Escape($SamAccountName) } |
            Select-Object -Last 1

        if ($line) {
            return [string]$line
        }
    }

    return ''
}

function Format-AccessOperationResult {
    <#
    .SYNOPSIS
        Formata texto de retorno ao solicitante (nome, login, senha, permissoes, status).
        Quando SamAccountName e informado, consulta grupos reais no AD se Permissoes estiver vazio.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Status,
        [string]$Nome,
        [string]$Login,
        [string]$Senha,
        [string[]]$Permissoes,
        [string]$SamAccountName = '',
        [string]$MensagemErro = ''
    )

    $cleanPerms = @($Permissoes | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })

    $loginForAd = if (-not [string]::IsNullOrWhiteSpace($SamAccountName)) {
        $SamAccountName.Trim()
    }
    elseif (-not [string]::IsNullOrWhiteSpace($Login)) {
        $Login.Trim()
    }
    else {
        ''
    }

    if ($loginForAd) {
        try {
            $adPerms = @(Get-ADUserGroupNames -SamAccountName $loginForAd)
            if (@($adPerms).Count -gt 0) {
                $cleanPerms = $adPerms
            }
        }
        catch {
            # Mantem permissoes informadas manualmente se consulta AD falhar.
        }
    }

    $permText = if (@($cleanPerms).Count -gt 0) { $cleanPerms -join ', ' } else { '(nenhuma)' }

    $lines = @(
        '--- Resultado da solicitacao ---'
        "Status: $Status"
        "Nome: $Nome"
        "Login: $Login"
        "Senha: $Senha"
        "Permissoes: $permText"
    )

    if ($MensagemErro) {
        $lines += "Erro: $MensagemErro"
    }

    return ($lines -join [Environment]::NewLine)
}
