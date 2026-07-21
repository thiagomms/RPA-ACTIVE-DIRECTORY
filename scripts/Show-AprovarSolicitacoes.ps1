<#
.SYNOPSIS
    Interface TI: lista solicitacoes na pasta G:, aprova (Sim) ou rejeita (Nao) e executa no AD.

.EXAMPLE
    .\Show-AprovarSolicitacoes.ps1
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ScriptRootPath = $PSScriptRoot
$ProjectRoot = Split-Path -Parent $ScriptRootPath

. (Join-Path $ScriptRootPath 'ADUserHelper.ps1')
. (Join-Path $ScriptRootPath 'Write-AccessRequestQueue.ps1')
. (Join-Path $ScriptRootPath 'Write-AccessAuditLog.ps1')

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$queueConfig = Get-AccessRequestQueueConfig -ProjectRoot $ProjectRoot
$settingsPath = Join-Path $ProjectRoot 'config\Settings.psd1'
$auditLogFolder = Get-SharedLogFolderPath -ProjectRoot $ProjectRoot

$script:pendingItems = @()
$script:selectedItem = $null

function Show-ErrorMessage {
    param([string]$Text)
    [System.Windows.Forms.MessageBox]::Show($Text, 'Erro', 'OK', 'Error') | Out-Null
}

function Append-AprovadorLog {
    <#
    .SYNOPSIS
        Adiciona linha ao painel de log da tela de aprovacao.
    #>
    param(
        [System.Windows.Forms.TextBox]$LogBox,
        [string]$Line
    )

    $LogBox.AppendText($Line + [Environment]::NewLine)
    $LogBox.SelectionStart = $LogBox.Text.Length
    $LogBox.ScrollToCaret()
}

