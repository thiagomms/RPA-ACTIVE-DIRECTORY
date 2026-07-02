<#
.SYNOPSIS
    Portal gráfico de Gerenciamento de Acessos (TI) conforme arquitetura Milvus -> AD.

.EXAMPLE
    .\Show-AccessManagementPortal.ps1
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ScriptRootPath = $PSScriptRoot
$ProjectRoot = Split-Path -Parent $ScriptRootPath

. (Join-Path $ScriptRootPath 'ADUserHelper.ps1')
. (Join-Path $ScriptRootPath 'Write-AccessAuditLog.ps1')
. (Join-Path $ScriptRootPath 'Write-AccessRequestQueue.ps1')

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$settingsPath = Join-Path $ProjectRoot 'config\Settings.psd1'
$provisionScript = Join-Path $ScriptRootPath 'New-ADUsersFromCsv.ps1'
$logFolder = Join-Path $ProjectRoot 'logs'

function Show-InfoMessage {
    param([string]$Text, [string]$Title = 'Gerenciamento de Acessos')
    [System.Windows.Forms.MessageBox]::Show($Text, $Title, 'OK', 'Information') | Out-Null
}

function Show-ErrorMessage {
    param([string]$Text)
    [System.Windows.Forms.MessageBox]::Show($Text, 'Erro', 'OK', 'Error') | Out-Null
}

