<#
.SYNOPSIS
    Formulario simples para RH solicitar criacao/alteracao de acesso (grava na pasta G:).

.EXAMPLE
    .\Show-SolicitarAcesso.ps1
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ScriptRootPath = $PSScriptRoot
$ProjectRoot = Split-Path -Parent $ScriptRootPath

. (Join-Path $ScriptRootPath 'ADUserHelper.ps1')
. (Join-Path $ScriptRootPath 'Write-AccessRequestQueue.ps1')

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$queueConfig = Get-AccessRequestQueueConfig -ProjectRoot $ProjectRoot
$settingsPath = Join-Path $ProjectRoot 'config\Settings.psd1'

function Show-SolicitarResultadoEnviado {
    <#
    .SYNOPSIS
        Exibe resultado formatado (nome, login, senha, permissoes) apos envio da solicitacao.
    #>
    param(
        [string]$Tipo,
        [string]$Nome,
        [string]$Login,
        [string]$Senha,
        [string]$GrupoAd,
        [string]$RequestId,
        [string]$SavedPath,
        [string]$SettingsPath
    )

    if ($Tipo -match 'Criar') {
        $suffix = Get-PasswordSuffixFromSettings -SettingsPath $SettingsPath
        $candidates = Get-SamAccountNameCandidatesFromFullName -FullName $Nome
        $loginPreview = $candidates[0]
        $resultado = Format-AccessOperationResult -Status 'Enviado' -Nome $Nome `
            -Login $loginPreview -Senha $Senha -Permissoes @($GrupoAd)
    }
    elseif ($Tipo -match 'Trocar') {
        $resultado = Format-AccessOperationResult -Status 'Enviado' -Nome '-' `
            -Login $Login -Senha $Senha -Permissoes @()
    }
    else {
        $resultado = Format-AccessOperationResult -Status 'Enviado' -Nome '-' `
            -Login $Login -Senha $Senha -Permissoes @($GrupoAd)
    }

    $texto = @(
        $resultado
        ''
        "Protocolo: $RequestId"
        "Pasta: $SavedPath"
        ''
        'A TI ira analisar e aprovar antes de executar no AD.'
    ) -join [Environment]::NewLine

    [System.Windows.Forms.MessageBox]::Show($texto, 'Gerenciamento de Acessos', 'OK', 'Information') | Out-Null
}

function Show-ErrorMessage {
    param([string]$Text)
    [System.Windows.Forms.MessageBox]::Show($Text, 'Erro', 'OK', 'Error') | Out-Null
}

function Get-GrupoLabelsForSolicitacao {
    <#
    .SYNOPSIS
        Retorna rotulos amigaveis de grupo (config Grupos-OP.psd1) para o combo do formulario.
    #>
    $gruposPath = Join-Path $ProjectRoot 'config\Grupos-OP.psd1'
    if (-not (Test-Path -LiteralPath $gruposPath)) {
        $gruposPath = Join-Path $ProjectRoot 'config\Grupos-RH.psd1'
    }
    if (Test-Path -LiteralPath $gruposPath) {
        $cfg = Import-PowerShellDataFile -Path $gruposPath
        if ($cfg.Grupos) {
            return @($cfg.Grupos.Keys | Sort-Object)
        }
    }
    return @('ARGUS - Posto Fixo')
}

function Resolve-GrupoAdFromLabel {
    <#
    .SYNOPSIS
        Converte rotulo amigavel do combo para nome do grupo no AD.
    #>
    param([string]$Label)

    $gruposPath = Join-Path $ProjectRoot 'config\Grupos-OP.psd1'
    if (-not (Test-Path -LiteralPath $gruposPath)) {
        $gruposPath = Join-Path $ProjectRoot 'config\Grupos-RH.psd1'
    }
    if (Test-Path -LiteralPath $gruposPath) {
        $cfg = Import-PowerShellDataFile -Path $gruposPath
        if ($cfg.Grupos -and $cfg.Grupos.ContainsKey($Label)) {
            return [string]$cfg.Grupos[$Label]
        }
    }

    if ($Label -match '^SG\.') { return $Label }
    return $Label
}

function Get-SolicitarSenhaSugestao {
    <#
    .SYNOPSIS
        Calcula sugestao de senha conforme tipo (nome completo ou DisplayName do login no AD).
    #>
    param(
        [string]$Tipo,
        [string]$Nome,
        [string]$Login,
        [string]$SettingsPath
    )

    $suffix = Get-PasswordSuffixFromSettings -SettingsPath $SettingsPath

    if ($Tipo -match 'Criar') {
        if ([string]::IsNullOrWhiteSpace($Nome)) { return $null }
        return Get-SuggestedPasswordFromFullName -FullName $Nome -PasswordSuffix $suffix
    }

    if ([string]::IsNullOrWhiteSpace($Login)) { return $null }

    try {
        Import-ADModuleRequired
        $details = Get-ADUserDetailsByLogin -SamAccountName $Login
        if (-not [string]::IsNullOrWhiteSpace($details.DisplayName)) {
            return Get-SuggestedPasswordFromFullName -FullName $details.DisplayName -PasswordSuffix $suffix
        }
    }
    catch {
        return $null
    }

    return $null
}

function Update-SolicitarFieldVisibility {
    <#
    .SYNOPSIS
        Exibe/oculta campos conforme o tipo de solicitacao selecionado.
    #>
    param(
        $Tipo,
        $LblNome, $TxtNome,
        $LblLogin, $TxtLogin,
        $LblGrupo, $CmbGrupo,
        $BtnVerificar
    )

    $isCriar = $Tipo -match 'Criar'
    $isSenha = $Tipo -match 'Trocar'
    $isPerm = $Tipo -match 'Alterar'

    $LblNome.Visible = $isCriar
    $TxtNome.Visible = $isCriar
    $LblLogin.Visible = ($isSenha -or $isPerm)
    $TxtLogin.Visible = ($isSenha -or $isPerm)
    $LblGrupo.Visible = ($isCriar -or $isPerm)
    $CmbGrupo.Visible = ($isCriar -or $isPerm)
    $BtnVerificar.Visible = $isCriar
}

function Update-SolicitarSenhaPreview {
    <#
    .SYNOPSIS
        Atualiza regra, preview de login/senha e ultima sugestao para o botao "Usar sugestao".
    #>
    param(
        [string]$Tipo,
        [System.Windows.Forms.TextBox]$TxtNome,
        [System.Windows.Forms.TextBox]$TxtLogin,
        [System.Windows.Forms.Label]$LblSenhaRegra,
        [System.Windows.Forms.Label]$LblSenhaExemplo,
        [string]$SettingsPath
    )

    $suffix = Get-PasswordSuffixFromSettings -SettingsPath $SettingsPath
    $script:ultimaSenhaSugestao = $null

    if ($Tipo -match 'Criar') {
        $LblSenhaRegra.Text = @(
            'Padrao na criacao (definido pela TI):'
            '  Login: primeiro.ultimo (ex.: maria.santos)'
            "  Senha: 1a letra do primeiro nome + 1a letra do ultimo sobrenome + $suffix"
        ) -join [Environment]::NewLine
    }
    else {
        $LblSenhaRegra.Text = @(
            'Sugestao de senha (padrao ARGUS):'
            "  1a letra do primeiro nome + 1a letra do ultimo sobrenome + $suffix"
        ) -join [Environment]::NewLine
    }

    if ($Tipo -match 'Criar') {
        $nome = $TxtNome.Text.Trim()
        if ([string]::IsNullOrWhiteSpace($nome)) {
            $LblSenhaExemplo.Text = "Ex.: Maria Santos -> login maria.santos | sugestao MS$suffix"
            $LblSenhaExemplo.ForeColor = [System.Drawing.Color]::DarkBlue
            return
        }

        try {
            $candidates = Get-SamAccountNameCandidatesFromFullName -FullName $nome
            $loginPreview = $candidates[0]
            $senha = Get-SuggestedPasswordFromFullName -FullName $nome -PasswordSuffix $suffix
            $script:ultimaSenhaSugestao = $senha
            $LblSenhaExemplo.Text = "Para este nome: login $loginPreview | sugestao $senha"
            $LblSenhaExemplo.ForeColor = [System.Drawing.Color]::DarkBlue
        }
        catch {
            $LblSenhaExemplo.Text = 'Digite nome completo (primeiro e ultimo nome) para ver login e sugestao.'
            $LblSenhaExemplo.ForeColor = [System.Drawing.Color]::DarkOrange
        }
        return
    }

    $login = $TxtLogin.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($login)) {
        $LblSenhaExemplo.Text = "Informe o login para ver a sugestao (ex.: MS$suffix)."
        $LblSenhaExemplo.ForeColor = [System.Drawing.Color]::DarkBlue
        return
    }

    try {
        $senha = Get-SolicitarSenhaSugestao -Tipo $Tipo -Nome '' -Login $login -SettingsPath $SettingsPath
        if ($senha) {
            $script:ultimaSenhaSugestao = $senha
            $LblSenhaExemplo.Text = "Sugestao para o login '$login': $senha"
            $LblSenhaExemplo.ForeColor = [System.Drawing.Color]::DarkBlue
        }
        else {
            $LblSenhaExemplo.Text = "Nao foi possivel gerar sugestao para '$login'. Informe a senha desejada."
            $LblSenhaExemplo.ForeColor = [System.Drawing.Color]::DarkOrange
        }
    }
    catch {
        $LblSenhaExemplo.Text = "Nao foi possivel consultar o AD para '$login'. Informe a senha desejada."
        $LblSenhaExemplo.ForeColor = [System.Drawing.Color]::DarkOrange
    }
}

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Solicitar Acesso - ARGUS / AD'
$form.Width = 520
$form.Height = 600
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false

$lblTipo = New-Object System.Windows.Forms.Label
$lblTipo.Text = 'Tipo de solicitacao:'
$lblTipo.Location = New-Object System.Drawing.Point 15, 18
$lblTipo.Size = New-Object System.Drawing.Size 140, 22
$form.Controls.Add($lblTipo)

$cmbTipo = New-Object System.Windows.Forms.ComboBox
$cmbTipo.Location = New-Object System.Drawing.Point 160, 15
$cmbTipo.Size = New-Object System.Drawing.Size 330, 24
$cmbTipo.DropDownStyle = 'DropDownList'
[void]$cmbTipo.Items.AddRange(@(
        'Criar usuario',
        'Trocar senha',
        'Alterar permissao'
    ))
$cmbTipo.SelectedIndex = 0
$form.Controls.Add($cmbTipo)

$lblNome = New-Object System.Windows.Forms.Label
$lblNome.Text = 'Nome completo:'
$lblNome.Location = New-Object System.Drawing.Point 15, 58
$lblNome.Size = New-Object System.Drawing.Size 140, 22
$form.Controls.Add($lblNome)

$txtNome = New-Object System.Windows.Forms.TextBox
$txtNome.Location = New-Object System.Drawing.Point 160, 55
$txtNome.Size = New-Object System.Drawing.Size 330, 24
$form.Controls.Add($txtNome)

$lblSenhaRegra = New-Object System.Windows.Forms.Label
$lblSenhaRegra.Location = New-Object System.Drawing.Point 15, 88
$lblSenhaRegra.Size = New-Object System.Drawing.Size 480, 58
$lblSenhaRegra.ForeColor = [System.Drawing.Color]::Gray
$form.Controls.Add($lblSenhaRegra)

$lblSenhaExemplo = New-Object System.Windows.Forms.Label
$lblSenhaExemplo.Location = New-Object System.Drawing.Point 15, 146
$lblSenhaExemplo.Size = New-Object System.Drawing.Size 480, 22
$lblSenhaExemplo.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
$lblSenhaExemplo.ForeColor = [System.Drawing.Color]::DarkBlue
$form.Controls.Add($lblSenhaExemplo)

$lblSenhaDesejada = New-Object System.Windows.Forms.Label
$lblSenhaDesejada.Text = 'Senha desejada:'
$lblSenhaDesejada.Location = New-Object System.Drawing.Point 15, 168
$lblSenhaDesejada.Size = New-Object System.Drawing.Size 140, 22
$form.Controls.Add($lblSenhaDesejada)

$txtSenhaDesejada = New-Object System.Windows.Forms.TextBox
$txtSenhaDesejada.Location = New-Object System.Drawing.Point 160, 165
$txtSenhaDesejada.Size = New-Object System.Drawing.Size 200, 24
$form.Controls.Add($txtSenhaDesejada)

$btnUsarSugestaoSenha = New-Object System.Windows.Forms.Button
$btnUsarSugestaoSenha.Text = 'Usar sugestao'
$btnUsarSugestaoSenha.Location = New-Object System.Drawing.Point 370, 163
$btnUsarSugestaoSenha.Size = New-Object System.Drawing.Size 120, 28
$form.Controls.Add($btnUsarSugestaoSenha)

$script:ultimaSenhaSugestao = $null

$lblLogin = New-Object System.Windows.Forms.Label
$lblLogin.Text = 'Login do usuario:'
$lblLogin.Location = New-Object System.Drawing.Point 15, 58
$lblLogin.Size = New-Object System.Drawing.Size 140, 22
$lblLogin.Visible = $false
$form.Controls.Add($lblLogin)

$txtLogin = New-Object System.Windows.Forms.TextBox
$txtLogin.Location = New-Object System.Drawing.Point 160, 55
$txtLogin.Size = New-Object System.Drawing.Size 330, 24
$txtLogin.Visible = $false
$form.Controls.Add($txtLogin)

$lblGrupo = New-Object System.Windows.Forms.Label
$lblGrupo.Text = 'Permissao / grupo:'
$lblGrupo.Location = New-Object System.Drawing.Point 15, 204
$lblGrupo.Size = New-Object System.Drawing.Size 140, 22
$form.Controls.Add($lblGrupo)

$cmbGrupo = New-Object System.Windows.Forms.ComboBox
$cmbGrupo.Location = New-Object System.Drawing.Point 160, 201
$cmbGrupo.Size = New-Object System.Drawing.Size 330, 24
$cmbGrupo.DropDownStyle = 'DropDownList'
$grupoLabels = Get-GrupoLabelsForSolicitacao
[void]$cmbGrupo.Items.AddRange($grupoLabels)
if ($cmbGrupo.Items.Count -gt 0) { $cmbGrupo.SelectedIndex = 0 }
$form.Controls.Add($cmbGrupo)

$lblObs = New-Object System.Windows.Forms.Label
$lblObs.Text = 'Observacoes:'
$lblObs.Location = New-Object System.Drawing.Point 15, 244
$lblObs.Size = New-Object System.Drawing.Size 140, 22
$form.Controls.Add($lblObs)

$txtObs = New-Object System.Windows.Forms.TextBox
$txtObs.Location = New-Object System.Drawing.Point 160, 241
$txtObs.Size = New-Object System.Drawing.Size 330, 60
$txtObs.Multiline = $true
$txtObs.ScrollBars = 'Vertical'
$form.Controls.Add($txtObs)

$lblDuplicata = New-Object System.Windows.Forms.Label
$lblDuplicata.Location = New-Object System.Drawing.Point 15, 310
$lblDuplicata.Size = New-Object System.Drawing.Size 480, 90
$lblDuplicata.ForeColor = [System.Drawing.Color]::DarkRed
$lblDuplicata.Text = ''
$form.Controls.Add($lblDuplicata)

$script:ultimoAvisoDuplicata = ''
$script:contasExistentes = @()

$btnVerificar = New-Object System.Windows.Forms.Button
$btnVerificar.Text = 'Verificar nome no AD'
$btnVerificar.Location = New-Object System.Drawing.Point 15, 410
$btnVerificar.Size = New-Object System.Drawing.Size 160, 32
$form.Controls.Add($btnVerificar)

$lblPasta = New-Object System.Windows.Forms.Label
$lblPasta.Location = New-Object System.Drawing.Point 185, 417
$lblPasta.Size = New-Object System.Drawing.Size 305, 22
$lblPasta.ForeColor = [System.Drawing.Color]::Gray
$lblPasta.Text = "Fila: $($queueConfig.PendentePath)"
$form.Controls.Add($lblPasta)

$btnEnviar = New-Object System.Windows.Forms.Button
$btnEnviar.Text = 'Enviar solicitacao'
$btnEnviar.Location = New-Object System.Drawing.Point 15, 455
$btnEnviar.Size = New-Object System.Drawing.Size 160, 36
$form.Controls.Add($btnEnviar)

$btnFechar = New-Object System.Windows.Forms.Button
$btnFechar.Text = 'Fechar'
$btnFechar.Location = New-Object System.Drawing.Point 185, 455
$btnFechar.Size = New-Object System.Drawing.Size 100, 36
$btnFechar.Add_Click({ $form.Close() })
$form.Controls.Add($btnFechar)

$cmbTipo.Add_SelectedIndexChanged({
        $tipo = [string]$cmbTipo.SelectedItem
        Update-SolicitarFieldVisibility -Tipo $tipo `
            -LblNome $lblNome -TxtNome $txtNome `
            -LblLogin $lblLogin -TxtLogin $txtLogin `
            -LblGrupo $lblGrupo -CmbGrupo $cmbGrupo `
            -BtnVerificar $btnVerificar
        Update-SolicitarSenhaPreview -Tipo $tipo -TxtNome $txtNome -TxtLogin $txtLogin `
            -LblSenhaRegra $lblSenhaRegra -LblSenhaExemplo $lblSenhaExemplo -SettingsPath $settingsPath
        $txtSenhaDesejada.Text = ''
        $lblDuplicata.Text = ''
        $script:ultimoAvisoDuplicata = ''
        $script:contasExistentes = @()
    })

