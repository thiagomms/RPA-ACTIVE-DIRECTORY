<#
.SYNOPSIS
    Publica copia local do portal em G:\BRASILIA\OPERACIONAL\ARGUS.

.DESCRIPTION
    Copia scripts, config e .exe do SUPORTE para a pasta do Operacional.
    O atalho aponta para a copia local - o Operacional so precisa de permissao em OPERACIONAL\ARGUS.
    Logs, fila e historico ficam na propria pasta do Operacional.

.EXAMPLE
    .\Publish-PortalParaOperacional.ps1
#>

[CmdletBinding()]
param(
    [string]$PortalSuporte = 'G:\BRASILIA\SUPORTE\RPA-AD',
    [string]$Destino = 'G:\BRASILIA\OPERACIONAL\ARGUS',
    [string]$OperacionalUnc = '\\FILES\ARQUIVOS$\BRASILIA\OPERACIONAL\ARGUS',
    [string]$OrigemDeploy = 'C:\Users\thiago.mendes\Desktop\RPA-ACTIVE-DIRECTORY\deploy'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Copy-OperacionalPortalFile {
    <#
    .SYNOPSIS
        Copia um arquivo relativo do SUPORTE para a pasta do Operacional.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$RelativePath,
        [Parameter(Mandatory = $true)]
        [string]$SourceRoot,
        [Parameter(Mandatory = $true)]
        [string]$TargetRoot
    )

    $source = Join-Path $SourceRoot $RelativePath
    $target = Join-Path $TargetRoot $RelativePath

    if (-not (Test-Path -LiteralPath $source)) {
        Write-Warning "Origem ausente: $source"
        return $false
    }

    $targetDir = Split-Path -Parent $target
    if (-not (Test-Path -LiteralPath $targetDir)) {
        New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
    }

    try {
        Copy-Item -LiteralPath $source -Destination $target -Force -ErrorAction Stop
        Write-Host "OK: $RelativePath" -ForegroundColor Green
        return $true
    }
    catch {
        if ($RelativePath -ieq 'scripts\Portal-Acessos-Admin.exe') {
            $pending = Join-Path $targetDir 'Portal-Acessos-Admin.NOVO.exe'
            Copy-Item -LiteralPath $source -Destination $pending -Force
            Write-Warning "OK (pendente): $RelativePath -> Portal-Acessos-Admin.NOVO.exe (feche o portal e renomeie)"
            return $true
        }

        throw
    }
}

