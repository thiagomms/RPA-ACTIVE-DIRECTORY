# Funcoes da fila de solicitacoes (pasta compartilhada G:).

function Test-IsRunningAsAdministrator {
    <#
    .SYNOPSIS
        Verifica se o PowerShell atual esta executando com privilegios de Administrador do Windows.
    #>
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Resolve-AccessRequestQueueRootPath {
    <#
    .SYNOPSIS
        Resolve caminho da fila; se G: nao existir (sessao Admin), usa UNC ou variavel de ambiente.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$ConfiguredRoot,

        [string]$ConfiguredUnc = '',
        [string]$ProjectRoot = ''
    )

    $root = $ConfiguredRoot.Trim()
    if ([string]::IsNullOrWhiteSpace($root)) {
        throw 'QueueRoot nao configurado.'
    }

    if ($root -notmatch '^[a-zA-Z]:\\' -and $root -notmatch '^\\\\') {
        if ([string]::IsNullOrWhiteSpace($ProjectRoot)) {
            throw 'ProjectRoot obrigatorio para caminho relativo da fila.'
        }
        return [System.IO.Path]::GetFullPath((Join-Path $ProjectRoot $root))
    }

    if ($root -match '^([a-zA-Z]):') {
        $driveLetter = $Matches[1]
        $driveRoot = '{0}:\' -f $driveLetter

        if (-not (Test-Path -LiteralPath $driveRoot)) {
            $unc = $ConfiguredUnc.Trim()
            $shareRoot = $null
            if ($unc) {
                $auditScript = Join-Path $PSScriptRoot 'Write-AccessAuditLog.ps1'
                if ((Get-Command Get-UncShareRootFromPath -ErrorAction SilentlyContinue) -eq $null) {
                    if (Test-Path -LiteralPath $auditScript) {
                        . $auditScript
                    }
                }

                if (Get-Command Get-UncShareRootFromPath -ErrorAction SilentlyContinue) {
                    $shareRoot = Get-UncShareRootFromPath -UncPath $unc
                }

                if ($shareRoot -and (Get-Command Connect-NetworkDriveIfNeeded -ErrorAction SilentlyContinue)) {
                    $null = Connect-NetworkDriveIfNeeded -DriveLetter $driveLetter -ShareUncRoot $shareRoot
                }
            }
        }

        if (Test-Path -LiteralPath $driveRoot) {
            return [System.IO.Path]::GetFullPath($root)
        }

        $unc = $ConfiguredUnc.Trim()
        if ($unc -and (Test-Path -LiteralPath $unc)) {
            return $unc.TrimEnd('\')
        }

        throw @"
A unidade '$($driveLetter):' nao esta mapeada nesta sessao.
Isso e comum ao abrir como Administrador.

Opcoes:
  1) Preencha QueueRootUnc em config\Solicitacoes.psd1 (caminho \\servidor\...)
  2) Defina a variavel RPA_AD_QUEUE_ROOT com o caminho UNC
  3) Mapeie G: nesta sessao antes de abrir o programa
"@
    }

    return [System.IO.Path]::GetFullPath($root)
}

function Get-AccessRequestQueueConfig {
    <#
    .SYNOPSIS
        Carrega caminhos da fila a partir de config\Solicitacoes.psd1.
    #>
    param(
        [string]$ProjectRoot
    )

    if (-not $ProjectRoot) {
        $ProjectRoot = Split-Path -Parent $PSScriptRoot
    }

    $configPath = Join-Path $ProjectRoot 'config\Solicitacoes.psd1'
    if (-not (Test-Path -LiteralPath $configPath)) {
        throw "Arquivo de configuracao nao encontrado: $configPath"
    }

    $cfg = Import-PowerShellDataFile -Path $configPath

    # Variavel de ambiente (mesmo caminho em todas as maquinas, sem editar arquivo)
    if ($env:RPA_AD_QUEUE_ROOT -and -not [string]::IsNullOrWhiteSpace($env:RPA_AD_QUEUE_ROOT)) {
        $root = $env:RPA_AD_QUEUE_ROOT.Trim()
        $configuredUnc = ''
    }
    else {
        $root = [string]$cfg.QueueRoot
        $configuredUnc = if ($cfg.QueueRootUnc) { [string]$cfg.QueueRootUnc } else { '' }
    }

    if ([string]::IsNullOrWhiteSpace($root)) {
        throw 'QueueRoot nao configurado (config\Solicitacoes.psd1 ou variavel RPA_AD_QUEUE_ROOT).'
    }

    $root = Resolve-AccessRequestQueueRootPath -ConfiguredRoot $root -ConfiguredUnc $configuredUnc -ProjectRoot $ProjectRoot

    $isShared = Test-AccessRequestQueuePathIsShared -QueueRoot $root

    $historicoFolderName = if ($cfg.HistoricoFolder) { [string]$cfg.HistoricoFolder } else { 'historico' }
    if ($cfg.HistoricoCsvFile) {
        $historicoCsvFile = [string]$cfg.HistoricoCsvFile
    }
    elseif ($cfg.HistoricoExcelFile) {
        $historicoCsvFile = [System.IO.Path]::ChangeExtension([string]$cfg.HistoricoExcelFile, '.csv')
    }
    else {
        $historicoCsvFile = 'solicitacoes-historico.csv'
    }
    $historicoPath = Join-Path (Split-Path -Parent $root) $historicoFolderName
    $historicoCsvPath = Join-Path $historicoPath $historicoCsvFile

    return [pscustomobject]@{
        QueueRoot          = $root
        PendentePath       = Join-Path $root $cfg.PendenteFolder
        ProcessadaPath     = Join-Path $root $cfg.ProcessadaFolder
        RejeitadaPath      = Join-Path $root $cfg.RejeitadaFolder
        RequestLogPath     = Join-Path $root $cfg.RequestLogFolder
        HistoricoPath      = $historicoPath
        HistoricoCsvPath   = $historicoCsvPath
        HistoricoCsvFile   = $historicoCsvFile
        ProjectRoot        = $ProjectRoot
        IsSharedPath       = $isShared
    }
}