function Invoke-PortalCreateUser {
    <#
    .SYNOPSIS
        Fluxo manual: criar usuário com verificação AD, senha sugerida e grupo SG.ARGUS.
    #>
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Criar Usuário'
    $form.Width = 560
    $form.Height = 590
    $form.StartPosition = 'CenterScreen'

    $groups = @()
    try { $groups = Get-ADArgusSecurityGroups } catch { Show-ErrorMessage $_.Exception.Message; return }

    $script:loginEditedManually = $false
    $script:fullNameDuplicateWarning = ''

    $y = 20
    $lbl = New-Object System.Windows.Forms.Label; $lbl.Text = 'Nome completo:'; $lbl.Location = New-Object Drawing.Point 15, $y; $lbl.Width = 120; $form.Controls.Add($lbl)
    $txtNome = New-Object Windows.Forms.TextBox; $txtNome.Location = New-Object Drawing.Point 140, ($y - 3); $txtNome.Width = 380; $form.Controls.Add($txtNome)

    $y += 38
    $lblSug = New-Object Windows.Forms.Label; $lblSug.Text = 'Sugestões de login:'; $lblSug.Location = New-Object Drawing.Point 15, $y; $lblSug.Width = 120; $lblSug.ForeColor = [Drawing.Color]::Gray; $form.Controls.Add($lblSug)
    $lstSuggestions = New-Object Windows.Forms.ListBox
    $lstSuggestions.Location = New-Object Drawing.Point 140, ($y - 3)
    $lstSuggestions.Size = New-Object Drawing.Size 380, 72
    $lstSuggestions.IntegralHeight = $false
    $lstSuggestions.DisplayMember = 'Label'
    $form.Controls.Add($lstSuggestions)

    $y += 82
    $lbl2 = New-Object Windows.Forms.Label; $lbl2.Text = 'Login:'; $lbl2.Location = New-Object Drawing.Point 15, $y; $form.Controls.Add($lbl2)
    $txtLogin = New-Object Windows.Forms.TextBox; $txtLogin.Location = New-Object Drawing.Point 140, ($y - 3); $txtLogin.Width = 220; $form.Controls.Add($txtLogin)
    $btnLogin = New-Object Windows.Forms.Button; $btnLogin.Text = 'Gerar/Verificar'; $btnLogin.Location = New-Object Drawing.Point 370, ($y - 5); $btnLogin.Width = 150; $form.Controls.Add($btnLogin)

    $txtLogin.Add_TextChanged({
            if ($txtLogin.Focused) { $script:loginEditedManually = $true }
        })

    $refreshLoginSuggestions = {
        try {
            $fullName = $txtNome.Text.Trim()
            if ([string]::IsNullOrWhiteSpace($fullName)) {
                $lstSuggestions.Items.Clear()
                return
            }

            $suggestions = Get-LoginSuggestionsFromFullName -FullName $fullName
            $lstSuggestions.Items.Clear()
            $recommendedIndex = -1
            for ($i = 0; $i -lt @($suggestions).Count; $i++) {
                $s = $suggestions[$i]
                [void]$lstSuggestions.Items.Add($s)
                if ($recommendedIndex -lt 0 -and $s.Available) { $recommendedIndex = $i }
            }

            if ($recommendedIndex -ge 0 -and -not $script:loginEditedManually) {
                $pick = $suggestions[$recommendedIndex]
                $lstSuggestions.SelectedIndex = $recommendedIndex
                $txtLogin.Text = $pick.Login
                $suffix = Get-PasswordSuffixFromSettings -SettingsPath $settingsPath
                $txtSenha.Text = Get-SuggestedPasswordFromFullName -FullName $fullName -PasswordSuffix $suffix
                $lblStatus.ForeColor = [Drawing.Color]::Green
                $lblStatus.Text = "Recomendado: $($pick.Login)"
            }

            $nameCheck = Test-ADUserExistsByFullName -FullName $fullName
            if ($nameCheck.Exists) {
                $script:fullNameDuplicateWarning = Format-ADFullNameDuplicateWarning -Matches $nameCheck.Matches
                $lblNomeWarn.ForeColor = [Drawing.Color]::DarkRed
                $lblNomeWarn.Text = $script:fullNameDuplicateWarning
            }
            else {
                $script:fullNameDuplicateWarning = ''
                $lblNomeWarn.Text = ''
            }
        }
        catch {
            $lstSuggestions.Items.Clear()
            $lblStatus.ForeColor = [Drawing.Color]::DarkOrange
            $lblStatus.Text = $_.Exception.Message
        }
    }

    $timerNome = New-Object Windows.Forms.Timer
    $timerNome.Interval = 500
    $timerNome.Add_Tick({
            $timerNome.Stop()
            & $refreshLoginSuggestions
        })
    $txtNome.Add_TextChanged({
            $script:loginEditedManually = $false
            $timerNome.Stop()
            $timerNome.Start()
        })

    $lstSuggestions.Add_SelectedIndexChanged({
            $sel = $lstSuggestions.SelectedItem
            if ($null -eq $sel) { return }
            $txtLogin.Text = $sel.Login
            if ($sel.Available) {
                $lblStatus.ForeColor = [Drawing.Color]::Green
                $lblStatus.Text = $sel.Label
            }
            else {
                $lblStatus.ForeColor = [Drawing.Color]::Red
                $lblStatus.Text = $sel.Label
            }
        })

    $y += 35
    $lblStatus = New-Object Windows.Forms.Label; $lblStatus.Location = New-Object Drawing.Point 140, $y; $lblStatus.Width = 380; $lblStatus.ForeColor = [Drawing.Color]::Gray; $lblStatus.Text = ''; $form.Controls.Add($lblStatus)

    $y += 28
    $lblNomeWarn = New-Object Windows.Forms.Label
    $lblNomeWarn.Location = New-Object Drawing.Point 15, $y
    $lblNomeWarn.Size = New-Object Drawing.Size 510, 72
    $lblNomeWarn.ForeColor = [Drawing.Color]::DarkRed
    $lblNomeWarn.Text = ''
    $form.Controls.Add($lblNomeWarn)

    $y += 78
    $lbl3 = New-Object Windows.Forms.Label; $lbl3.Text = 'Senha:'; $lbl3.Location = New-Object Drawing.Point 15, $y; $form.Controls.Add($lbl3)
    $txtSenha = New-Object Windows.Forms.TextBox; $txtSenha.Location = New-Object Drawing.Point 140, ($y - 3); $txtSenha.Width = 180; $form.Controls.Add($txtSenha)

    $y += 40
    $lbl4 = New-Object Windows.Forms.Label; $lbl4.Text = 'Grupo:'; $lbl4.Location = New-Object Drawing.Point 15, $y; $form.Controls.Add($lbl4)
    $cmb = New-Object Windows.Forms.ComboBox; $cmb.Location = New-Object Drawing.Point 140, ($y - 3); $cmb.Width = 380; $cmb.DropDownStyle = 'DropDownList'; [void]$cmb.Items.AddRange($groups); if ($cmb.Items.Count) { $cmb.SelectedIndex = 0 }; $form.Controls.Add($cmb)

    $y += 40
    $lblPasta = New-Object Windows.Forms.Label
    $lblPasta.Text = 'Pasta (OU):'
    $lblPasta.Location = New-Object Drawing.Point 15, $y
    $lblPasta.Width = 120
    $form.Controls.Add($lblPasta)

    $cmbPasta = New-Object Windows.Forms.ComboBox
    $cmbPasta.Location = New-Object Drawing.Point 140, ($y - 3)
    $cmbPasta.Width = 380
    $cmbPasta.DropDownStyle = 'DropDownList'
    $pastasOu = @()
    try { $pastasOu = Get-ADArgusOuFolderOptions -SettingsPath $settingsPath } catch { $pastasOu = @('ARGUS') }
    [void]$cmbPasta.Items.AddRange($pastasOu)
    if ($cmbPasta.Items.Count) { $cmbPasta.SelectedIndex = 0 }
    $form.Controls.Add($cmbPasta)

    $lblPastaPath = New-Object Windows.Forms.Label
    $lblPastaPath.Location = New-Object Drawing.Point 140, ($y + 22)
    $lblPastaPath.Size = New-Object Drawing.Size 380, 18
    $lblPastaPath.ForeColor = [Drawing.Color]::Gray
    $lblPastaPath.Text = ''
    $form.Controls.Add($lblPastaPath)

    $updatePastaPathLabel = {
        $pastaAtual = [string]$cmbPasta.SelectedItem
        if ([string]::IsNullOrWhiteSpace($pastaAtual)) {
            $lblPastaPath.Text = ''
            return
        }

        try {
            $ouDn = Get-ADOrganizationalUnitFromFolderName -FolderName $pastaAtual -SettingsPath $settingsPath
            $lblPastaPath.Text = "_Usuarios\Argus\$pastaAtual"
            $lblPastaPath.Tag = $ouDn
        }
        catch {
            $lblPastaPath.Text = $_.Exception.Message
            $lblPastaPath.Tag = ''
        }
    }

    $updatePastaFromGrupo = {
        $grupoAtual = [string]$cmb.SelectedItem
        if ([string]::IsNullOrWhiteSpace($grupoAtual)) { return }

        try {
            $pastaSugerida = Get-ADArgusOuFolderForSecurityGroup -SecurityGroup $grupoAtual -SettingsPath $settingsPath
            $idx = $cmbPasta.Items.IndexOf($pastaSugerida)
            if ($idx -ge 0) { $cmbPasta.SelectedIndex = $idx }
        }
        catch { }

        & $updatePastaPathLabel
    }

    $cmb.Add_SelectedIndexChanged($updatePastaFromGrupo)
    $cmbPasta.Add_SelectedIndexChanged($updatePastaPathLabel)
    & $updatePastaFromGrupo

    $btnLogin.Add_Click({
            try {
                if (-not $txtNome.Text.Trim()) { throw 'Informe o nome completo.' }
                & $refreshLoginSuggestions
                $login = Get-AvailableSamAccountNameFromFullName -FullName $txtNome.Text.Trim()
                $txtLogin.Text = $login
                $script:loginEditedManually = $true
                $suffix = Get-PasswordSuffixFromSettings -SettingsPath $settingsPath
                $txtSenha.Text = Get-SuggestedPasswordFromFullName -FullName $txtNome.Text.Trim() -PasswordSuffix $suffix
                $lblStatus.ForeColor = [Drawing.Color]::Green
                $lblStatus.Text = "Login disponível: $login"
            }
            catch {
                $lblStatus.ForeColor = [Drawing.Color]::Red
                $lblStatus.Text = $_.Exception.Message
            }
        })

    $btnCreate = New-Object Windows.Forms.Button; $btnCreate.Text = 'Aprovar e Criar'; $btnCreate.Location = New-Object Drawing.Point 140, 470; $btnCreate.Width = 140; $form.Controls.Add($btnCreate)
    $btnCancel = New-Object Windows.Forms.Button; $btnCancel.Text = 'Cancelar'; $btnCancel.Location = New-Object Drawing.Point 290, 470; $btnCancel.Width = 100; $btnCancel.Add_Click({ $form.Close() }); $form.Controls.Add($btnCancel)

    $btnCreate.Add_Click({
            try {
                if ($script:fullNameDuplicateWarning) {
                    $confirm = [System.Windows.Forms.MessageBox]::Show(
                        "$($script:fullNameDuplicateWarning)`n`nDeseja CRIAR um novo usuario mesmo assim?",
                        'Nome ja existe no AD',
                        'YesNo',
                        'Warning'
                    )
                    if ($confirm -ne 'Yes') { return }
                }

                $parsed = Get-ParsedPersonNameFromFullName -FullName $txtNome.Text.Trim()
                $grupoSelecionado = [string]$cmb.SelectedItem
                $pastaSelecionada = [string]$cmbPasta.SelectedItem
                if ([string]::IsNullOrWhiteSpace($pastaSelecionada)) {
                    throw 'Selecione a pasta (OU) de destino.'
                }
                $targetOU = Get-ADOrganizationalUnitFromFolderName -FolderName $pastaSelecionada -SettingsPath $settingsPath
                $csv = Join-Path $ProjectRoot 'data\portal-create.csv'
                [pscustomobject]@{
                    NomeCompleto    = $txtNome.Text.Trim()
                    PrimeiroNome    = $parsed.PrimeiroNome
                    Sobrenome       = $parsed.Sobrenome
                    SamAccountName  = $txtLogin.Text.Trim()
                    Grupos          = $grupoSelecionado
                    UsuarioModelo   = ''
                    OU              = $targetOU
                    Departamento    = ''
                    Cargo           = ''
                    SenhaTemporaria = $txtSenha.Text.Trim()
                } | Export-Csv -Path $csv -NoTypeInformation -Encoding UTF8

                & $provisionScript -CsvPath $csv
                if ((Get-ScriptExitCode) -ne 0) { throw 'Falha no provisionamento.' }

                Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Criar Usuario' -Resultado 'Sucesso' `
                    -Nome $txtNome.Text -Login $txtLogin.Text -SenhaRegistrada $txtSenha.Text `
                    -GruposAdicionados @([string]$cmb.SelectedItem)

                $histOk = Register-PortalOperationInHistoryExcel -ProjectRoot $ProjectRoot `
                    -TipoSolicitacao 'Criar usuario (Portal TI)' `
                    -NomeCompleto $txtNome.Text.Trim() `
                    -Login $txtLogin.Text.Trim() `
                    -Grupo $grupoSelecionado `
                    -SenhaSolicitada $txtSenha.Text.Trim() `
                    -Observacao ("OU: {0} | Pasta: {1}" -f $targetOU, $pastaSelecionada) `
                    -AvisoDuplicata $script:fullNameDuplicateWarning `
                    -Status 'Processado' `
                    -ReferenciaArquivo $csv

                $result = Format-AccessOperationResult -Status 'Sucesso' -Nome $txtNome.Text -Login $txtLogin.Text `
                    -Senha $txtSenha.Text -Permissoes @([string]$cmb.SelectedItem)
                if (-not $histOk) {
                    $result += "`n`nAVISO: Historico CSV nao atualizado. Feche o arquivo no Excel e tente consultar em:`nG:\BRASILIA\SUPORTE\RPA-AD\historico\solicitacoes-historico.csv"
                }
                Show-InfoMessage $result
                $form.Close()
            }
            catch {
                Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Criar Usuario' -Resultado 'Erro' `
                    -Nome $txtNome.Text -Login $txtLogin.Text -Observacao $_.Exception.Message
                Show-ErrorMessage $_.Exception.Message
            }
        })

    [void]$form.ShowDialog()
}

