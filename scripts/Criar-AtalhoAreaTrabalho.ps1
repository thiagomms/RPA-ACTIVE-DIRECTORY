<#
.SYNOPSIS
    Cria atalho na Area de Trabalho para Solicitar ou Aprovar acesso (abre PowerShell azul + interface).

.EXAMPLE
    .\Criar-AtalhoAreaTrabalho.ps1 -Modo Solicitar
    .\Criar-AtalhoAreaTrabalho.ps1 -Modo Aprovar
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('Solicitar', 'Aprovar')]
    [string]$Modo
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function New-DesktopShortcut {
    <#
    .SYNOPSIS
        Cria arquivo .lnk na Area de Trabalho apontando para script ou .bat.
    #>
    param(
        [string]$NomeAtalho,
        [string]$TargetPath,
        [string]$Arguments = '',
        [string]$WorkingDirectory,
        [string]$Descricao
    )

    $desktop = [Environment]::GetFolderPath('Desktop')
    $lnkPath = Join-Path $desktop ($NomeAtalho + '.lnk')

    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($lnkPath)
    $shortcut.TargetPath = $TargetPath
    $shortcut.Arguments = $Arguments
    $shortcut.WorkingDirectory = $WorkingDirectory
    $shortcut.Description = $Descricao
    $shortcut.IconLocation = "$TargetPath,0"
    $shortcut.Save()

    return $lnkPath
}

switch ($Modo) {
    'Solicitar' {
        $ps1Path = Join-Path $PSScriptRoot 'Show-SolicitarAcesso.ps1'
        $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $path = New-DesktopShortcut -NomeAtalho 'Solicitar Acesso AD' `
            -TargetPath $psExe `
            -Arguments ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Normal -NoExit -File "{0}"' -f $ps1Path) `
            -WorkingDirectory $PSScriptRoot `
            -Descricao 'Enviar solicitacao de acesso ARGUS / AD'
        Write-Host "Atalho criado: $path" -ForegroundColor Green
    }
    'Aprovar' {
        $batPath = Join-Path $PSScriptRoot 'Aprovar-Solicitacoes.bat'
        if (-not (Test-Path -LiteralPath $batPath)) {
            throw "Arquivo nao encontrado: $batPath"
        }
        $path = New-DesktopShortcut -NomeAtalho 'Aprovar Solicitacoes AD (Admin)' `
            -TargetPath $batPath `
            -WorkingDirectory $PSScriptRoot `
            -Descricao 'TI - Aprovar solicitacoes (executa como Administrador)'
        Write-Host "Atalho criado: $path" -ForegroundColor Green
        Write-Host 'Ao abrir, o Windows pedira permissao de Administrador (UAC).' -ForegroundColor Yellow
    }
}

Write-Host ''
Write-Host 'Duplo clique no atalho abre o PowerShell (tela azul) e a interface grafica.' -ForegroundColor Cyan
