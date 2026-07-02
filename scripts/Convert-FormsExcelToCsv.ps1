<#
.SYNOPSIS
    Converte export Excel do Microsoft Forms para CSV do provisionamento AD.

.DESCRIPTION
    Usa convert_forms_excel.py (openpyxl) e config\Grupos-RH.psd1 para mapear permissões.
    Por padrão exporta apenas solicitações "Criar novo usuário".

.EXAMPLE
    .\Convert-FormsExcelToCsv.ps1 -ExcelPath "..\data\PEDIDOS DE USUARIOS(1-1).xlsx"

.EXAMPLE
    .\Convert-FormsExcelToCsv.ps1 -ExcelPath "..\data\PEDIDOS DE USUARIOS(1-1).xlsx" -RunProvisioning -DryRun
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$ExcelPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'data\PEDIDOS DE USUARIOS(1-1).xlsx'),

    [Parameter(Mandatory = $false)]
    [string]$OutputCsvPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'data\fila-provisionamento.csv'),

    [switch]$IncludeAllTypes,

    [switch]$RunProvisioning,

    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Parent $PSScriptRoot
$GruposRhPath = Join-Path $ProjectRoot 'config\Grupos-RH.psd1'
$PythonScript = Join-Path $PSScriptRoot 'convert_forms_excel.py'
$RequirementsFile = Join-Path $ProjectRoot 'requirements.txt'

function Write-ConvertLog {
    <#
    .SYNOPSIS
        Escreve mensagens padronizadas do conversor no console.
    #>
    param(
        [ValidateSet('INFO', 'WARN', 'ERROR', 'SUCCESS')]
        [string]$Level,

        [string]$Message
    )

    switch ($Level) {
        'ERROR'   { Write-Host "[ERROR] $Message" -ForegroundColor Red }
        'WARN'    { Write-Host "[WARN] $Message" -ForegroundColor Yellow }
        'SUCCESS' { Write-Host "[SUCCESS] $Message" -ForegroundColor Green }
        default   { Write-Host "[INFO] $Message" }
    }
}

function Resolve-InputFilePath {
    <#
    .SYNOPSIS
        Valida e resolve caminho absoluto de arquivo de entrada.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,

        [Parameter(Mandatory = $true)]
        [string]$Description
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        throw "$Description não informado."
    }

    $fullPath = [System.IO.Path]::GetFullPath($Path.Trim().Trim('"'))
    if (-not (Test-Path -LiteralPath $fullPath)) {
        throw "$Description não encontrado: $fullPath"
    }

    return $fullPath
}

function Invoke-PythonCommand {
    <#
    .SYNOPSIS
        Executa Python capturando stdout/stderr sem interromper por ErrorAction Stop.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Executable,

        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )

    $previousErrorAction = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'

    try {
        $output = & $Executable @Arguments 2>&1
        return @{
            Output   = @($output)
            ExitCode = $LASTEXITCODE
        }
    }
    finally {
        $ErrorActionPreference = $previousErrorAction
    }
}

function Test-PythonCandidate {
    <#
    .SYNOPSIS
        Valida se um executável Python responde e possui openpyxl instalado.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Executable,

        [string[]]$Arguments = @()
    )

    if ([string]::IsNullOrWhiteSpace($Executable)) {
        return $false
    }

    if ($Executable -match '\\WindowsApps\\python\.exe$') {
        return $false
    }

    $versionCheck = Invoke-PythonCommand -Executable $Executable -Arguments ($Arguments + @('-c', 'import sys; print(sys.version)'))
    if ($versionCheck.ExitCode -ne 0) {
        return $false
    }

    $openpyxlCheck = Invoke-PythonCommand -Executable $Executable -Arguments ($Arguments + @('-c', 'import openpyxl; print(openpyxl.__version__)'))
    return ($openpyxlCheck.ExitCode -eq 0 -and $openpyxlCheck.Output)
}

