function Show-MilvusTicketApprovalDialog {
    <#
    .SYNOPSIS
        Portal de aprovação TI: revisar/editar login, senha e grupo antes de executar no AD.
    .OUTPUTS
        Hashtable: Decision (Approve|DryRun|Reject|Later), Request (dados editados)
    #>
    param(
        [Parameter(Mandatory = $true)]$Request,
        [Parameter(Mandatory = $true)][string]$TicketId,
        [string]$ExistingUserWarning = '',
        [string[]]$AvailableGroups = @(),
        [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot)
    )

    . (Join-Path $PSScriptRoot 'ADUserHelper.ps1')

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    if (@($AvailableGroups).Count -eq 0) {
        try {
            $AvailableGroups = Get-ADArgusSecurityGroups
        }
        catch {
            $AvailableGroups = @($Request.Grupos)
        }
    }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = "Portal TI - Chamado Milvus #$TicketId"
    $form.Width = 680
    $form.Height = 700
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.TopMost = $true

    $lblInfo = New-Object System.Windows.Forms.Label
    $lblInfo.Location = New-Object System.Drawing.Point 15, 15
    $lblInfo.Size = New-Object System.Drawing.Size 630, 90
    $lblInfo.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $lblInfo.Text = @"
Chamado: #$TicketId
Assunto: $($Request.Assunto)
Permissão RH: $($Request.PermissaoRh)

Revise os dados abaixo. Você pode EDITAR login, senha e grupo antes de aprovar.
"@
    $form.Controls.Add($lblInfo)

    $y = 115
    function Add-FieldLabel($text, $yPos) {
        $l = New-Object System.Windows.Forms.Label
        $l.Text = $text
        $l.Location = New-Object System.Drawing.Point 15, $yPos
        $l.Size = New-Object System.Drawing.Size 120, 22
        $form.Controls.Add($l)
    }

    Add-FieldLabel 'Nome completo:' $y
    $txtNome = New-Object System.Windows.Forms.TextBox
    $txtNome.Location = New-Object System.Drawing.Point 140, ($y - 3)
    $txtNome.Size = New-Object System.Drawing.Size 500, 24
    $txtNome.Text = $Request.NomeCompleto
    $txtNome.ReadOnly = $true
    $form.Controls.Add($txtNome)

    $y += 40
    Add-FieldLabel 'Login (AD):' $y
    $txtLogin = New-Object System.Windows.Forms.TextBox
    $txtLogin.Location = New-Object System.Drawing.Point 140, ($y - 3)
    $txtLogin.Size = New-Object System.Drawing.Size 280, 24
    $txtLogin.Text = $Request.SamAccountName
    $form.Controls.Add($txtLogin)

    $btnCheckLogin = New-Object System.Windows.Forms.Button
    $btnCheckLogin.Text = 'Verificar no AD'
    $btnCheckLogin.Location = New-Object System.Drawing.Point 430, ($y - 5)
    $btnCheckLogin.Size = New-Object System.Drawing.Size 120, 28
    $form.Controls.Add($btnCheckLogin)

    $lblLoginStatus = New-Object System.Windows.Forms.Label
    $lblLoginStatus.Location = New-Object System.Drawing.Point 140, ($y + 22)
    $lblLoginStatus.Size = New-Object System.Drawing.Size 500, 20
    $lblLoginStatus.ForeColor = [System.Drawing.Color]::Gray
    $lblLoginStatus.Text = 'Clique em Verificar no AD'
    $form.Controls.Add($lblLoginStatus)

    $y += 48
    Add-FieldLabel 'Sugestões:' $y
    $lstLoginSuggestions = New-Object System.Windows.Forms.ListBox
    $lstLoginSuggestions.Location = New-Object System.Drawing.Point 140, ($y - 3)
    $lstLoginSuggestions.Size = New-Object System.Drawing.Size 500, 72
    $lstLoginSuggestions.IntegralHeight = $false
    $lstLoginSuggestions.DisplayMember = 'Label'
    $form.Controls.Add($lstLoginSuggestions)

    $refreshMilvusLoginSuggestions = {
        try {
            if ([string]::IsNullOrWhiteSpace($txtNome.Text)) { return }
            $suggestions = Get-LoginSuggestionsFromFullName -FullName $txtNome.Text.Trim()
            $lstLoginSuggestions.Items.Clear()
            foreach ($s in $suggestions) {
                [void]$lstLoginSuggestions.Items.Add($s)
            }
        }
        catch {
            $lblLoginStatus.ForeColor = [System.Drawing.Color]::DarkOrange
            $lblLoginStatus.Text = $_.Exception.Message
        }
    }

    $lstLoginSuggestions.Add_SelectedIndexChanged({
            $sel = $lstLoginSuggestions.SelectedItem
            if ($null -eq $sel) { return }
            $txtLogin.Text = $sel.Login
            if ($sel.Available) {
                $lblLoginStatus.ForeColor = [System.Drawing.Color]::Green
                $lblLoginStatus.Text = $sel.Label
            }
            else {
                $lblLoginStatus.ForeColor = [System.Drawing.Color]::Red
                $lblLoginStatus.Text = $sel.Label
            }
        })

    & $refreshMilvusLoginSuggestions

    $btnCheckLogin.Add_Click({
            try {
                $check = Test-ADSamAccountNameExists -SamAccountName $txtLogin.Text.Trim()
                if ($check.Exists) {
                    $lblLoginStatus.ForeColor = [System.Drawing.Color]::Red
                    $lblLoginStatus.Text = "JÁ EXISTE: $($check.DisplayName) (habilitado: $($check.Enabled))"
                }
                else {
                    $lblLoginStatus.ForeColor = [System.Drawing.Color]::Green
                    $lblLoginStatus.Text = 'Login DISPONÍVEL no AD'
                }
            }
            catch {
                $lblLoginStatus.ForeColor = [System.Drawing.Color]::DarkOrange
                $lblLoginStatus.Text = "Erro AD: $($_.Exception.Message)"
            }
        })

    $y += 82
    Add-FieldLabel 'Senha:' $y
    $txtSenha = New-Object System.Windows.Forms.TextBox
    $txtSenha.Location = New-Object System.Drawing.Point 140, ($y - 3)
    $txtSenha.Size = New-Object System.Drawing.Size 200, 24
    $txtSenha.Text = $Request.Senha
    $form.Controls.Add($txtSenha)

    $btnSuggestPwd = New-Object System.Windows.Forms.Button
    $btnSuggestPwd.Text = 'Sugerir senha'
    $btnSuggestPwd.Location = New-Object System.Drawing.Point 350, ($y - 5)
    $btnSuggestPwd.Size = New-Object System.Drawing.Size 110, 28
    $settingsPath = Join-Path $ProjectRoot 'config\Settings.psd1'
    $btnSuggestPwd.Add_Click({
            try {
                $suffix = Get-PasswordSuffixFromSettings -SettingsPath $settingsPath
                $txtSenha.Text = Get-SuggestedPasswordFromFullName -FullName $txtNome.Text -PasswordSuffix $suffix
            }
            catch {
                [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Erro', 'OK', 'Error') | Out-Null
            }
        })
    $form.Controls.Add($btnSuggestPwd)

    $y += 40
    Add-FieldLabel 'Grupo (Membro de):' $y
    $cmbGrupo = New-Object System.Windows.Forms.ComboBox
    $cmbGrupo.Location = New-Object System.Drawing.Point 140, ($y - 3)
    $cmbGrupo.Size = New-Object System.Drawing.Size 500, 24
    $cmbGrupo.DropDownStyle = 'DropDownList'
    [void]$cmbGrupo.Items.AddRange(@($AvailableGroups))
    if ($Request.Grupos -and $cmbGrupo.Items -contains $Request.Grupos) {
        $cmbGrupo.SelectedItem = $Request.Grupos
    }
    elseif ($cmbGrupo.Items.Count -gt 0) {
        $cmbGrupo.SelectedIndex = 0
    }
    $form.Controls.Add($cmbGrupo)

    if ($ExistingUserWarning) {
        $y += 45
        $lblWarn = New-Object System.Windows.Forms.Label
        $lblWarn.Location = New-Object System.Drawing.Point 15, $y
        $lblWarn.Size = New-Object System.Drawing.Size 630, 80
        $lblWarn.ForeColor = [System.Drawing.Color]::DarkRed
        $lblWarn.Text = "ATENÇÃO:`n$ExistingUserWarning"
        $form.Controls.Add($lblWarn)
        $y += 75
    }

    $btnDryRun = New-Object System.Windows.Forms.Button
    $btnDryRun.Text = 'Simular (DryRun)'
    $btnDryRun.Location = New-Object System.Drawing.Point 15, 600
    $btnDryRun.Size = New-Object System.Drawing.Size 130, 36
    $btnDryRun.Add_Click({ $form.Tag = 'DryRun'; $form.Close() })
    $form.Controls.Add($btnDryRun)

    $btnApprove = New-Object System.Windows.Forms.Button
    $btnApprove.Text = 'Aprovar e Criar'
    $btnApprove.Location = New-Object System.Drawing.Point 155, 600
    $btnApprove.Size = New-Object System.Drawing.Size 130, 36
    $btnApprove.Add_Click({
            try {
                $nameCheck = Test-ADUserExistsByFullName -FullName $txtNome.Text.Trim()
                if ($nameCheck.Exists) {
                    $warn = Format-ADFullNameDuplicateWarning -Matches $nameCheck.Matches
                    $confirm = [System.Windows.Forms.MessageBox]::Show(
                        "$warn`n`nAprovar e CRIAR um novo usuario mesmo assim?",
                        'Nome ja existe no AD',
                        'YesNo',
                        'Warning'
                    )
                    if ($confirm -ne 'Yes') { return }
                }
            }
            catch { }

            $form.Tag = 'Approve'
            $form.Close()
        })
    $form.Controls.Add($btnApprove)

    $btnReject = New-Object System.Windows.Forms.Button
    $btnReject.Text = 'Rejeitar'
    $btnReject.Location = New-Object System.Drawing.Point 295, 600
    $btnReject.Size = New-Object System.Drawing.Size 100, 36
    $btnReject.Add_Click({ $form.Tag = 'Reject'; $form.Close() })
    $form.Controls.Add($btnReject)

    $btnLater = New-Object System.Windows.Forms.Button
    $btnLater.Text = 'Decidir depois'
    $btnLater.Location = New-Object System.Drawing.Point 405, 600
    $btnLater.Size = New-Object System.Drawing.Size 120, 36
    $btnLater.Add_Click({ $form.Tag = 'Later'; $form.Close() })
    $form.Controls.Add($btnLater)

    [void]$form.ShowDialog()

    $decision = if ($form.Tag) { [string]$form.Tag } else { 'Later' }

    $parsedName = Get-ParsedPersonNameFromFullName -FullName $txtNome.Text.Trim()
    $editedRequest = [pscustomobject]@{
        NomeCompleto   = $txtNome.Text.Trim()
        PrimeiroNome   = $parsedName.PrimeiroNome
        Sobrenome      = $parsedName.Sobrenome
        SamAccountName = $txtLogin.Text.Trim().ToLower()
        Senha          = $txtSenha.Text.Trim()
        Grupos         = [string]$cmbGrupo.SelectedItem
        PermissaoRh    = $Request.PermissaoRh
        Assunto        = $Request.Assunto
        Descricao      = $Request.Descricao
        TicketId       = $Request.TicketId
    }

    return @{
        Decision = $decision
        Request  = $editedRequest
    }
}
