# Autenticacao do portal com conta de dominio (RH nao digita senha de admin).

function Get-PortalProjectRootCandidates {
    <#
    .SYNOPSIS
        Lista pastas raiz do projeto onde config\PortalAdmin.psd1 pode estar (local, G:, UNC).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$ScriptRootPath
    )

    $candidates = [System.Collections.Generic.List[string]]::new()
    $localRoot = Split-Path -Parent $ScriptRootPath
    [void]$candidates.Add($localRoot)

    if ($env:RPA_AD_PROJECT_ROOT -and -not [string]::IsNullOrWhiteSpace($env:RPA_AD_PROJECT_ROOT)) {
        [void]$candidates.Add($env:RPA_AD_PROJECT_ROOT.Trim().TrimEnd('\'))
    }

    $settingsPath = Join-Path $localRoot 'config\Settings.psd1'
    if (Test-Path -LiteralPath $settingsPath) {
        $cfg = Import-PowerShellDataFile -Path $settingsPath

        $portalShareRoot = Get-SettingsOptionalKey -Settings $cfg -Key 'PortalShareRoot'
        if ($portalShareRoot -and -not [string]::IsNullOrWhiteSpace([string]$portalShareRoot)) {
            [void]$candidates.Add([string]$portalShareRoot.Trim().TrimEnd('\'))
        }

        $logFolder = [string](Get-SettingsOptionalKey -Settings $cfg -Key 'LogFolder')
        if ($logFolder -match '^[A-Za-z]:\\') {
            [void]$candidates.Add((Split-Path -Parent $logFolder.Trim().TrimEnd('\')))
        }

        $logFolderUnc = Get-SettingsOptionalKey -Settings $cfg -Key 'LogFolderUnc'
        if ($logFolderUnc -and -not [string]::IsNullOrWhiteSpace([string]$logFolderUnc)) {
            [void]$candidates.Add((Split-Path -Parent ([string]$logFolderUnc).Trim().TrimEnd('\')))
        }
    }

    return @($candidates | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
}

function Resolve-PortalProjectRoot {
    <#
    .SYNOPSIS
        Define a raiz do projeto: prioriza pasta com PortalAdmin.psd1 (ex.: G:\...\RPA-AD).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$ScriptRootPath
    )

    foreach ($root in (Get-PortalProjectRootCandidates -ScriptRootPath $ScriptRootPath)) {
        $adminPath = Join-Path $root 'config\PortalAdmin.psd1'
        if (Test-Path -LiteralPath $adminPath) {
            return $root
        }
    }

    return Split-Path -Parent $ScriptRootPath
}

function Find-PortalAdminConfigFile {
    <#
    .SYNOPSIS
        Localiza config\PortalAdmin.psd1; prioriza a pasta local do script (Operacional).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$ScriptRootPath
    )

    $localRoot = Split-Path -Parent $ScriptRootPath.Trim().TrimEnd('\')
    $localConfig = Join-Path $localRoot 'config\PortalAdmin.psd1'
    if (Test-Path -LiteralPath $localConfig) {
        return $localConfig
    }

    foreach ($root in (Get-PortalProjectRootCandidates -ScriptRootPath $ScriptRootPath)) {
        if ($root -eq $localRoot) {
            continue
        }

        $configPath = Join-Path $root 'config\PortalAdmin.psd1'
        if (Test-Path -LiteralPath $configPath) {
            return $configPath
        }
    }

    return $null
}

function Get-PortalAdminConfigPath {
    <#
    .SYNOPSIS
        Retorna caminho do arquivo de credenciais do portal (config\PortalAdmin.psd1).
    #>
    param(
        [string]$ProjectRoot,
        [string]$ScriptRootPath
    )

    if ($ScriptRootPath) {
        $found = Find-PortalAdminConfigFile -ScriptRootPath $ScriptRootPath
        if ($found) {
            return $found
        }
    }

    if (-not $ProjectRoot) {
        $ProjectRoot = Split-Path -Parent $PSScriptRoot
    }

    return Join-Path $ProjectRoot 'config\PortalAdmin.psd1'
}

function Import-PortalAdminConfig {
    <#
    .SYNOPSIS
        Carrega usuario e senha da conta de dominio usada nas operacoes de AD.
    #>
    param(
        [string]$ProjectRoot,
        [string]$ScriptRootPath
    )

    $configPath = Get-PortalAdminConfigPath -ProjectRoot $ProjectRoot -ScriptRootPath $ScriptRootPath
    if (-not (Test-Path -LiteralPath $configPath)) {
        $shareHint = 'G:\BRASILIA\SUPORTE\RPA-AD\config\PortalAdmin.psd1'
        throw @"
Arquivo de credenciais do portal nao encontrado.

Procurei em todas as pastas do projeto, incluindo o share:
  $shareHint

Copie config\PortalAdmin.psd1.example para config\PortalAdmin.psd1 no G:
e preencha a senha da conta de dominio (ex.: thiagosantosadm).

Use o atalho em G:\BRASILIA\SUPORTE\RPA-AD\scripts\Portal-Acessos-Admin.bat
(e nao copias locais em Downloads).
"@
    }

    if (-not $ProjectRoot) {
        $ProjectRoot = Split-Path -Parent (Split-Path -Parent $configPath)
    }

    $cfg = Import-PowerShellDataFile -Path $configPath
    $sam = [string](Get-SettingsOptionalKey -Settings $cfg -Key 'SamAccountName')
    $password = [string](Get-SettingsOptionalKey -Settings $cfg -Key 'Password')

    if ([string]::IsNullOrWhiteSpace($sam)) {
        throw 'PortalAdmin.psd1: informe SamAccountName (ex.: thiagosantosadm).'
    }
    if ([string]::IsNullOrWhiteSpace($password)) {
        throw 'PortalAdmin.psd1: informe Password da conta de dominio.'
    }

    $userName = [string](Get-SettingsOptionalKey -Settings $cfg -Key 'UserName')
    if ([string]::IsNullOrWhiteSpace($userName)) {
        $domainNetbios = [string](Get-SettingsOptionalKey -Settings $cfg -Key 'DomainNetbios')
        if ([string]::IsNullOrWhiteSpace($domainNetbios)) {
            $settingsPath = Join-Path $ProjectRoot 'config\Settings.psd1'
            if (Test-Path -LiteralPath $settingsPath) {
                $settings = Import-PowerShellDataFile -Path $settingsPath
                $domainFromSettings = Get-SettingsOptionalKey -Settings $settings -Key 'Domain'
                if ($domainFromSettings) {
                    $domainNetbios = ([string]$domainFromSettings).Split('.')[0]
                }
            }
        }
        if ([string]::IsNullOrWhiteSpace($domainNetbios)) {
            $domainNetbios = 'lacerdapar'
        }
        $userName = '{0}\{1}' -f $domainNetbios, $sam
    }

    $domainDns = [string](Get-SettingsOptionalKey -Settings $cfg -Key 'DomainDns')
    if ([string]::IsNullOrWhiteSpace($domainDns)) {
        $settingsPath = Join-Path $ProjectRoot 'config\Settings.psd1'
        if (Test-Path -LiteralPath $settingsPath) {
            $settings = Import-PowerShellDataFile -Path $settingsPath
            $domainDns = [string](Get-SettingsOptionalKey -Settings $settings -Key 'Domain')
        }
    }

    $upnSuffix = [string](Get-SettingsOptionalKey -Settings $cfg -Key 'UpnSuffix')
    if ([string]::IsNullOrWhiteSpace($upnSuffix)) {
        $settingsPath = Join-Path $ProjectRoot 'config\Settings.psd1'
        if (Test-Path -LiteralPath $settingsPath) {
            $settings = Import-PowerShellDataFile -Path $settingsPath
            $upnSuffix = [string](Get-SettingsOptionalKey -Settings $settings -Key 'UPNSuffix')
        }
    }

    return @{
        SamAccountName = $sam.Trim()
        UserName       = $userName.Trim()
        Password       = $password
        DomainDns      = $domainDns.Trim()
        UpnSuffix      = $upnSuffix.Trim()
    }
}

function Write-PortalSessionLog {
    <#
    .SYNOPSIS
        Grava log de sessao do portal (maquina, usuario Windows e conta AD usada).
    #>
    param(
        [string]$ProjectRoot,
        [ValidateSet('INFO', 'WARN', 'ERROR', 'SUCCESS')]
        [string]$Level = 'INFO',
        [Parameter(Mandatory = $true)]
        [string]$Message,
        [string]$ContaAd = '',
        [string]$UsuarioWindows = '',
        [string]$Maquina = ''
    )

    if (-not $UsuarioWindows) { $UsuarioWindows = if ($env:USERNAME) { $env:USERNAME } else { 'desconhecido' } }
    if (-not $Maquina) { $Maquina = if ($env:COMPUTERNAME) { $env:COMPUTERNAME } else { 'desconhecido' } }

    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $adLabel = if ($ContaAd) { "ContaAD=$ContaAd | " } else { '' }
    $line = "[$timestamp] [$Level] [Maquina=$Maquina | Windows=$UsuarioWindows | ${adLabel}Evento] $Message"

    $logFolder = $null
    try {
        if (-not $ProjectRoot) {
            $ProjectRoot = Split-Path -Parent $PSScriptRoot
        }
        $logFolder = Get-SharedLogFolderPath -ProjectRoot $ProjectRoot
    }
    catch {
        $logFolder = Join-Path $ProjectRoot 'logs'
    }

    try {
        if (-not (Test-Path -LiteralPath $logFolder)) {
            New-Item -ItemType Directory -Path $logFolder -Force -ErrorAction Stop | Out-Null
        }

        $logFile = Join-Path $logFolder ('portal-sessao-{0}.log' -f (Get-Date -Format 'yyyyMMdd'))
        Add-Content -LiteralPath $logFile -Value $line -Encoding UTF8 -ErrorAction Stop

        if ($Level -eq 'ERROR') {
            $errorFile = Join-Path $logFolder ('portal-erros-{0}.log' -f (Get-Date -Format 'yyyyMMdd'))
            Add-Content -LiteralPath $errorFile -Value $line -Encoding UTF8 -ErrorAction Stop
        }

        return $logFile
    }
    catch {
        # Logs compartilhados indisponiveis nao devem bloquear autenticacao AD.
        return $null
    }
}

function Initialize-PortalAdSession {
    <#
    .SYNOPSIS
        Valida credenciais de dominio e prepara o portal para operar no AD sem o RH digitar senha.
    #>
    param(
        [string]$ProjectRoot,
        [string]$ScriptRootPath
    )

    if (-not $ScriptRootPath) {
        $ScriptRootPath = $PSScriptRoot
    }

    if (-not $ProjectRoot) {
        $ProjectRoot = Resolve-PortalProjectRoot -ScriptRootPath $ScriptRootPath
    }

    $adminCfg = Import-PortalAdminConfig -ProjectRoot $ProjectRoot -ScriptRootPath $ScriptRootPath
    $secure = ConvertTo-SecureString $adminCfg.Password -AsPlainText -Force

    Import-ADModuleRequired

    $userAttempts = @($adminCfg.UserName)
    if ($adminCfg.DomainDns) {
        $userAttempts += ('{0}@{1}' -f $adminCfg.SamAccountName, $adminCfg.DomainDns)
    }
    if ($adminCfg.UpnSuffix) {
        $suffix = if ($adminCfg.UpnSuffix.StartsWith('@')) { $adminCfg.UpnSuffix } else { "@$($adminCfg.UpnSuffix)" }
        $userAttempts += ('{0}{1}' -f $adminCfg.SamAccountName, $suffix)
    }
    $userAttempts = @($userAttempts | Select-Object -Unique)

    $lastError = $null
    $credential = $null

    foreach ($attemptUser in $userAttempts) {
        $credential = New-Object System.Management.Automation.PSCredential($attemptUser, $secure)
        $adParams = @{ Credential = $credential; ErrorAction = 'Stop' }
        if ($adminCfg.DomainDns) {
            $adParams.Server = $adminCfg.DomainDns
        }

        try {
            Write-PortalSessionLog -ProjectRoot $ProjectRoot -Level 'INFO' `
                -Message "Testando autenticacao AD como $attemptUser (Server=$($adminCfg.DomainDns))"
        }
        catch {
            # Log opcional; nao interrompe teste AD.
        }

        try {
            $null = Get-ADUser -Identity $adminCfg.SamAccountName -Properties DisplayName @adParams
            $adminCfg = [pscustomobject]@{
                SamAccountName = $adminCfg.SamAccountName
                UserName       = $attemptUser
                Password       = $adminCfg.Password
                DomainDns      = $adminCfg.DomainDns
                UpnSuffix      = $adminCfg.UpnSuffix
            }
            $lastError = $null
            break
        }
        catch {
            $lastError = $_.Exception.Message
            Write-PortalSessionLog -ProjectRoot $ProjectRoot -Level 'WARN' `
                -Message "Falha com $attemptUser : $lastError"
        }
    }

    if ($lastError) {
        Write-PortalSessionLog -ProjectRoot $ProjectRoot -Level 'ERROR' `
            -Message "Nenhum formato de login funcionou para $($adminCfg.SamAccountName)"
        throw @"
Nao foi possivel autenticar no Active Directory com a conta em PortalAdmin.psd1.

Conta configurada: $($adminCfg.SamAccountName)
Formatos testados: $($userAttempts -join ', ')
Servidor AD: $($adminCfg.DomainDns)

Ultimo erro:
$lastError

Verifique:
  1) Senha correta em config\PortalAdmin.psd1 (copia local do Operacional)
  2) Login existe e esta habilitado no AD
  3) UserName no formato DOMINIO\usuario (ex.: lacerdapar\thiagosantosadm)
  4) RSAT Active Directory instalado neste PC
  5) Republicar: Publish-PortalParaOperacional.ps1 (atualiza PortalAdmin.psd1 do SUPORTE)
  6) Gravacao em G:\BRASILIA\SUPORTE\RPA-AD\logs (para auditoria; nao bloqueia login)
"@
    }

    Set-PortalAdCredential -Credential $credential -SamAccountName $adminCfg.SamAccountName -DomainServer $adminCfg.DomainDns

    Write-PortalSessionLog -ProjectRoot $ProjectRoot -Level 'SUCCESS' `
        -Message 'Sessao AD iniciada para o portal' `
        -ContaAd $adminCfg.SamAccountName

    return [pscustomobject]@{
        SamAccountName = $adminCfg.SamAccountName
        UserName       = $adminCfg.UserName
    }
}

function Show-PortalAuthenticationGate {
    <#
    .SYNOPSIS
        Exibe tela esmaecida (estilo UAC) enquanto autentica no AD com credenciais do arquivo de config.
    #>
    param(
        [string]$ProjectRoot,
        [Parameter(Mandatory = $true)]
        [string]$ScriptRootPath
    )

    if (-not $ProjectRoot) {
        $ProjectRoot = Resolve-PortalProjectRoot -ScriptRootPath $ScriptRootPath
    }

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    $overlay = New-Object System.Windows.Forms.Form
    $overlay.Text = 'Autenticacao'
    $overlay.FormBorderStyle = 'None'
    $overlay.StartPosition = 'Manual'
    $overlay.Bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $overlay.BackColor = [System.Drawing.Color]::Black
    $overlay.Opacity = 0.62
    $overlay.TopMost = $true
    $overlay.ShowInTaskbar = $false

    $panel = New-Object System.Windows.Forms.Panel
    $panel.Size = New-Object System.Drawing.Size 460, 140
    $panel.BackColor = [System.Drawing.Color]::White
    $panel.Location = New-Object System.Drawing.Point (
        ([int](($overlay.Width - 460) / 2)),
        ([int](($overlay.Height - 140) / 2))
    )

    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.Text = 'Autenticando no Active Directory'
    $lblTitle.Font = New-Object System.Drawing.Font 'Segoe UI', 12, ([System.Drawing.FontStyle]::Bold)
    $lblTitle.AutoSize = $false
    $lblTitle.Size = New-Object System.Drawing.Size 440, 32
    $lblTitle.Location = New-Object System.Drawing.Point 10, 18
    $lblTitle.TextAlign = 'MiddleCenter'
    $panel.Controls.Add($lblTitle)

    $lblSub = New-Object System.Windows.Forms.Label
    $lblSub.Text = 'Aguarde... O nao precisa informar senha de administrador.'
    $lblSub.Font = New-Object System.Drawing.Font 'Segoe UI', 9
    $lblSub.AutoSize = $false
    $lblSub.Size = New-Object System.Drawing.Size 440, 48
    $lblSub.Location = New-Object System.Drawing.Point 10, 58
    $lblSub.TextAlign = 'MiddleCenter'
    $lblSub.ForeColor = [System.Drawing.Color]::DimGray
    $panel.Controls.Add($lblSub)

    $overlay.Controls.Add($panel)

    $script:portalAuthError = $null
    $script:portalAuthResult = $null

    $overlay.Add_Shown({
            $overlay.Refresh()
            try {
                $script:portalAuthResult = Initialize-PortalAdSession -ProjectRoot $ProjectRoot -ScriptRootPath $ScriptRootPath
            }
            catch {
                $script:portalAuthError = $_.Exception.Message
            }
            finally {
                $overlay.DialogResult = [System.Windows.Forms.DialogResult]::OK
                $overlay.Close()
            }
        })

    [void]$overlay.ShowDialog()

    if ($script:portalAuthError) {
        throw $script:portalAuthError
    }

    return $script:portalAuthResult
}
