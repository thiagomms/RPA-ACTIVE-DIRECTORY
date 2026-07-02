<#
.SYNOPSIS
    Cria usuários internos no Active Directory a partir de um CSV.

.DESCRIPTION
    Gera automaticamente login (primeiro.ultimo) e senha (InicialNome+InicialUltimoSobrenome@2024).
    Atribui grupos via coluna Grupos e/ou cópia do usuário modelo (UsuarioModelo).

.EXAMPLE
    .\New-ADUsersFromCsv.ps1 -CsvPath "..\data\exemplo-usuarios.csv" -DryRun

.EXAMPLE
    .\New-ADUsersFromCsv.ps1 -CsvPath "..\data\exemplo-usuarios.csv"
#>

[CmdletBinding(SupportsShouldProcess = $true)]
param(
    # Caminho do CSV; se omitido, usa data\exemplo-usuarios.csv na raiz do projeto
    [Parameter(Mandatory = $false)]
    [string]$CsvPath,

    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Initialize-ScriptPaths {
    <#
    .SYNOPSIS
        Define ScriptRoot e ProjectRoot quando PSScriptRoot não está disponível.
    #>
    $scriptRoot = $PSScriptRoot

    if ([string]::IsNullOrWhiteSpace($scriptRoot) -and $MyInvocation.MyCommand.Path) {
        $scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
    }

    if ([string]::IsNullOrWhiteSpace($scriptRoot)) {
        throw @"
Não foi possível localizar a pasta do script.
Execute como arquivo, por exemplo:
  cd C:\Users\thiago.mendes\Desktop\RPA-ACTIVE-DIRECTORY\scripts
  .\New-ADUsersFromCsv.ps1 -DryRun
"@
    }

    return [pscustomobject]@{
        ScriptRoot  = $scriptRoot
        ProjectRoot = Split-Path -Parent $scriptRoot
    }
}

$scriptPaths = Initialize-ScriptPaths
$ScriptRootResolved = $scriptPaths.ScriptRoot
$ProjectRoot = $scriptPaths.ProjectRoot
$SettingsPath = Join-Path $ProjectRoot 'config\Settings.psd1'
. (Join-Path $ScriptRootResolved 'ADUserHelper.ps1')

function Write-ProvisionLog {
    <#
    .SYNOPSIS
        Grava mensagens de log no console e em arquivo diário na pasta logs.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('INFO', 'WARN', 'ERROR', 'SUCCESS')]
        [string]$Level,

        [Parameter(Mandatory = $true)]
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

    if ($script:LogFilePath) {
        Add-Content -Path $script:LogFilePath -Value $line -Encoding UTF8
    }
}

function Initialize-ProvisionLog {
    <#
    .SYNOPSIS
        Cria a pasta de logs e define o arquivo de log do dia atual.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$LogFolder
    )

    $logDirectory = Join-Path $ProjectRoot $LogFolder

    if (-not (Test-Path -LiteralPath $logDirectory)) {
        New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
    }

    $fileName = 'provisionamento-{0}.log' -f (Get-Date -Format 'yyyyMMdd')
    $script:LogFilePath = Join-Path $logDirectory $fileName
}

function Get-ProvisionSettings {
    <#
    .SYNOPSIS
        Carrega as configurações do arquivo config\Settings.psd1.
    #>
    if (-not (Test-Path -LiteralPath $SettingsPath)) {
        throw "Arquivo de configuração não encontrado: $SettingsPath"
    }

    return Import-PowerShellDataFile -Path $SettingsPath
}

function Resolve-InputCsvPath {
    <#
    .SYNOPSIS
        Normaliza e valida o caminho do CSV (relativo ou absoluto).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$InputPath
    )

    if ([string]::IsNullOrWhiteSpace($InputPath)) {
        throw 'CsvPath vazio. Ex.: -CsvPath "..\data\exemplo-usuarios.csv"'
    }

    $normalizedPath = $InputPath.Trim().Trim('"').Trim("'")

    $candidatePaths = @(
        $normalizedPath
        (Join-Path (Get-Location).Path $normalizedPath)
        (Join-Path $ScriptRootResolved $normalizedPath)
        (Join-Path $ProjectRoot $normalizedPath)
    ) | Select-Object -Unique

    foreach ($candidate in $candidatePaths) {
        try {
            $fullPath = [System.IO.Path]::GetFullPath($candidate)
        }
        catch {
            continue
        }

        if (Test-Path -LiteralPath $fullPath -PathType Leaf) {
            return $fullPath
        }
    }

    throw "Arquivo CSV não encontrado: $normalizedPath"
}