function Invoke-PortalResetPassword {
    <#
    .SYNOPSIS
        Fluxo manual: trocar senha de usuário existente no AD (com opção de desbloqueio).
    #>
    $defaultChangeAtLogon = $true
    if (Test-Path -LiteralPath $settingsPath) {
        $cfg = Import-PowerShellDataFile -Path $settingsPath
        if ($null -ne $cfg.ChangePasswordAtLogon) {
            $defaultChangeAtLogon = [bool]$cfg.ChangePasswordAtLogon
        }
    }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Trocar Senha'
    $form.Width = 520
    $form.Height = 400
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false

    $state = @{
        Verified    = $false
        Login       = ''
        DisplayName = ''
        LockedOut   = $false
    }

    $lblLogin = New-Object System.Windows.Forms.Label
    $lblLogin.Text = 'Login do usuario:'
    $lblLogin.Location = New-Object System.Drawing.Point 15, 18
    $lblLogin.Size = New-Object System.Drawing.Size 110, 22
    $form.Controls.Add($lblLogin)

    $txtLogin = New-Object System.Windows.Forms.TextBox
    $txtLogin.Location = New-Object System.Drawing.Point 130, 15
    $txtLogin.Size = New-Object System.Drawing.Size 250, 24
    $form.Controls.Add($txtLogin)

    $btnBuscar = New-Object System.Windows.Forms.Button
    $btnBuscar.Text = 'Buscar no AD'
    $btnBuscar.Location = New-Object System.Drawing.Point 390, 13
    $btnBuscar.Size = New-Object System.Drawing.Size 110, 28
    $form.Controls.Add($btnBuscar)

    $lblInfo = New-Object System.Windows.Forms.Label
    $lblInfo.Text = 'Informe o login e busque o usuario antes de alterar a senha.'
    $lblInfo.Location = New-Object System.Drawing.Point 15, 50
    $lblInfo.Size = New-Object System.Drawing.Size 485, 44
    $lblInfo.ForeColor = [System.Drawing.Color]::Gray
    $form.Controls.Add($lblInfo)

    $lblSenha = New-Object System.Windows.Forms.Label
    $lblSenha.Text = 'Nova senha:'
    $lblSenha.Location = New-Object System.Drawing.Point 15, 100
    $lblSenha.Size = New-Object System.Drawing.Size 110, 22
    $form.Controls.Add($lblSenha)

    $txtSenha = New-Object System.Windows.Forms.TextBox
    $txtSenha.Location = New-Object System.Drawing.Point 130, 97
    $txtSenha.Size = New-Object System.Drawing.Size 370, 24
    $txtSenha.Enabled = $false
    $form.Controls.Add($txtSenha)

    $chkUnlock = New-Object System.Windows.Forms.CheckBox
    $chkUnlock.Text = 'Desbloquear a conta do usuario'
    $chkUnlock.Location = New-Object System.Drawing.Point 15, 135
    $chkUnlock.Size = New-Object System.Drawing.Size 480, 24
    $chkUnlock.Enabled = $false
    $form.Controls.Add($chkUnlock)

    $chkChangeAtLogon = New-Object System.Windows.Forms.CheckBox
    $chkChangeAtLogon.Text = 'O usuario deve alterar a senha no proximo logon'
    $chkChangeAtLogon.Location = New-Object System.Drawing.Point 15, 165
    $chkChangeAtLogon.Size = New-Object System.Drawing.Size 480, 24
    $chkChangeAtLogon.Checked = $defaultChangeAtLogon
    $chkChangeAtLogon.Enabled = $false
    $form.Controls.Add($chkChangeAtLogon)

    $btnApply = New-Object System.Windows.Forms.Button
    $btnApply.Text = 'Aplicar'
    $btnApply.Location = New-Object System.Drawing.Point 15, 210
    $btnApply.Size = New-Object System.Drawing.Size 120, 34
    $btnApply.Enabled = $false
    $form.Controls.Add($btnApply)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = 'Cancelar'
    $btnCancel.Location = New-Object System.Drawing.Point 145, 210
    $btnCancel.Size = New-Object System.Drawing.Size 100, 34
    $btnCancel.Add_Click({ $form.Close() })
    $form.Controls.Add($btnCancel)

    $btnBuscar.Add_Click({
            try {
                $login = $txtLogin.Text.Trim()
                if ([string]::IsNullOrWhiteSpace($login)) {
                    throw 'Informe o login do usuario.'
                }

                $details = Get-ADUserDetailsByLogin -SamAccountName $login
                $state.Verified = $true
                $state.Login = $details.SamAccountName
                $state.DisplayName = $details.DisplayName
                $state.LockedOut = [bool]$details.LockedOut

                $lockStatus = if ($details.LockedOut) { 'Bloqueado' } else { 'Desbloqueado' }
                $accountStatus = if ($details.Enabled) { 'Habilitado' } else { 'Desabilitado' }

                $lblInfo.ForeColor = [System.Drawing.Color]::Black
                $lblInfo.Text = @(
                    "Usuario: $($details.DisplayName)"
                    "Login: $($details.SamAccountName)"
                    "Status da conta: $accountStatus"
                    "Bloqueio: $lockStatus"
                ) -join [Environment]::NewLine

                $txtSenha.Enabled = $true
                $txtSenha.Text = ''
                $txtSenha.Focus()
                $chkUnlock.Enabled = $true
                $chkUnlock.Checked = [bool]$details.LockedOut
                $chkChangeAtLogon.Enabled = $true
                $btnApply.Enabled = $true
            }
            catch {
                $state.Verified = $false
                $lblInfo.ForeColor = [System.Drawing.Color]::Red
                $lblInfo.Text = $_.Exception.Message
                $txtSenha.Enabled = $false
                $chkUnlock.Enabled = $false
                $chkChangeAtLogon.Enabled = $false
                $btnApply.Enabled = $false
            }
        })

    $btnApply.Add_Click({
            if (-not $state.Verified) { return }

            $senha = $txtSenha.Text
            if ([string]::IsNullOrWhiteSpace($senha)) {
                Show-ErrorMessage 'Informe a nova senha.'
                return
            }

            try {
                Set-ADUserAccountPassword -SamAccountName $state.Login -NewPassword $senha `
                    -ChangePasswordAtLogon $chkChangeAtLogon.Checked `
                    -UnlockAccount $chkUnlock.Checked

                $observacao = @()
                if ($chkUnlock.Checked) { $observacao += 'Conta desbloqueada' }
                if ($chkChangeAtLogon.Checked) { $observacao += 'Troca obrigatoria no proximo logon' }

                Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Trocar Senha' -Resultado 'Sucesso' `
                    -Login $state.Login -Nome $state.DisplayName -SenhaRegistrada $senha `
                    -Observacao ($(if ($observacao) { $observacao -join '; ' } else { '' }))

                Show-InfoMessage (Format-AccessOperationResult -Status 'Sucesso' -Login $state.Login `
                        -Senha $senha -Nome $state.DisplayName)
                $form.Close()
            }
            catch {
                Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Trocar Senha' -Resultado 'Erro' `
                    -Login $state.Login -Observacao $_.Exception.Message
                Show-ErrorMessage $_.Exception.Message
            }
        })

    [void]$form.ShowDialog()
}