function Test-AccessRequestQueuePathIsShared {
    <#
    .SYNOPSIS
        Indica se a fila aponta para rede/compartilhamento (G:, UNC) e nao pasta local do usuario.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$QueueRoot
    )

    if ($QueueRoot -match '^\\\\') { return $true }
    if ($QueueRoot -match '^[a-zA-Z]:\\') {
        $drive = $QueueRoot.Substring(0, 2)
        try {
            $driveInfo = [System.IO.DriveInfo]::new($drive)
            if ($driveInfo.DriveType -eq 'Network') { return $true }
        }
        catch { }
        if ($QueueRoot -match '\\Users\\') { return $false }
        return $true
    }
    return $false
}

function Test-AccessRequestQueueConnection {
    <#
    .SYNOPSIS
        Testa se a pasta da fila existe e se o usuario atual consegue gravar em pendentes.
    #>
    param(
        [Parameter(Mandatory = $true)]
        $QueueConfig
    )

    $messages = @()
    $ok = $true

    if (-not $QueueConfig.IsSharedPath) {
        $messages += 'AVISO: A fila esta em pasta LOCAL deste PC. Outras maquinas NAO verao os pedidos.'
        $messages += 'Configure G:\ ou variavel RPA_AD_QUEUE_ROOT para pasta compartilhada.'
    }

    try {
        Initialize-AccessRequestQueueFolders -QueueConfig $QueueConfig
    }
    catch {
        return [pscustomobject]@{
            Ok       = $false
            IsShared = $QueueConfig.IsSharedPath
            Message  = (@($messages) + "Nao foi possivel criar/acessar a fila: $($_.Exception.Message)") -join "`n"
        }
    }

    $testFile = Join-Path $QueueConfig.PendentePath ('.teste-acesso-{0}.tmp' -f $env:USERNAME)
    try {
        'ok' | Set-Content -LiteralPath $testFile -Encoding UTF8 -Force
        Remove-Item -LiteralPath $testFile -Force
        $messages += "Conexao OK: $($QueueConfig.PendentePath)"
    }
    catch {
        $ok = $false
        $messages += "Sem permissao de gravacao em: $($QueueConfig.PendentePath)"
        $messages += $_.Exception.Message
    }

    return [pscustomobject]@{
        Ok       = $ok
        IsShared = $QueueConfig.IsSharedPath
        Message  = ($messages -join "`n")
    }
}

