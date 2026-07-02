<#
.SYNOPSIS
    Valida conexão com o Active Directory e lista grupos de um usuário modelo (somente leitura).

.EXAMPLE
    .\Test-ADConnection.ps1 -ReferenceUser admin1
#>

param(
    # Login (sAMAccountName) do usuário modelo para inspecionar grupos
    [Parameter(Mandatory = $true)]
    [string]$ReferenceUser
)

$ProjectRoot = Split-Path -Parent $PSScriptRoot
$SettingsPath = Join-Path $ProjectRoot 'config\Settings.psd1'

function Get-ProvisionSettings {
    <#
    .SYNOPSIS
        Carrega config\Settings.psd1 com domínio, OU padrão e blacklist de grupos.
    #>
    return Import-PowerShellDataFile -Path $SettingsPath
}

function Show-ReferenceUserReport {
    <#
    .SYNOPSIS
        Exibe dados do usuário modelo e grupos que seriam copiados ou bloqueados.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SamAccountName,

        [Parameter(Mandatory = $true)]
        [string[]]$BlacklistedGroups
    )

    Import-Module ActiveDirectory -ErrorAction Stop

    $user = Get-ADUser -Identity $SamAccountName -Properties DisplayName, Enabled, Department, Title -ErrorAction Stop
    $allGroups = Get-ADPrincipalGroupMembership -Identity $user | Select-Object -ExpandProperty Name -Unique

    $copiable = $allGroups | Where-Object { $_ -notin $BlacklistedGroups -and $_ -ne 'Domain Users' }
    $blocked = $allGroups | Where-Object { $_ -in $BlacklistedGroups }

    Write-Host ''
    Write-Host '=== Usuário modelo ===' -ForegroundColor Cyan
    Write-Host "Login:       $($user.SamAccountName)"
    Write-Host "Nome:        $($user.DisplayName)"
    Write-Host "Habilitado:  $($user.Enabled)"
    Write-Host "Departamento:$($user.Department)"
    Write-Host "Cargo:       $($user.Title)"
    Write-Host ''
    Write-Host "Grupos totais: $($allGroups.Count)" -ForegroundColor Cyan
    Write-Host "Grupos copiáveis: $($copiable.Count)" -ForegroundColor Green
    Write-Host "Grupos bloqueados (blacklist): $($blocked.Count)" -ForegroundColor Yellow

    if ($copiable.Count -gt 0) {
        Write-Host ''
        Write-Host 'Grupos que SERIAM copiados:' -ForegroundColor Green
        $copiable | Sort-Object | ForEach-Object { Write-Host "  - $_" }
    }

    if ($blocked.Count -gt 0) {
        Write-Host ''
        Write-Host 'Grupos BLOQUEADOS pela blacklist:' -ForegroundColor Yellow
        $blocked | Sort-Object | ForEach-Object { Write-Host "  - $_" }
    }
}

try {
    $settings = Get-ProvisionSettings
    Show-ReferenceUserReport -SamAccountName $ReferenceUser -BlacklistedGroups $settings.BlacklistedGroups
}
catch {
    Write-Host "ERRO: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