$timerSenhaAviso = New-Object System.Windows.Forms.Timer
$timerSenhaAviso.Interval = 400
$timerSenhaAviso.Add_Tick({
        $timerSenhaAviso.Stop()
        Update-SolicitarSenhaPreview -Tipo ([string]$cmbTipo.SelectedItem) `
            -TxtNome $txtNome -TxtLogin $txtLogin `
            -LblSenhaRegra $lblSenhaRegra -LblSenhaExemplo $lblSenhaExemplo -SettingsPath $settingsPath
    })
$txtNome.Add_TextChanged({
        $timerSenhaAviso.Stop()
        $timerSenhaAviso.Start()
    })
$txtLogin.Add_TextChanged({
        $timerSenhaAviso.Stop()
        $timerSenhaAviso.Start()
    })

$btnUsarSugestaoSenha.Add_Click({
        if ($script:ultimaSenhaSugestao) {
            $txtSenhaDesejada.Text = $script:ultimaSenhaSugestao
            return
        }
        Show-ErrorMessage 'Nenhuma sugestao disponivel. Preencha nome ou login e tente novamente.'
    })

$verificarNomeAd = {
    $lblDuplicata.Text = ''
    $script:ultimoAvisoDuplicata = ''
    $script:contasExistentes = @()

    if ($cmbTipo.SelectedItem -notmatch 'Criar') { return }
    $nome = $txtNome.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($nome)) {
        $lblDuplicata.ForeColor = [System.Drawing.Color]::DarkOrange
        $lblDuplicata.Text = 'Informe o nome completo para verificar.'
        return
    }

    try {
        $check = Test-ADUserExistsByFullName -FullName $nome
        if ($check.Exists) {
            $script:contasExistentes = @($check.Matches)
            $script:ultimoAvisoDuplicata = Format-ADFullNameDuplicateWarning -Matches $check.Matches
            $lblDuplicata.ForeColor = [System.Drawing.Color]::DarkRed
            $lblDuplicata.Text = $script:ultimoAvisoDuplicata
        }
        else {
            $lblDuplicata.ForeColor = [System.Drawing.Color]::DarkGreen
            $lblDuplicata.Text = 'Nenhuma conta com este nome completo foi encontrada no AD.'
        }
    }
    catch {
        $lblDuplicata.ForeColor = [System.Drawing.Color]::DarkOrange
        $lblDuplicata.Text = "Nao foi possivel consultar o AD: $($_.Exception.Message)"
    }
}

