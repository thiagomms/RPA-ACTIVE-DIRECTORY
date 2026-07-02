<#
.SYNOPSIS
    Gera Aprovar-Solicitacoes.exe (sempre pede Administrador) para a pasta scripts.

.EXAMPLE
    .\Build-ExecutavelAprovarSolicitacoes.ps1
    .\Build-ExecutavelAprovarSolicitacoes.ps1 -CopiarParaAreaTrabalho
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
        Localiza csc.exe do .NET Framework.
    #>
    $candidates = @(
        "${env:WINDIR}\Microsoft.NET\Framework64\v4.0.30319\csc.exe",
        "${env:WINDIR}\Microsoft.NET\Framework\v4.0.30319\csc.exe"
    )
    foreach ($path in $candidates) {
        if (Test-Path -LiteralPath $path) { return $path }
    }
    throw 'Compilador C# (csc.exe) nao encontrado. Use Aprovar-Solicitacoes.bat.'
}

function Build-AprovarSolicitacoesLauncherExe {
    <#
    .SYNOPSIS
        Compila launcher .exe que abre Show-AprovarSolicitacoes.ps1 como Administrador.
    #>
    param(
        [string]$OutputDirectory
    )

    $csc = Get-CSharpCompilerPath
    $tempDir = Join-Path $env:TEMP ('rpa-ad-aprovar-{0}' -f [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tempDir -Force | Out-Null

    $csFile = Join-Path $tempDir 'AprovarSolicitacoesLauncher.cs'
    $manifestFile = Join-Path $tempDir 'app.manifest'
    $exeOut = Join-Path $OutputDirectory 'Aprovar-Solicitacoes.exe'

    $manifest = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3">
    <security>
      <requestedPrivileges>
        <requestedExecutionLevel level="requireAdministrator" uiAccess="false" />
      </requestedPrivileges>
    </security>
  </trustInfo>
</assembly>
'@

    $csSource = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

public static class AprovarSolicitacoesLauncher
{
    public static void Main()
    {
        string baseDir = Path.GetDirectoryName(
            System.Reflection.Assembly.GetExecutingAssembly().Location);
        string ps1 = Path.Combine(baseDir, "Show-AprovarSolicitacoes.ps1");

        if (!File.Exists(ps1))
        {
            MessageBox.Show(
                "Arquivo nao encontrado:\n" + ps1,
                "Aprovar Solicitacoes - TI",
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

    Set-Content -Path $manifestFile -Value $manifest -Encoding UTF8
    Set-Content -Path $csFile -Value $csSource -Encoding UTF8

    $fw = if (Test-Path "${env:WINDIR}\Microsoft.NET\Framework64\v4.0.30319\System.Windows.Forms.dll") {
        "${env:WINDIR}\Microsoft.NET\Framework64\v4.0.30319"
    }
    else {
        "${env:WINDIR}\Microsoft.NET\Framework\v4.0.30319"
    }

    $args = @(
        '/nologo',
        '/target:winexe',
        '/optimize+',
        "/out:$exeOut",
        "/win32manifest:$manifestFile",
        "/reference:$fw\System.Windows.Forms.dll",
        $csFile
    )

    $proc = Start-Process -FilePath $csc -ArgumentList $args -Wait -PassThru -NoNewWindow
    if ($proc.ExitCode -ne 0) {
        throw "Falha ao compilar Aprovar-Solicitacoes.exe (exit $($proc.ExitCode))"
    }

    Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    return $exeOut
}

$outDir = $PSScriptRoot
$exePath = Build-AprovarSolicitacoesLauncherExe -OutputDirectory $outDir
Write-Host "Executavel gerado: $exePath" -ForegroundColor Green
Write-Host "Sempre solicita Administrador (UAC)." -ForegroundColor Cyan

if ($CopiarParaAreaTrabalho) {
    $desktop = [Environment]::GetFolderPath('Desktop')
    $dest = Join-Path $desktop 'Aprovar-Solicitacoes.exe'
    Copy-Item -LiteralPath $exePath -Destination $dest -Force
    Write-Host "Copiado para Area de Trabalho: $dest" -ForegroundColor Green
    Write-Host 'Mantenha o .exe na pasta scripts OU use o atalho .bat.' -ForegroundColor Yellow
}
