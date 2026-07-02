<#
.SYNOPSIS
    Gera Solicitar-Acesso.exe na pasta scripts (atalho que abre PowerShell + interface).
    Requer .NET Framework (csc.exe) — presente na maioria dos Windows corporativos.

.EXAMPLE
    .\Build-ExecutavelSolicitarAcesso.ps1
    .\Build-ExecutavelSolicitarAcesso.ps1 -CopiarParaAreaTrabalho
#>

[CmdletBinding()]
param(
    [switch]$CopiarParaAreaTrabalho
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-CSharpCompilerPath {
    <#
    .SYNOPSIS
        Localiza csc.exe do .NET Framework para compilar o launcher .exe.
    #>
    $candidates = @(
        "${env:WINDIR}\Microsoft.NET\Framework64\v4.0.30319\csc.exe",
        "${env:WINDIR}\Microsoft.NET\Framework\v4.0.30319\csc.exe"
    )
    foreach ($path in $candidates) {
        if (Test-Path -LiteralPath $path) { return $path }
    }
    throw 'Compilador C# (csc.exe) não encontrado. Use Criar-AtalhoAreaTrabalho.ps1 como alternativa.'
}

function Build-SolicitarAcessoLauncherExe {
    <#
    .SYNOPSIS
        Compila um .exe pequeno que inicia PowerShell com Show-SolicitarAcesso.ps1.
    #>
    param(
        [string]$OutputDirectory
    )

    $csc = Get-CSharpCompilerPath
    $tempDir = Join-Path $env:TEMP ('rpa-ad-launcher-{0}' -f [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tempDir -Force | Out-Null

    $csFile = Join-Path $tempDir 'SolicitarAcessoLauncher.cs'
    $exeOut = Join-Path $OutputDirectory 'Solicitar-Acesso.exe'

    $csSource = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

public static class SolicitarAcessoLauncher
{
    public static void Main()
    {
        string baseDir = Path.GetDirectoryName(
            System.Reflection.Assembly.GetExecutingAssembly().Location);
        string ps1 = Path.Combine(baseDir, "Show-SolicitarAcesso.ps1");

        if (!File.Exists(ps1))
        {
            MessageBox.Show(
                "Arquivo não encontrado:\n" + ps1 + "\n\nMantenha o .exe na pasta scripts do projeto.",
                "Solicitar Acesso AD",
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
            return;
        }

        var startInfo = new ProcessStartInfo
        {
            FileName = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.System),
                "WindowsPowerShell", "v1.0", "powershell.exe"),
            Arguments = string.Format(
                "-NoProfile -ExecutionPolicy Bypass -WindowStyle Normal -NoExit -File \"{0}\"", ps1),
            WorkingDirectory = baseDir,
            UseShellExecute = true
        };

        Process.Start(startInfo);
    }
}
'@

    Set-Content -Path $csFile -Value $csSource -Encoding UTF8

    $args = @(
        '/nologo',
        '/target:winexe',
        '/optimize+',
        "/out:$exeOut",
        "/reference:$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\System.Windows.Forms.dll",
        $csFile
    )

    $proc = Start-Process -FilePath $csc -ArgumentList $args -Wait -PassThru -NoNewWindow
    if ($proc.ExitCode -ne 0) {
        throw "Falha ao compilar Solicitar-Acesso.exe (exit $($proc.ExitCode))"
    }

    Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    return $exeOut
}

$outDir = $PSScriptRoot
$exePath = Build-SolicitarAcessoLauncherExe -OutputDirectory $outDir
Write-Host "Executável gerado: $exePath" -ForegroundColor Green

if ($CopiarParaAreaTrabalho) {
    $desktop = [Environment]::GetFolderPath('Desktop')
    $dest = Join-Path $desktop 'Solicitar-Acesso.exe'
    Copy-Item -LiteralPath $exePath -Destination $dest -Force
    Write-Host "Copiado para Área de Trabalho: $dest" -ForegroundColor Green
    Write-Host 'IMPORTANTE: O .exe na Área de Trabalho precisa dos arquivos .ps1 na pasta scripts.' -ForegroundColor Yellow
    Write-Host 'Recomendado: use o atalho .lnk (Criar-AtalhoAreaTrabalho.ps1) ou mantenha o .exe junto com os scripts.' -ForegroundColor Yellow
}

Write-Host ''
Write-Host 'Para atalho .lnk (recomendado): .\Criar-AtalhoAreaTrabalho.ps1 -Modo Solicitar' -ForegroundColor Cyan
