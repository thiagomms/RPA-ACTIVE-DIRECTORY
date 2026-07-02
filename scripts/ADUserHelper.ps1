# Funções compartilhadas: consulta AD, login disponível, senha sugerida e grupos ARGUS.

function Import-ADModuleRequired {
    <#
    .SYNOPSIS
        Carrega o módulo ActiveDirectory (RSAT) ou lança erro claro.
    #>
    if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
        throw 'Módulo ActiveDirectory não encontrado. Instale RSAT: Ferramentas Active Directory.'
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
        Verifica se login (sAMAccountName) já existe no AD — equivalente a "Pesquisar no Diretório Inteiro".
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SamAccountName
    )

    Import-ADModuleRequired
    $user = Get-ADUser -Filter "SamAccountName -eq '$SamAccountName'" -Properties DisplayName, Enabled -ErrorAction SilentlyContinue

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
            -Properties DisplayName, SamAccountName, Enabled -ErrorAction SilentlyContinue)

        foreach ($user in $users) {
            if (Test-ADPersonNamesMatch -NameA $trimmed -NameB $user.DisplayName) {
                $found[$user.SamAccountName] = $user
            }
        }
    }

    if ($found.Count -eq 0) {
        $escapedFirst = Escape-LdapFilterValue -Value $parsed.PrimeiroNome
        $candidates = @(Get-ADUser -Filter "GivenName -eq '$escapedFirst'" `
            -Properties DisplayName, SamAccountName, Enabled -ErrorAction SilentlyContinue)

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
                Enabled        = $_.Enabled
            }
        })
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

# Funções compartilhadas: consulta AD, login disponível, senha sugerida e grupos ARGUS.

# Partículas ignoradas ao montar login/sobrenome significativo (de, da, dos, etc.)
$Script:PortugueseNameParticles = @('de', 'da', 'do', 'dos', 'das', 'e')

function Test-IsPortugueseNameParticle {
    <#
    .SYNOPSIS
        Indica se o token é preposição/conjunção (não entra no login).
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
        Lista candidatos de login com status no AD (estilo sugestões Gmail/Meta).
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
        Escolhe o primeiro login disponível no AD entre os candidatos (sem sufixo numérico).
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

    throw "Nenhum login disponível para '$FullName'. Candidatos ocupados: $($candidates -join ', ')"
}

function Get-SuggestedPasswordFromFullName {
    <#
    .SYNOPSIS
        Sugere senha: 1ª letra nome + 1ª letra último sobrenome significativo + @ano (ex.: TS@2026).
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
        throw 'Nome incompleto para gerar senha (informe primeiro e último nome).'
    }

    $initial1 = $tokens[0].Substring(0, 1).ToUpper()
    $initial2 = $tokens[-1].Substring(0, 1).ToUpper()
    return '{0}{1}{2}' -f $initial1, $initial2, $PasswordSuffix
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
    $defaultOU = [string]$settings.DefaultOU
    $groupKey = $SecurityGroup.Trim()

    if ([string]::IsNullOrWhiteSpace($groupKey)) {
        return $defaultOU
    }

    $map = $settings.GrupoParaPastaOu
    if ($map -and $map.ContainsKey($groupKey)) {
        $pasta = [string]$map[$groupKey]
        $parent = if ($settings.OuArgusParent) {
            [string]$settings.OuArgusParent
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

    if ($settings.PastasOuArgus) {
        return @($settings.PastasOuArgus | ForEach-Object { [string]$_ } | Sort-Object -Unique)
    }

    $fromMap = @()
    if ($settings.GrupoParaPastaOu) {
        $fromMap = @($settings.GrupoParaPastaOu.Values | ForEach-Object { [string]$_ })
    }

    return @($fromMap + 'ARGUS' | Sort-Object -Unique)
}

function Get-ADArgusOuFolderForSecurityGroup {
    <#
    .SYNOPSIS
        Retorna o nome da pasta OU sugerida para um grupo SG.ARGUS.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SecurityGroup,

        [string]$SettingsPath
    )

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
    $pasta = $FolderName.Trim()
    $parent = if ($settings.OuArgusParent) {
        [string]$settings.OuArgusParent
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

    $user = Get-ADUser -Identity $SamAccountName -Properties `
        DisplayName, Enabled, EmailAddress, Department, Title, `
        DistinguishedName, Created, LastLogonDate, Description, LockedOut -ErrorAction Stop

    $groups = @(Get-ADUserGroupNames -SamAccountName $SamAccountName)

    return [pscustomobject]@{
        SamAccountName = $user.SamAccountName
        DisplayName    = $user.DisplayName
        Enabled        = $user.Enabled
        LockedOut      = [bool]$user.LockedOut
        EmailAddress   = $user.EmailAddress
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

        [Parameter(Mandatory = $true)]
        [string]$NewFullName
    )

    Import-ADModuleRequired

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
        -ErrorAction Stop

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
    Remove-ADUser -Identity $SamAccountName -Confirm:$false -ErrorAction Stop
}

function Get-ADArgusSecurityGroups {
    <#
    .SYNOPSIS
        Lista grupos SG.ARGUS* do Active Directory para seleção na interface.
    #>
    param(
        [string]$FilterPrefix = 'SG.ARGUS'
    )

    Import-ADModuleRequired

    $groups = Get-ADGroup -Filter "Name -like '$FilterPrefix*'" -Properties Name |
        Select-Object -ExpandProperty Name |
        Sort-Object

    return @($groups)
}

function Get-ADUserGroupNames {
    <#
    .SYNOPSIS
        Retorna nomes dos grupos de segurança de um usuário (exceto Domain Users).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SamAccountName
    )

    Import-ADModuleRequired
    $membership = Get-ADPrincipalGroupMembership -Identity $SamAccountName -ErrorAction Stop

    return @($membership | Where-Object { $_.SamAccountName -ne 'Domain Users' } |
        Select-Object -ExpandProperty Name -Unique | Sort-Object)
}

function Add-ADUserToSecurityGroup {
    <#
    .SYNOPSIS
        Adiciona usuário a um grupo de segurança no AD.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$SamAccountName,
        [Parameter(Mandatory = $true)][string]$GroupName
    )

    Import-ADModuleRequired

    try {
        Add-ADGroupMember -Identity $GroupName -Members $SamAccountName -ErrorAction Stop
    }
    catch {
        $group = Get-ADGroup -Filter "Name -eq '$GroupName'" -ErrorAction Stop
        Add-ADGroupMember -Identity $group.DistinguishedName -Members $SamAccountName -ErrorAction Stop
    }
}

function Remove-ADUserFromSecurityGroup {
    <#
    .SYNOPSIS
        Remove usuário de um grupo de segurança no AD.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$SamAccountName,
        [Parameter(Mandatory = $true)][string]$GroupName
    )

    Import-ADModuleRequired
    Remove-ADGroupMember -Identity $GroupName -Members $SamAccountName -Confirm:$false -ErrorAction Stop
}

function Set-ADUserAccountPassword {
    <#
    .SYNOPSIS
        Redefine senha de usuário existente, opcionalmente desbloqueia e exige troca no próximo logon.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$SamAccountName,
        [Parameter(Mandatory = $true)][string]$NewPassword,
        [bool]$ChangePasswordAtLogon = $true,
        [bool]$UnlockAccount = $false
    )

    Import-ADModuleRequired
    $secure = ConvertTo-SecureString $NewPassword -AsPlainText -Force
    Set-ADAccountPassword -Identity $SamAccountName -NewPassword $secure -Reset -ErrorAction Stop

    if ($UnlockAccount) {
        Unlock-ADAccount -Identity $SamAccountName -ErrorAction Stop
    }

    # Contas com PasswordNeverExpires não permitem ChangePasswordAtLogon; ignora e mantém senha redefinida.
    if ($ChangePasswordAtLogon) {
        $adUser = Get-ADUser -Identity $SamAccountName -Properties PasswordNeverExpires -ErrorAction Stop
        if ($adUser.PasswordNeverExpires) {
            return
        }
    }

    Set-ADUser -Identity $SamAccountName -ChangePasswordAtLogon $ChangePasswordAtLogon -ErrorAction Stop
}

function Get-ScriptExitCode {
    <#
    .SYNOPSIS
        Lê $LASTEXITCODE com segurança (StrictMode: variável pode não existir após script interno).
    #>
    if (Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction SilentlyContinue) {
        return [int]$global:LASTEXITCODE
    }
    return 0
}

function Get-LastProvisionErrorForUser {
    <#
    .SYNOPSIS
        Busca última linha de erro do log de provisionamento para o login informado.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [string]$SamAccountName
    )

    $logFile = Join-Path $ProjectRoot ('logs\provisionamento-{0}.log' -f (Get-Date -Format 'yyyyMMdd'))
    if (-not (Test-Path -LiteralPath $logFile)) {
        return ''
    }

    $line = Get-Content -LiteralPath $logFile -Encoding UTF8 |
        Where-Object { $_ -match '\[ERROR\]' -and $_ -match [regex]::Escape($SamAccountName) } |
        Select-Object -Last 1

    return [string]$line
}

function Format-AccessOperationResult {
    <#
    .SYNOPSIS
        Formata texto de retorno ao solicitante (nome, login, senha, permissões, status).
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Status,
        [string]$Nome,
        [string]$Login,
        [string]$Senha,
        [string[]]$Permissoes,
        [string]$MensagemErro = ''
    )

    $permText = if ($Permissoes) { $Permissoes -join ', ' } else { '(nenhuma)' }

    $lines = @(
        '--- Resultado da solicitação ---'
        "Status: $Status"
        "Nome: $Nome"
        "Login: $Login"
        "Senha: $Senha"
        "Permissões: $permText"
    )

    if ($MensagemErro) {
        $lines += "Erro: $MensagemErro"
    }

    return ($lines -join [Environment]::NewLine)
}