function Invoke-PortalUpdatePermissions {
    <#
    .SYNOPSIS
        Adicionar, remover ou atualizar (trocar) cargo SG.ARGUS via dropdown.
    #>
    $allGroups = @()
    try {
        $allGroups = Get-ADArgusSecurityGroups
    }
    catch {
        Show-ErrorMessage $_.Exception.Message
        return
    }

    if (@($allGroups).Count -eq 0) {
        Show-ErrorMessage 'Nenhum grupo SG.ARGUS encontrado no Active Directory.'
        return
    }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Atualizar Permissao'
    $form.Width = 540
    $form.Height = 460
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false

    $state = @{
        Verified      = $false
        Login         = ''
        DisplayName   = ''
        CurrentGroups = @()
    }

    $y = 18
    $lblLogin = New-Object System.Windows.Forms.Label
    $lblLogin.Text = 'Login do usuario:'
    $lblLogin.Location = New-Object System.Drawing.Point 15, $y
    $lblLogin.Size = New-Object System.Drawing.Size 110, 22
    $form.Controls.Add($lblLogin)

    $txtLogin = New-Object System.Windows.Forms.TextBox
    $txtLogin.Location = New-Object System.Drawing.Point 130, ($y - 3)
    $txtLogin.Size = New-Object System.Drawing.Size 250, 24
    $form.Controls.Add($txtLogin)

    $btnBuscar = New-Object System.Windows.Forms.Button
    $btnBuscar.Text = 'Buscar no AD'
    $btnBuscar.Location = New-Object System.Drawing.Point 390, ($y - 5)
    $btnBuscar.Size = New-Object System.Drawing.Size 120, 28
    $form.Controls.Add($btnBuscar)

    $y += 38
    $lblCurrent = New-Object System.Windows.Forms.Label
    $lblCurrent.Text = 'Grupos atuais: (informe o login e clique em Buscar)'
    $lblCurrent.Location = New-Object System.Drawing.Point 15, $y
    $lblCurrent.Size = New-Object System.Drawing.Size 495, 36
    $lblCurrent.ForeColor = [System.Drawing.Color]::Gray
    $form.Controls.Add($lblCurrent)

    $y += 42
    $lblGroup = New-Object System.Windows.Forms.Label
    $lblGroup.Text = 'Cargo / permissao (SG.ARGUS):'
    $lblGroup.Location = New-Object System.Drawing.Point 15, $y
    $lblGroup.Size = New-Object System.Drawing.Size 220, 22
    $form.Controls.Add($lblGroup)

    $y += 26
    $cmbGroup = New-Object System.Windows.Forms.ComboBox
    $cmbGroup.Location = New-Object System.Drawing.Point 15, $y
    $cmbGroup.Size = New-Object System.Drawing.Size 495, 24
    $cmbGroup.DropDownStyle = 'DropDownList'
    $cmbGroup.Enabled = $false
    $form.Controls.Add($cmbGroup)

    $lblFrom = New-Object System.Windows.Forms.Label
    $lblFrom.Text = 'Cargo atual (remover):'
    $lblFrom.Location = New-Object System.Drawing.Point 15, $y
    $lblFrom.Size = New-Object System.Drawing.Size 220, 22
    $lblFrom.Visible = $false
    $form.Controls.Add($lblFrom)

    $cmbFrom = New-Object System.Windows.Forms.ComboBox
    $cmbFrom.Location = New-Object System.Drawing.Point 15, ($y + 22)
    $cmbFrom.Size = New-Object System.Drawing.Size 495, 24
    $cmbFrom.DropDownStyle = 'DropDownList'
    $cmbFrom.Enabled = $false
    $cmbFrom.Visible = $false
    $form.Controls.Add($cmbFrom)

    $lblTo = New-Object System.Windows.Forms.Label
    $lblTo.Text = 'Novo cargo (adicionar):'
    $lblTo.Location = New-Object System.Drawing.Point 15, ($y + 52)
    $lblTo.Size = New-Object System.Drawing.Size 220, 22
    $lblTo.Visible = $false
    $form.Controls.Add($lblTo)

    $cmbTo = New-Object System.Windows.Forms.ComboBox
    $cmbTo.Location = New-Object System.Drawing.Point 15, ($y + 74)
    $cmbTo.Size = New-Object System.Drawing.Size 495, 24
    $cmbTo.DropDownStyle = 'DropDownList'
    $cmbTo.Enabled = $false
    $cmbTo.Visible = $false
    $form.Controls.Add($cmbTo)

    $refreshTargetCombo = {
        $cmbTo.Items.Clear()
        if (-not $cmbFrom.SelectedItem) {
            $cmbTo.Enabled = $false
            return
        }

        $fromGroup = [string]$cmbFrom.SelectedItem
        $toOptions = @($allGroups | Where-Object { $_ -ne $fromGroup })
        if (@($toOptions).Count -eq 0) {
            $cmbTo.Enabled = $false
            return
        }

        [void]$cmbTo.Items.AddRange(@($toOptions))
        $cmbTo.SelectedIndex = 0
        $cmbTo.Enabled = $true
    }

    $refreshPermissionControls = {
        $cmbGroup.Items.Clear()
        $cmbFrom.Items.Clear()
        $cmbTo.Items.Clear()
        $cmbGroup.Enabled = $false
        $cmbFrom.Enabled = $false
        $cmbTo.Enabled = $false
        $btnApply.Enabled = $false

        $cmbGroup.Visible = -not $rbUpdate.Checked
        $lblGroup.Visible = -not $rbUpdate.Checked
        $lblFrom.Visible = $rbUpdate.Checked
        $cmbFrom.Visible = $rbUpdate.Checked
        $lblTo.Visible = $rbUpdate.Checked
        $cmbTo.Visible = $rbUpdate.Checked

        if (-not $state.Verified) { return }

        if ($rbUpdate.Checked) {
            $fromOptions = @($allGroups | Where-Object { $state.CurrentGroups -contains $_ })
            if (@($fromOptions).Count -eq 0) {
                $lblCurrent.Text = "Usuario: $($state.DisplayName)`nGrupos atuais: $($state.CurrentGroups -join ', ')`n(Nenhum grupo SG.ARGUS para trocar.)"
                return
            }

            [void]$cmbFrom.Items.AddRange(@($fromOptions))
            $cmbFrom.SelectedIndex = 0
            $cmbFrom.Enabled = $true
            & $refreshTargetCombo
            $btnApply.Enabled = ($null -ne $cmbFrom.SelectedItem -and $null -ne $cmbTo.SelectedItem)
            return
        }

        if ($rbRemove.Checked) {
            $options = @($allGroups | Where-Object { $state.CurrentGroups -contains $_ })
            $lblGroup.Text = 'Remover cargo / permissao:'
        }
        else {
            $options = @($allGroups | Where-Object { $state.CurrentGroups -notcontains $_ })
            $lblGroup.Text = 'Adicionar cargo / permissao:'
        }

        if (@($options).Count -eq 0) {
            if ($rbRemove.Checked) {
                $lblCurrent.Text = "Usuario: $($state.DisplayName)`nGrupos atuais: $($state.CurrentGroups -join ', ')`n(Nenhum grupo SG.ARGUS para remover.)"
            }
            else {
                $lblCurrent.Text = "Usuario: $($state.DisplayName)`nGrupos atuais: $($state.CurrentGroups -join ', ')`n(Usuario ja possui todos os grupos SG.ARGUS.)"
            }
            return
        }

        [void]$cmbGroup.Items.AddRange(@($options))
        $cmbGroup.SelectedIndex = 0
        $cmbGroup.Enabled = $true
        $btnApply.Enabled = ($null -ne $cmbGroup.SelectedItem)
    }

    $y += 110
    $rbAdd = New-Object System.Windows.Forms.RadioButton
    $rbAdd.Text = 'Adicionar'
    $rbAdd.Location = New-Object System.Drawing.Point 15, $y
    $rbAdd.Size = New-Object System.Drawing.Size 100, 24
    $rbAdd.Checked = $true
    $form.Controls.Add($rbAdd)

    $rbRemove = New-Object System.Windows.Forms.RadioButton
    $rbRemove.Text = 'Remover'
    $rbRemove.Location = New-Object System.Drawing.Point 120, $y
    $rbRemove.Size = New-Object System.Drawing.Size 100, 24
    $form.Controls.Add($rbRemove)

    $rbUpdate = New-Object System.Windows.Forms.RadioButton
    $rbUpdate.Text = 'Atualizar cargo'
    $rbUpdate.Location = New-Object System.Drawing.Point 225, $y
    $rbUpdate.Size = New-Object System.Drawing.Size 140, 24
    $form.Controls.Add($rbUpdate)

    $rbAdd.Add_CheckedChanged({ if ($rbAdd.Checked) { & $refreshPermissionControls } })
    $rbRemove.Add_CheckedChanged({ if ($rbRemove.Checked) { & $refreshPermissionControls } })
    $rbUpdate.Add_CheckedChanged({ if ($rbUpdate.Checked) { & $refreshPermissionControls } })
    $cmbFrom.Add_SelectedIndexChanged({
            & $refreshTargetCombo
            $btnApply.Enabled = ($null -ne $cmbFrom.SelectedItem -and $null -ne $cmbTo.SelectedItem)
        })
    $cmbTo.Add_SelectedIndexChanged({
            $btnApply.Enabled = ($null -ne $cmbFrom.SelectedItem -and $null -ne $cmbTo.SelectedItem)
        })

    $btnBuscar.Add_Click({
            try {
                $login = $txtLogin.Text.Trim()
                if ([string]::IsNullOrWhiteSpace($login)) {
                    throw 'Informe o login do usuario.'
                }

                $check = Test-ADSamAccountNameExists -SamAccountName $login
                if (-not $check.Exists) {
                    throw "Login '$login' nao encontrado no AD."
                }

                $state.Verified = $true
                $state.Login = $login
                $state.DisplayName = $check.DisplayName
                $state.CurrentGroups = @(Get-ADUserGroupNames -SamAccountName $login)

                $lblCurrent.ForeColor = [System.Drawing.Color]::Black
                $lblCurrent.Text = "Usuario: $($check.DisplayName)`nGrupos atuais: $(if ($state.CurrentGroups) { $state.CurrentGroups -join ', ' } else { '(nenhum)' })"
                & $refreshPermissionControls
            }
            catch {
                $state.Verified = $false
                $lblCurrent.ForeColor = [System.Drawing.Color]::Red
                $lblCurrent.Text = $_.Exception.Message
                $cmbGroup.Items.Clear()
                $cmbFrom.Items.Clear()
                $cmbTo.Items.Clear()
                $cmbGroup.Enabled = $false
                $cmbFrom.Enabled = $false
                $cmbTo.Enabled = $false
                $btnApply.Enabled = $false
            }
        })

    $y += 50
    $btnApply = New-Object System.Windows.Forms.Button
    $btnApply.Text = 'Aplicar'
    $btnApply.Location = New-Object System.Drawing.Point 15, $y
    $btnApply.Size = New-Object System.Drawing.Size 120, 34
    $btnApply.Enabled = $false
    $form.Controls.Add($btnApply)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = 'Cancelar'
    $btnCancel.Location = New-Object System.Drawing.Point 145, $y
    $btnCancel.Size = New-Object System.Drawing.Size 100, 34
    $btnCancel.Add_Click({ $form.Close() })
    $form.Controls.Add($btnCancel)

    $cmbGroup.Add_SelectedIndexChanged({ $btnApply.Enabled = ($null -ne $cmbGroup.SelectedItem) })

    $btnApply.Add_Click({
            try {
                if ($rbUpdate.Checked) {
                    $oldGroup = [string]$cmbFrom.SelectedItem
                    $newGroup = [string]$cmbTo.SelectedItem
                    if ([string]::IsNullOrWhiteSpace($oldGroup) -or [string]::IsNullOrWhiteSpace($newGroup)) { return }

                    Update-ADUserSecurityGroup -SamAccountName $state.Login -OldGroupName $oldGroup -NewGroupName $newGroup
                    Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Atualizar Cargo' -Resultado 'Sucesso' `
                        -Login $state.Login -Nome $state.DisplayName `
                        -GruposRemovidos @($oldGroup) -GruposAdicionados @($newGroup) `
                        -Observacao "Troca de cargo: $oldGroup -> $newGroup"
                }
                elseif ($rbRemove.Checked) {
                    $groupName = [string]$cmbGroup.SelectedItem
                    if ([string]::IsNullOrWhiteSpace($groupName)) { return }

                    Remove-ADUserFromSecurityGroup -SamAccountName $state.Login -GroupName $groupName
                    Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Remover Permissao' -Resultado 'Sucesso' `
                        -Login $state.Login -GruposRemovidos @($groupName)
                }
                else {
                    $groupName = [string]$cmbGroup.SelectedItem
                    if ([string]::IsNullOrWhiteSpace($groupName)) { return }

                    Add-ADUserToSecurityGroup -SamAccountName $state.Login -GroupName $groupName
                    Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Adicionar Permissao' -Resultado 'Sucesso' `
                        -Login $state.Login -GruposAdicionados @($groupName)
                }

                $updated = @(Get-ADUserGroupNames -SamAccountName $state.Login)
                Show-InfoMessage (Format-AccessOperationResult -Status 'Sucesso' -Login $state.Login -Nome $state.DisplayName -Permissoes $updated)
                $form.Close()
            }
            catch {
                Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Atualizar Permissao' -Resultado 'Erro' `
                    -Login $state.Login -Observacao $_.Exception.Message
                Show-ErrorMessage $_.Exception.Message
            }
        })

    [void]$form.ShowDialog()
}

