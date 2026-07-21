# Registro de auditoria das operacoes de acesso (criacao, senha, permissoes).

function Get-UncShareRootFromPath {
    <#
    .SYNOPSIS
        Extrai a raiz do compartilhamento (\\servidor\share) de um caminho UNC completo.
    #>
    param(
        [string]$UncPath
    )

    if ([string]::IsNullOrWhiteSpace($UncPath)) {
        return $null
    }

    if ($UncPath -match '^(\\\\[^\\]+\\[^\\]+)') {
        return $Matches[1]
    }

    return $null
}

function Connect-NetworkDriveIfNeeded {
    <#
    .SYNOPSIS
        Mapeia letra de unidade (ex.: G:) na sessao atual quando ausente.
    .DESCRIPTION
        Sessoes elevadas (UAC / .bat como Admin) nao herdam unidades mapeadas na sessao normal.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$DriveLetter,

        [string]$ShareUncRoot
    )

    $letter = $DriveLetter.Trim().TrimEnd(':').ToUpperInvariant()
    $driveRoot = '{0}:\' -f $letter

    if (Test-Path -LiteralPath $driveRoot) {
        return $true
    }

    if ([string]::IsNullOrWhiteSpace($ShareUncRoot)) {
        return $false
    }

    $share = $ShareUncRoot.Trim().TrimEnd('\')

    try {
        $output = & net.exe use ("{0}:" -f $letter) $share 2>&1
        if ($LASTEXITCODE -ne 0) {
            $text = ($output | Out-String).Trim()
            # 85 = nome local ja em uso; unidade pode estar acessivel mesmo assim
            if ($text -match '\b85\b') {
                return (Test-Path -LiteralPath $driveRoot)
            }

            return $false
        }

        return (Test-Path -LiteralPath $driveRoot)
    }
    catch {
        return $false
    }
}

function Get-SharedLogFolderPath {
    <#
    .SYNOPSIS
        Resolve a pasta de logs compartilhada (G: ou UNC) a partir de config\Settings.psd1.
    #>
    param(
        [string]$ProjectRoot
    )

    if (-not $ProjectRoot) {
        $ProjectRoot = Split-Path -Parent $PSScriptRoot
    }

    if ($env:RPA_AD_LOG_FOLDER -and -not [string]::IsNullOrWhiteSpace($env:RPA_AD_LOG_FOLDER)) {
        return [System.IO.Path]::GetFullPath($env:RPA_AD_LOG_FOLDER.Trim())
    }

    $settingsPath = Join-Path $ProjectRoot 'config\Settings.psd1'
    if (-not (Test-Path -LiteralPath $settingsPath)) {
        return Join-Path $ProjectRoot 'logs'
    }

    $cfg = Import-PowerShellDataFile -Path $settingsPath
    $root = [string]$cfg.LogFolder
    $unc = if ($cfg.LogFolderUnc) { [string]$cfg.LogFolderUnc } else { '' }

    if ([string]::IsNullOrWhiteSpace($root)) {
        return Join-Path $ProjectRoot 'logs'
    }

    if ($root -notmatch '^[a-zA-Z]:\\' -and $root -notmatch '^\\\\') {
        return [System.IO.Path]::GetFullPath((Join-Path $ProjectRoot $root))
    }

    if ($root -match '^([a-zA-Z]):') {
        $driveLetter = $Matches[1]
        $driveRoot = '{0}:\' -f $driveLetter

        if (-not (Test-Path -LiteralPath $driveRoot)) {
            $shareRoot = $null
            if ($cfg.LogDriveUnc) {
                $shareRoot = [string]$cfg.LogDriveUnc
            }
            elseif ($unc) {
                $shareRoot = Get-UncShareRootFromPath -UncPath $unc
            }

            if ($shareRoot) {
                $null = Connect-NetworkDriveIfNeeded -DriveLetter $driveLetter -ShareUncRoot $shareRoot
            }
        }

        if (Test-Path -LiteralPath $driveRoot) {
            return [System.IO.Path]::GetFullPath($root)
        }

        if ($unc -and (Test-Path -LiteralPath $unc)) {
            return $unc.TrimEnd('\')
        }

        throw @"
A unidade '$($driveLetter):' nao esta mapeada nesta sessao.
Logs compartilhados: $root

Opcoes:
  1) Preencha LogFolderUnc e LogDriveUnc em config\Settings.psd1
  2) Defina a variavel RPA_AD_LOG_FOLDER com o caminho UNC
  3) Mapeie G: nesta sessao antes de abrir o portal
"@
    }

    return [System.IO.Path]::GetFullPath($root)
}

function Write-AccessAuditLog {
    <#
    .SYNOPSIS
        Grava entrada de auditoria em JSONL (uma linha JSON por operacao).
    #>
    param(
        [Parameter(Mandatory = $true)][string]$LogFolder,
        [Parameter(Mandatory = $true)][string]$TipoSolicitacao,
        [Parameter(Mandatory = $true)][string]$Resultado,
        [string]$Solicitante = '',
        [string]$Aprovador = $env:USERNAME,
        [string]$Nome = '',
        [string]$Login = '',
        [string]$SenhaRegistrada = '(mascarada)',
        [string[]]$GruposAdicionados = @(),
        [string[]]$GruposRemovidos = @(),
        [string]$Observacao = ''
    )

    if (-not (Test-Path -LiteralPath $LogFolder)) {
        New-Item -ItemType Directory -Path $LogFolder -Force | Out-Null
    }

    $entry = [ordered]@{
        DataHora           = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        Maquina            = if ($env:COMPUTERNAME) { $env:COMPUTERNAME } else { '' }
        UsuarioWindows     = if ($env:USERNAME) { $env:USERNAME } else { '' }
        ContaAd            = if (Get-Command Get-PortalAdSamAccountName -ErrorAction SilentlyContinue) {
            [string](Get-PortalAdSamAccountName)
        }
        else { '' }
        TipoSolicitacao    = $TipoSolicitacao
        Solicitante        = $Solicitante
        Aprovador          = $Aprovador
        Nome               = $Nome
        Login              = $Login
        SenhaRegistrada    = $SenhaRegistrada
        GruposAdicionados  = @($GruposAdicionados)
        GruposRemovidos    = @($GruposRemovidos)        
        Resultado          = $Resultado
        Observacao         = $Observacao
    }

    $auditFile = Join-Path $LogFolder ('auditoria-{0}.jsonl' -f (Get-Date -Format 'yyyyMMdd'))
    ($entry | ConvertTo-Json -Compress -Depth 4) | Add-Content -Path $auditFile -Encoding UTF8
}