function Initialize-AccessRequestQueueFolders {
    <#
    .SYNOPSIS
        Garante que a pasta da fila e subpastas existem; mensagem clara se faltar permissao na rede.
    #>
    param(
        [Parameter(Mandatory = $true)]
        $QueueConfig
    )

    $root = $QueueConfig.QueueRoot
    $subPaths = @(
        $QueueConfig.PendentePath,
        $QueueConfig.ProcessadaPath,
        $QueueConfig.RejeitadaPath,
        $QueueConfig.RequestLogPath
    )

    if (-not (Test-Path -LiteralPath $root)) {
        $parent = Split-Path -Parent $root
        if (-not (Test-Path -LiteralPath $parent)) {
            throw @"
A pasta de rede nao existe: $parent

A TI deve criar manualmente (uma vez):
  $root
  $($subPaths -join "`n  ")

Depois liberar gravacao para o RH em 'pendentes' e 'logs',
e para a TI em todas as subpastas.
"@
        }

        try {
            New-Item -ItemType Directory -Path $root -Force -ErrorAction Stop | Out-Null
        }
        catch {
            throw @"
Sem permissao para criar: $root

Usuario: $env:USERNAME | Maquina: $env:COMPUTERNAME

A TI deve criar a pasta 'solicitacoes' e as subpastas dentro de:
  G:\BRASILIA\SUPORTE\RPA-AD\

Detalhe: $($_.Exception.Message)
"@
        }
    }

    foreach ($path in $subPaths) {
        if (Test-Path -LiteralPath $path) { continue }

        try {
            New-Item -ItemType Directory -Path $path -Force -ErrorAction Stop | Out-Null
        }
        catch {
            throw @"
Sem permissao para criar: $path

Peca a TI executar (uma vez) na pasta de rede:
  .\New-FilaSolicitacoesPastas.ps1

Detalhe: $($_.Exception.Message)
"@
        }
    }

    if ($QueueConfig.HistoricoPath -and -not (Test-Path -LiteralPath $QueueConfig.HistoricoPath)) {
        try {
            New-Item -ItemType Directory -Path $QueueConfig.HistoricoPath -Force -ErrorAction Stop | Out-Null
        }
        catch {
            Write-Verbose "Historico CSV: sem permissao para criar $($QueueConfig.HistoricoPath)"
        }
    }
}