function Load-SelectedRequestIntoForm {
    <#
    .SYNOPSIS
        Preenche campos de edicao com os dados da solicitacao selecionada.
    #>
    param(
        $Item,
        $TxtNome, $TxtLogin, $TxtSenha, $CmbGrupo, $LblDuplicata, $TxtDetalhes,
        [string]$SettingsPath
    )

    if ($null -eq $Item) {
        $TxtNome.Text = ''
        $TxtLogin.Text = ''
        $TxtSenha.Text = ''
        $LblDuplicata.Text = ''
        $TxtDetalhes.Text = ''
        return
    }

    $req = $Item.Request
    $TxtNome.Text = [string]$req.NomeCompleto
    $TxtLogin.Text = [string]$req.Login

    if ($req.PSObject.Properties.Name -contains 'SenhaSolicitada' -and $req.SenhaSolicitada) {
        $TxtSenha.Text = [string]$req.SenhaSolicitada
    }
    else {
        $TxtSenha.Text = ''
    }

    if ($req.Grupo -and $CmbGrupo.Items -contains $req.Grupo) {
        $CmbGrupo.SelectedItem = $req.Grupo
    }

    $detalhes = @(
        "Protocolo: $($req.Id)"
        "Enviado em: $($req.DataHora)"
        "Solicitante: $($req.Solicitante) ($($req.Maquina))"
        "Tipo: $($req.TipoSolicitacao)"
        "Senha solicitada pelo RH: $(if ($req.SenhaSolicitada) { $req.SenhaSolicitada } else { '(nao informada)' })"
        "Observacao: $(if ($req.Observacao) { $req.Observacao } else { '(nenhuma)' })"
    )
    if ($req.AvisoDuplicata) {
        $detalhes += ''
        $detalhes += 'Aviso no envio:'
        $detalhes += $req.AvisoDuplicata
    }
    $TxtDetalhes.Text = $detalhes -join [Environment]::NewLine

    if ([string]$req.TipoSolicitacao -match 'Criar' -and $req.NomeCompleto) {
        try {
            if ([string]::IsNullOrWhiteSpace($TxtLogin.Text)) {
                $TxtLogin.Text = Get-AvailableSamAccountNameFromFullName -FullName $req.NomeCompleto
            }
            if ([string]::IsNullOrWhiteSpace($TxtSenha.Text)) {
                $suffix = Get-PasswordSuffixFromSettings -SettingsPath $SettingsPath
                $TxtSenha.Text = Get-SuggestedPasswordFromFullName -FullName $req.NomeCompleto -PasswordSuffix $suffix
            }
        }
        catch {
            $LblDuplicata.ForeColor = [System.Drawing.Color]::DarkOrange
            $LblDuplicata.Text = $_.Exception.Message
            return
        }

        try {
            $check = Test-ADUserExistsByFullName -FullName $req.NomeCompleto
            if ($check.Exists) {
                $LblDuplicata.ForeColor = [System.Drawing.Color]::DarkRed
                $LblDuplicata.Text = Format-ADFullNameDuplicateWarning -Matches $check.Matches
            }
            else {
                $LblDuplicata.ForeColor = [System.Drawing.Color]::DarkGreen
                $LblDuplicata.Text = 'Nome completo livre no AD.'
            }
        }
        catch {
            $LblDuplicata.ForeColor = [System.Drawing.Color]::DarkOrange
            $LblDuplicata.Text = "Erro ao verificar AD: $($_.Exception.Message)"
        }
    }
    elseif ([string]$req.TipoSolicitacao -match 'Trocar') {
        if ([string]::IsNullOrWhiteSpace($TxtSenha.Text) -and $req.Login) {
            try {
                $suffix = Get-PasswordSuffixFromSettings -SettingsPath $SettingsPath
                $details = Get-ADUserDetailsByLogin -SamAccountName $req.Login
                if ($details.DisplayName) {
                    $TxtSenha.Text = Get-SuggestedPasswordFromFullName -FullName $details.DisplayName -PasswordSuffix $suffix
                }
            }
            catch { }
        }
        if ($TxtSenha.Text) {
            $LblDuplicata.Text = 'Senha informada pelo RH. Revise antes de aprovar.'
            $LblDuplicata.ForeColor = [System.Drawing.Color]::DarkGreen
        }
        else {
            $LblDuplicata.Text = 'Informe a nova senha antes de aprovar.'
            $LblDuplicata.ForeColor = [System.Drawing.Color]::Gray
        }
    }
    else {
        $LblDuplicata.Text = ''
    }
}

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Aprovar Solicitacoes - TI (SUPORTE) | Historico: OPERACIONAL'
$form.Width = 720
$form.Height = 640
$form.StartPosition = 'CenterScreen'

$lblLista = New-Object System.Windows.Forms.Label
$lblLista.Text = 'Pendentes:'
$lblLista.Location = New-Object System.Drawing.Point 15, 15
$lblLista.Size = New-Object System.Drawing.Size 200, 22
$form.Controls.Add($lblLista)

$lstPendentes = New-Object System.Windows.Forms.ListBox
$lstPendentes.Location = New-Object System.Drawing.Point 15, 40
$lstPendentes.Size = New-Object System.Drawing.Size 680, 120
$lstPendentes.IntegralHeight = $false
$form.Controls.Add($lstPendentes)

$txtDetalhes = New-Object System.Windows.Forms.TextBox
$txtDetalhes.Location = New-Object System.Drawing.Point 15, 170
$txtDetalhes.Size = New-Object System.Drawing.Size 680, 90
$txtDetalhes.Multiline = $true
$txtDetalhes.ReadOnly = $true
$txtDetalhes.ScrollBars = 'Vertical'
$form.Controls.Add($txtDetalhes)

$lblNome = New-Object System.Windows.Forms.Label
$lblNome.Text = 'Nome completo:'
$lblNome.Location = New-Object System.Drawing.Point 15, 272
$lblNome.Size = New-Object System.Drawing.Size 100, 22
$form.Controls.Add($lblNome)

$txtNome = New-Object System.Windows.Forms.TextBox
$txtNome.Location = New-Object System.Drawing.Point 120, 269
$txtNome.Size = New-Object System.Drawing.Size 575, 24
$form.Controls.Add($txtNome)

