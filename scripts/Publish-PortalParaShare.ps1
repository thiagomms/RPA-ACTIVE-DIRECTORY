<#
.SYNOPSIS
    Publica arquivos do portal no share G:\BRASILIA\SUPORTE\RPA-AD.

.EXAMPLE
    .\Publish-PortalParaShare.ps1
#>

[CmdletBinding()]
param(
    [string]$Origem = 'C:\Users\thiago.mendes\Desktop\RPA-ACTIVE-DIRECTORY',
    [string]$Destino = 'G:\BRASILIA\SUPORTE\RPA-AD'
)

function Copy-PortalItem {
    <#
    .SYNOPSIS
        Copia um arquivo do projeto local para o share, criando pastas se necessario.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$RelativePath
    )

    $source = Join-Path $Origem $RelativePath
    $target = Join-Path $Destino $RelativePath

    if (-not (Test-Path -LiteralPath $source)) {
        Write-Warning "Origem ausente: $source"
        return
    }

    $targetDir = Split-Path -Parent $target
    if (-not (Test-Path -LiteralPath $targetDir)) {
        New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
    }

    Copy-Item -LiteralPath $source -Destination $target -Force
    Write-Host "OK: $RelativePath" -ForegroundColor Green
}

$itens = @(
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
    'scripts\Show-AprovarSolicitacoes.ps1'
    'scripts\Aprovar-Solicitacoes.bat'
    'scripts\New-ADUsersFromCsv.ps1'    
    'scripts\Publish-PortalParaShare.ps1'
    'scripts\Criar-AtalhoPortalAdmin.ps1'
    'scripts\Criar-AtalhoPortalOperacional.ps1'
    'scripts\Publish-PortalParaOperacional.ps1'
    'scripts\Test-PortalOperacionalAcesso.ps1'
    'scripts\Test-PortalAdminAuth.ps1'
    'scripts\Install-RSATActiveDirectory.ps1'
    'scripts\Install-RSATActiveDirectory.bat'
    'scripts\Build-ExecutavelPortalAdmin.ps1'
    'deploy\Abrir-Portal-ARGUS.vbs'
    'deploy\LEIA-ME-Operacional.txt'
    'deploy\PERMISSOES-NTFS-Operacional.txt'
    'Logo-Bsb.ico'
)

Write-Host "Publicando portal: $Origem -> $Destino" -ForegroundColor Cyan
Write-Host ''

foreach ($item in $itens) {
    Copy-PortalItem -RelativePath $item
}

# Copia .ico da raiz local para a raiz do G: (prioridade)
$icoOrigem = Join-Path $Origem 'Logo-Bsb.ico'
if (-not (Test-Path -LiteralPath $icoOrigem)) {
    $icoOrigem = Join-Path $Origem 'assets\Logo-Bsb.ico'
}
if (Test-Path -LiteralPath $icoOrigem) {
    $icoDestino = Join-Path $Destino 'Logo-Bsb.ico'
    Copy-Item -LiteralPath $icoOrigem -Destination $icoDestino -Force
    Write-Host 'OK: Logo-Bsb.ico (raiz do G:)' -ForegroundColor Green
}
else {
    Write-Host ''
    Write-Host 'AVISO: Logo-Bsb.ico nao encontrado.' -ForegroundColor Yellow
    Write-Host "Coloque seu .ico em: $Origem\Logo-Bsb.ico" -ForegroundColor Yellow
}

$buildScript = Join-Path $Destino 'scripts\Build-ExecutavelPortalAdmin.ps1'
if ((Test-Path -LiteralPath $buildScript) -and (Test-Path -LiteralPath (Join-Path $Destino 'Logo-Bsb.ico'))) {
    Write-Host ''
    Write-Host 'Gerando Portal-Acessos-Admin.exe com icone BSB...' -ForegroundColor Cyan
    try {
        & $buildScript
    }
    catch {
        Write-Warning "Build do .exe falhou: $($_.Exception.Message)"
        Write-Warning 'Feche o portal se estiver aberto e rode: .\Build-ExecutavelPortalAdmin.ps1'
    }
}

$dataDest = Join-Path $Destino 'data'
if (-not (Test-Path -LiteralPath $dataDest)) {
    New-Item -ItemType Directory -Path $dataDest -Force | Out-Null
    Write-Host 'OK: data\ (pasta criada no share)' -ForegroundColor Green
}

$adminDest = Join-Path $Destino 'config\PortalAdmin.psd1'
if (-not (Test-Path -LiteralPath $adminDest)) {
    Write-Host ''
    Write-Host 'AVISO: config\PortalAdmin.psd1 ainda nao existe no G:.' -ForegroundColor Yellow
    Write-Host 'Copie o exemplo e preencha a senha:' -ForegroundColor Yellow
    Write-Host "  copy `"$Destino\config\PortalAdmin.psd1.example`" `"$adminDest`"" -ForegroundColor Yellow
}

Write-Host ''
Write-Host 'Concluido. No PC do Operacional, use:' -ForegroundColor Cyan
Write-Host "  $Destino\scripts\Portal-Acessos-Admin.exe  (icone BSB, recomendado)" -ForegroundColor White
Write-Host "  $Destino\scripts\Portal-Acessos-Admin.vbs" -ForegroundColor White