function Test-ActiveDirectoryModule {
    <#
    .SYNOPSIS
        Verifica se o módulo ActiveDirectory está disponível (RSAT instalado).
    #>
    if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
        throw @"
Módulo ActiveDirectory não encontrado.
Instale o RSAT: Configurações > Aplicativos > Recursos opcionais > Ferramentas RSAT: Active Directory.
"@
    }

    Import-Module ActiveDirectory -ErrorAction Stop
    Write-ProvisionLog -Level 'INFO' -Message 'Módulo ActiveDirectory carregado com sucesso.'
}

function ConvertTo-StringList {
    <#
    .SYNOPSIS
        Garante array de strings com 0, 1 ou N itens (evita erro de .Count no StrictMode).
    #>
    param(
        [AllowNull()]
        $Value
    )

    if ($null -eq $Value) {
        return @()
    }

    if ($Value -is [string]) {
        if ([string]::IsNullOrWhiteSpace($Value)) {
            return @()
        }

        return @($Value)
    }

    return @($Value | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
}

function ConvertTo-TitleCaseName {
    <#
    .SYNOPSIS
        Converte texto para padrão de nome próprio (ex.: Marilene Pereira Evangelista).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Text
    )

    $culture = [System.Globalization.CultureInfo]::GetCultureInfo('pt-BR')
    return $culture.TextInfo.ToTitleCase($Text.Trim().ToLower())
}

function Get-LastNameToken {
    <#
    .SYNOPSIS
        Retorna o último sobrenome significativo, ignorando de/da/dos/das.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Surname
    )

    $tokens = Get-MeaningfulNameTokensFromText -Text $Surname

    if (@($tokens).Count -eq 0) {
        throw 'Sobrenome inválido ou vazio.'
    }

    return $tokens[-1]
}

function Get-SamAccountNameFromNames {
    <#
    .SYNOPSIS
        Gera login no padrão primeiro.ultimo em minúsculas (ex.: marilene.evangelista).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$FirstName,

        [Parameter(Mandatory = $true)]
        [string]$Surname
    )

    $firstToken = ($FirstName.Trim() -split '\s+')[0].ToLower()
    $lastToken = (Get-LastNameToken -Surname $Surname).ToLower()

    return '{0}.{1}' -f $firstToken, $lastToken
}

function Get-DefaultPasswordFromNames {
    <#
    .SYNOPSIS
        Gera senha inicial: 1ª letra do nome + 1ª letra do último sobrenome + sufixo (ex.: MT@2024).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$FirstName,

        [Parameter(Mandatory = $true)]
        [string]$Surname,

        [Parameter(Mandatory = $true)]
        [string]$PasswordSuffix
    )

    $firstInitial = ($FirstName.Trim().Substring(0, 1)).ToUpper()
    $lastInitial = (Get-LastNameToken -Surname $Surname).Substring(0, 1).ToUpper()

    return '{0}{1}{2}' -f $firstInitial, $lastInitial, $PasswordSuffix
}