$btnVerificar.Add_Click($verificarNomeAd)

$btnEnviar.Add_Click({
        try {
            $tipo = [string]$cmbTipo.SelectedItem
            $nome = $txtNome.Text.Trim()
            $login = $txtLogin.Text.Trim()
            $senhaDesejada = $txtSenhaDesejada.Text.Trim()
            $obs = $txtObs.Text.Trim()
            $grupoAd = ''

            if ([string]::IsNullOrWhiteSpace($senhaDesejada)) {
                throw 'Informe a senha desejada (ou clique em Usar sugestao).'
            }

            if ($tipo -match 'Criar') {
                if ([string]::IsNullOrWhiteSpace($nome)) { throw 'Informe o nome completo.' }
                if ($cmbGrupo.SelectedItem) {
                    $grupoAd = Resolve-GrupoAdFromLabel -Label ([string]$cmbGrupo.SelectedItem)
                }
                if ([string]::IsNullOrWhiteSpace($grupoAd)) { throw 'Selecione a permissao / grupo.' }

                if (-not $script:ultimoAvisoDuplicata) {
                    & $verificarNomeAd
                }
            }
            elseif ($tipo -match 'Trocar') {
                if ([string]::IsNullOrWhiteSpace($login)) { throw 'Informe o login do usuario.' }
            }
            else {
                if ([string]::IsNullOrWhiteSpace($login)) { throw 'Informe o login do usuario.' }
                if ($cmbGrupo.SelectedItem) {
                    $grupoAd = Resolve-GrupoAdFromLabel -Label ([string]$cmbGrupo.SelectedItem)
                }
                if ([string]::IsNullOrWhiteSpace($grupoAd)) { throw 'Selecione a permissao / grupo.' }
            }

            if ($script:ultimoAvisoDuplicata -and $tipo -match 'Criar') {
                $confirm = [System.Windows.Forms.MessageBox]::Show(
                    "$($script:ultimoAvisoDuplicata)`n`nDeseja enviar a solicitacao de CRIACAO mesmo assim?",
                    'Nome ja existe no AD',
                    'YesNo',
                    'Warning'
                )
                if ($confirm -ne 'Yes') { return }
            }

            $request = New-AccessRequestRecord `
                -TipoSolicitacao $tipo `
                -NomeCompleto $nome `
                -Login $login `
                -Grupo $grupoAd `
                -SenhaSolicitada $senhaDesejada `
                -Observacao $obs `
                -AvisoDuplicata $script:ultimoAvisoDuplicata `
                -ContasExistentes $script:contasExistentes

            $saved = Save-AccessRequestToQueue -QueueConfig $queueConfig -Request $request
            $logLine = Write-AccessRequestQueueLog -QueueConfig $queueConfig -Level 'INFO' `
                -RequestId $request.Id -Message "Solicitacao enviada por $env:USERNAME ($tipo)"

            Show-SolicitarResultadoEnviado -Tipo $tipo -Nome $nome -Login $login -Senha $senhaDesejada `
                -GrupoAd $grupoAd -RequestId $request.Id -SavedPath $saved `
                -SettingsPath $settingsPath

            $txtNome.Text = ''
            $txtLogin.Text = ''
            $txtSenhaDesejada.Text = ''
            $txtObs.Text = ''
            $lblDuplicata.Text = ''
            $script:ultimoAvisoDuplicata = ''
            $script:contasExistentes = @()
            Update-SolicitarSenhaPreview -Tipo $tipo -TxtNome $txtNome -TxtLogin $txtLogin `
                -LblSenhaRegra $lblSenhaRegra -LblSenhaExemplo $lblSenhaExemplo -SettingsPath $settingsPath
        }
        catch {
            Show-ErrorMessage $_.Exception.Message
            try {
                Write-AccessRequestQueueLog -QueueConfig $queueConfig -Level 'ERROR' `
                    -Message $_.Exception.Message | Out-Null
            }
            catch { }
        }
    })

Update-SolicitarFieldVisibility -Tipo $cmbTipo.SelectedItem `
    -LblNome $lblNome -TxtNome $txtNome `
    -LblLogin $lblLogin -TxtLogin $txtLogin `
    -LblGrupo $lblGrupo -CmbGrupo $cmbGrupo `
    -BtnVerificar $btnVerificar
Update-SolicitarSenhaPreview -Tipo ([string]$cmbTipo.SelectedItem) `
    -TxtNome $txtNome -TxtLogin $txtLogin `
    -LblSenhaRegra $lblSenhaRegra -LblSenhaExemplo $lblSenhaExemplo -SettingsPath $settingsPath

try {
    $queueTest = Test-AccessRequestQueueConnection -QueueConfig $queueConfig
    if (-not $queueTest.Ok) {
        Show-ErrorMessage $queueTest.Message
        return
    }
    if (-not $queueTest.IsShared) {
        [System.Windows.Forms.MessageBox]::Show(
            $queueTest.Message,
            'Fila local - outras maquinas nao veem',
            'OK',
            'Warning'
        ) | Out-Null
    }
}
catch {
    Show-ErrorMessage "Nao foi possivel acessar a fila:`n$($_.Exception.Message)`n`nVerifique G: e config\Solicitacoes.psd1."
    return
}

[void]$form.ShowDialog()
