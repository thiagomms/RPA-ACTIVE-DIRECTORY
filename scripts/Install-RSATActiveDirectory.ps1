<#
.SYNOPSIS
    Verifica e instala RSAT Active Directory (modulo PowerShell ActiveDirectory).

.DESCRIPTION
    Necessario em cada PC que abre o portal ARGUS.
    Pode elevar com UAC ou usar conta admin (-AdminUser / -AdminPassword).

.EXAMPLE
    .\Install-RSATActiveDirectory.ps1

.EXAMPLE
    .\Install-RSATActiveDirectory.ps1 -AdminUser 'lacerdapar\thiagosantosadm' -AdminPassword 'SENHA'

.EXAMPLE
    .\Install-RSATActiveDirectory.ps1 -SomenteVerificar
#>

[CmdletBinding()]
param(
    [string]$AdminUser = '',
    [string]$AdminPassword = '',
    [switch]$SomenteVerificar,
    [switch]$SemElevacao
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RsatCapabilityName = 'Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0'

function Test-IsAdministrator {
    <#
    .SYNOPSIS
        Indica se o PowerShell atual esta rodando como Administrador local.
    #>
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-ActiveDirectoryModuleInstalled {
    <#
    .SYNOPSIS
        Retorna $true se o modulo ActiveDirectory (RSAT) esta disponivel.
    #>
    return [bool](Get-Module -ListAvailable -Name ActiveDirectory)
}

function Get-RsatCapabilityState {
    <#
    .SYNOPSIS
        Consulta o estado do recurso opcional RSAT AD no Windows.
    #>
    try {
        $cap = Get-WindowsCapability -Online -Name $RsatCapabilityName -ErrorAction Stop
        return [pscustomobject]@{
            Name   = $cap.Name
            State  = [string]$cap.State
            Found  = $true
        }
    }
    catch {
        return [pscustomobject]@{
            Name   = $RsatCapabilityName
            State  = 'Unknown'
            Found  = $false
            Error  = $_.Exception.Message
        }
    }
}

function Install-RsatActiveDirectoryTools {
    <#
    .SYNOPSIS
        Instala o recurso RSAT Active Directory via Add-WindowsCapability.
    #>
    Write-Host "Instalando: $RsatCapabilityName" -ForegroundColor Cyan
    Write-Host 'Isso pode levar alguns minutos...' -ForegroundColor DarkGray

    $result = Add-WindowsCapability -Online -Name $RsatCapabilityName -ErrorAction Stop

    Write-Host ("Resultado: RestartNeeded={0}" -f $result.RestartNeeded) -ForegroundColor DarkGray
    return $result
}

function Start-ElevatedInstall {
    <#
    .SYNOPSIS
        Relanca este script elevado (UAC) ou com credencial de admin.
    #>
    param(
        [string]$UserName,
        [string]$Password
    )

    $scriptPath = $PSCommandPath
    if (-not $scriptPath) {
        $scriptPath = $MyInvocation.MyCommand.Path
    }

    $argList = @(
        '-NoProfile'
        '-ExecutionPolicy', 'Bypass'
        '-File', "`"$scriptPath`""
        '-SemElevacao'
    )

    if ($UserName -and $Password) {
        $secure = ConvertTo-SecureString $Password -AsPlainText -Force
        $cred = New-Object System.Management.Automation.PSCredential($UserName, $secure)
        Write-Host "Relancando com conta admin: $UserName" -ForegroundColor Yellow
        Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Credential $cred -Wait -NoNewWindow
        return
    }

    Write-Host 'Relancando como Administrador (UAC)...' -ForegroundColor Yellow
    $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs -Wait -PassThru
    if ($proc.ExitCode -ne 0 -and $null -ne $proc.ExitCode) {
        throw "Instalacao elevada terminou com codigo $($proc.ExitCode)."
    }
}

Write-Host '=== RSAT Active Directory (portal ARGUS) ===' -ForegroundColor Cyan
Write-Host ("Usuario: {0}\{1}" -f $env:USERDOMAIN, $env:USERNAME) -ForegroundColor DarkGray
Write-Host ("Computador: {0}" -f $env:COMPUTERNAME) -ForegroundColor DarkGray
Write-Host ''

if (Test-ActiveDirectoryModuleInstalled) {
    Write-Host 'OK: modulo ActiveDirectory ja esta instalado.' -ForegroundColor Green
    try {
        Import-Module ActiveDirectory -ErrorAction Stop
        Write-Host 'OK: modulo carregado com sucesso.' -ForegroundColor Green
    }
    catch {
        Write-Warning "Modulo listado, mas falhou ao carregar: $($_.Exception.Message)"
        exit 2
    }
    exit 0
}

Write-Host 'Modulo ActiveDirectory NAO encontrado.' -ForegroundColor Yellow

$cap = Get-RsatCapabilityState
if ($cap.Found) {
    Write-Host ("Estado do recurso Windows: {0}" -f $cap.State) -ForegroundColor DarkGray
}

if ($SomenteVerificar) {
    Write-Host ''
    Write-Host 'SomenteVerificar: instalacao nao sera feita.' -ForegroundColor Yellow
    Write-Host 'Para instalar, rode sem -SomenteVerificar (como admin).' -ForegroundColor White
    exit 1
}

if (-not (Test-IsAdministrator) -and -not $SemElevacao) {
    Start-ElevatedInstall -UserName $AdminUser -Password $AdminPassword

    if (Test-ActiveDirectoryModuleInstalled) {
        Write-Host 'OK: RSAT instalado apos elevacao.' -ForegroundColor Green
        exit 0
    }

    Write-Host 'Ainda sem modulo ActiveDirectory apos elevacao.' -ForegroundColor Red
    Write-Host 'Verifique se a conta admin tem permissao e se o Windows Update esta ok.' -ForegroundColor Yellow
    exit 1
}

if (-not (Test-IsAdministrator)) {
    throw 'Este script precisa rodar como Administrador para instalar o RSAT.'
}

try {
    $null = Install-RsatActiveDirectoryTools
}
catch {
    Write-Host ''
    Write-Host 'Falha ao instalar RSAT:' -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Yellow
    Write-Host ''
    Write-Host 'Alternativas:' -ForegroundColor Cyan
    Write-Host '  1) Configuracoes > Aplicativos > Recursos opcionais > RSAT Active Directory' -ForegroundColor White
    Write-Host '  2) PC precisa de internet/WSUS para baixar o recurso' -ForegroundColor White
    Write-Host '  3) Politica da empresa pode bloquear instalacao de recursos opcionais' -ForegroundColor White
    exit 1
}

Start-Sleep -Seconds 2

if (Test-ActiveDirectoryModuleInstalled) {
    Import-Module ActiveDirectory -ErrorAction Stop
    Write-Host ''
    Write-Host 'OK: RSAT Active Directory instalado e pronto para o portal.' -ForegroundColor Green
    Write-Host 'Feche e abra o Portal ARGUS novamente.' -ForegroundColor Cyan
    exit 0
}

Write-Host ''
Write-Host 'Instalacao concluida, mas o modulo ainda nao aparece.' -ForegroundColor Yellow
Write-Host 'Reinicie o PC e teste de novo:' -ForegroundColor White
Write-Host '  Get-Module -ListAvailable ActiveDirectory' -ForegroundColor White
exit 2