function Resolve-UserRowIdentity {
    <#
    .SYNOPSIS
        Normaliza nomes, login e senha da linha do CSV (automático ou manual).
    #>
    param(
        [Parameter(Mandatory = $true)]
        $UserRow,

        [Parameter(Mandatory = $true)]
        [string]$PasswordSuffix
    )

    $givenName = ConvertTo-TitleCaseName -Text $UserRow.PrimeiroNome
    $surname = ConvertTo-TitleCaseName -Text $UserRow.Sobrenome

    if ([string]::IsNullOrWhiteSpace($UserRow.NomeCompleto)) {
        $displayName = '{0} {1}' -f $givenName, $surname
    }
    else {
        $displayName = ConvertTo-TitleCaseName -Text $UserRow.NomeCompleto
    }

    if ($UserRow.PSObject.Properties.Name -contains 'SamAccountName' -and -not [string]::IsNullOrWhiteSpace($UserRow.SamAccountName)) {
        $samAccountName = $UserRow.SamAccountName.Trim().ToLower()
    }
    else {
        $helperPath = Join-Path $PSScriptRoot 'ADUserHelper.ps1'
        if (Test-Path -LiteralPath $helperPath) {
            . $helperPath
            try {
                $samAccountName = Get-AvailableSamAccountNameFromFullName -FullName $displayName
            }
            catch {
                $samAccountName = Get-SamAccountNameFromNames -FirstName $givenName -Surname $surname
            }
        }
        else {
            $samAccountName = Get-SamAccountNameFromNames -FirstName $givenName -Surname $surname
        }
    }

    if ($UserRow.PSObject.Properties.Name -contains 'SenhaTemporaria' -and -not [string]::IsNullOrWhiteSpace($UserRow.SenhaTemporaria)) {
        $password = $UserRow.SenhaTemporaria.Trim()
    }
    else {
        $password = Get-DefaultPasswordFromNames -FirstName $givenName -Surname $surname -PasswordSuffix $PasswordSuffix
    }

    return [pscustomobject]@{
        DisplayName    = $displayName
        GivenName      = $givenName
        Surname        = $surname
        SamAccountName = $samAccountName
        Password       = $password
    }
}

function Import-UserQueueFromCsv {
    <#
    .SYNOPSIS
        Lê o CSV de entrada e valida colunas obrigatórias mínimas.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Arquivo CSV não encontrado: $Path"
    }

    $requiredColumns = @('NomeCompleto', 'PrimeiroNome', 'Sobrenome')
    # @() garante array mesmo com 1 linha no CSV (evita erro em .Count)
    $rows = @(Import-Csv -Path $Path -Encoding UTF8)

    if ($rows.Count -eq 0) {
        throw 'O CSV está vazio ou não contém registros.'
    }

    $csvColumns = $rows[0].PSObject.Properties.Name
    foreach ($column in $requiredColumns) {
        if ($column -notin $csvColumns) {
            throw "Coluna obrigatória ausente no CSV: $column"
        }
    }

    Write-ProvisionLog -Level 'INFO' -Message ("CSV carregado: {0} registro(s)." -f $rows.Count)
    return $rows
}

function Get-ExplicitGroupsFromRow {
    <#
    .SYNOPSIS
        Lê grupos fixos da coluna Grupos (separados por vírgula ou ponto e vírgula).
    #>
    param(
        [Parameter(Mandatory = $true)]
        $UserRow
    )

    if ($UserRow.PSObject.Properties.Name -notcontains 'Grupos') {
        return @()
    }

    if ([string]::IsNullOrWhiteSpace($UserRow.Grupos)) {
        return @()
    }

    $splitGroups = @($UserRow.Grupos -split '[;,]')
    $groupList = foreach ($item in $splitGroups) {
        $trimmed = $item.Trim()
        if (-not [string]::IsNullOrWhiteSpace($trimmed)) {
            $trimmed
        }
    }

    return @($groupList | Select-Object -Unique)
}

function Get-CsvRowOptionalValue {
    <#
    .SYNOPSIS
        Lê coluna opcional do CSV sem erro quando ausente (StrictMode).
    #>
    param(
        [Parameter(Mandatory = $true)]$Row,
        [Parameter(Mandatory = $true)][string]$FieldName
    )

    if ($Row.PSObject.Properties.Name -contains $FieldName) {
        return [string]$Row.$FieldName
    }

    return ''
}

function Resolve-TargetOU {
    <#
    .SYNOPSIS
        Define a OU de destino: coluna OU do CSV, pasta conforme grupo SG.ARGUS ou OU padrao.
    #>
    param(
        [string]$CsvOU,
        [Parameter(Mandatory = $true)]
        [string]$DefaultOU,
        [string]$PrimarySecurityGroup = '',
        [string]$SettingsPath = ''
    )

    if (-not [string]::IsNullOrWhiteSpace($CsvOU)) {
        return $CsvOU.Trim()
    }

    if (-not [string]::IsNullOrWhiteSpace($PrimarySecurityGroup)) {
        return Get-ADOrganizationalUnitForSecurityGroup -SecurityGroup $PrimarySecurityGroup -SettingsPath $SettingsPath
    }

    return $DefaultOU
}