$lblLogin = New-Object System.Windows.Forms.Label
$lblLogin.Text = 'Login (AD):'
$lblLogin.Location = New-Object System.Drawing.Point 15, 304
$lblLogin.Size = New-Object System.Drawing.Size 100, 22
$form.Controls.Add($lblLogin)

$txtLogin = New-Object System.Windows.Forms.TextBox
$txtLogin.Location = New-Object System.Drawing.Point 120, 301
$txtLogin.Size = New-Object System.Drawing.Size 250, 24
$form.Controls.Add($txtLogin)

$lblSenha = New-Object System.Windows.Forms.Label
$lblSenha.Text = 'Senha:'
$lblSenha.Location = New-Object System.Drawing.Point 385, 304
$lblSenha.Size = New-Object System.Drawing.Size 50, 22
$form.Controls.Add($lblSenha)

$txtSenha = New-Object System.Windows.Forms.TextBox
$txtSenha.Location = New-Object System.Drawing.Point 440, 301
$txtSenha.Size = New-Object System.Drawing.Size 255, 24
$form.Controls.Add($txtSenha)

$lblGrupo = New-Object System.Windows.Forms.Label
$lblGrupo.Text = 'Grupo AD:'
$lblGrupo.Location = New-Object System.Drawing.Point 15, 336
$lblGrupo.Size = New-Object System.Drawing.Size 100, 22
$form.Controls.Add($lblGrupo)

$cmbGrupo = New-Object System.Windows.Forms.ComboBox
$cmbGrupo.Location = New-Object System.Drawing.Point 120, 333
$cmbGrupo.Size = New-Object System.Drawing.Size 575, 24
$cmbGrupo.DropDownStyle = 'DropDown'
try {
    $adGroups = Get-ADArgusSecurityGroups
    [void]$cmbGrupo.Items.AddRange(@($adGroups))
}
catch {
    [void]$cmbGrupo.Items.Add('SG.ARGUS.USER.POSTO.FIXO')
}
$form.Controls.Add($cmbGrupo)

$lblDuplicata = New-Object System.Windows.Forms.Label
$lblDuplicata.Location = New-Object System.Drawing.Point 15, 365
$lblDuplicata.Size = New-Object System.Drawing.Size 680, 70
$lblDuplicata.ForeColor = [System.Drawing.Color]::DarkRed
$form.Controls.Add($lblDuplicata)

$btnAtualizar = New-Object System.Windows.Forms.Button
$btnAtualizar.Text = 'Atualizar lista'
$btnAtualizar.Location = New-Object System.Drawing.Point 15, 442
$btnAtualizar.Size = New-Object System.Drawing.Size 120, 32
$form.Controls.Add($btnAtualizar)

$btnSim = New-Object System.Windows.Forms.Button
$btnSim.Text = 'Sim - executar'
$btnSim.Location = New-Object System.Drawing.Point 145, 442
$btnSim.Size = New-Object System.Drawing.Size 130, 32
$form.Controls.Add($btnSim)

$btnNao = New-Object System.Windows.Forms.Button
$btnNao.Text = 'Nao - rejeitar'
$btnNao.Location = New-Object System.Drawing.Point 285, 442
$btnNao.Size = New-Object System.Drawing.Size 120, 32
$btnNao.ForeColor = [System.Drawing.Color]::DarkRed
$form.Controls.Add($btnNao)

$btnFechar = New-Object System.Windows.Forms.Button
$btnFechar.Text = 'Fechar'
$btnFechar.Location = New-Object System.Drawing.Point 415, 442
$btnFechar.Size = New-Object System.Drawing.Size 90, 32
$btnFechar.Add_Click({ $form.Close() })
$form.Controls.Add($btnFechar)

$lblLog = New-Object System.Windows.Forms.Label
$lblLog.Text = 'Log:'
$lblLog.Location = New-Object System.Drawing.Point 15, 482
$lblLog.Size = New-Object System.Drawing.Size 80, 22
$form.Controls.Add($lblLog)

