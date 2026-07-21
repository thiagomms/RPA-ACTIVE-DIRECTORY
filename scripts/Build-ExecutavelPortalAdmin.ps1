<#
.SYNOPSIS
    Gera Portal-Acessos-Admin.exe com icone BSB (executa o portal sem powershell.exe na barra).

.EXAMPLE
    .\Build-ExecutavelPortalAdmin.ps1
    .\Build-ExecutavelPortalAdmin.ps1 -CopiarParaAreaTrabalho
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
    throw 'Compilador C# (csc.exe) nao encontrado.'
}

function Get-AutomationAssemblyPath {
    <#
    .SYNOPSIS
        Retorna caminho da DLL System.Management.Automation para hospedar o script.
    #>
    $path = [System.Reflection.Assembly]::LoadWithPartialName('System.Management.Automation').Location
    if (-not $path -or -not (Test-Path -LiteralPath $path)) {
        throw 'System.Management.Automation.dll nao encontrada.'
    }
    return $path
}

function Build-PortalAdminLauncherExe {
    <#
    .SYNOPSIS
        Compila launcher .exe com icone BSB; roda o portal dentro do proprio .exe (sem powershell na barra).
    #>
    param(
        [string]$OutputDirectory
    )

    $csc = Get-CSharpCompilerPath
    $automationDll = Get-AutomationAssemblyPath
    $projectRoot = Split-Path -Parent $OutputDirectory
    $iconPath = Join-Path $projectRoot 'Logo-Bsb.ico'
    if (-not (Test-Path -LiteralPath $iconPath)) {
        $iconPath = Join-Path $projectRoot 'Logo Bsb.ico'
    }

    $tempDir = Join-Path $env:TEMP ('rpa-ad-portal-admin-{0}' -f [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tempDir -Force | Out-Null

    $csFile = Join-Path $tempDir 'PortalAdminLauncher.cs'
    $manifestFile = Join-Path $tempDir 'app.manifest'
    $exeOut = Join-Path $OutputDirectory 'Portal-Acessos-Admin.exe'
    $exeTemp = Join-Path $tempDir 'Portal-Acessos-Admin.exe'

    $manifest = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3">
    <security>
      <requestedPrivileges>
        <requestedExecutionLevel level="asInvoker" uiAccess="false" />
      </requestedPrivileges>
    </security>
  </trustInfo>
</assembly>
'@

    $csSource = @'
using System;
using System.IO;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Threading;
using System.Windows.Forms;

public static class PortalAdminLauncher
{
    [STAThread]
    public static void Main()
    {
        string baseDir = Path.GetDirectoryName(
            System.Reflection.Assembly.GetExecutingAssembly().Location);
        string ps1 = Path.Combine(baseDir, "Start-AccessPortal-AsAdmin.ps1");

        if (!File.Exists(ps1))
        {
            MessageBox.Show(
                "Arquivo nao encontrado:\n" + ps1,
                "Portal ARGUS - BSB",
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
            return;
        }

        Directory.SetCurrentDirectory(baseDir);

        InitialSessionState iss = InitialSessionState.CreateDefault();
        iss.ExecutionPolicy = Microsoft.PowerShell.ExecutionPolicy.Bypass;

        using (Runspace runspace = RunspaceFactory.CreateRunspace(iss))
        {
            runspace.Open();
            using (PowerShell ps = PowerShell.Create())
            {
                ps.Runspace = runspace;
                string escapedDir = baseDir.Replace("'", "''");
                string escapedPs1 = ps1.Replace("'", "''");
                ps.AddScript(
                    string.Format(
                        "Set-Location -LiteralPath '{0}'; & '{1}'",
                        escapedDir,
                        escapedPs1));
                ps.Invoke();
            }
        }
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
        "/out:$exeTemp",
        "/win32manifest:$manifestFile",
        "/reference:$fw\System.Windows.Forms.dll",
        "/reference:$automationDll",
        $csFile
    )

    if (Test-Path -LiteralPath $iconPath) {
        $args = @('/win32icon:' + $iconPath) + $args
        Copy-Item -LiteralPath $iconPath -Destination (Join-Path $OutputDirectory 'Logo-Bsb.ico') -Force -ErrorAction SilentlyContinue
        Write-Host "Icone BSB embutido: $iconPath" -ForegroundColor Cyan
    }
    else {
        Write-Warning "Logo-Bsb.ico nao encontrado em $projectRoot"
    }

    $proc = Start-Process -FilePath $csc -ArgumentList $args -Wait -PassThru -NoNewWindow
    if ($proc.ExitCode -ne 0) {
        throw "Falha ao compilar Portal-Acessos-Admin.exe (exit $($proc.ExitCode))"
    }

    try {
        if (Test-Path -LiteralPath $exeOut) {
            Remove-Item -LiteralPath $exeOut -Force -ErrorAction Stop
        }
        Move-Item -LiteralPath $exeTemp -Destination $exeOut -Force
        Write-Host "Executavel atualizado: $exeOut" -ForegroundColor Green
    }
    catch {
        $exePending = Join-Path $OutputDirectory 'Portal-Acessos-Admin.NOVO.exe'
        Copy-Item -LiteralPath $exeTemp -Destination $exePending -Force
        Write-Warning 'Portal-Acessos-Admin.exe esta em uso (feche o portal antes de atualizar).'
        Write-Warning "Novo executavel salvo em: $exePending"
        Write-Warning 'Feche o portal, apague o .exe antigo e renomeie .NOVO.exe para Portal-Acessos-Admin.exe'
        $exeOut = $exePending
    }

    Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    return $exeOut
}

$outDir = $PSScriptRoot
$exePath = Build-PortalAdminLauncherExe -OutputDirectory $outDir
Write-Host "Executavel gerado: $exePath" -ForegroundColor Green
Write-Host 'Icone BSB na barra de tarefas (sem PowerShell).' -ForegroundColor Cyan

if ($CopiarParaAreaTrabalho) {
    $desktop = [Environment]::GetFolderPath('Desktop')
    $dest = Join-Path $desktop 'Portal-Acessos-Admin.exe'
    Copy-Item -LiteralPath $exePath -Destination $dest -Force
    Write-Host "Copiado para Area de Trabalho: $dest" -ForegroundColor Green
}