function Get-SafeReferenceGroups {
    <#
    .SYNOPSIS
        Obtém grupos do usuário modelo, removendo blacklist e Domain Users.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$ReferenceSamAccountName,

        [Parameter(Mandatory = $true)]
        [string[]]$BlacklistedGroups
    )

    $referenceUser = Get-ADUser -Identity $ReferenceSamAccountName -Properties MemberOf -ErrorAction Stop

    $groups = @(Get-ADPrincipalGroupMembership -Identity $referenceUser |
        Where-Object {
            $_.Name -notin $BlacklistedGroups -and
            $_.SamAccountName -ne 'Domain Users'
        } |
        Select-Object -ExpandProperty Name -Unique)

    Write-ProvisionLog -Level 'INFO' -Message (
        "Usuário modelo '{0}': {1} grupo(s) elegível(is) para cópia." -f $ReferenceSamAccountName, @($groups).Count
    )

    return $groups
}

function Test-NewUserPreconditions {
    <#
    .SYNOPSIS
        Valida login disponível, usuário modelo (se informado) e existência dos grupos fixos.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SamAccountName,

        [string]$ReferenceSamAccountName,
        [string[]]$ExplicitGroups
    )

    $existingUser = Get-ADUser -Filter "SamAccountName -eq '$SamAccountName'" -ErrorAction SilentlyContinue
    if ($existingUser) {
        throw "Usuário '$SamAccountName' já existe no Active Directory."
    }

    if (-not [string]::IsNullOrWhiteSpace($ReferenceSamAccountName)) {
        $referenceUser = Get-ADUser -Filter "SamAccountName -eq '$ReferenceSamAccountName'" -ErrorAction SilentlyContinue
        if (-not $referenceUser) {
            throw "Usuário modelo '$ReferenceSamAccountName' não encontrado no Active Directory."
        }

        if (-not $referenceUser.Enabled) {
            Write-ProvisionLog -Level 'WARN' -Message (
                "Usuário modelo '$ReferenceSamAccountName' está desabilitado. Revise se os acessos ainda são válidos."
            )
        }
    }

    $explicitGroups = ConvertTo-StringList -Value $ExplicitGroups

    foreach ($groupName in $explicitGroups) {
        $group = Get-ADGroup -Filter "Name -eq '$groupName'" -ErrorAction SilentlyContinue
        if (-not $group) {
            throw "Grupo fixo '$groupName' não encontrado no Active Directory."
        }
    }
}

function Resolve-GroupAssignmentPlan {
    <#
    .SYNOPSIS
        Monta lista final de grupos a partir de Grupos (fixos) e/ou UsuarioModelo.
    #>
    param(
        [Parameter(Mandatory = $true)]
        $UserRow,

        [Parameter(Mandatory = $true)]
        [string[]]$BlacklistedGroups
    )

    $explicitGroups = @(Get-ExplicitGroupsFromRow -UserRow $UserRow)
    $referenceSam = $null

    if ($UserRow.PSObject.Properties.Name -contains 'UsuarioModelo' -and -not [string]::IsNullOrWhiteSpace($UserRow.UsuarioModelo)) {
        $referenceSam = $UserRow.UsuarioModelo.Trim()
    }

    if (@($explicitGroups).Count -eq 0 -and [string]::IsNullOrWhiteSpace($referenceSam)) {
        throw 'Informe a coluna Grupos e/ou UsuarioModelo para definir as permissões.'
    }

    $groupNames = @($explicitGroups)

    if (-not [string]::IsNullOrWhiteSpace($referenceSam)) {
        $copiedGroups = Get-SafeReferenceGroups -ReferenceSamAccountName $referenceSam -BlacklistedGroups $BlacklistedGroups
        $groupNames += $copiedGroups
    }

    return @($groupNames | Select-Object -Unique)
}