$txtLog = New-Object System.Windows.Forms.TextBox
$txtLog.Location = New-Object System.Drawing.Point 15, 505
$txtLog.Size = New-Object System.Drawing.Size 680, 90
$txtLog.Multiline = $true
$txtLog.ReadOnly = $true
$txtLog.ScrollBars = 'Vertical'
$txtLog.Font = New-Object System.Drawing.Font('Consolas', 9)
$form.Controls.Add($txtLog)

$refreshList = {
    try {
        Initialize-AccessRequestQueueFolders -QueueConfig $queueConfig
        $script:pendingItems = @(Get-PendingAccessRequests -QueueConfig $queueConfig)
        $lstPendentes.Items.Clear()
        foreach ($item in $script:pendingItems) {
            [void]$lstPendentes.Items.Add($item.Label)
        }
        $script:selectedItem = $null
        Append-AprovadorLog -LogBox $txtLog -Line (Write-AccessRequestQueueLog -QueueConfig $queueConfig -Level 'INFO' `
                -Message "Lista atualizada: $(@($script:pendingItems).Count) pendente(s)")
    }
    catch {
        Show-ErrorMessage $_.Exception.Message
        Append-AprovadorLog -LogBox $txtLog -Line "ERRO: $($_.Exception.Message)"
    }
}

$lstPendentes.Add_SelectedIndexChanged({
        $idx = $lstPendentes.SelectedIndex
        if ($idx -lt 0) { return }
        $script:selectedItem = $script:pendingItems[$idx]
        Load-SelectedRequestIntoForm -Item $script:selectedItem `
            -TxtNome $txtNome -TxtLogin $txtLogin -TxtSenha $txtSenha `
            -CmbGrupo $cmbGrupo -LblDuplicata $lblDuplicata -TxtDetalhes $txtDetalhes `
            -SettingsPath $settingsPath
    })

$btnAtualizar.Add_Click($refreshList)

$btnNao.Add_Click({
        if ($null -eq $script:selectedItem) {
            Show-ErrorMessage 'Selecione uma solicitacao na lista.'
            return
        }

        $req = $script:selectedItem.Request
        $confirm = [System.Windows.Forms.MessageBox]::Show(
            "Rejeitar solicitacao?`n`nProtocolo: $($req.Id)`nTipo: $($req.TipoSolicitacao)",
            'Confirmar rejeicao',
            'YesNo',
            'Warning'
        )
        if ($confirm -ne 'Yes') { return }

        try {
            Move-AccessRequestFile -QueueConfig $queueConfig `
                -SourceFilePath $script:selectedItem.FilePath `
                -Destino 'Rejeitada' -Observacao 'Rejeitado pela TI' | Out-Null

            Write-AccessAuditLog -LogFolder $auditLogFolder -TipoSolicitacao $req.TipoSolicitacao `
                -Resultado 'Rejeitado' -Nome $req.NomeCompleto -Login $req.Login `
                -Observacao "Protocolo $($req.Id) | Solicitante $($req.Solicitante)"

            $line = Write-AccessRequestQueueLog -QueueConfig $queueConfig -Level 'WARN' `
                -RequestId $req.Id -Message 'Solicitacao rejeitada pela TI'
            Append-AprovadorLog -LogBox $txtLog -Line $line
            & $refreshList
        }
        catch {
            Show-ErrorMessage $_.Exception.Message
        }
    })

$btnSim.Add_Click({
        if ($null -eq $script:selectedItem) {
            Show-ErrorMessage 'Selecione uma solicitacao na lista.'
            return
        }

        $req = $script:selectedItem.Request
        $login = $txtLogin.Text.Trim()
        $senha = $txtSenha.Text.Trim()
        $grupo = $cmbGrupo.Text.Trim()
        $nome = $txtNome.Text.Trim()

        if ([string]$req.TipoSolicitacao -match 'exclus') {
            # Painel TI (SUPORTE): exclui no AD e atualiza historico do OPERACIONAL.
            $loginExcl = if ($login) { $login } else { [string]$req.Login }
            $motivo = [string]$req.Observacao
            if ([string]::IsNullOrWhiteSpace($loginExcl)) {
                Show-ErrorMessage 'Informe o login do usuario a excluir.'
                return
            }

            $confirmExcl = [System.Windows.Forms.MessageBox]::Show(
                ("EXCLUIR usuario do Active Directory?`n`n" +
                    "Login: $loginExcl`nNome: $($req.NomeCompleto)`nMotivo: $motivo`n`n" +
                    "Apos a exclusao, o pedido sera marcado como Processado no historico do Operacional.`n`n" +
                    "Esta acao e permanente."),
                'Confirmar exclusao no AD',
                'YesNo',
                'Warning'
            )
            if ($confirmExcl -ne 'Yes') { return }

            try {
                $msgAd = Invoke-ApprovedAccessRequest -Request $req `
                    -SamAccountName $loginExcl -Senha '' -Grupo '' -ProjectRoot $ProjectRoot

                $obsResolucao = "Exclusao no AD pelo painel TI. Motivo: $motivo"
                $fecho = Complete-PendingExclusionRequests -QueueConfig $queueConfig `
                    -Login $loginExcl `
                    -Protocolo ([string]$req.Id) `
                    -Observacao $obsResolucao `
                    -SourceFilePath $script:selectedItem.FilePath

                Write-AccessAuditLog -LogFolder $auditLogFolder -TipoSolicitacao $req.TipoSolicitacao `
                    -Resultado 'Sucesso' -Nome $req.NomeCompleto -Login $loginExcl `
                    -Observacao "Protocolo $($req.Id) | $obsResolucao | Historico CSV: $($fecho.LinhasHistorico) linha(s)"

                $line = Write-AccessRequestQueueLog -QueueConfig $queueConfig -Level 'SUCCESS' `
                    -RequestId $req.Id `
                    -Message "Usuario '$loginExcl' excluido no AD. Historico Processado: $($fecho.LinhasHistorico) linha(s). $($fecho.HistoricoCsv)"
                Append-AprovadorLog -LogBox $txtLog -Line $line
                [System.Windows.Forms.MessageBox]::Show(
                    "$msgAd`n`nHistorico Operacional atualizado: $($fecho.LinhasHistorico) linha(s) -> Processado.`n$($fecho.HistoricoCsv)",
                    'Exclusao concluida',
                    'OK',
                    'Information'
                ) | Out-Null
                & $refreshList
            }
            catch {
                Write-AccessAuditLog -LogFolder $auditLogFolder -TipoSolicitacao $req.TipoSolicitacao `
                    -Resultado 'Erro' -Nome $req.NomeCompleto -Login $loginExcl `
                    -Observacao $_.Exception.Message
                Show-ErrorMessage $_.Exception.Message
            }
            return
        }

        if ([string]$req.TipoSolicitacao -match 'Criar') {
            if ([string]::IsNullOrWhiteSpace($nome)) { Show-ErrorMessage 'Informe o nome completo.'; return }
            if ([string]::IsNullOrWhiteSpace($login)) { Show-ErrorMessage 'Informe o login.'; return }
            if ([string]::IsNullOrWhiteSpace($senha)) { Show-ErrorMessage 'Informe a senha.'; return }
            if ([string]::IsNullOrWhiteSpace($grupo)) { Show-ErrorMessage 'Informe o grupo.'; return }

            $nameCheck = Test-ADUserExistsByFullName -FullName $nome
            if ($nameCheck.Exists) {
                $warn = Format-ADFullNameDuplicateWarning -Matches $nameCheck.Matches
                $confirmDup = [System.Windows.Forms.MessageBox]::Show(
                    "$warn`n`nExecutar CRIACAO mesmo assim?",
                    'Nome ja existe',
                    'YesNo',
                    'Warning'
                )
                if ($confirmDup -ne 'Yes') { return }
            }
        }
        elseif ([string]$req.TipoSolicitacao -match 'Trocar') {
            if ([string]::IsNullOrWhiteSpace($login)) { Show-ErrorMessage 'Informe o login.'; return }
            if ([string]::IsNullOrWhiteSpace($senha)) { Show-ErrorMessage 'Informe a nova senha.'; return }
        }
        else {
            if ([string]::IsNullOrWhiteSpace($login)) { Show-ErrorMessage 'Informe o login.'; return }
            if ([string]::IsNullOrWhiteSpace($grupo)) { Show-ErrorMessage 'Informe o grupo.'; return }
        }

        $confirm = [System.Windows.Forms.MessageBox]::Show(
            "Executar no AD?`n`nTipo: $($req.TipoSolicitacao)`nLogin: $login",
            'Confirmar execucao',
            'YesNo',
            'Question'
        )
        if ($confirm -ne 'Yes') { return }

        $reqExec = [pscustomobject]@{
            Id              = $req.Id
            TipoSolicitacao = $req.TipoSolicitacao
            NomeCompleto    = $nome
            Login           = $login
            Grupo           = $grupo
            Observacao      = $req.Observacao
        }

        try {
            $msg = Invoke-ApprovedAccessRequest -Request $reqExec -SamAccountName $login `
                -Senha $senha -Grupo $grupo -ProjectRoot $ProjectRoot

            Move-AccessRequestFile -QueueConfig $queueConfig `
                -SourceFilePath $script:selectedItem.FilePath `
                -Destino 'Processada' -Resultado 'Sucesso' -Observacao $msg | Out-Null

            Write-AccessAuditLog -LogFolder $auditLogFolder -TipoSolicitacao $req.TipoSolicitacao `
                -Resultado 'Sucesso' -Nome $nome -Login $login -SenhaRegistrada $senha `
                -GruposAdicionados @($grupo) -Observacao "Protocolo $($req.Id) | $msg"

            $line = Write-AccessRequestQueueLog -QueueConfig $queueConfig -Level 'SUCCESS' `
                -RequestId $req.Id -Message $msg
            Append-AprovadorLog -LogBox $txtLog -Line $line
            [System.Windows.Forms.MessageBox]::Show($msg, 'Sucesso', 'OK', 'Information') | Out-Null
            & $refreshList
        }
        catch {
            Write-AccessAuditLog -LogFolder $auditLogFolder -TipoSolicitacao $req.TipoSolicitacao `
                -Resultado 'Erro' -Nome $nome -Login $login -Observacao $_.Exception.Message

            $line = Write-AccessRequestQueueLog -QueueConfig $queueConfig -Level 'ERROR' `
                -RequestId $req.Id -Message $_.Exception.Message
            Append-AprovadorLog -LogBox $txtLog -Line $line
            Show-ErrorMessage $_.Exception.Message
        }
    })