function Set-OperacionalPortalConfigPaths {
    <#
    .SYNOPSIS
        Ajusta Settings.psd1 e Solicitacoes.psd1 para usar caminhos locais do Operacional.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$TargetRoot,
        [string]$UncRoot
    )

    $logFolder = Join-Path $TargetRoot 'logs'
    $logFolderUnc = if ($UncRoot) { Join-Path $UncRoot.Trim().TrimEnd('\') 'logs' } else { $logFolder }
    $queueRoot = Join-Path $TargetRoot 'solicitacoes'
    $queueRootUnc = if ($UncRoot) { Join-Path $UncRoot.Trim().TrimEnd('\') 'solicitacoes' } else { $queueRoot }

    $settingsPath = Join-Path $TargetRoot 'config\Settings.psd1'
    if (Test-Path -LiteralPath $settingsPath) {
        $settingsText = Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8
        $settingsText = $settingsText -replace "(?m)^\s*LogFolder\s*=.*$", "    LogFolder             = '$logFolder'"
        $settingsText = $settingsText -replace "(?m)^\s*LogFolderUnc\s*=.*$", "    LogFolderUnc          = '$logFolderUnc'"
        $settingsText = $settingsText -replace "(?m)^\s*PortalShareRoot\s*=.*$", "    PortalShareRoot       = '$TargetRoot'"
        Set-Content -LiteralPath $settingsPath -Value $settingsText.TrimEnd() -Encoding UTF8
        Write-Host 'OK: config\Settings.psd1 (caminhos locais)' -ForegroundColor Green
    }

    $solicitacoesPath = Join-Path $TargetRoot 'config\Solicitacoes.psd1'
    if (Test-Path -LiteralPath $solicitacoesPath) {
        $solicText = Get-Content -LiteralPath $solicitacoesPath -Raw -Encoding UTF8
        $solicText = $solicText -replace "(?m)^\s*QueueRoot\s*=.*$", "    QueueRoot = '$queueRoot'"
        $solicText = $solicText -replace "(?m)^\s*QueueRootUnc\s*=.*$", "    QueueRootUnc = '$queueRootUnc'"
        Set-Content -LiteralPath $solicitacoesPath -Value $solicText.TrimEnd() -Encoding UTF8
        Write-Host 'OK: config\Solicitacoes.psd1 (caminhos locais)' -ForegroundColor Green
    }
}

function Install-OperacionalPortalFiles {
    <#
    .SYNOPSIS
        Copia VBS e LEIA-ME para a pasta do Operacional.
    #>
    param(
        [string]$TargetFolder,
        [string]$DeployRoot
    )

    if (-not $DeployRoot -or -not (Test-Path -LiteralPath $DeployRoot)) {
        throw "Pasta deploy nao encontrada: $DeployRoot"
    }

    if (-not (Test-Path -LiteralPath $TargetFolder)) {
        New-Item -ItemType Directory -Path $TargetFolder -Force | Out-Null
        Write-Host "Pasta criada: $TargetFolder" -ForegroundColor Yellow
    }

    $launcherOrigem = Join-Path $DeployRoot 'Abrir-Portal-ARGUS.vbs'
    Copy-Item -LiteralPath $launcherOrigem -Destination (Join-Path $TargetFolder 'Abrir-Portal-ARGUS.vbs') -Force
    Write-Host 'OK: Abrir-Portal-ARGUS.vbs' -ForegroundColor Green

    $leiaMe = Join-Path $DeployRoot 'LEIA-ME-Operacional.txt'
    if (Test-Path -LiteralPath $leiaMe) {
        Copy-Item -LiteralPath $leiaMe -Destination (Join-Path $TargetFolder 'LEIA-ME-Operacional.txt') -Force
        Write-Host 'OK: LEIA-ME-Operacional.txt' -ForegroundColor Green
    }
}

$itensCopiar = @(
    'config\Settings.psd1'
    'config\Grupos-OP.psd1'
    'config\Solicitacoes.psd1'    
    'config\PortalAdmin.psd1.example'
    'scripts\Portal-Acessos-Admin.bat'
    'scripts\Portal-Acessos-Admin.vbs'
    'scripts\Start-AccessPortal-AsAdmin.ps1'
    'scripts\Show-AccessManagementPortal.ps1'
    'scripts\PortalAuth.ps1'
    'scripts\PortalBranding.ps1'
    'scripts\ADUserHelper.ps1'
    'scripts\Write-AccessAuditLog.ps1'
    'scripts\Write-AccessRequestQueue.ps1'
    'scripts\New-ADUsersFromCsv.ps1'        
    'scripts\Test-PortalOperacionalAcesso.ps1'
    'scripts\Install-RSATActiveDirectory.ps1'
    'scripts\Install-RSATActiveDirectory.bat'
    'scripts\Portal-Acessos-Admin.exe'
    'Logo-Bsb.ico'
)

if (-not (Test-Path -LiteralPath $PortalSuporte)) {
    throw "Portal SUPORTE nao encontrado: $PortalSuporte`nExecute Publish-PortalParaShare.ps1 antes."
}

$exeSuporte = Join-Path $PortalSuporte 'scripts\Portal-Acessos-Admin.exe'
if (-not (Test-Path -LiteralPath $exeSuporte)) {
    Write-Warning "Portal-Acessos-Admin.exe ausente em $PortalSuporte - execute Build-ExecutavelPortalAdmin.ps1 no SUPORTE."
}

Write-Host "Publicando Operacional (copia local): $PortalSuporte -> $Destino" -ForegroundColor Cyan
Write-Host ''

foreach ($item in $itensCopiar) {
    Copy-OperacionalPortalFile -RelativePath $item -SourceRoot $PortalSuporte -TargetRoot $Destino | Out-Null
}

foreach ($icoName in @('Logo Bsb.ico', 'Logo Bsb .ico')) {
    $icoSource = Join-Path $PortalSuporte $icoName
    if (Test-Path -LiteralPath $icoSource) {
        Copy-Item -LiteralPath $icoSource -Destination (Join-Path $Destino 'Logo-Bsb.ico') -Force
        Write-Host "OK: $icoName -> Logo-Bsb.ico" -ForegroundColor Green
        break
    }
}

$adminSuporte = Join-Path $PortalSuporte 'config\PortalAdmin.psd1'
$adminDestino = Join-Path $Destino 'config\PortalAdmin.psd1'
if (Test-Path -LiteralPath $adminSuporte) {
    Copy-Item -LiteralPath $adminSuporte -Destination $adminDestino -Force
    Write-Host 'OK: config\PortalAdmin.psd1 (copiado do SUPORTE)' -ForegroundColor Green
}
elseif (-not (Test-Path -LiteralPath $adminDestino)) {
    Write-Warning 'config\PortalAdmin.psd1 nao existe no SUPORTE nem no Operacional - copie e preencha a senha.'
}

foreach ($sub in @('logs', 'historico', 'data', 'solicitacoes')) {
    $path = Join-Path $Destino $sub
    if (-not (Test-Path -LiteralPath $path)) {
        New-Item -ItemType Directory -Path $path -Force | Out-Null
        Write-Host ('OK: pasta {0}\' -f $sub) -ForegroundColor Green
    }
}

Set-OperacionalPortalConfigPaths -TargetRoot $Destino -UncRoot $OperacionalUnc

$deployRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'deploy'
if (-not (Test-Path -LiteralPath $deployRoot)) {
    $deployRoot = $OrigemDeploy
}

Install-OperacionalPortalFiles -TargetFolder $Destino -DeployRoot $deployRoot

$criarAtalho = Join-Path $PSScriptRoot 'Criar-AtalhoPortalOperacional.ps1'
if (Test-Path -LiteralPath $criarAtalho) {
    & $criarAtalho -PastaOperacional $Destino -PortalRoot $Destino
}
else {
    Write-Warning "Script ausente: $criarAtalho"
}

Write-Host ''
Write-Host 'Permissoes NTFS para SG.FS.BRASILIA.OPERACIONAL (TI):' -ForegroundColor Yellow
Write-Host ('  Leitura + Execucao:   {0}' -f $Destino) -ForegroundColor White
Write-Host ('  Gravacao:             {0}\logs' -f $Destino) -ForegroundColor White
Write-Host ('  Gravacao:             {0}\historico' -f $Destino) -ForegroundColor White
Write-Host ''
Write-Host 'NAO e necessario acesso a G:\BRASILIA\SUPORTE\RPA-AD.' -ForegroundColor Green
Write-Host ''
Write-Host 'Teste no PC do Operacional:' -ForegroundColor Cyan
Write-Host ('  {0}\scripts\Test-PortalOperacionalAcesso.ps1' -f $Destino) -ForegroundColor White