function Write-AccessRequestQueueLog {
    <#
    .SYNOPSIS
        Grava linha de log da fila de solicitacoes (arquivo diario na pasta G:).
    #>
    param(
        [Parameter(Mandatory = $true)]
        $QueueConfig,

        [Parameter(Mandatory = $true)]
        [ValidateSet('INFO', 'WARN', 'ERROR', 'SUCCESS')]
        [string]$Level,

        [Parameter(Mandatory = $true)]
        [string]$Message,

        [string]$RequestId = ''
    )

    Initialize-AccessRequestQueueFolders -QueueConfig $QueueConfig

    $line = '[{0}] [{1}] {2}{3}' -f `
        (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),
        $Level,
        $(if ($RequestId) { "[$RequestId] " } else { '' }),
        $Message

    $logFile = Join-Path $QueueConfig.RequestLogPath ('solicitacoes-{0}.log' -f (Get-Date -Format 'yyyyMMdd'))
    Add-Content -Path $logFile -Value $line -Encoding UTF8
    return $line
}

function New-AccessRequestRecord {
    <#
    .SYNOPSIS
        Monta objeto de solicitacao para gravar na fila pendente.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$TipoSolicitacao,

        [string]$NomeCompleto = '',
        [string]$Login = '',
        [string]$Grupo = '',
        [string]$Observacao = '',
        [string]$AvisoDuplicata = '',
        [string]$SenhaSolicitada = '',
        [array]$ContasExistentes = @()
    )

    return [ordered]@{
        Id               = [guid]::NewGuid().ToString()
        DataHora         = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        Solicitante      = $env:USERNAME
        Maquina          = $env:COMPUTERNAME
        TipoSolicitacao  = $TipoSolicitacao
        NomeCompleto     = $NomeCompleto
        Login            = $Login
        Grupo            = $Grupo
        SenhaSolicitada  = $SenhaSolicitada
        Observacao       = $Observacao
        AvisoDuplicata   = $AvisoDuplicata
        ContasExistentes = @($ContasExistentes)
        Status           = 'Pendente'
    }
}

function New-AccessRequestHistoryExcelRow {
    <#
    .SYNOPSIS
        Monta objeto de linha para o CSV de historico a partir da solicitacao.
    #>
    param(
        [Parameter(Mandatory = $true)]
        $Request
    )

    return [ordered]@{
        Protocolo       = [string]$Request.Id
        DataHora        = [string]$Request.DataHora
        TipoSolicitacao = [string]$Request.TipoSolicitacao
        Solicitante     = [string]$Request.Solicitante
        Maquina         = [string]$Request.Maquina
        NomeCompleto    = [string]$Request.NomeCompleto
        Login           = [string]$Request.Login
        Grupo           = [string]$Request.Grupo
        SenhaSolicitada = [string]$Request.SenhaSolicitada
        Observacao      = [string]$Request.Observacao
        AvisoDuplicata  = [string]$Request.AvisoDuplicata
        Status          = if ($Request.Status) { [string]$Request.Status } else { 'Pendente' }
        # Coluna mantida para compatibilidade com Power BI / CSV existente (sem arquivo JSON).
        ArquivoJson     = ''
    }
}

function Merge-AccessRequestObservacaoWithDetalhes {
    <#
    .SYNOPSIS
        Anexa detalhes extras da operacao na coluna Observacao do CSV (sem gerar JSON).
    #>
    param(
        [string]$Observacao,
        [hashtable]$Detalhes = @{}
    )

    if (-not $Detalhes -or $Detalhes.Count -eq 0) {
        return $Observacao
    }

    $partes = foreach ($item in $Detalhes.GetEnumerator()) {
        $valor = $item.Value
        if ($null -eq $valor) { continue }
        if ($valor -is [System.Collections.IEnumerable] -and $valor -isnot [string]) {
            $valorTexto = (($valor | ForEach-Object { [string]$_ }) -join ', ')
        }
        else {
            $valorTexto = [string]$valor
        }
        if ([string]::IsNullOrWhiteSpace($valorTexto)) { continue }
        '{0}={1}' -f $item.Key, $valorTexto
    }

    $detalhesTexto = ($partes | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join ' | '
    if ([string]::IsNullOrWhiteSpace($detalhesTexto)) {
        return $Observacao
    }
    if ([string]::IsNullOrWhiteSpace($Observacao)) {
        return $detalhesTexto
    }
    return '{0} | {1}' -f $Observacao, $detalhesTexto
}

function Format-AccessRequestHistoryCsvField {
    <#
    .SYNOPSIS
        Escapa um campo para CSV com delimitador ponto-e-virgula (Excel pt-BR).
    #>
    param([string]$Value)

    $text = if ($null -eq $Value) { '' } else { [string]$Value }
    if ($text -match '[;"\r\n]') {
        return '"' + ($text -replace '"', '""') + '"'
    }
    return $text
}

function Format-AccessRequestHistoryCsvLine {
    <#
    .SYNOPSIS
        Monta uma linha do historico CSV (cabecalho ou dados) separada por ponto-e-virgula.
    #>
    param(
        $Row,
        [switch]$Header
    )

    $columns = @(
        'Protocolo', 'DataHora', 'TipoSolicitacao', 'Solicitante', 'Maquina',
        'NomeCompleto', 'Login', 'Grupo', 'SenhaSolicitada', 'Observacao',
        'AvisoDuplicata', 'Status', 'ArquivoJson'
    )

    if ($Header) {
        return ($columns -join ';')
    }

    $values = foreach ($col in $columns) {
        $fieldValue = if ($Row.PSObject.Properties.Name -contains $col) { $Row.$col } else { '' }
        Format-AccessRequestHistoryCsvField -Value ([string]$fieldValue)
    }
    return ($values -join ';')
}

function Add-AccessRequestHistoryRowViaCsv {
    <#
    .SYNOPSIS
        Acrescenta linha no CSV de historico (sem abrir Microsoft Excel).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$CsvPath,

        [Parameter(Mandatory = $true)]
        $Row
    )

    $parentDir = Split-Path -Parent $CsvPath
    if (-not (Test-Path -LiteralPath $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }

    $lineObject = [pscustomobject]@{
        Protocolo       = [string]$Row.Protocolo
        DataHora        = [string]$Row.DataHora
        TipoSolicitacao = [string]$Row.TipoSolicitacao
        Solicitante     = [string]$Row.Solicitante
        Maquina         = [string]$Row.Maquina
        NomeCompleto    = [string]$Row.NomeCompleto
        Login           = [string]$Row.Login
        Grupo           = [string]$Row.Grupo
        SenhaSolicitada = [string]$Row.SenhaSolicitada
        Observacao      = [string]$Row.Observacao
        AvisoDuplicata  = [string]$Row.AvisoDuplicata
        Status          = [string]$Row.Status
        ArquivoJson     = [string]$Row.ArquivoJson
    }

    $dataLine = Format-AccessRequestHistoryCsvLine -Row $lineObject
    $utf8Bom = New-Object System.Text.UTF8Encoding $true
    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    $maxRetries = 6
    $lastError = $null

    for ($attempt = 1; $attempt -le $maxRetries; $attempt++) {
        try {
            if (-not (Test-Path -LiteralPath $CsvPath)) {
                $headerLine = Format-AccessRequestHistoryCsvLine -Header
                $content = "$headerLine`r`n$dataLine`r`n"
                [System.IO.File]::WriteAllText($CsvPath, $content, $utf8Bom)
            }
            else {
                [System.IO.File]::AppendAllText($CsvPath, "$dataLine`r`n", $utf8NoBom)
            }
            return $CsvPath
        }
        catch {
            $lastError = $_
            if ($attempt -lt $maxRetries) {
                Start-Sleep -Milliseconds (400 * $attempt)
            }
        }
    }

    throw "Nao foi possivel gravar no CSV de historico (arquivo aberto no Excel?): $($lastError.Exception.Message)"
}

function Add-AccessRequestToHistoryExcel {
    <#
    .SYNOPSIS
        Registra a solicitacao no CSV de historico na pasta RPA-AD\historico (sem abrir Excel).
    #>
    param(
        [Parameter(Mandatory = $true)]
        $QueueConfig,

        [Parameter(Mandatory = $true)]
        $Request
    )

    if (-not $QueueConfig.HistoricoCsvPath) {
        throw 'HistoricoCsvPath nao configurado.'
    }

    if (-not (Test-Path -LiteralPath $QueueConfig.HistoricoPath)) {
        New-Item -ItemType Directory -Path $QueueConfig.HistoricoPath -Force -ErrorAction Stop | Out-Null
    }

    $row = New-AccessRequestHistoryExcelRow -Request $Request
    return Add-AccessRequestHistoryRowViaCsv -CsvPath $QueueConfig.HistoricoCsvPath -Row $row
}

function Update-AccessRequestHistoryStatus {
    <#
    .SYNOPSIS
        Atualiza Status no CSV de historico do Operacional (ex.: Pendente -> Processado).
        Localiza por Protocolo e/ou por Login em pedidos de exclusao pendentes.
    #>
    param(
        [Parameter(Mandatory = $true)]
        $QueueConfig,

        [string]$Protocolo = '',
        [string]$Login = '',
        [string]$NovoStatus = 'Processado',
        [string]$ObservacaoExtra = '',
        [switch]$SomenteExclusao
    )

    if (-not $QueueConfig.HistoricoCsvPath) {
        throw 'HistoricoCsvPath nao configurado.'
    }

    $csvPath = [string]$QueueConfig.HistoricoCsvPath
    if (-not (Test-Path -LiteralPath $csvPath)) {
        return [pscustomobject]@{ Updated = 0; CsvPath = $csvPath }
    }

    $protocoloNorm = if ($Protocolo) { $Protocolo.Trim() } else { '' }
    $loginNorm = if ($Login) { $Login.Trim().ToLowerInvariant() } else { '' }
    if ([string]::IsNullOrWhiteSpace($protocoloNorm) -and [string]::IsNullOrWhiteSpace($loginNorm)) {
        throw 'Informe Protocolo e/ou Login para atualizar o historico CSV.'
    }

    $utf8Bom = New-Object System.Text.UTF8Encoding $true
    $maxRetries = 6
    $lastError = $null
    $updatedCount = 0

    for ($attempt = 1; $attempt -le $maxRetries; $attempt++) {
        try {
            $rows = @(Import-Csv -LiteralPath $csvPath -Delimiter ';' -Encoding UTF8)
            $updatedCount = 0

            foreach ($row in $rows) {
                $statusAtual = [string]$row.Status
                if ($statusAtual -notin @('Pendente', 'pendente')) { continue }

                $tipo = [string]$row.TipoSolicitacao
                if ($SomenteExclusao -and ($tipo -notmatch 'exclus')) { continue }

                $matchProtocolo = $protocoloNorm -and ([string]$row.Protocolo -eq $protocoloNorm)
                $matchLogin = $loginNorm -and ([string]$row.Login).Trim().ToLowerInvariant() -eq $loginNorm

                if (-not ($matchProtocolo -or $matchLogin)) { continue }

                $row.Status = $NovoStatus
                if (-not [string]::IsNullOrWhiteSpace($ObservacaoExtra)) {
                    $obs = [string]$row.Observacao
                    if ([string]::IsNullOrWhiteSpace($obs)) {
                        $row.Observacao = $ObservacaoExtra
                    }
                    else {
                        $row.Observacao = '{0} | {1}' -f $obs, $ObservacaoExtra
                    }
                }
                $updatedCount++
            }

            if ($updatedCount -eq 0) {
                return [pscustomobject]@{ Updated = 0; CsvPath = $csvPath }
            }

            $headerLine = Format-AccessRequestHistoryCsvLine -Header
            $dataLines = foreach ($row in $rows) {
                Format-AccessRequestHistoryCsvLine -Row $row
            }
            $content = ($headerLine + "`r`n" + (($dataLines) -join "`r`n") + "`r`n")
            [System.IO.File]::WriteAllText($csvPath, $content, $utf8Bom)

            return [pscustomobject]@{ Updated = $updatedCount; CsvPath = $csvPath }
        }
        catch {
            $lastError = $_
            if ($attempt -lt $maxRetries) {
                Start-Sleep -Milliseconds (400 * $attempt)
            }
        }
    }

    throw "Nao foi possivel atualizar o CSV de historico (arquivo aberto no Excel?): $($lastError.Exception.Message)"
}

function Complete-PendingExclusionRequests {
    <#
    .SYNOPSIS
        Apos exclusao no AD: arquiva JSONs pendentes do login e marca historico CSV como Processado.
    #>
    param(
        [Parameter(Mandatory = $true)]
        $QueueConfig,

        [Parameter(Mandatory = $true)]
        [string]$Login,

        [string]$Protocolo = '',
        [string]$Observacao = '',
        [string]$SourceFilePath = ''
    )

    $loginNorm = $Login.Trim()
    $arquivados = @()

    if ($SourceFilePath -and (Test-Path -LiteralPath $SourceFilePath)) {
        $dest = Move-AccessRequestFile -QueueConfig $QueueConfig `
            -SourceFilePath $SourceFilePath `
            -Destino 'Processada' `
            -Resultado 'Sucesso' `
            -Observacao $Observacao
        $arquivados += $dest
    }
    elseif (Test-Path -LiteralPath $QueueConfig.PendentePath) {
        foreach ($file in Get-ChildItem -LiteralPath $QueueConfig.PendentePath -Filter '*.json' -File) {
            try {
                $raw = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
                $tipo = [string]$raw.TipoSolicitacao
                $loginJson = [string]$raw.Login
                if ($tipo -notmatch 'exclus') { continue }
                if ($loginJson.Trim().ToLowerInvariant() -ne $loginNorm.ToLowerInvariant()) { continue }

                $dest = Move-AccessRequestFile -QueueConfig $QueueConfig `
                    -SourceFilePath $file.FullName `
                    -Destino 'Processada' `
                    -Resultado 'Sucesso' `
                    -Observacao $Observacao
                $arquivados += $dest
            }
            catch {
                # Ignora JSON invalido e segue com os demais.
            }
        }
    }

    $hist = Update-AccessRequestHistoryStatus -QueueConfig $QueueConfig `
        -Protocolo $Protocolo `
        -Login $loginNorm `
        -NovoStatus 'Processado' `
        -ObservacaoExtra $Observacao `
        -SomenteExclusao

    return [pscustomobject]@{
        Login           = $loginNorm
        ArquivosJson    = @($arquivados)
        LinhasHistorico = [int]$hist.Updated
        HistoricoCsv    = [string]$hist.CsvPath
    }
}