function Get-PythonCommand {
    <#
    .SYNOPSIS
        Localiza Python válido (evita stub da Microsoft Store e PATH inconsistente).
    #>
    $candidates = @()

    $pyLauncher = Get-Command py -ErrorAction SilentlyContinue
    if ($pyLauncher) {
        $candidates += [pscustomobject]@{
            Executable = $pyLauncher.Source
            Arguments  = @('-3')
            Label      = 'py -3'
        }
    }

    foreach ($pythonPath in @(
            'C:\Program Files\Python312\python.exe'
            'C:\Program Files\Python311\python.exe'
            'C:\Program Files\Python310\python.exe'
        )) {
        if (Test-Path -LiteralPath $pythonPath) {
            $candidates += [pscustomobject]@{
                Executable = $pythonPath
                Arguments  = @()
                Label      = $pythonPath
            }
        }
    }

    $pythonCmd = Get-Command python -ErrorAction SilentlyContinue
    if ($pythonCmd -and $pythonCmd.Source -notmatch '\\WindowsApps\\python\.exe$') {
        $candidates += [pscustomobject]@{
            Executable = $pythonCmd.Source
            Arguments  = @()
            Label      = $pythonCmd.Source
        }
    }

    foreach ($candidate in $candidates | Select-Object -Unique -Property Executable, Arguments, Label) {
        if (Test-PythonCandidate -Executable $candidate.Executable -Arguments $candidate.Arguments) {
            Write-ConvertLog -Level 'INFO' -Message "Python selecionado: $($candidate.Label)"
            return @{
                Executable = $candidate.Executable
                Arguments  = $candidate.Arguments
            }
        }
    }

    throw @"
Python 3 com openpyxl não encontrado neste terminal.
Instale com: py -3 -m pip install -r "$RequirementsFile"
Ou use o terminal do Cursor, que já possui o ambiente configurado.
"@
}