function Invoke-PortalLocateUser {
    <#
    .SYNOPSIS
        Consulta usuario no AD pelo login ou nome completo (nome, OU, grupos, status).
    #>
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Localizar Usuario'
    $form.Width = 560
    $form.Height = 500
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false

    $formatUserDetails = {
        param($Details)

        $lastLogon = if ($Details.LastLogonDate) { $Details.LastLogonDate.ToString('yyyy-MM-dd HH:mm') } else { '(nunca)' }
        $created = if ($Details.Created) { $Details.Created.ToString('yyyy-MM-dd HH:mm') } else { '-' }
        $status = if ($Details.Enabled) { 'Habilitado' } else { 'Desabilitado' }
        $lockStatus = if ($Details.LockedOut) { 'Bloqueado' } else { 'Desbloqueado' }

        return @(
            '--- Dados do usuario ---'
            "Login: $($Details.SamAccountName)"
            "Nome: $($Details.DisplayName)"
            "Status: $status"
            "Bloqueio: $lockStatus"
            "E-mail: $(if ($Details.EmailAddress) { $Details.EmailAddress } else { '(nao informado)' })"
            "Departamento: $(if ($Details.Department) { $Details.Department } else { '(nao informado)' })"
            "Cargo (AD): $(if ($Details.Title) { $Details.Title } else { '(nao informado)' })"
            "OU: $($Details.OrganizationalUnit)"
            "Criado em: $created"
            "Ultimo logon: $lastLogon"
            ''
            'Grupos (Membro de):'
            $(if ($Details.Groups) { $Details.Groups -join [Environment]::NewLine } else { '(nenhum)' })
        ) -join [Environment]::NewLine
    }

    $lblLogin = New-Object System.Windows.Forms.Label
    $lblLogin.Text = 'Login do usuario:'
    $lblLogin.Location = New-Object System.Drawing.Point 15, 18
    $lblLogin.Size = New-Object System.Drawing.Size 110, 22
    $form.Controls.Add($lblLogin)

    $txtLogin = New-Object System.Windows.Forms.TextBox
    $txtLogin.Location = New-Object System.Drawing.Point 130, 15
    $txtLogin.Size = New-Object System.Drawing.Size 280, 24
    $form.Controls.Add($txtLogin)

    $lblNome = New-Object System.Windows.Forms.Label
    $lblNome.Text = 'Nome completo:'
    $lblNome.Location = New-Object System.Drawing.Point 15, 48
    $lblNome.Size = New-Object System.Drawing.Size 110, 22
    $form.Controls.Add($lblNome)

    $txtNome = New-Object System.Windows.Forms.TextBox
    $txtNome.Location = New-Object System.Drawing.Point 130, 45
    $txtNome.Size = New-Object System.Drawing.Size 280, 24
    $form.Controls.Add($txtNome)

    $btnBuscar = New-Object System.Windows.Forms.Button
    $btnBuscar.Text = 'Localizar no AD'
    $btnBuscar.Location = New-Object System.Drawing.Point 420, 30
    $btnBuscar.Size = New-Object System.Drawing.Size 120, 28
    $form.Controls.Add($btnBuscar)

    $lblMatches = New-Object System.Windows.Forms.Label
    $lblMatches.Text = 'Resultados encontrados (selecione):'
    $lblMatches.Location = New-Object System.Drawing.Point 15, 78
    $lblMatches.Size = New-Object System.Drawing.Size 300, 20
    $lblMatches.Visible = $false
    $form.Controls.Add($lblMatches)

    $lstMatches = New-Object System.Windows.Forms.ListBox
    $lstMatches.Location = New-Object System.Drawing.Point 15, 98
    $lstMatches.Size = New-Object System.Drawing.Size 525, 72
    $lstMatches.DisplayMember = 'Label'
    $lstMatches.Visible = $false
    $form.Controls.Add($lstMatches)

    $txtDetails = New-Object System.Windows.Forms.TextBox
    $txtDetails.Location = New-Object System.Drawing.Point 15, 178
    $txtDetails.Size = New-Object System.Drawing.Size 525, 240
    $txtDetails.Multiline = $true
    $txtDetails.ReadOnly = $true
    $txtDetails.ScrollBars = 'Vertical'
    $txtDetails.Font = New-Object System.Drawing.Font('Consolas', 9)
    $txtDetails.Text = 'Informe o login ou o nome completo e clique em Localizar no AD.'
    $form.Controls.Add($txtDetails)

    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Text = 'Fechar'
    $btnClose.Location = New-Object System.Drawing.Point 15, 425
    $btnClose.Size = New-Object System.Drawing.Size 100, 32
    $btnClose.Add_Click({ $form.Close() })
    $form.Controls.Add($btnClose)

    $showUserDetails = {
        param([string]$SamAccountName)

        $details = Get-ADUserDetailsByLogin -SamAccountName $SamAccountName
        $txtLogin.Text = $details.SamAccountName
        $txtDetails.ForeColor = [System.Drawing.Color]::Black
        $txtDetails.Text = & $formatUserDetails $details
    }

    $lstMatches.Add_SelectedIndexChanged({
            $sel = $lstMatches.SelectedItem
            if ($null -eq $sel) { return }
            try {
                & $showUserDetails $sel.SamAccountName
            }
            catch {
                $txtDetails.Text = $_.Exception.Message
            }
        })

    $btnBuscar.Add_Click({
            try {
                $login = $txtLogin.Text.Trim()
                $nome = $txtNome.Text.Trim()
                $lblMatches.Visible = $false
                $lstMatches.Visible = $false
                $lstMatches.Items.Clear()

                if ([string]::IsNullOrWhiteSpace($login) -and [string]::IsNullOrWhiteSpace($nome)) {
                    throw 'Informe o login ou o nome completo do usuario.'
                }

                if (-not [string]::IsNullOrWhiteSpace($login)) {
                    & $showUserDetails $login
                    return
                }

                $matches = @(Find-ADUsersByFullName -FullName $nome)
                if (@($matches).Count -eq 0) {
                    throw "Nenhum usuario encontrado com o nome '$nome'."
                }

                if (@($matches).Count -eq 1) {
                    $txtNome.Text = $matches[0].DisplayName
                    & $showUserDetails $matches[0].SamAccountName
                    return
                }

                foreach ($m in $matches) {
                    $status = if ($m.Enabled) { 'habilitado' } else { 'desabilitado' }
                    [void]$lstMatches.Items.Add([pscustomobject]@{
                            SamAccountName = $m.SamAccountName
                            Label          = ('{0} | login: {1} | {2}' -f $m.DisplayName, $m.SamAccountName, $status)
                        })
                }

                $lblMatches.Visible = $true
                $lstMatches.Visible = $true
                $lstMatches.SelectedIndex = 0
                $txtDetails.Text = @(
                    "Foram encontrados $(@($matches).Count) usuario(s) com nome semelhante a '$nome'."
                    'Selecione um item na lista acima para ver os detalhes.'
                ) -join [Environment]::NewLine
            }
            catch {
                $txtDetails.ForeColor = [System.Drawing.Color]::Black
                $txtDetails.Text = $_.Exception.Message
            }
        })

    [void]$form.ShowDialog()
}

