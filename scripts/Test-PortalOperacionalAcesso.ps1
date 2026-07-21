<#
.SYNOPSIS
    Verifica se o usuario atual consegue acessar o portal local do Operacional.

.EXAMPLE
    .\Test-PortalOperacionalAcesso.ps1
#>

[CmdletBinding()]
param(
    [string]$PastaOperacional = 'G:\BRASILIA\OPERACIONAL\ARGUS'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'

function Test-PortalPathAccess {
    <#
    .SYNOPSIS
        Testa se um caminho existe e se o usuario consegue ler/gravar.
    #>
    param(
        [string]$Label,
        [string]$Path,
        [ValidateSet('Ler', 'Executar', 'Gravar')]
        [string]$Tipo = 'Ler'
    )

    $result = [ordered]@{
        Item    = $Label
        Caminho = $Path
        Tipo    = $Tipo
        Ok      = $false
        Detalhe = ''
    }

    if (-not (Test-Path -LiteralPath $Path)) {
        $result.Detalhe = 'CAMINHO NAO ENCONTRADO (sem acesso ou pasta inexistente)'
        return [pscustomobject]$result
    }

    try {
        switch ($Tipo) {
            'Ler' {
                if (Test-Path -LiteralPath $Path -PathType Container) {
                    $null = Get-ChildItem -LiteralPath $Path -ErrorAction Stop | Select-Object -First 1
                }
                else {
                    $stream = [System.IO.File]::OpenRead($Path)
                    $stream.Close()
                }
                $result.Ok = $true
                $result.Detalhe = 'OK'
            }
            'Executar' {
                if (Test-Path -LiteralPath $Path) {
                    $result.Ok = $true
                    $result.Detalhe = 'OK (arquivo encontrado)'
                }
                else {
                    $result.Detalhe = 'Executavel ausente'
                }
            }
            'Gravar' {
                $testFile = Join-Path $Path ('teste-acesso-{0}.tmp' -f $env:USERNAME)
                Set-Content -LiteralPath $testFile -Value 'teste' -Encoding UTF8 -ErrorAction Stop
                Remove-Item -LiteralPath $testFile -Force -ErrorAction SilentlyContinue
                $result.Ok = $true
                $result.Detalhe = 'OK (gravacao testada)'
            }
        }
    }
    catch {
        $result.Detalhe = $_.Exception.Message
    }

    return [pscustomobject]$result
}

Write-Host '=== Diagnostico - Portal ARGUS / Operacional (copia local) ===' -ForegroundColor Cyan
Write-Host "Usuario: $env:USERDOMAIN\$env:USERNAME" -ForegroundColor DarkGray
Write-Host "Computador: $env:COMPUTERNAME" -ForegroundColor DarkGray
Write-Host ''

$checks = @(
    (Test-PortalPathAccess -Label 'Atalho' -Path (Join-Path $PastaOperacional 'Portal ARGUS - BSB.lnk') -Tipo Ler)
    (Test-PortalPathAccess -Label 'Pasta do portal' -Path $PastaOperacional -Tipo Ler)
    (Test-PortalPathAccess -Label 'Executavel' -Path (Join-Path $PastaOperacional 'scripts\Portal-Acessos-Admin.exe') -Tipo Executar)
    (Test-PortalPathAccess -Label 'Scripts' -Path (Join-Path $PastaOperacional 'scripts') -Tipo Ler)
    (Test-PortalPathAccess -Label 'PortalAdmin.psd1' -Path (Join-Path $PastaOperacional 'config\PortalAdmin.psd1') -Tipo Ler)
    (Test-PortalPathAccess -Label 'Pasta logs' -Path (Join-Path $PastaOperacional 'logs') -Tipo Gravar)
    (Test-PortalPathAccess -Label 'Pasta historico' -Path (Join-Path $PastaOperacional 'historico') -Tipo Gravar)
)

$checks | Format-Table Item, Ok, Detalhe -AutoSize

$falhas = @($checks | Where-Object { -not $_.Ok })
if ($falhas.Count -eq 0) {
    Write-Host 'Tudo OK para este usuario.' -ForegroundColor Green
}
else {
    Write-Host ''
    Write-Host "FALHAS: $($falhas.Count)" -ForegroundColor Red
    Write-Host ''
    Write-Host 'O TI deve liberar SG.FS.BRASILIA.OPERACIONAL em:' -ForegroundColor Yellow
    Write-Host ('  Leitura + Execucao:   {0}' -f $PastaOperacional) -ForegroundColor White
    Write-Host ('  Gravacao:             {0}\logs' -f $PastaOperacional) -ForegroundColor White
    Write-Host ('  Gravacao:             {0}\historico' -f $PastaOperacional) -ForegroundColor White
    Write-Host ''
    Write-Host 'Se o executavel estiver ausente, rode no SUPORTE:' -ForegroundColor Yellow
    Write-Host '  Publish-PortalParaOperacional.ps1' -ForegroundColor White
}