function New-InternalADUser {
    <#
    .SYNOPSIS
        Cria o objeto de usuário no Active Directory com os atributos normalizados.
    #>
    param(
        [Parameter(Mandatory = $true)]
        $UserRow,

        [Parameter(Mandatory = $true)]
        $Identity,

        [Parameter(Mandatory = $true)]
        [string]$TargetOU,

        [Parameter(Mandatory = $true)]
        [string]$UPNSuffix,

        [Parameter(Mandatory = $true)]
        [bool]$ChangePasswordAtLogon,

        [switch]$DryRun
    )

    $samAccountName = $Identity.SamAccountName
    $upn = '{0}{1}' -f $samAccountName, $UPNSuffix
    $securePassword = ConvertTo-SecureString $Identity.Password -AsPlainText -Force

    $newUserParams = @{
        Name                  = $Identity.DisplayName
        GivenName             = $Identity.GivenName
        Surname               = $Identity.Surname
        SamAccountName        = $samAccountName
        UserPrincipalName     = $upn
        EmailAddress          = $upn
        DisplayName           = $Identity.DisplayName
        Path                  = $TargetOU
        AccountPassword       = $securePassword
        Enabled               = $true
        ChangePasswordAtLogon = $ChangePasswordAtLogon
    }

    if ($UserRow.PSObject.Properties.Name -contains 'Departamento' -and -not [string]::IsNullOrWhiteSpace($UserRow.Departamento)) {
        $newUserParams.Department = $UserRow.Departamento.Trim()
    }

    if ($UserRow.PSObject.Properties.Name -contains 'Cargo' -and -not [string]::IsNullOrWhiteSpace($UserRow.Cargo)) {
        $newUserParams.Title = $UserRow.Cargo.Trim()
    }

    if ($DryRun) {
        Write-ProvisionLog -Level 'INFO' -Message (
            "[DRY-RUN] Criaria '{0}' | login: {1} | senha: {2} | OU: {3} | UPN: {4}" -f `
                $Identity.DisplayName, $samAccountName, $Identity.Password, $TargetOU, $upn
        )
        return $null
    }

    $createdUser = New-ADUser @newUserParams
    Write-ProvisionLog -Level 'SUCCESS' -Message "Usuário '$samAccountName' criado com sucesso."
    return $createdUser
}

function Add-ADUserToGroups {
    <#
    .SYNOPSIS
        Adiciona o usuário aos grupos informados; tenta DN completo se falhar por nome.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SamAccountName,

        [Parameter(Mandatory = $true)]
        [string[]]$GroupNames,

        [switch]$DryRun
    )

    $failedCount = 0
    $GroupNames = @($GroupNames)

    if (@($GroupNames).Count -eq 0) {
        Write-ProvisionLog -Level 'WARN' -Message "Nenhum grupo para atribuir a '$SamAccountName'."
        return 0
    }

    foreach ($groupName in $GroupNames) {
        if ($DryRun) {
            Write-ProvisionLog -Level 'INFO' -Message (
                "[DRY-RUN] Adicionaria '$SamAccountName' ao grupo '$groupName'."
            )
            continue
        }

        try {
            Add-ADGroupMember -Identity $groupName -Members $SamAccountName -ErrorAction Stop
            Write-ProvisionLog -Level 'SUCCESS' -Message "Grupo '$groupName' atribuído a '$SamAccountName'."
        }
        catch {
            try {
                $group = Get-ADGroup -Filter "Name -eq '$groupName'" -ErrorAction Stop
                Add-ADGroupMember -Identity $group.DistinguishedName -Members $SamAccountName -ErrorAction Stop
                Write-ProvisionLog -Level 'SUCCESS' -Message "Grupo '$groupName' atribuído a '$SamAccountName' (via DN)."
            }
            catch {
                $failedCount++
                Write-ProvisionLog -Level 'ERROR' -Message (
                    "Falha ao adicionar '$SamAccountName' ao grupo '$groupName': $($_.Exception.Message)"
                )
            }
        }
    }

    return $failedCount
}

function Invoke-UserProvisioning {
    <#
    .SYNOPSIS
        Orquestra validação, criação de usuário e atribuição de grupos para cada linha do CSV.
    #>
    param(
        [Parameter(Mandatory = $true)]
        $UserRows,

        [Parameter(Mandatory = $true)]
        $Settings,

        [switch]$DryRun
    )

    $successCount = 0
    $errorCount = 0
    $groupErrorCount = 0
    $passwordSuffix = if ($Settings.PasswordSuffix) { $Settings.PasswordSuffix } else { '@2024' }

    foreach ($row in @($UserRows)) {
        $identity = Resolve-UserRowIdentity -UserRow $row -PasswordSuffix $passwordSuffix
        $samAccountName = $identity.SamAccountName
        $explicitGroups = @(Get-ExplicitGroupsFromRow -UserRow $row)
        $referenceSam = ''

        if ($row.PSObject.Properties.Name -contains 'UsuarioModelo' -and -not [string]::IsNullOrWhiteSpace($row.UsuarioModelo)) {
            $referenceSam = $row.UsuarioModelo.Trim()
        }

        $sourceLabel = if (@($explicitGroups).Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($referenceSam)) {
            "grupos fixos + modelo: $referenceSam"
        }
        elseif (@($explicitGroups).Count -gt 0) {
            "grupos fixos: $($explicitGroups -join ', ')"
        }
        else {
            "modelo: $referenceSam"
        }

        Write-ProvisionLog -Level 'INFO' -Message "Processando: $samAccountName ($sourceLabel)"

        try {
            Test-NewUserPreconditions `
                -SamAccountName $samAccountName `
                -ReferenceSamAccountName $referenceSam `
                -ExplicitGroups $explicitGroups

            $groupNames = @(Resolve-GroupAssignmentPlan -UserRow $row -BlacklistedGroups $Settings.BlacklistedGroups)
            $primaryGroup = if (@($groupNames).Count -gt 0) { [string]$groupNames[0] } else { '' }
            $targetOU = Resolve-TargetOU `
                -CsvOU (Get-CsvRowOptionalValue -Row $row -FieldName 'OU') `
                -DefaultOU $Settings.DefaultOU `
                -PrimarySecurityGroup $primaryGroup `
                -SettingsPath $SettingsPath

            Write-ProvisionLog -Level 'INFO' -Message (
                "Grupos previstos ({0}): {1}" -f @($groupNames).Count, ($groupNames -join ', ')
            )

            New-InternalADUser `
                -UserRow $row `
                -Identity $identity `
                -TargetOU $targetOU `
                -UPNSuffix $Settings.UPNSuffix `
                -ChangePasswordAtLogon ([bool]$Settings.ChangePasswordAtLogon) `
                -DryRun:$DryRun | Out-Null

            $failedGroups = Add-ADUserToGroups `
                -SamAccountName $samAccountName `
                -GroupNames $groupNames `
                -DryRun:$DryRun

            $groupErrorCount += $failedGroups

            if ($failedGroups -gt 0) {
                $errorCount++
                Write-ProvisionLog -Level 'WARN' -Message (
                    "Usuário '$samAccountName' criado/processado, mas $failedGroups grupo(s) falharam."
                )
            }
            else {
                $successCount++
            }
        }
        catch {
            $errorCount++
            Write-ProvisionLog -Level 'ERROR' -Message (
                "Erro ao processar '$samAccountName': $($_.Exception.Message)"
            )
        }

        Write-ProvisionLog -Level 'INFO' -Message '---'
    }

    $modeLabel = if ($DryRun) { 'DRY-RUN' } else { 'EXECUÇÃO REAL' }
    Write-ProvisionLog -Level 'INFO' -Message (
        "$modeLabel finalizada. Sucesso: $successCount | Erros: $errorCount | Falhas de grupo: $groupErrorCount"
    )

    return [pscustomobject]@{
        SuccessCount    = $successCount
        ErrorCount      = $errorCount
        GroupErrorCount = $groupErrorCount
    }
}

try {
    $settings = Get-ProvisionSettings
    Initialize-ProvisionLog -LogFolder $settings.LogFolder

    if ($DryRun) {
        Write-ProvisionLog -Level 'WARN' -Message 'Modo DRY-RUN ativo: nenhuma alteração será feita no AD.'
    }
    else {
        Write-ProvisionLog -Level 'WARN' -Message 'Modo REAL: usuários e grupos serão alterados no AD.'
    }

    Test-ActiveDirectoryModule

    if ([string]::IsNullOrWhiteSpace($CsvPath)) {
        $CsvPath = Join-Path $ProjectRoot 'data\exemplo-usuarios.csv'
    }

    $csvFullPath = Resolve-InputCsvPath -InputPath $CsvPath
    Write-ProvisionLog -Level 'INFO' -Message "Arquivo CSV: $csvFullPath"
    $userRows = Import-UserQueueFromCsv -Path $csvFullPath

    $stats = Invoke-UserProvisioning -UserRows $userRows -Settings $settings -DryRun:$DryRun
    if ($stats.ErrorCount -gt 0) {
        exit 1
    }
    exit 0
}
catch {
    Write-ProvisionLog -Level 'ERROR' -Message $_.Exception.Message
    exit 1
}