function Invoke-PortalRenameUser {
    <#
    .SYNOPSIS
        Fluxo manual: alterar nome exibido (DisplayName/GivenName/Surname) de usuario existente.
    #>
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Alterar Nome'
    $form.Width = 520
    $form.Height = 340
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false

    $state = @{
        Verified    = $false
        Login       = ''
        DisplayName = ''
    }

    $lblLogin = New-Object System.Windows.Forms.Label
    $lblLogin.Text = 'Login do usuario:'
    $lblLogin.Location = New-Object System.Drawing.Point 15, 18
    $lblLogin.Size = New-Object System.Drawing.Size 110, 22
    $form.Controls.Add($lblLogin)

    $txtLogin = New-Object System.Windows.Forms.TextBox
    $txtLogin.Location = New-Object System.Drawing.Point 130, 15
    $txtLogin.Size = New-Object System.Drawing.Size 250, 24
    $form.Controls.Add($txtLogin)

    $btnBuscar = New-Object System.Windows.Forms.Button
    $btnBuscar.Text = 'Buscar no AD'
    $btnBuscar.Location = New-Object System.Drawing.Point 390, 13
    $btnBuscar.Size = New-Object System.Drawing.Size 110, 28
    $form.Controls.Add($btnBuscar)

    $lblInfo = New-Object System.Windows.Forms.Label
    $lblInfo.Text = 'Informe o login e busque o usuario antes de alterar o nome.'
    $lblInfo.Location = New-Object System.Drawing.Point 15, 50
    $lblInfo.Size = New-Object System.Drawing.Size 485, 44
    $lblInfo.ForeColor = [System.Drawing.Color]::Gray
    $form.Controls.Add($lblInfo)

    $lblNewName = New-Object System.Windows.Forms.Label
    $lblNewName.Text = 'Novo nome completo:'
    $lblNewName.Location = New-Object System.Drawing.Point 15, 100
    $lblNewName.Size = New-Object System.Drawing.Size 130, 22
    $form.Controls.Add($lblNewName)

    $txtNewName = New-Object System.Windows.Forms.TextBox
    $txtNewName.Location = New-Object System.Drawing.Point 150, 97
    $txtNewName.Size = New-Object System.Drawing.Size 350, 24
    $txtNewName.Enabled = $false
    $form.Controls.Add($txtNewName)

    $btnApply = New-Object System.Windows.Forms.Button
    $btnApply.Text = 'Aplicar alteracao'
    $btnApply.Location = New-Object System.Drawing.Point 15, 145
    $btnApply.Size = New-Object System.Drawing.Size 150, 34
    $btnApply.Enabled = $false
    $form.Controls.Add($btnApply)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = 'Cancelar'
    $btnCancel.Location = New-Object System.Drawing.Point 175, 145
    $btnCancel.Size = New-Object System.Drawing.Size 100, 34
    $btnCancel.Add_Click({ $form.Close() })
    $form.Controls.Add($btnCancel)

    $btnBuscar.Add_Click({
            try {
                $login = $txtLogin.Text.Trim()
                if ([string]::IsNullOrWhiteSpace($login)) {
                    throw 'Informe o login do usuario.'
                }

                $details = Get-ADUserDetailsByLogin -SamAccountName $login
                $state.Verified = $true
                $state.Login = $details.SamAccountName
                $state.DisplayName = $details.DisplayName

                $lblInfo.ForeColor = [System.Drawing.Color]::Black
                $lblInfo.Text = @(
                    "Usuario encontrado: $($details.DisplayName)"
                    "Login: $($details.SamAccountName) (nao sera alterado)"
                ) -join [Environment]::NewLine

                $txtNewName.Enabled = $true
                $txtNewName.Text = $details.DisplayName
                $txtNewName.Focus()
                $txtNewName.SelectAll()
                $btnApply.Enabled = $true
            }
            catch {
                $state.Verified = $false
                $lblInfo.ForeColor = [System.Drawing.Color]::Red
                $lblInfo.Text = $_.Exception.Message
                $txtNewName.Enabled = $false
                $txtNewName.Text = ''
                $btnApply.Enabled = $false
            }
        })

    $btnApply.Add_Click({
            if (-not $state.Verified) { return }

            $newName = $txtNewName.Text.Trim()
            if ([string]::IsNullOrWhiteSpace($newName)) {
                Show-ErrorMessage 'Informe o novo nome completo.'
                return
            }

            if ($newName -eq $state.DisplayName) {
                Show-ErrorMessage 'O novo nome e igual ao nome atual.'
                return
            }

            $confirm = [System.Windows.Forms.MessageBox]::Show(
                "Confirma alteracao de nome?`n`nLogin: $($state.Login)`nDe: $($state.DisplayName)`nPara: $newName",
                'Confirmar alteracao',
                'YesNo',
                'Question'
            )
            if ($confirm -ne 'Yes') { return }

            try {
                $updated = Update-ADUserDisplayNameByLogin -SamAccountName $state.Login -NewFullName $newName
                Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Alterar Nome' -Resultado 'Sucesso' `
                    -Login $state.Login -Nome $updated.DisplayName `
                    -Observacao ("De '{0}' para '{1}'" -f $state.DisplayName, $updated.DisplayName)
                Show-InfoMessage "Nome do usuario '$($state.Login)' alterado para '$($updated.DisplayName)'."
                $form.Close()
            }
            catch {
                Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Alterar Nome' -Resultado 'Erro' `
                    -Login $state.Login -Nome $state.DisplayName -Observacao $_.Exception.Message
                Show-ErrorMessage $_.Exception.Message
            }
        })

    [void]$form.ShowDialog()
}

