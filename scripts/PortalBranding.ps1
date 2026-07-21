# Logo BSB — icone na raiz do projeto (ex.: G:\BRASILIA\SUPORTE\RPA-AD\Logo-Bsb.ico).

function Get-PortalProjectRoot {
    <#
    .SYNOPSIS
        Retorna a raiz do portal (pasta pai de scripts).
    #>
    param(
        [string]$ProjectRoot,
        [string]$ScriptRootPath
    )

    if ($ProjectRoot -and -not [string]::IsNullOrWhiteSpace($ProjectRoot)) {
        return $ProjectRoot.Trim().TrimEnd('\')
    }

    if ($ScriptRootPath -and -not [string]::IsNullOrWhiteSpace($ScriptRootPath)) {
        return (Split-Path -Parent $ScriptRootPath.Trim().TrimEnd('\'))
    }

    return $null
}

function Get-PortalBrandIconForShortcut {
    <#
    .SYNOPSIS
        Localiza o .ico original na raiz do G: (nao gera, nao converte).
    #>
    param(
        [string]$ProjectRoot,
        [string]$ScriptRootPath
    )

    $root = Get-PortalProjectRoot -ProjectRoot $ProjectRoot -ScriptRootPath $ScriptRootPath
    if (-not $root) {
        return $null
    }

    foreach ($name in @('Logo-Bsb.ico', 'Logo Bsb.ico', 'Logo Bsb .ico')) {
        $path = Join-Path $root $name
        if (Test-Path -LiteralPath $path) {
            return (Resolve-Path -LiteralPath $path).Path
        }
    }

    $scriptsIco = Join-Path $ScriptRootPath 'Logo-Bsb.ico'
    if ($ScriptRootPath -and (Test-Path -LiteralPath $scriptsIco)) {
        return (Resolve-Path -LiteralPath $scriptsIco).Path
    }

    return $null
}

function Copy-PortalIconLocal {
    <#
    .SYNOPSIS
        Copia Logo-Bsb.ico para AppData local (atalho na Area de Trabalho).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SourceIcon
    )

    $localDir = Join-Path $env:LOCALAPPDATA 'RPA-AD'
    if (-not (Test-Path -LiteralPath $localDir)) {
        New-Item -ItemType Directory -Path $localDir -Force | Out-Null
    }

    $localIcon = Join-Path $localDir 'Logo-Bsb.ico'
    Copy-Item -LiteralPath $SourceIcon -Destination $localIcon -Force
    return $localIcon
}

function New-PortalArgusShortcut {
    <#
    .SYNOPSIS
        Cria atalho .lnk para o portal ARGUS (exe SUPORTE + icone BSB).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$ShortcutPath,
        [Parameter(Mandatory = $true)]
        [string]$SuporteRoot,
        [string]$WorkingDirectory = '',
        [string]$Description = 'Portal ARGUS / AD - BSB Seguranca',
        [switch]$UseLocalIcon
    )

    $scriptsFolder = Join-Path $SuporteRoot 'scripts'
    $exePath = Join-Path $scriptsFolder 'Portal-Acessos-Admin.exe'

    if (-not (Test-Path -LiteralPath $exePath)) {
        throw "Portal-Acessos-Admin.exe nao encontrado: $exePath`nExecute Build-ExecutavelPortalAdmin.ps1 no SUPORTE."
    }

    if ([string]::IsNullOrWhiteSpace($WorkingDirectory)) {
        $WorkingDirectory = $scriptsFolder
    }

    $iconSource = Get-PortalBrandIconForShortcut -ProjectRoot $SuporteRoot -ScriptRootPath $scriptsFolder
    if (-not $iconSource) {
        $iconSource = Join-Path $scriptsFolder 'Logo-Bsb.ico'
    }

    $iconLocation = ('{0},0' -f $exePath)
    if ($UseLocalIcon -and (Test-Path -LiteralPath $iconSource)) {
        $iconLocation = ('{0},0' -f (Copy-PortalIconLocal -SourceIcon $iconSource))
    }
    elseif (Test-Path -LiteralPath $iconSource) {
        $iconLocation = ('{0},0' -f $exePath)
    }

    $shortcutDir = Split-Path -Parent $ShortcutPath
    if ($shortcutDir -and -not (Test-Path -LiteralPath $shortcutDir)) {
        New-Item -ItemType Directory -Path $shortcutDir -Force | Out-Null
    }

    if (Test-Path -LiteralPath $ShortcutPath) {
        Remove-Item -LiteralPath $ShortcutPath -Force
    }

    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($ShortcutPath)
    $shortcut.TargetPath = $exePath
    $shortcut.Arguments = ''
    $shortcut.WorkingDirectory = $WorkingDirectory
    $shortcut.Description = $Description
    $shortcut.IconLocation = $iconLocation
    $shortcut.Save()

    return $ShortcutPath
}
