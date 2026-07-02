<#
.SYNOPSIS
    Abre o Portal de Acessos com PowerShell elevado (Administrador / UAC).

.DESCRIPTION
    Criação de usuário no AD exige conta com permissão no domínio.
    Este script relança a si mesmo com "Executar como administrador" se necessário.

.EXAMPLE
    .\Start-AccessPortal-AsAdmin.ps1
#>

[CmdletBinding()]
param(
    [switch]$SkipElevation
)

function Test-IsAdministrator {
    <#
    .SYNOPSIS
        Verifica se a sessão atual está elevada (UAC Administrador).
    #>
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

$scriptDir = $PSScriptRoot
$portalScript = Join-Path $scriptDir 'Show-AccessManagementPortal.ps1'
$milvusScript = Join-Path $scriptDir 'Watch-MilvusTickets.ps1'

if (-not (Test-Path -LiteralPath $portalScript)) {
    Write-Error "Portal não encontrado: $portalScript"
    exit 1
}

if (-not $SkipElevation -and -not (Test-IsAdministrator)) {
    Write-Host 'Elevando para Administrador (UAC)...' -ForegroundColor Yellow
    Write-Host 'Confirme a janela de Controle de Conta de Usuário.' -ForegroundColor Yellow

    $args = @(
        '-NoProfile'
        '-ExecutionPolicy', 'Bypass'
        '-File', ('"{0}"' -f $MyInvocation.MyCommand.Path)
        '-SkipElevation'
    )

    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $args
    exit 0
}

Write-Host '=== Portal de Acessos ARGUS / AD (modo Administrador) ===' -ForegroundColor Green
Write-Host ''
Write-Host 'Requisitos no AD (além do UAC):'
Write-Host '  - Criar usuário na OU conforme permissão (_Usuarios\Argus\<pasta>)'
Write-Host '  - Adicionar usuário aos grupos SG.ARGUS.*'
Write-Host '  - Historico CSV em G:\BRASILIA\SUPORTE\RPA-AD\historico\'
Write-Host ''
Write-Host 'Se ainda aparecer "Acesso negado", solicite delegação de OU/grupos ao time de AD.'
Write-Host ''

& $portalScript