function Test-PythonDependency {
    <#
    .SYNOPSIS
        Confirma openpyxl e instala dependências se necessário.
    #>
    param(
        [Parameter(Mandatory = $true)]
        $PythonInfo
    )

    $check = Invoke-PythonCommand -Executable $PythonInfo.Executable -Arguments (
        $PythonInfo.Arguments + @('-c', 'import openpyxl; print(openpyxl.__version__)')
    )

    if ($check.ExitCode -eq 0 -and $check.Output) {
        Write-ConvertLog -Level 'INFO' -Message "openpyxl disponível (versão $($check.Output[-1])."
        return
    }

    Write-ConvertLog -Level 'WARN' -Message 'openpyxl não encontrado. Instalando dependências...'

    if (-not (Test-Path -LiteralPath $RequirementsFile)) {
        throw "Arquivo requirements.txt não encontrado: $RequirementsFile"
    }

    $pip = Invoke-PythonCommand -Executable $PythonInfo.Executable -Arguments (
        $PythonInfo.Arguments + @('-m', 'pip', 'install', '-r', $RequirementsFile)
    )

    foreach ($line in @($pip.Output)) {
        $text = "$line".Trim()
        if ($text) {
            Write-ConvertLog -Level 'INFO' -Message $text
        }
    }

    if ($pip.ExitCode -ne 0) {
        throw "Falha ao instalar openpyxl. Execute: py -3 -m pip install -r `"$RequirementsFile`""
    }
}

function Export-GroupMappingJson {
    <#
    .SYNOPSIS
        Exporta config\Grupos-RH.psd1 para JSON temporário consumido pelo Python.
    #>
    if (-not (Test-Path -LiteralPath $GruposRhPath)) {
        throw "Arquivo não encontrado: $GruposRhPath"
    }

    $gruposConfig = Import-PowerShellDataFile -Path $GruposRhPath
    $tempJson = Join-Path ([System.IO.Path]::GetTempPath()) ("grupos-rh-{0}.json" -f ([guid]::NewGuid().ToString()))

    $gruposConfig.Grupos | ConvertTo-Json -Depth 3 | Set-Content -Path $tempJson -Encoding UTF8
    return $tempJson
}

function Invoke-FormsExcelConversion {
    <#
    .SYNOPSIS
        Executa convert_forms_excel.py e retorna caminho do CSV gerado.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$ExcelFullPath,

        [Parameter(Mandatory = $true)]
        [string]$OutputFullPath,

        [switch]$IncludeAllTypes
    )

    $pythonInfo = Get-PythonCommand
    Test-PythonDependency -PythonInfo $pythonInfo

    $groupsMapJson = Export-GroupMappingJson

    try {
        $pyArgs = $pythonInfo.Arguments + @(
            $PythonScript,
            '--excel', $ExcelFullPath,
            '--output', $OutputFullPath,
            '--groups-map', $groupsMapJson
        )

        if ($IncludeAllTypes) {
            $pyArgs += '--include-all-types'
        }

        Write-ConvertLog -Level 'INFO' -Message "Convertendo Excel: $ExcelFullPath"

        $pythonResult = Invoke-PythonCommand -Executable $pythonInfo.Executable -Arguments $pyArgs
        $pythonOutput = $pythonResult.Output
        $exitCode = $pythonResult.ExitCode

        foreach ($line in @($pythonOutput)) {
            $text = "$line".Trim()
            if (-not $text) { continue }

            if ($text -match '^ERRO:') {
                Write-ConvertLog -Level 'ERROR' -Message $text
            }
            elseif ($text -match '^AVISO:') {
                Write-ConvertLog -Level 'WARN' -Message $text
            }
            else {
                Write-ConvertLog -Level 'INFO' -Message $text
            }
        }

        if ($exitCode -ne 0) {
            $lastErrorLine = @($pythonOutput | ForEach-Object { "$_" } | Where-Object { $_ -match '^ERRO:' } | Select-Object -Last 1)
            if ($lastErrorLine) {
                throw ($lastErrorLine -replace '^ERRO:\s*', '')
            }

            $trace = @($pythonOutput | ForEach-Object { "$_" } | Where-Object { $_ -notmatch '^ERRO:' }) -join [Environment]::NewLine
            if ($trace) {
                throw $trace
            }

            throw "Conversão falhou (exit code $exitCode)."
        }

        if (-not (Test-Path -LiteralPath $OutputFullPath)) {
            throw "CSV não foi gerado: $OutputFullPath"
        }

        Write-ConvertLog -Level 'SUCCESS' -Message "CSV gerado: $OutputFullPath"
        return $OutputFullPath
    }
    finally {
        if (Test-Path -LiteralPath $groupsMapJson) {
            Remove-Item -LiteralPath $groupsMapJson -Force -ErrorAction SilentlyContinue
        }
    }
}

try {
    $excelFullPath = Resolve-InputFilePath -Path $ExcelPath -Description 'Excel'
    $outputFullPath = [System.IO.Path]::GetFullPath($OutputCsvPath.Trim().Trim('"'))

    $csvPath = Invoke-FormsExcelConversion `
        -ExcelFullPath $excelFullPath `
        -OutputFullPath $outputFullPath `
        -IncludeAllTypes:$IncludeAllTypes

    if ($RunProvisioning) {
        $provisionScript = Join-Path $PSScriptRoot 'New-ADUsersFromCsv.ps1'
        $provisionParams = @{
            CsvPath = $csvPath
        }

        if ($DryRun) {
            $provisionParams.DryRun = $true
        }

        Write-ConvertLog -Level 'INFO' -Message 'Iniciando provisionamento AD...'
        & $provisionScript @provisionParams
    }
    else {
        Write-ConvertLog -Level 'INFO' -Message "Próximo passo: .\New-ADUsersFromCsv.ps1 -CsvPath `"$csvPath`" -DryRun"
    }
}
catch {
    Write-ConvertLog -Level 'ERROR' -Message $_.Exception.Message

    if ($_.Exception.InnerException) {
        Write-ConvertLog -Level 'ERROR' -Message $_.Exception.InnerException.Message
    }

    exit 1
}