function Register-PortalOperationInHistoryExcel {
    <#
    .SYNOPSIS
        Grava operacao do Portal TI como nova linha no CSV unico de historico (G:\...\solicitacoes-historico.csv).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [string]$TipoSolicitacao,

        [string]$NomeCompleto = '',
        [string]$Login = '',
        [string]$Grupo = '',
        [string]$SenhaSolicitada = '',
        [string]$Observacao = '',
        [string]$AvisoDuplicata = '',
        [string]$Status = 'Processado',
        [string]$ReferenciaArquivo = '',
        [hashtable]$Detalhes = @{}
    )

    try {
        $queueConfig = Get-AccessRequestQueueConfig -ProjectRoot $ProjectRoot
        $request = New-AccessRequestRecord `
            -TipoSolicitacao $TipoSolicitacao `
            -NomeCompleto $NomeCompleto `
            -Login $Login `
            -Grupo $Grupo `
            -SenhaSolicitada $SenhaSolicitada `
            -Observacao $Observacao `
            -AvisoDuplicata $AvisoDuplicata
        $request.Status = $Status

        if ($ReferenciaArquivo -and -not $Detalhes.ContainsKey('ArquivoReferenciaLocal')) {
            $Detalhes['ArquivoReferenciaLocal'] = $ReferenciaArquivo
        }

        $request.Observacao = Merge-AccessRequestObservacaoWithDetalhes -Observacao $Observacao -Detalhes $Detalhes
        Add-AccessRequestToHistoryExcel -QueueConfig $queueConfig -Request $request | Out-Null
        Write-AccessRequestQueueLog -QueueConfig $queueConfig -Level 'INFO' `
            -RequestId $request.Id -Message "Portal TI: $TipoSolicitacao registrado no historico CSV ($($queueConfig.HistoricoCsvPath))"
        return $true
    }
    catch {
        try {
            $queueConfig = Get-AccessRequestQueueConfig -ProjectRoot $ProjectRoot
            Write-AccessRequestQueueLog -QueueConfig $queueConfig -Level 'WARN' `
                -Message "Portal TI: historico CSV nao gravado ($TipoSolicitacao): $($_.Exception.Message)"
        }
        catch { }
        return $false
    }
}

function Save-AccessRequestToQueue {
    <#
    .SYNOPSIS
        Salva solicitacao como JSON na pasta pendentes da unidade G:.
    #>
    param(
        [Parameter(Mandatory = $true)]
        $QueueConfig,

        [Parameter(Mandatory = $true)]
        $Request
    )

    Initialize-AccessRequestQueueFolders -QueueConfig $QueueConfig

    $fileName = '{0}.json' -f $Request.Id
    $target = Join-Path $QueueConfig.PendentePath $fileName

    ($Request | ConvertTo-Json -Depth 6) | Set-Content -Path $target -Encoding UTF8

    try {
        Add-AccessRequestToHistoryExcel -QueueConfig $QueueConfig -Request $Request | Out-Null
        Write-AccessRequestQueueLog -QueueConfig $QueueConfig -Level 'INFO' `
            -RequestId $Request.Id -Message "Historico CSV atualizado: $($QueueConfig.HistoricoCsvPath)"
    }
    catch {
        Write-AccessRequestQueueLog -QueueConfig $QueueConfig -Level 'WARN' `
            -RequestId $Request.Id -Message "Historico CSV nao gravado: $($_.Exception.Message)"
    }

    return $target
}

function Get-PendingAccessRequests {
    <#
    .SYNOPSIS
        Lista solicitacoes pendentes (JSON) ordenadas por data.
    #>
    param(
        [Parameter(Mandatory = $true)]
        $QueueConfig
    )

    if (-not (Test-Path -LiteralPath $QueueConfig.PendentePath)) {
        return @()
    }

    $items = @()
    foreach ($file in Get-ChildItem -LiteralPath $QueueConfig.PendentePath -Filter '*.json' -File | Sort-Object LastWriteTime) {
        try {
            $data = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            $items += [pscustomobject]@{
                FilePath = $file.FullName
                Request  = $data
                Label    = ('{0} | {1} | {2}' -f $data.DataHora, $data.TipoSolicitacao, $(if ($data.NomeCompleto) { $data.NomeCompleto } else { $data.Login }))
            }
        }
        catch {
            Write-Verbose "Ignorando arquivo invalido: $($file.FullName)"
        }
    }

    return @($items)
}

function Move-AccessRequestFile {
    <#
    .SYNOPSIS
        Move solicitacao da pasta pendentes para processadas ou rejeitadas.
    #>
    param(
        [Parameter(Mandatory = $true)]
        $QueueConfig,

        [Parameter(Mandatory = $true)]
        [string]$SourceFilePath,

        [Parameter(Mandatory = $true)]
        [ValidateSet('Processada', 'Rejeitada')]
        [string]$Destino,

        [string]$Aprovador = $env:USERNAME,
        [string]$Resultado = '',
        [string]$Observacao = ''
    )

    Initialize-AccessRequestQueueFolders -QueueConfig $QueueConfig

    if (-not (Test-Path -LiteralPath $SourceFilePath)) {
        throw "Arquivo de solicitacao nao encontrado: $SourceFilePath"
    }

    $destFolder = if ($Destino -eq 'Processada') { $QueueConfig.ProcessadaPath } else { $QueueConfig.RejeitadaPath }
    $raw = Get-Content -LiteralPath $SourceFilePath -Raw -Encoding UTF8 | ConvertFrom-Json
    $raw.Status = $Destino
    $raw | Add-Member -NotePropertyName DataHoraResolucao -NotePropertyValue (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') -Force
    $raw | Add-Member -NotePropertyName Aprovador -NotePropertyValue $Aprovador -Force
    if ($Resultado) { $raw | Add-Member -NotePropertyName ResultadoExecucao -NotePropertyValue $Resultado -Force }
    if ($Observacao) { $raw | Add-Member -NotePropertyName ObservacaoResolucao -NotePropertyValue $Observacao -Force }

    $destPath = Join-Path $destFolder (Split-Path -Leaf $SourceFilePath)
    ($raw | ConvertTo-Json -Depth 8) | Set-Content -Path $destPath -Encoding UTF8
    Remove-Item -LiteralPath $SourceFilePath -Force
    return $destPath
}

function Export-AccessRequestProvisioningCsv {
    <#
    .SYNOPSIS
        Gera CSV temporario para New-ADUsersFromCsv.ps1 a partir da solicitacao aprovada.
    #>
    param(
        [Parameter(Mandatory = $true)]
        $Request,

        [Parameter(Mandatory = $true)]
        [string]$OutputPath,

        [Parameter(Mandatory = $true)]
        [string]$SamAccountName,

        [Parameter(Mandatory = $true)]
        [string]$Senha
    )

    . (Join-Path $PSScriptRoot 'ADUserHelper.ps1')
    $parsed = Get-ParsedPersonNameFromFullName -FullName $Request.NomeCompleto
    $projectRoot = Split-Path $PSScriptRoot -Parent
    $settingsPath = Join-Path $projectRoot 'config\Settings.psd1'
    $targetOU = Get-ADOrganizationalUnitForSecurityGroup -SecurityGroup $Request.Grupo -SettingsPath $settingsPath

    $row = [pscustomobject]@{
        NomeCompleto    = $Request.NomeCompleto
        PrimeiroNome    = $parsed.PrimeiroNome
        Sobrenome       = $parsed.Sobrenome
        SamAccountName  = $SamAccountName
        Grupos          = $Request.Grupo
        UsuarioModelo   = ''
        OU              = $targetOU
        Departamento    = ''
        Cargo           = ''
        SenhaTemporaria = $Senha
    }

    $outputDir = Split-Path -Parent $OutputPath
    if ($outputDir -and -not (Test-Path -LiteralPath $outputDir)) {
        New-Item -ItemType Directory -Path $outputDir -Force | Out-Null
    }

    $row | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
    return $OutputPath
}

function Invoke-ApprovedAccessRequest {
    <#
    .SYNOPSIS
        Executa no AD a solicitacao aprovada (criar usuario, trocar senha ou alterar grupo).
    #>
    param(
        [Parameter(Mandatory = $true)]
        $Request,

        [Parameter(Mandatory = $true)]
        [string]$SamAccountName,

        [Parameter(Mandatory = $true)]
        [string]$Senha,

        [Parameter(Mandatory = $true)]
        [string]$Grupo,

        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )

    . (Join-Path $PSScriptRoot 'ADUserHelper.ps1')

    $tipo = [string]$Request.TipoSolicitacao

    switch -Regex ($tipo) {
        '^(Criar|CRIAR)' {
            $csvPath = Join-Path $ProjectRoot ('data\temp-solicitacao-{0}.csv' -f $Request.Id)
            Export-AccessRequestProvisioningCsv -Request $Request -OutputPath $csvPath `
                -SamAccountName $SamAccountName -Senha $Senha | Out-Null

            $provisionScript = Join-Path $PSScriptRoot 'New-ADUsersFromCsv.ps1'
            & $provisionScript -CsvPath $csvPath
            $exitCode = Get-ScriptExitCode

            if (Test-Path -LiteralPath $csvPath) {
                Remove-Item -LiteralPath $csvPath -Force -ErrorAction SilentlyContinue
            }

            if ($exitCode -ne 0) {
                $logLine = Get-LastProvisionErrorForUser -ProjectRoot $ProjectRoot -SamAccountName $SamAccountName
                $detail = if ($logLine) { "`n`nDetalhe do log: $logLine" } else { '' }
                throw "Falha ao criar '$SamAccountName' no AD (codigo $exitCode).$detail"
            }

            $check = Test-ADSamAccountNameExists -SamAccountName $SamAccountName
            if (-not $check.Exists) {
                throw "Provisionamento sem erro de script, mas '$SamAccountName' NAO foi encontrado no AD. Verifique permissao na OU."
            }

            return (Format-AccessOperationResult -Status 'Sucesso' -Nome $Request.NomeCompleto `
                    -Login $SamAccountName -Senha $Senha -SamAccountName $SamAccountName `
                    -Permissoes @($Grupo))
        }
        '^(Trocar|TROCAR)' {
            if ([string]::IsNullOrWhiteSpace($Senha)) {
                throw 'Informe a nova senha para trocar.'
            }
            Set-ADUserAccountPassword -SamAccountName $SamAccountName -NewPassword $Senha -UnlockAccount $true
            return (Format-AccessOperationResult -Status 'Sucesso' -Login $SamAccountName `
                    -Senha $Senha -SamAccountName $SamAccountName)
        }
        '^(Alterar|ALTERAR)' {
            if ([string]::IsNullOrWhiteSpace($Grupo)) {
                throw 'Informe o grupo para alterar permissao.'
            }
            Add-ADUserToSecurityGroup -SamAccountName $SamAccountName -GroupName $Grupo
            return (Format-AccessOperationResult -Status 'Sucesso' -Login $SamAccountName `
                    -SamAccountName $SamAccountName)
        }
        'exclus' {
            # Exclusao permanente no AD (painel TI / SUPORTE).
            $check = Test-ADSamAccountNameExists -SamAccountName $SamAccountName
            if (-not $check.Exists) {
                throw "Login '$SamAccountName' nao encontrado no AD (ja pode ter sido excluido)."
            }
            Remove-ADUserAccountByLogin -SamAccountName $SamAccountName
            return (Format-AccessOperationResult -Status 'Sucesso' -Login $SamAccountName `
                    -Nome $Request.NomeCompleto -SamAccountName $SamAccountName)
        }
        default {
            throw "Tipo de solicitacao nao suportado: $tipo"
        }
    }
}