try {
    $adminLabel = if (Test-IsRunningAsAdministrator) { 'Sim (Administrador Windows)' } else { 'Nao - recomendado executar como Admin' }
    Append-AprovadorLog -LogBox $txtLog -Line "Admin Windows: $adminLabel"

    $queueTest = Test-AccessRequestQueueConnection -QueueConfig $queueConfig
    if (-not $queueTest.Ok) {
        Show-ErrorMessage $queueTest.Message
        return
    }
    Append-AprovadorLog -LogBox $txtLog -Line "Fila (Operacional): $($queueConfig.PendentePath)"
    Append-AprovadorLog -LogBox $txtLog -Line "Historico CSV (Operacional): $($queueConfig.HistoricoCsvPath)"
    if (-not $queueTest.IsShared) {
        Append-AprovadorLog -LogBox $txtLog -Line 'AVISO: fila LOCAL - pedidos de outras maquinas nao aparecem aqui.'
        [System.Windows.Forms.MessageBox]::Show(
            $queueTest.Message,
            'Configure pasta compartilhada (G:)',
            'OK',
            'Warning'
        ) | Out-Null
    }
    else {
        Append-AprovadorLog -LogBox $txtLog -Line 'Fila em rede/compartilhamento OK (comunica com Operacional).'
    }
    & $refreshList
}
catch {
    Show-ErrorMessage "Nao foi possivel acessar a fila:`n$($_.Exception.Message)"
    return
}

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 60000
$timer.Add_Tick({ & $refreshList })
$timer.Start()

[void]$form.ShowDialog()
$timer.Stop()