function Invoke-PortalRequestUserDeletion {
    <#
    .SYNOPSIS
        Registra pedido de exclusao de usuario (comentario obrigatorio); nao remove do AD.
    #>
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Solicitar Exclusao de Usuario'
    $form.Width = 560
    $form.Height = 380
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false

    $state = @{
        Verified    = $false
        Login       = ''
        DisplayName = ''
    }

    $lblLogin = New-Object System.Windows.Forms.Label
    $lblLogin.Text = 'Login do usuario:'
    $lblLogin.Location = New-Object System.Drawing.Point 15, 18
    $lblLogin.Size = New-Object System.Drawing.Size 110, 22
    $form.Controls.Add($lblLogin)

    $txtLogin = New-Object System.Windows.Forms.TextBox
    $txtLogin.Location = New-Object System.Drawing.Point 130, 15
    $txtLogin.Size = New-Object System.Drawing.Size 250, 24
    $form.Controls.Add($txtLogin)

    $btnBuscar = New-Object System.Windows.Forms.Button
    $btnBuscar.Text = 'Buscar no AD'
    $btnBuscar.Location = New-Object System.Drawing.Point 390, 13
    $btnBuscar.Size = New-Object System.Drawing.Size(110, 28)
    $form.Controls.Add($btnBuscar)

    $lblInfo = New-Object System.Windows.Forms.Label
    $lblInfo.Text = 'Informe o login e busque o usuario. A exclusao direta esta desabilitada; envie um pedido com o motivo.'
    $lblInfo.Location = New-Object System.Drawing.Point 15, 50
    $lblInfo.Size = New-Object System.Drawing.Size 520, 44
    $lblInfo.ForeColor = [System.Drawing.Color]::Gray
    $form.Controls.Add($lblInfo)

    $lblComentario = New-Object System.Windows.Forms.Label
    $lblComentario.Text = 'Motivo / observacao:'
    $lblComentario.Location = New-Object System.Drawing.Point 15, 100
    $lblComentario.Size = New-Object System.Drawing.Size 200, 22
    $form.Controls.Add($lblComentario)

    $txtComentario = New-Object System.Windows.Forms.TextBox
    $txtComentario.Location = New-Object System.Drawing.Point 15, 125
    $txtComentario.Size = New-Object System.Drawing.Size 510, 120
    $txtComentario.Multiline = $true
    $txtComentario.ScrollBars = 'Vertical'
    $form.Controls.Add($txtComentario)

    $btnEnviar = New-Object System.Windows.Forms.Button
    $btnEnviar.Text = 'Enviar solicitacao'
    $btnEnviar.Location = New-Object System.Drawing.Point 15, 265
    $btnEnviar.Size = New-Object System.Drawing.Size 180, 34
    $btnEnviar.Enabled = $false
    $form.Controls.Add($btnEnviar)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = 'Cancelar'
    $btnCancel.Location = New-Object System.Drawing.Point 205, 265
    $btnCancel.Size = New-Object System.Drawing.Size 100, 34
    $btnCancel.Add_Click({ $form.Close() })
    $form.Controls.Add($btnCancel)

    $btnBuscar.Add_Click({
            try {
                $login = $txtLogin.Text.Trim()
                if ([string]::IsNullOrWhiteSpace($login)) {
                    throw 'Informe o login do usuario.'
                }

                $details = Get-ADUserDetailsByLogin -SamAccountName $login
                $state.Verified = $true
                $state.Login = $details.SamAccountName
                $state.DisplayName = $details.DisplayName

                $lblInfo.ForeColor = [System.Drawing.Color]::Black
                $lblInfo.Text = @(
                    "Usuario encontrado: $($details.DisplayName)"
                    "Login: $($details.SamAccountName)"
                    "OU: $($details.OrganizationalUnit)"
                    "Grupos: $(if ($details.Groups) { $details.Groups -join ', ' } else { '(nenhum)' })"
                    ''
                    'Preencha o motivo e clique em Enviar solicitacao.'
                ) -join [Environment]::NewLine
                $btnEnviar.Enabled = $true
            }
            catch {
                $state.Verified = $false
                $lblInfo.ForeColor = [System.Drawing.Color]::Red
                $lblInfo.Text = $_.Exception.Message
                $btnEnviar.Enabled = $false
            }
        })

    $btnEnviar.Add_Click({
            if (-not $state.Verified) { return }

            $comentario = $txtComentario.Text.Trim()
            if ([string]::IsNullOrWhiteSpace($comentario)) {
                Show-ErrorMessage 'Informe o motivo ou observacao para solicitar a exclusao.'
                return
            }

            $confirm = [System.Windows.Forms.MessageBox]::Show(
                "Enviar pedido de exclusao?`n`nLogin: $($state.Login)`nNome: $($state.DisplayName)`n`nO usuario NAO sera removido automaticamente.",
                'Confirmar solicitacao',
                'YesNo',
                'Question'
            )
            if ($confirm -ne 'Yes') { return }

            try {
                $protocolo = ''
                $queueScript = Join-Path $ScriptRootPath 'Write-AccessRequestQueue.ps1'
                if (Test-Path -LiteralPath $queueScript) {
                    . $queueScript
                    $queueConfig = Get-AccessRequestQueueConfig -ProjectRoot $ProjectRoot
                    $request = New-AccessRequestRecord `
                        -TipoSolicitacao 'Solicitar exclusao' `
                        -Login $state.Login `
                        -NomeCompleto $state.DisplayName `
                        -Observacao $comentario
                    $savedPath = Save-AccessRequestToQueue -QueueConfig $queueConfig -Request $request
                    $protocolo = $request.Id
                    Write-AccessRequestQueueLog -QueueConfig $queueConfig -Level 'INFO' `
                        -RequestId $protocolo -Message "Pedido de exclusao para '$($state.Login)'"
                }

                $obsLog = if ($protocolo) {
                    "Protocolo $protocolo | $comentario"
                }
                else {
                    $comentario
                }

                Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Solicitar Exclusao de Usuario' -Resultado 'Pendente' `
                    -Login $state.Login -Nome $state.DisplayName -Observacao $obsLog

                $msg = if ($protocolo) {
                    "Solicitacao registrada.`nProtocolo: $protocolo`nLogin: $($state.Login)`n`nA TI analisara o pedido."
                }
                else {
                    "Solicitacao registrada no log de auditoria.`nLogin: $($state.Login)`n`nA TI analisara o pedido."
                }
                Show-InfoMessage $msg
                $form.Close()
            }
            catch {
                Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Solicitar Exclusao de Usuario' -Resultado 'Erro' `
                    -Login $state.Login -Observacao $_.Exception.Message
                Show-ErrorMessage $_.Exception.Message
            }
        })

    [void]$form.ShowDialog()
}

# InputBox requer Microsoft.VisualBasic
Add-Type -AssemblyName Microsoft.VisualBasic

$main = New-Object System.Windows.Forms.Form
$main.Text = 'GERENCIAMENTO DE ACESSOS - ARGUS / AD'
$main.Width = 480
$main.Height = 528
$main.StartPosition = 'CenterScreen'
$main.FormBorderStyle = 'FixedDialog'
$main.MaximizeBox = $false

$title = New-Object System.Windows.Forms.Label
$title.Text = 'Selecione a operacao:'
$title.Font = New-Object System.Drawing.Font('Segoe UI', 11, [Drawing.FontStyle]::Bold)
$title.Location = New-Object System.Drawing.Point 30, 20
$title.Size = New-Object System.Drawing.Size 400, 30
$main.Controls.Add($title)

$btnCreate = New-Object System.Windows.Forms.Button
$btnCreate.Text = 'Criar Usuario'
$btnCreate.Location = New-Object System.Drawing.Point 30, 60
$btnCreate.Size = New-Object System.Drawing.Size 400, 40
$btnCreate.Add_Click({ $main.Hide(); Invoke-PortalCreateUser; $main.Show() })
$main.Controls.Add($btnCreate)

$btnPwd = New-Object System.Windows.Forms.Button
$btnPwd.Text = 'Trocar Senha'
$btnPwd.Location = New-Object System.Drawing.Point 30, 108
$btnPwd.Size = New-Object System.Drawing.Size 400, 40
$btnPwd.Add_Click({ Invoke-PortalResetPassword })
$main.Controls.Add($btnPwd)

$btnPerm = New-Object System.Windows.Forms.Button
$btnPerm.Text = 'Atualizar Permissao (Membro de)'
$btnPerm.Location = New-Object System.Drawing.Point 30, 156
$btnPerm.Size = New-Object System.Drawing.Size 400, 40
$btnPerm.Add_Click({ Invoke-PortalUpdatePermissions })
$main.Controls.Add($btnPerm)

$btnLocate = New-Object System.Windows.Forms.Button
$btnLocate.Text = 'Localizar Usuario'
$btnLocate.Location = New-Object System.Drawing.Point 30, 204
$btnLocate.Size = New-Object System.Drawing.Size 400, 40
$btnLocate.Add_Click({ Invoke-PortalLocateUser })
$main.Controls.Add($btnLocate)

$btnRename = New-Object System.Windows.Forms.Button
$btnRename.Text = 'Alterar Nome'
$btnRename.Location = New-Object System.Drawing.Point 30, 252
$btnRename.Size = New-Object System.Drawing.Size 400, 40
$btnRename.Add_Click({ Invoke-PortalRenameUser })
$main.Controls.Add($btnRename)

$btnDelete = New-Object System.Windows.Forms.Button
$btnDelete.Text = 'Solicitar Exclusao de Usuario'
$btnDelete.Location = New-Object System.Drawing.Point 30, 300
$btnDelete.Size = New-Object System.Drawing.Size 400, 40
$btnDelete.ForeColor = [System.Drawing.Color]::DarkOrange
$btnDelete.Add_Click({ Invoke-PortalRequestUserDeletion })
$main.Controls.Add($btnDelete)

$btnMilvus = New-Object System.Windows.Forms.Button
$btnMilvus.Text = 'Monitorar Chamados Milvus...'
$btnMilvus.Location = New-Object System.Drawing.Point 30, 356
$btnMilvus.Size = New-Object System.Drawing.Size 400, 40
$watchScript = Join-Path $ScriptRootPath 'Watch-MilvusTickets.ps1'
$btnMilvus.Add_Click({
        Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$watchScript`""
    })
$main.Controls.Add($btnMilvus)

[void]$main.ShowDialog()
