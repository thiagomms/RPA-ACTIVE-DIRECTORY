<#
.SYNOPSIS
    Portal grafico de Gerenciamento de Acessos (conta admin com privilegios no AD).

.EXAMPLE
    .\Show-AccessManagementPortal.ps1
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$ScriptRootPath = $PSScriptRoot

$requiredScripts = @(
    'ADUserHelper.ps1'
    'Write-AccessAuditLog.ps1'
    'Write-AccessRequestQueue.ps1'
    'PortalAuth.ps1'
)
foreach ($scriptName in $requiredScripts) {
    $scriptPath = Join-Path $ScriptRootPath $scriptName
    if (-not (Test-Path -LiteralPath $scriptPath)) {
        [System.Windows.Forms.MessageBox]::Show(
            @"
Arquivo obrigatorio ausente:
$scriptPath

Execute Publish-PortalParaShare.ps1 na sua maquina
ou copie todos os scripts do projeto para o G:.
"@,
            'Gerenciamento de Acessos',
            'OK',
            'Error'
        ) | Out-Null
        return
    }
}

. (Join-Path $ScriptRootPath 'ADUserHelper.ps1')
. (Join-Path $ScriptRootPath 'Write-AccessAuditLog.ps1')
. (Join-Path $ScriptRootPath 'Write-AccessRequestQueue.ps1')
. (Join-Path $ScriptRootPath 'PortalAuth.ps1')

function Initialize-PortalConsoleUiType {
    <#
    .SYNOPSIS
        Carrega helpers Win32 para ocultar console e trazer portal para frente.
    #>
    if (-not ('PortalConsoleUi' -as [type])) {
        Add-Type @'
using System;
using System.Runtime.InteropServices;
public class PortalConsoleUi {
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool FlashWindow(IntPtr hWnd, bool bInvert);
    [DllImport("user32.dll")] public static extern bool AllowSetForegroundWindow(uint dwProcessId);
}
'@
    }
}

function Hide-PortalConsoleWindow {
    <#
    .SYNOPSIS
        Oculta completamente a janela do console PowerShell (tela azul).
    #>
    Initialize-PortalConsoleUiType

    $handle = [PortalConsoleUi]::GetConsoleWindow()
    if ($handle -ne [IntPtr]::Zero) {
        [void][PortalConsoleUi]::ShowWindow($handle, 0)
    }
}

Hide-PortalConsoleWindow

$ProjectRoot = Resolve-PortalProjectRoot -ScriptRootPath $ScriptRootPath

$settingsPath = Join-Path $ProjectRoot 'config\Settings.psd1'
$provisionScript = Join-Path $ScriptRootPath 'New-ADUsersFromCsv.ps1'
try {
    $logFolder = Get-SharedLogFolderPath -ProjectRoot $ProjectRoot
}
catch {
    $logFolder = Join-Path $ProjectRoot 'logs'
}

try {
    $null = Show-PortalAuthenticationGate -ProjectRoot $ProjectRoot -ScriptRootPath $ScriptRootPath
}
catch {
    [System.Windows.Forms.MessageBox]::Show(
        "Nao foi possivel autenticar no Active Directory:`n`n$($_.Exception.Message)",
        'Gerenciamento de Acessos',
        'OK',
        'Error'
    ) | Out-Null
    return
}

$script:PortalAuditContaAd = Get-PortalAdSamAccountName
Write-PortalSessionLog -ProjectRoot $ProjectRoot -Level 'INFO' `
    -Message 'Portal de acessos aberto' -ContaAd $script:PortalAuditContaAd

function Test-PortalIsTiSupportMode {
    <#
    .SYNOPSIS
        Indica se o portal esta rodando a partir do SUPORTE (TI) e nao do Operacional.
        No SUPORTE a exclusao no AD fica habilitada; no Operacional so solicita.
    #>
    $root = [string]$ProjectRoot
    if ($root -match '(?i)[\\/]SUPORTE[\\/]') { return $true }
    if ($root -match '(?i)[\\/]OPERACIONAL[\\/]') { return $false }

    # Desktop / desenvolvimento: trata como TI (exclusao habilitada).
    if ($root -match '(?i)RPA-ACTIVE-DIRECTORY') { return $true }
    return $false
}

$script:PortalIsTiMode = Test-PortalIsTiSupportMode

function Show-InfoMessage {
    <#
    .SYNOPSIS
        Exibe caixa de dialogo informativa (icone Information).
    #>
    param([string]$Text, [string]$Title = 'Gerenciamento de Acessos')
    [System.Windows.Forms.MessageBox]::Show($Text, $Title, 'OK', 'Information') | Out-Null
}

function Show-WarningMessage {
    <#
    .SYNOPSIS
        Exibe caixa de dialogo de alerta (icone Warning), usada para permissoes privilegiadas.
    #>
    param([string]$Text, [string]$Title = 'Atencao')
    [System.Windows.Forms.MessageBox]::Show($Text, $Title, 'OK', 'Warning') | Out-Null
}

function Show-ErrorMessage {
    <#
    .SYNOPSIS
        Exibe caixa de dialogo de erro (icone Error).
    #>
    param([string]$Text)
    [System.Windows.Forms.MessageBox]::Show($Text, 'Erro', 'OK', 'Error') | Out-Null
}

function Show-PortalMainWindow {
    <#
    .SYNOPSIS
        Abre o portal em tamanho normal, traz para frente e pisca na barra de tarefas.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [System.Windows.Forms.Form]$Form
    )

    Initialize-PortalConsoleUiType

    if ($Form.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized) {
        $Form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
    }

    $Form.ShowInTaskbar = $true
    $Form.TopMost = $true
    $Form.Activate()
    $Form.BringToFront()

    if ($Form.Handle -ne [IntPtr]::Zero) {
        [void][PortalConsoleUi]::AllowSetForegroundWindow([uint32]::MaxValue)
        [void][PortalConsoleUi]::ShowWindow($Form.Handle, 9)
        [void][PortalConsoleUi]::SetForegroundWindow($Form.Handle)

        for ($flash = 0; $flash -lt 3; $flash++) {
            [void][PortalConsoleUi]::FlashWindow($Form.Handle, $true)
            Start-Sleep -Milliseconds 250
        }
    }

    $Form.TopMost = $false
    [void]$Form.Focus()
}

function Invoke-PortalCreateUser {
    <#
    .SYNOPSIS
        Fluxo manual: criar usuario com verificacao AD, senha sugerida e grupo SG.ARGUS.
    #>
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Criar Usuario'
    $form.Width = 560
    $form.Height = 700
    $form.StartPosition = 'CenterScreen'

    $groups = @()
    try {
        $groups = @(Get-ADArgusSecurityGroups | Where-Object { $_ -ne 'SG.ARGUS.ADMIN' })
    }
    catch {
        Show-ErrorMessage $_.Exception.Message
        return
    }

    $script:loginEditedManually = $false
    $script:fullNameDuplicateWarning = ''

    $y = 20
    $lbl = New-Object System.Windows.Forms.Label; $lbl.Text = 'Nome completo:'; $lbl.Location = New-Object Drawing.Point 15, $y; $lbl.Width = 120; $form.Controls.Add($lbl)
    $txtNome = New-Object Windows.Forms.TextBox; $txtNome.Location = New-Object Drawing.Point 140, ($y - 3); $txtNome.Width = 380; $form.Controls.Add($txtNome)

    $y += 38
    $lblSug = New-Object Windows.Forms.Label; $lblSug.Text = 'Sugestoes de login:'; $lblSug.Location = New-Object Drawing.Point 15, $y; $lblSug.Width = 120; $lblSug.ForeColor = [Drawing.Color]::Gray; $form.Controls.Add($lblSug)
    $lstSuggestions = New-Object Windows.Forms.ListBox
    $lstSuggestions.Location = New-Object Drawing.Point 140, ($y - 3)
    $lstSuggestions.Size = New-Object Drawing.Size 380, 72
    $lstSuggestions.IntegralHeight = $false
    $lstSuggestions.DisplayMember = 'Label'
    $form.Controls.Add($lstSuggestions)

    $y += 82
    $lbl2 = New-Object Windows.Forms.Label; $lbl2.Text = 'Login:'; $lbl2.Location = New-Object Drawing.Point 15, $y; $form.Controls.Add($lbl2)
    $txtLogin = New-Object Windows.Forms.TextBox; $txtLogin.Location = New-Object Drawing.Point 140, ($y - 3); $txtLogin.Width = 380; $form.Controls.Add($txtLogin)

    # Verifica no AD automaticamente quando o usuario digita ou altera o login manualmente.
    $verifyLoginAvailability = {
        $login = $txtLogin.Text.Trim()
        if ([string]::IsNullOrWhiteSpace($login)) {
            $lblStatus.Text = ''
            return
        }

        try {
            $check = Test-ADSamAccountNameExists -SamAccountName $login
            if ($check.Exists) {
                $lblStatus.ForeColor = [Drawing.Color]::Red
                $lblStatus.Text = "Login ocupado: $login ($($check.DisplayName))"
            }
            else {
                $lblStatus.ForeColor = [Drawing.Color]::Green
                $lblStatus.Text = "Login disponivel: $login"
            }
        }
        catch {
            $lblStatus.ForeColor = [Drawing.Color]::DarkOrange
            $lblStatus.Text = $_.Exception.Message
        }
    }

    $timerLogin = New-Object Windows.Forms.Timer
    $timerLogin.Interval = 400
    $timerLogin.Add_Tick({
            $timerLogin.Stop()
            & $verifyLoginAvailability
        })

    $txtLogin.Add_TextChanged({
            if ($txtLogin.Focused) {
                $script:loginEditedManually = $true
                $timerLogin.Stop()
                if ($txtLogin.Text.Trim()) { $timerLogin.Start() }
                else { $lblStatus.Text = '' }
            }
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
            $script:loginEditedManually = $true
            & $verifyLoginAvailability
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

    # Area abaixo do combo de pasta: exibe caminho da OU ou mensagem de erro com espaco para varias linhas.
    $lblPastaPath = New-Object Windows.Forms.Label
    $lblPastaPath.Location = New-Object Drawing.Point 140, ($y + 26)
    $lblPastaPath.Size = New-Object Drawing.Size 380, 56
    $lblPastaPath.Font = New-Object Drawing.Font('Segoe UI', 8.5)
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
            $lblPastaPath.ForeColor = [Drawing.Color]::Gray
            $lblPastaPath.Text = "_Usuarios\Argus\$pastaAtual"
            $lblPastaPath.Tag = $ouDn
        }
        catch {
            $lblPastaPath.ForeColor = [Drawing.Color]::DarkOrange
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

    $defaultChangeAtLogon = $false
    $defaultPasswordNeverExpires = $true
    if (Test-Path -LiteralPath $settingsPath) {
        $cfgCreate = Import-PowerShellDataFile -Path $settingsPath
        if ($null -ne $cfgCreate.ChangePasswordAtLogon) {
            $defaultChangeAtLogon = [bool]$cfgCreate.ChangePasswordAtLogon
        }
        if ($null -ne $cfgCreate.PasswordNeverExpires) {
            $defaultPasswordNeverExpires = [bool]$cfgCreate.PasswordNeverExpires
        }
    }

    $y += 88
    $chkChangeAtLogon = New-Object System.Windows.Forms.CheckBox
    $chkChangeAtLogon.Text = 'Usuario deve alterar a senha no proximo logon'
    $chkChangeAtLogon.Location = New-Object System.Drawing.Point 15, $y
    $chkChangeAtLogon.Size = New-Object System.Drawing.Size 510, 24
    $chkChangeAtLogon.Checked = $defaultChangeAtLogon
    $form.Controls.Add($chkChangeAtLogon)

    $y += 28
    $chkPasswordNeverExpires = New-Object System.Windows.Forms.CheckBox
    $chkPasswordNeverExpires.Text = 'Senha nunca expira'
    $chkPasswordNeverExpires.Location = New-Object System.Drawing.Point 15, $y
    $chkPasswordNeverExpires.Size = New-Object System.Drawing.Size 510, 24
    $chkPasswordNeverExpires.Checked = $defaultPasswordNeverExpires
    $form.Controls.Add($chkPasswordNeverExpires)

    $script:syncingCreatePasswordFlags = $false

    $onCreatePasswordNeverExpiresChanged = {
        if ($script:syncingCreatePasswordFlags) { return }
        if ($chkPasswordNeverExpires.Checked) {
            $script:syncingCreatePasswordFlags = $true
            try { $chkChangeAtLogon.Checked = $false }
            finally { $script:syncingCreatePasswordFlags = $false }
        }
    }

    $onCreateChangeAtLogonChanged = {
        if ($script:syncingCreatePasswordFlags) { return }
        if ($chkChangeAtLogon.Checked) {
            $script:syncingCreatePasswordFlags = $true
            try { $chkPasswordNeverExpires.Checked = $false }
            finally { $script:syncingCreatePasswordFlags = $false }
        }
    }

    $chkPasswordNeverExpires.Add_CheckedChanged($onCreatePasswordNeverExpiresChanged)
    $chkChangeAtLogon.Add_CheckedChanged($onCreateChangeAtLogonChanged)

    if ($chkPasswordNeverExpires.Checked -and $chkChangeAtLogon.Checked) {
        $chkChangeAtLogon.Checked = $false
    }

    $btnY = $y + 42
    $btnCreate = New-Object Windows.Forms.Button; $btnCreate.Text = 'Aprovar e Criar'; $btnCreate.Location = New-Object Drawing.Point 140, $btnY; $btnCreate.Width = 140; $form.Controls.Add($btnCreate)
    $btnCancel = New-Object Windows.Forms.Button; $btnCancel.Text = 'Cancelar'; $btnCancel.Location = New-Object Drawing.Point 290, $btnY; $btnCancel.Width = 100; $btnCancel.Add_Click({ $form.Close() }); $form.Controls.Add($btnCancel)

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
                $csv = Join-Path (Get-PortalProjectDataFolder -ProjectRoot $ProjectRoot) 'portal-create.csv'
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
                $loginCriado = $txtLogin.Text.Trim()
                if ((Get-ScriptExitCode) -ne 0) {
                    $detail = Get-LastProvisionErrorForUser -ProjectRoot $ProjectRoot -SamAccountName $loginCriado
                    if ($detail) {
                        throw "Falha ao criar usuario no AD:`n$detail"
                    }
                    throw 'Falha no provisionamento AD. Verifique permissao da conta em PortalAdmin.psd1 na OU selecionada.'
                }

                Set-ADUserPasswordPolicyFlags -SamAccountName $loginCriado `
                    -ChangePasswordAtLogon $chkChangeAtLogon.Checked `
                    -PasswordNeverExpires $chkPasswordNeverExpires.Checked

                $obsFlags = @()
                if ($chkChangeAtLogon.Checked) { $obsFlags += 'Troca obrigatoria no proximo logon' }
                if ($chkPasswordNeverExpires.Checked) { $obsFlags += 'Senha nunca expira' }
                $obsHistorico = ("OU: {0} | Pasta: {1}" -f $targetOU, $pastaSelecionada)
                if (@($obsFlags).Count -gt 0) {
                    $obsHistorico += ' | ' + ($obsFlags -join ' | ')
                }

                try {
                    Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Criar Usuario' -Resultado 'Sucesso' `
                        -Nome $txtNome.Text -Login $txtLogin.Text -SenhaRegistrada $txtSenha.Text `
                        -GruposAdicionados @([string]$cmb.SelectedItem)
                }
                catch {
                    # Auditoria em SUPORTE\logs e opcional; usuario ja foi criado.
                }

                $histOk = Register-PortalOperationInHistoryExcel -ProjectRoot $ProjectRoot `
                    -TipoSolicitacao 'Criar usuario (Portal TI)' `
                    -NomeCompleto $txtNome.Text.Trim() `
                    -Login $txtLogin.Text.Trim() `
                    -Grupo $grupoSelecionado `
                    -SenhaSolicitada $txtSenha.Text.Trim() `
                    -Observacao $obsHistorico `
                    -AvisoDuplicata $script:fullNameDuplicateWarning `
                    -Status 'Processado' `
                    -Detalhes @{
                        OU                  = $targetOU
                        PastaOU             = $pastaSelecionada
                        ArquivoCsvLocal     = $csv
                        SenhaNuncaExpira    = [bool]$chkPasswordNeverExpires.Checked
                        TrocarSenhaNoLogon  = [bool]$chkChangeAtLogon.Checked
                    }

                $result = Format-AccessOperationResult -Status 'Sucesso' -Nome $txtNome.Text -Login $txtLogin.Text `
                    -Senha $txtSenha.Text -SamAccountName $txtLogin.Text.Trim() `
                    -Permissoes @($grupoSelecionado)
                if (-not $histOk) {
                    $result += "`n`nAVISO: Historico CSV nao atualizado. Feche o arquivo no Excel e verifique:`nG:\BRASILIA\OPERACIONAL\ARGUS\historico\solicitacoes-historico.csv"
                }
                Show-InfoMessage $result
                $form.Close()
            }
            catch {
                try {
                    Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Criar Usuario' -Resultado 'Erro' `
                        -Nome $txtNome.Text -Login $txtLogin.Text -Observacao $_.Exception.Message
                }
                catch {
                    # Ignora falha de log na auditoria.
                }

                $msg = $_.Exception.Message
                if ($msg -match 'Acesso negado|Access is denied') {
                    $msg = @"
Acesso negado ao criar usuario.

Possiveis causas:
  1) Conta em PortalAdmin.psd1 sem permissao para criar na OU selecionada
  2) Sem gravacao em G:\BRASILIA\SUPORTE\RPA-AD\logs (TI deve liberar)
  3) Grupo SG.ARGUS sem permissao de escrita no AD

Detalhe: $($_.Exception.Message)
"@
                }
                Show-ErrorMessage $msg
            }
        })

    [void]$form.ShowDialog()
}

function Invoke-PortalResetPassword {
    <#
    .SYNOPSIS
        Fluxo manual: trocar senha de usuario existente no AD.
    .DESCRIPTION
        Permite redefinir senha, habilitar conta desabilitada, desbloquear e
        configurar troca no proximo logon / senha nunca expira.
    #>
    $defaultChangeAtLogon = $false
    $defaultPasswordNeverExpires = $true
    if (Test-Path -LiteralPath $settingsPath) {
        $cfg = Import-PowerShellDataFile -Path $settingsPath
        if ($null -ne $cfg.ChangePasswordAtLogon) {
            $defaultChangeAtLogon = [bool]$cfg.ChangePasswordAtLogon
        }
        if ($null -ne $cfg.PasswordNeverExpires) {
            $defaultPasswordNeverExpires = [bool]$cfg.PasswordNeverExpires
        }
    }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Trocar Senha'
    $form.Width = 520
    $form.Height = 540
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false

    $state = @{
        Verified    = $false
        Login       = ''
        DisplayName = ''
        LockedOut   = $false
        Enabled     = $true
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
    $lblInfo.Size = New-Object System.Drawing.Size 485, 88
    $lblInfo.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $lblInfo.ForeColor = [System.Drawing.Color]::Gray
    $form.Controls.Add($lblInfo)

    $lblSenha = New-Object System.Windows.Forms.Label
    $lblSenha.Text = 'Nova senha:'
    $lblSenha.Location = New-Object System.Drawing.Point 15, 148
    $lblSenha.Size = New-Object System.Drawing.Size 110, 22
    $form.Controls.Add($lblSenha)

    $txtSenha = New-Object System.Windows.Forms.TextBox
    $txtSenha.Location = New-Object System.Drawing.Point 130, 145
    $txtSenha.Size = New-Object System.Drawing.Size 370, 24
    $txtSenha.Enabled = $false
    $form.Controls.Add($txtSenha)

    $lblPwdReq = New-Object System.Windows.Forms.Label
    $lblPwdReq.Text = 'Deve conter caracteres especiais, letras, numeros, maiusculas e minusculas'
    $lblPwdReq.Location = New-Object System.Drawing.Point 130, 172
    $lblPwdReq.Size = New-Object System.Drawing.Size 370, 34
    $lblPwdReq.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
    $lblPwdReq.ForeColor = [System.Drawing.Color]::Gray
    $form.Controls.Add($lblPwdReq)

    $chkUnlock = New-Object System.Windows.Forms.CheckBox
    $chkUnlock.Text = 'Desbloquear a conta do usuario'
    $chkUnlock.Location = New-Object System.Drawing.Point 15, 212
    $chkUnlock.Size = New-Object System.Drawing.Size 480, 24
    $chkUnlock.Checked = $true
    $chkUnlock.Enabled = $false
    $form.Controls.Add($chkUnlock)

    # Equivalente a desmarcar "Conta desabilitada" nas propriedades da conta no AD.
    $chkEnable = New-Object System.Windows.Forms.CheckBox
    $chkEnable.Text = 'Habilitar a conta do usuario'
    $chkEnable.Location = New-Object System.Drawing.Point 15, 242
    $chkEnable.Size = New-Object System.Drawing.Size 480, 24
    $chkEnable.Checked = $false
    $chkEnable.Enabled = $false
    $form.Controls.Add($chkEnable)

    $chkChangeAtLogon = New-Object System.Windows.Forms.CheckBox
    $chkChangeAtLogon.Text = 'O usuario deve alterar a senha no proximo logon'
    $chkChangeAtLogon.Location = New-Object System.Drawing.Point 15, 272
    $chkChangeAtLogon.Size = New-Object System.Drawing.Size 480, 24
    $chkChangeAtLogon.Checked = $defaultChangeAtLogon
    $chkChangeAtLogon.Enabled = $false
    $form.Controls.Add($chkChangeAtLogon)

    $chkPasswordNeverExpires = New-Object System.Windows.Forms.CheckBox
    $chkPasswordNeverExpires.Text = 'Senha nunca expira'
    $chkPasswordNeverExpires.Location = New-Object System.Drawing.Point 15, 302
    $chkPasswordNeverExpires.Size = New-Object System.Drawing.Size 480, 24
    $chkPasswordNeverExpires.Checked = $defaultPasswordNeverExpires
    $chkPasswordNeverExpires.Enabled = $false
    $form.Controls.Add($chkPasswordNeverExpires)

    $script:syncingResetPasswordFlags = $false

    $onResetPasswordNeverExpiresChanged = {
        if ($script:syncingResetPasswordFlags) { return }
        if (-not $chkPasswordNeverExpires.Enabled) { return }
        if ($chkPasswordNeverExpires.Checked) {
            $script:syncingResetPasswordFlags = $true
            try { $chkChangeAtLogon.Checked = $false }
            finally { $script:syncingResetPasswordFlags = $false }
        }
    }

    $onResetChangeAtLogonChanged = {
        if ($script:syncingResetPasswordFlags) { return }
        if (-not $chkChangeAtLogon.Enabled) { return }
        if ($chkChangeAtLogon.Checked) {
            $script:syncingResetPasswordFlags = $true
            try { $chkPasswordNeverExpires.Checked = $false }
            finally { $script:syncingResetPasswordFlags = $false }
        }
    }

    $chkPasswordNeverExpires.Add_CheckedChanged($onResetPasswordNeverExpiresChanged)
    $chkChangeAtLogon.Add_CheckedChanged($onResetChangeAtLogonChanged)

    $btnApply = New-Object System.Windows.Forms.Button
    $btnApply.Text = 'Aplicar'
    $btnApply.Location = New-Object System.Drawing.Point 15, 348
    $btnApply.Size = New-Object System.Drawing.Size 120, 34
    $btnApply.Enabled = $false
    $form.Controls.Add($btnApply)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = 'Cancelar'
    $btnCancel.Location = New-Object System.Drawing.Point 145, 348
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
                $state.Enabled = [bool]$details.Enabled

                $lockStatus = if ($details.LockedOut) { 'Bloqueado' } else { 'Desbloqueado' }
                $accountStatus = if ($details.Enabled) { 'Habilitado' } else { 'Desabilitado' }

                $lblInfo.ForeColor = [System.Drawing.Color]::Black
                $lblInfo.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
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
                $chkUnlock.Checked = $true
                # Se a conta estiver desabilitada, sugere habilitar ao trocar a senha.
                $chkEnable.Enabled = $true
                $chkEnable.Checked = -not [bool]$details.Enabled
                $chkChangeAtLogon.Enabled = $true
                $chkPasswordNeverExpires.Enabled = $true
                if ($chkPasswordNeverExpires.Checked -and $chkChangeAtLogon.Checked) {
                    $chkChangeAtLogon.Checked = $false
                }
                $btnApply.Enabled = $true
            }
            catch {
                $state.Verified = $false
                $lblInfo.ForeColor = [System.Drawing.Color]::Red
                $lblInfo.Text = $_.Exception.Message
                $txtSenha.Enabled = $false
                $chkUnlock.Enabled = $false
                $chkEnable.Enabled = $false
                $chkChangeAtLogon.Enabled = $false
                $chkPasswordNeverExpires.Enabled = $false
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
                    -UnlockAccount $chkUnlock.Checked `
                    -EnableAccount $chkEnable.Checked `
                    -PasswordNeverExpires $chkPasswordNeverExpires.Checked

                $observacao = @()
                if ($chkEnable.Checked) { $observacao += 'Conta habilitada' }
                if ($chkUnlock.Checked) { $observacao += 'Conta desbloqueada' }
                if ($chkChangeAtLogon.Checked) { $observacao += 'Troca obrigatoria no proximo logon' }
                if ($chkPasswordNeverExpires.Checked) { $observacao += 'Senha nunca expira' }

                Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Trocar Senha' -Resultado 'Sucesso' `
                    -Login $state.Login -Nome $state.DisplayName -SenhaRegistrada $senha `
                    -Observacao ($(if ($observacao) { $observacao -join '; ' } else { '' }))

                $histOk = Register-PortalOperationInHistoryExcel -ProjectRoot $ProjectRoot `
                    -TipoSolicitacao 'Trocar senha (Portal TI)' `
                    -NomeCompleto $state.DisplayName `
                    -Login $state.Login `
                    -SenhaSolicitada $senha `
                    -Observacao ($(if ($observacao) { $observacao -join ' | ' } else { 'Senha redefinida' })) `
                    -Status 'Processado' `
                    -Detalhes @{
                        HabilitarConta            = [bool]$chkEnable.Checked
                        DesbloquearConta          = [bool]$chkUnlock.Checked
                        TrocarSenhaNoProximoLogon = [bool]$chkChangeAtLogon.Checked
                        SenhaNuncaExpira          = [bool]$chkPasswordNeverExpires.Checked
                    }

                $resultMsg = Format-AccessOperationResult -Status 'Sucesso' -Login $state.Login `
                        -Senha $senha -Nome $state.DisplayName -SamAccountName $state.Login
                if (-not $histOk) {
                    $resultMsg += "`n`nAVISO: Historico CSV nao atualizado em G:\BRASILIA\OPERACIONAL\ARGUS\historico\solicitacoes-historico.csv"
                }
                Show-InfoMessage $resultMsg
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
        Adicionar ou remover permissao SG.ARGUS via dropdown.
        Inclui SG.ARGUS.ADMIN (com alerta ao selecionar); demais telas nao listam ADMIN.
    #>
    $allGroups = @()
    try {
        # -IncludeAdmin: unica tela do portal que pode alocar SG.ARGUS.ADMIN.
        $allGroups = Get-ADArgusSecurityGroups -IncludeAdmin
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
    $form.Text = 'Gerenciar Permissao'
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
    $grpInfo = New-Object System.Windows.Forms.GroupBox
    $grpInfo.Text = 'Dados do usuario'
    $grpInfo.Location = New-Object System.Drawing.Point 15, $y
    $grpInfo.Size = New-Object System.Drawing.Size 495, 158
    $form.Controls.Add($grpInfo)

    $lblUserInfo = New-Object System.Windows.Forms.Label
    $lblUserInfo.Text = 'Informe o login e clique em Buscar no AD.'
    $lblUserInfo.Location = New-Object System.Drawing.Point 12, 22
    $lblUserInfo.Size = New-Object System.Drawing.Size 468, 36
    $lblUserInfo.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $lblUserInfo.ForeColor = [System.Drawing.Color]::Gray
    $grpInfo.Controls.Add($lblUserInfo)

    $lblGroupsTitle = New-Object System.Windows.Forms.Label
    $lblGroupsTitle.Text = 'Grupos atuais (SG.ARGUS):'
    $lblGroupsTitle.Location = New-Object System.Drawing.Point 12, 58
    $lblGroupsTitle.Size = New-Object System.Drawing.Size 468, 18
    $lblGroupsTitle.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $lblGroupsTitle.ForeColor = [System.Drawing.Color]::DimGray
    $lblGroupsTitle.Visible = $false
    $grpInfo.Controls.Add($lblGroupsTitle)

    $lstGroups = New-Object System.Windows.Forms.ListBox
    $lstGroups.Location = New-Object System.Drawing.Point 12, 76
    $lstGroups.Size = New-Object System.Drawing.Size 468, 56
    $lstGroups.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)
    $lstGroups.IntegralHeight = $false
    $lstGroups.BorderStyle = 'FixedSingle'
    $lstGroups.Visible = $false
    $grpInfo.Controls.Add($lstGroups)

    $lblPanelHint = New-Object System.Windows.Forms.Label
    $lblPanelHint.Text = ''
    $lblPanelHint.Location = New-Object System.Drawing.Point 12, 134
    $lblPanelHint.Size = New-Object System.Drawing.Size 468, 18
    $lblPanelHint.Font = New-Object System.Drawing.Font('Segoe UI', 8.5, [System.Drawing.FontStyle]::Italic)
    $lblPanelHint.ForeColor = [System.Drawing.Color]::DarkOrange
    $grpInfo.Controls.Add($lblPanelHint)

    $script:panelHintMessage = ''
    $script:panelErrorMessage = ''

    $updateUserInfoPanel = {
        if (-not $state.Verified) {
            $lblGroupsTitle.Visible = $false
            $lstGroups.Visible = $false
            if ($script:panelErrorMessage) {
                $lblUserInfo.ForeColor = [System.Drawing.Color]::Red
                $lblUserInfo.Font = New-Object System.Drawing.Font('Segoe UI', 10)
                $lblUserInfo.Text = $script:panelErrorMessage
            }
            else {
                $lblUserInfo.ForeColor = [System.Drawing.Color]::Gray
                $lblUserInfo.Font = New-Object System.Drawing.Font('Segoe UI', 10)
                $lblUserInfo.Text = 'Informe o login e clique em Buscar no AD.'
            }
            $lstGroups.Items.Clear()
            $lblPanelHint.Text = ''
            return
        }

        $lblGroupsTitle.Visible = $true
        $lstGroups.Visible = $true
        $lblUserInfo.ForeColor = [System.Drawing.Color]::Black
        $lblUserInfo.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
        $lblUserInfo.Text = @(
            "Usuario: $($state.DisplayName)"
            "Login: $($state.Login)"
        ) -join [Environment]::NewLine

        $lstGroups.Items.Clear()
        $displayGroups = @(
            $state.CurrentGroups |
                Where-Object {
                    $_ -like 'SG.ARGUS*' -or
                    $_ -like 'SG.FS*' -or
                    $_ -like 'SG.BRASILIA*'
                } |
                Sort-Object
        )
        if (@($displayGroups).Count -eq 0) {
            [void]$lstGroups.Items.Add('(nenhuma permissao SG.ARGUS / SG.FS / SG.BRASILIA)')
        }
        else {
            foreach ($groupName in $displayGroups) {
                [void]$lstGroups.Items.Add($groupName)
            }
        }

        if ($script:panelHintMessage) {
            $lblPanelHint.Text = $script:panelHintMessage
        }
        else {
            $lblPanelHint.Text = ''
        }
    }

    $y += 168
    $lblGroup = New-Object System.Windows.Forms.Label
    $lblGroup.Text = 'Adicionar permissao:'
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

    # Evita disparar alerta de ADMIN ao preencher o combo programaticamente.
    $script:suppressAdminPermissionWarning = $false

    $refreshPermissionControls = {
        $cmbGroup.Items.Clear()
        $cmbGroup.Enabled = $false
        $btnApply.Enabled = $false

        if (-not $state.Verified) { return }

        if ($rbRemove.Checked) {
            $options = @($allGroups | Where-Object { $state.CurrentGroups -contains $_ })
            $lblGroup.Text = 'Remover permissao:'
        }
        else {
            $options = @($allGroups | Where-Object { $state.CurrentGroups -notcontains $_ })
            $lblGroup.Text = 'Adicionar permissao:'
        }

        if (@($options).Count -eq 0) {
            if ($rbRemove.Checked) {
                $script:panelHintMessage = '(Nenhuma permissao para remover.)'
            }
            else {
                $script:panelHintMessage = '(Usuario ja possui todas as permissoes listadas.)'
            }
            & $updateUserInfoPanel
            return
        }

        $script:panelHintMessage = ''
        & $updateUserInfoPanel

        $script:suppressAdminPermissionWarning = $true
        try {
            [void]$cmbGroup.Items.AddRange(@($options))
            # Prefere primeira opcao que nao seja ADMIN, para o alerta so aparecer na escolha manual.
            $defaultIndex = 0
            for ($i = 0; $i -lt $cmbGroup.Items.Count; $i++) {
                if ([string]$cmbGroup.Items[$i] -ne 'SG.ARGUS.ADMIN') {
                    $defaultIndex = $i
                    break
                }
            }
            $cmbGroup.SelectedIndex = $defaultIndex
            $cmbGroup.Enabled = $true
            $btnApply.Enabled = ($null -ne $cmbGroup.SelectedItem)
        }
        finally {
            $script:suppressAdminPermissionWarning = $false
        }

        # Unica opcao disponivel e ADMIN: alerta imediato (nao houve escolha manual).
        if (@($options).Count -eq 1 -and [string]$cmbGroup.SelectedItem -eq 'SG.ARGUS.ADMIN') {
            $msgUnico = @(
                'ATENCAO: SG.ARGUS.ADMIN e uma permissao privilegiada de administrador do Argus.'
                ''
                'Conceda apenas a usuarios autorizados pela TI.'
                'Este acesso eleva privilegios no sistema Argus.'
            ) -join [Environment]::NewLine
            if ($rbRemove.Checked) {
                $msgUnico = @(
                    'Voce selecionou SG.ARGUS.ADMIN para REMOVER.'
                    ''
                    'Esta e uma permissao privilegiada de administrador do Argus.'
                    'Confirme se a remocao esta autorizada.'
                ) -join [Environment]::NewLine
            }
            Show-WarningMessage $msgUnico
        }
    }

    $y += 36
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

    $rbAdd.Add_CheckedChanged({ if ($rbAdd.Checked) { & $refreshPermissionControls } })
    $rbRemove.Add_CheckedChanged({ if ($rbRemove.Checked) { & $refreshPermissionControls } })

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

                $script:panelErrorMessage = ''
                $script:panelHintMessage = ''
                & $updateUserInfoPanel
                & $refreshPermissionControls
            }
            catch {
                $state.Verified = $false
                $script:panelErrorMessage = $_.Exception.Message
                $script:panelHintMessage = ''
                & $updateUserInfoPanel
                $cmbGroup.Items.Clear()
                $cmbGroup.Enabled = $false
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

    $cmbGroup.Add_SelectedIndexChanged({
            $btnApply.Enabled = ($null -ne $cmbGroup.SelectedItem)

            # Alerta ao usuario selecionar SG.ARGUS.ADMIN (nao dispara no preenchimento automatico).
            if ($script:suppressAdminPermissionWarning) { return }
            $selectedGroup = [string]$cmbGroup.SelectedItem
            if ($selectedGroup -ne 'SG.ARGUS.ADMIN') { return }

            if ($rbRemove.Checked) {
                $msgRemover = @(
                    'Voce selecionou SG.ARGUS.ADMIN para REMOVER.'
                    ''
                    'Esta e uma permissao privilegiada de administrador do Argus.'
                    'Confirme se a remocao esta autorizada.'
                ) -join [Environment]::NewLine
                Show-WarningMessage $msgRemover
            }
            else {
                $msgAdicionar = @(
                    'ATENCAO: SG.ARGUS.ADMIN e uma permissao privilegiada de administrador do Argus.'
                    ''
                    'Conceda apenas a usuarios autorizados pela TI.'
                    'Este acesso eleva privilegios no sistema Argus.'
                ) -join [Environment]::NewLine
                Show-WarningMessage $msgAdicionar
            }
        })

    $btnApply.Add_Click({
            try {
                $histTipo = ''
                $histObs = ''
                $histGrupo = ''
                $histDetalhes = @{}

                if ($rbRemove.Checked) {
                    $groupName = [string]$cmbGroup.SelectedItem
                    if ([string]::IsNullOrWhiteSpace($groupName)) { return }

                    Remove-ADUserFromSecurityGroup -SamAccountName $state.Login -GroupName $groupName
                    Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Remover Permissao' -Resultado 'Sucesso' `
                        -Login $state.Login -GruposRemovidos @($groupName)
                    $histTipo = 'Remover permissao (Portal TI)'
                    $histObs = "Permissao removida: $groupName"
                    $histGrupo = $groupName
                    $histDetalhes = @{ GrupoRemovido = $groupName }
                }
                else {
                    $groupName = [string]$cmbGroup.SelectedItem
                    if ([string]::IsNullOrWhiteSpace($groupName)) { return }

                    Add-ADUserToSecurityGroup -SamAccountName $state.Login -GroupName $groupName
                    Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Adicionar Permissao' -Resultado 'Sucesso' `
                        -Login $state.Login -GruposAdicionados @($groupName)
                    $histTipo = 'Adicionar permissao (Portal TI)'
                    $histObs = "Permissao adicionada: $groupName"
                    $histGrupo = $groupName
                    $histDetalhes = @{ GrupoAdicionado = $groupName }
                }

                $updated = @(Get-ADUserGroupNames -SamAccountName $state.Login)
                $histDetalhes['GruposAtuais'] = @($updated)

                $null = Register-PortalOperationInHistoryExcel -ProjectRoot $ProjectRoot `
                    -TipoSolicitacao $histTipo `
                    -NomeCompleto $state.DisplayName `
                    -Login $state.Login `
                    -Grupo $histGrupo `
                    -Observacao $histObs `
                    -Status 'Processado' `
                    -Detalhes $histDetalhes

                Show-InfoMessage (Format-AccessOperationResult -Status 'Sucesso' -Login $state.Login -Nome $state.DisplayName -Permissoes $updated)
                $form.Close()
            }
            catch {
                Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Gerenciar Permissao' -Resultado 'Erro' `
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

        $upnText = if ($Details.UserPrincipalName) { $Details.UserPrincipalName } else { '(nao informado)' }
        $mailExtra = ''
        if ($Details.EmailAddress -and $Details.EmailAddress -ne $Details.UserPrincipalName) {
            $mailExtra = "E-mail (atributo mail): $($Details.EmailAddress)"
        }

        return @(
            '--- Dados do usuario ---'
            "Login: $($Details.SamAccountName)"
            "Nome: $($Details.DisplayName)"
            "Status: $status"
            "Bloqueio: $lockStatus"
            "E-mail/UPN: $upnText"
            $(if ($mailExtra) { $mailExtra } else { $null })
            "Departamento: $(if ($Details.Department) { $Details.Department } else { '(nao informado)' })"
            "Cargo (AD): $(if ($Details.Title) { $Details.Title } else { '(nao informado)' })"
            "OU: $($Details.OrganizationalUnit)"
            "Criado em: $created"
            "Ultimo logon: $lastLogon"
            ''
            'Permissoes:'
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
    $lblNome.Text = 'Nome:'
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
    $txtDetails.Text = 'Informe o login ou parte do nome e clique em Localizar no AD.'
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
                    throw 'Informe o login ou parte do nome do usuario.'
                }

                $matches = @(Search-ADUsersFromPortalCriteria -SamAccountName $login -FullName $nome)
                if (@($matches).Count -eq 0) {
                    $criteria = if ($login) { "login '$login'" } else { "nome semelhante a '$nome'" }
                    throw "Nenhum usuario encontrado com $criteria."
                }

                if (@($matches).Count -eq 1) {
                    if (-not $login) { $txtNome.Text = $matches[0].DisplayName }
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
                $txtDetails.ForeColor = [System.Drawing.Color]::Black
                $txtDetails.Text = @(
                    "Foram encontrados $(@($matches).Count) usuario(s) semelhante(s)."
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

function Invoke-PortalEditUser {
    <#
    .SYNOPSIS
        Edita usuario no AD em uma unica tela: nome, login/e-mail, senha, habilitar e desbloquear.
    .DESCRIPTION
        Permite alterar dados cadastrais, redefinir senha, habilitar conta desabilitada e desbloquear.
    #>
    $defaultChangeAtLogon = $false
    $defaultPasswordNeverExpires = $true
    $upnSuffix = ''
    if (Test-Path -LiteralPath $settingsPath) {
        $cfg = Import-PowerShellDataFile -Path $settingsPath
        if ($null -ne $cfg.ChangePasswordAtLogon) {
            $defaultChangeAtLogon = [bool]$cfg.ChangePasswordAtLogon
        }
        if ($null -ne $cfg.PasswordNeverExpires) {
            $defaultPasswordNeverExpires = [bool]$cfg.PasswordNeverExpires
        }
        if ($cfg.UPNSuffix) {
            $upnSuffix = [string]$cfg.UPNSuffix
        }
    }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Editar Usuario'
    $form.Width = 600
    $form.Height = 840
    $form.ClientSize = New-Object System.Drawing.Size(584, 795)
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false

    $state = @{
        Verified    = $false
        Login       = ''
        GivenName   = ''
        Surname     = ''
        DisplayName = ''
        LockedOut   = $false
        Enabled     = $true
    }

    $editFlags = @{
        LoginManuallyEdited   = $false
        DisplayManuallyEdited = $false
        SuppressLoginSync     = $false
        SuppressDisplaySync   = $false
    }

    $grpLocate = New-Object System.Windows.Forms.GroupBox
    $grpLocate.Text = 'Localizar usuario no AD'
    $grpLocate.Location = New-Object System.Drawing.Point 12, 10
    $grpLocate.Size = New-Object System.Drawing.Size(545, 118)
    $form.Controls.Add($grpLocate)

    $lblLoginSearch = New-Object System.Windows.Forms.Label
    $lblLoginSearch.Text = 'Login:'
    $lblLoginSearch.Location = New-Object System.Drawing.Point 12, 28
    $lblLoginSearch.Size = New-Object System.Drawing.Size(45, 22)
    $grpLocate.Controls.Add($lblLoginSearch)

    $txtLoginSearch = New-Object System.Windows.Forms.TextBox
    $txtLoginSearch.Location = New-Object System.Drawing.Point 60, 25
    $txtLoginSearch.Size = New-Object System.Drawing.Size(170, 24)
    $grpLocate.Controls.Add($txtLoginSearch)

    $lblNomeSearch = New-Object System.Windows.Forms.Label
    $lblNomeSearch.Text = 'Nome:'
    $lblNomeSearch.Location = New-Object System.Drawing.Point 240, 28
    $lblNomeSearch.Size = New-Object System.Drawing.Size(95, 22)
    $grpLocate.Controls.Add($lblNomeSearch)

    $txtNomeSearch = New-Object System.Windows.Forms.TextBox
    $txtNomeSearch.Location = New-Object System.Drawing.Point 338, 25
    $txtNomeSearch.Size = New-Object System.Drawing.Size(190, 24)
    $grpLocate.Controls.Add($txtNomeSearch)

    $btnBuscar = New-Object System.Windows.Forms.Button
    $btnBuscar.Text = 'Localizar...'
    $btnBuscar.Location = New-Object System.Drawing.Point 430, 58
    $btnBuscar.Size = New-Object System.Drawing.Size(98, 28)
    $grpLocate.Controls.Add($btnBuscar)

    $lblHint = New-Object System.Windows.Forms.Label
    $lblHint.Text = 'Informe login OU parte do nome (ex.: primeiro nome, sobrenome).'
    $lblHint.Location = New-Object System.Drawing.Point 12, 62
    $lblHint.Size = New-Object System.Drawing.Size(410, 20)
    $lblHint.ForeColor = [System.Drawing.Color]::Gray
    $grpLocate.Controls.Add($lblHint)

    $lblMatches = New-Object System.Windows.Forms.Label
    $lblMatches.Text = 'Resultados encontrados (selecione):'
    $lblMatches.Location = New-Object System.Drawing.Point 15, 132
    $lblMatches.Size = New-Object System.Drawing.Size 300, 20
    $lblMatches.Visible = $false
    $form.Controls.Add($lblMatches)

    $lstMatches = New-Object System.Windows.Forms.ListBox
    $lstMatches.Location = New-Object System.Drawing.Point 15, 152
    $lstMatches.Size = New-Object System.Drawing.Size 542, 68
    $lstMatches.DisplayMember = 'Label'
    $lstMatches.Visible = $false
    $form.Controls.Add($lstMatches)

    $grpEdit = New-Object System.Windows.Forms.GroupBox
    $grpEdit.Text = 'Dados do usuario'
    $grpEdit.Location = New-Object System.Drawing.Point 12, 228
    $grpEdit.Size = New-Object System.Drawing.Size(565, 510)
    $grpEdit.Enabled = $false
    $form.Controls.Add($grpEdit)

    $lblGiven = New-Object System.Windows.Forms.Label
    $lblGiven.Text = 'Nome:'
    $lblGiven.Location = New-Object System.Drawing.Point 15, 28
    $lblGiven.Size = New-Object System.Drawing.Size 120, 22
    $grpEdit.Controls.Add($lblGiven)

    $txtGiven = New-Object System.Windows.Forms.TextBox
    $txtGiven.Location = New-Object System.Drawing.Point 140, 25
    $txtGiven.Size = New-Object System.Drawing.Size(400, 24)
    $grpEdit.Controls.Add($txtGiven)

    $lblSurname = New-Object System.Windows.Forms.Label
    $lblSurname.Text = 'Sobrenome:'
    $lblSurname.Location = New-Object System.Drawing.Point 15, 58
    $lblSurname.Size = New-Object System.Drawing.Size 120, 22
    $grpEdit.Controls.Add($lblSurname)

    $txtSurname = New-Object System.Windows.Forms.TextBox
    $txtSurname.Location = New-Object System.Drawing.Point 140, 55
    $txtSurname.Size = New-Object System.Drawing.Size 400, 24
    $grpEdit.Controls.Add($txtSurname)

    $lblDisplay = New-Object System.Windows.Forms.Label
    $lblDisplay.Text = 'Nome para exibicao:'
    $lblDisplay.Location = New-Object System.Drawing.Point 15, 88
    $lblDisplay.Size = New-Object System.Drawing.Size 120, 22
    $grpEdit.Controls.Add($lblDisplay)

    $txtDisplay = New-Object System.Windows.Forms.TextBox
    $txtDisplay.Location = New-Object System.Drawing.Point 140, 85
    $txtDisplay.Size = New-Object System.Drawing.Size 400, 24
    $grpEdit.Controls.Add($txtDisplay)

    $lblGeralHint = New-Object System.Windows.Forms.Label
    $lblGeralHint.Text = ''
    $lblGeralHint.Location = New-Object System.Drawing.Point 15, 114
    $lblGeralHint.Size = New-Object System.Drawing.Size 525, 20
    $lblGeralHint.ForeColor = [System.Drawing.Color]::Gray
    $grpEdit.Controls.Add($lblGeralHint)

    $lblLoginAtual = New-Object System.Windows.Forms.Label
    $lblLoginAtual.Text = 'Login atual:'
    $lblLoginAtual.Location = New-Object System.Drawing.Point 15, 142
    $lblLoginAtual.Size = New-Object System.Drawing.Size 120, 22
    $grpEdit.Controls.Add($lblLoginAtual)

    $txtLoginAtual = New-Object System.Windows.Forms.TextBox
    $txtLoginAtual.Location = New-Object System.Drawing.Point 140, 139
    $txtLoginAtual.Size = New-Object System.Drawing.Size(400, 24)
    $txtLoginAtual.ReadOnly = $true
    $txtLoginAtual.BackColor = [System.Drawing.Color]::WhiteSmoke
    $grpEdit.Controls.Add($txtLoginAtual)

    $lblUpnAtual = New-Object System.Windows.Forms.Label
    $lblUpnAtual.Text = ''
    $lblUpnAtual.Location = New-Object System.Drawing.Point 140, 168
    $lblUpnAtual.Size = New-Object System.Drawing.Size(400, 18)
    $lblUpnAtual.ForeColor = [System.Drawing.Color]::Gray
    $grpEdit.Controls.Add($lblUpnAtual)

    $lblNovoLogin = New-Object System.Windows.Forms.Label
    $lblNovoLogin.Text = 'Novo login:'
    $lblNovoLogin.Location = New-Object System.Drawing.Point 15, 192
    $lblNovoLogin.Size = New-Object System.Drawing.Size 120, 22
    $grpEdit.Controls.Add($lblNovoLogin)

    $txtNovoLogin = New-Object System.Windows.Forms.TextBox
    $txtNovoLogin.Location = New-Object System.Drawing.Point 140, 189
    $txtNovoLogin.Size = New-Object System.Drawing.Size(400, 24)
    $grpEdit.Controls.Add($txtNovoLogin)

    $lblUpnNovo = New-Object System.Windows.Forms.Label
    $lblUpnNovo.Text = if ($upnSuffix) { "E-mail/UPN novo: $upnSuffix" } else { 'E-mail/UPN novo: (nao configurado)' }
    $lblUpnNovo.Location = New-Object System.Drawing.Point 140, 218
    $lblUpnNovo.Size = New-Object System.Drawing.Size(400, 18)
    $lblUpnNovo.ForeColor = [System.Drawing.Color]::Gray
    $grpEdit.Controls.Add($lblUpnNovo)

    $btnVerificarLogin = New-Object System.Windows.Forms.Button
    $btnVerificarLogin.Text = 'Verificar login'
    $btnVerificarLogin.Location = New-Object System.Drawing.Point 140, 242
    $btnVerificarLogin.Size = New-Object System.Drawing.Size(120, 26)
    $grpEdit.Controls.Add($btnVerificarLogin)

    $lblStatusConta = New-Object System.Windows.Forms.Label
    $lblStatusConta.Text = 'Status: (localize um usuario)'
    $lblStatusConta.Location = New-Object System.Drawing.Point 15, 276
    $lblStatusConta.Size = New-Object System.Drawing.Size 525, 40
    $lblStatusConta.ForeColor = [System.Drawing.Color]::Gray
    $grpEdit.Controls.Add($lblStatusConta)

    $chkUnlock = New-Object System.Windows.Forms.CheckBox
    $chkUnlock.Text = 'Desbloquear conta'
    $chkUnlock.Location = New-Object System.Drawing.Point 15, 322
    $chkUnlock.Size = New-Object System.Drawing.Size 525, 24
    $chkUnlock.Checked = $true
    $chkUnlock.Enabled = $false
    $grpEdit.Controls.Add($chkUnlock)

    # Equivalente a desmarcar "Conta desabilitada" nas propriedades da conta no AD.
    $chkEnable = New-Object System.Windows.Forms.CheckBox
    $chkEnable.Text = 'Habilitar a conta do usuario'
    $chkEnable.Location = New-Object System.Drawing.Point 15, 348
    $chkEnable.Size = New-Object System.Drawing.Size 525, 24
    $chkEnable.Checked = $false
    $chkEnable.Enabled = $false
    $grpEdit.Controls.Add($chkEnable)

    $lblNovaSenha = New-Object System.Windows.Forms.Label
    $lblNovaSenha.Text = 'Nova senha:'
    $lblNovaSenha.Location = New-Object System.Drawing.Point 15, 380
    $lblNovaSenha.Size = New-Object System.Drawing.Size 120, 22
    $grpEdit.Controls.Add($lblNovaSenha)

    $txtNovaSenha = New-Object System.Windows.Forms.TextBox
    $txtNovaSenha.Location = New-Object System.Drawing.Point 140, 377
    $txtNovaSenha.Size = New-Object System.Drawing.Size(250, 24)
    $txtNovaSenha.Enabled = $false
    $grpEdit.Controls.Add($txtNovaSenha)

    $btnSugerirSenha = New-Object System.Windows.Forms.Button
    $btnSugerirSenha.Text = 'Sugerir senha'
    $btnSugerirSenha.Location = New-Object System.Drawing.Point 400, 375
    $btnSugerirSenha.Size = New-Object System.Drawing.Size(110, 26)
    $btnSugerirSenha.Enabled = $false
    $grpEdit.Controls.Add($btnSugerirSenha)

    $lblPwdReq = New-Object System.Windows.Forms.Label
    $lblPwdReq.Text = 'Deve conter caracteres especiais, letras, numeros, maiusculas e minusculas'
    $lblPwdReq.Location = New-Object System.Drawing.Point 140, 404
    $lblPwdReq.Size = New-Object System.Drawing.Size(400, 34)
    $lblPwdReq.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
    $lblPwdReq.ForeColor = [System.Drawing.Color]::Gray
    $grpEdit.Controls.Add($lblPwdReq)

    $chkChangeAtLogon = New-Object System.Windows.Forms.CheckBox
    $chkChangeAtLogon.Text = 'Usuario deve alterar a senha no proximo logon'
    $chkChangeAtLogon.Location = New-Object System.Drawing.Point 15, 440
    $chkChangeAtLogon.AutoSize = $true
    $chkChangeAtLogon.MaximumSize = New-Object System.Drawing.Size(530, 0)
    $chkChangeAtLogon.Checked = $defaultChangeAtLogon
    $chkChangeAtLogon.Enabled = $false
    $grpEdit.Controls.Add($chkChangeAtLogon)

    $chkPasswordNeverExpires = New-Object System.Windows.Forms.CheckBox
    $chkPasswordNeverExpires.Text = 'Senha nunca expira'
    $chkPasswordNeverExpires.Location = New-Object System.Drawing.Point 15, 466
    $chkPasswordNeverExpires.AutoSize = $true
    $chkPasswordNeverExpires.MaximumSize = New-Object System.Drawing.Size 530, 0
    $chkPasswordNeverExpires.Checked = $defaultPasswordNeverExpires
    $chkPasswordNeverExpires.Enabled = $false
    $grpEdit.Controls.Add($chkPasswordNeverExpires)

    $script:syncingEditPasswordFlags = $false

    $onEditPasswordNeverExpiresChanged = {
        if ($script:syncingEditPasswordFlags) { return }
        if (-not $chkPasswordNeverExpires.Enabled) { return }
        if ($chkPasswordNeverExpires.Checked) {
            $script:syncingEditPasswordFlags = $true
            try { $chkChangeAtLogon.Checked = $false }
            finally { $script:syncingEditPasswordFlags = $false }
        }
    }

    $onEditChangeAtLogonChanged = {
        if ($script:syncingEditPasswordFlags) { return }
        if (-not $chkChangeAtLogon.Enabled) { return }
        if ($chkChangeAtLogon.Checked) {
            $script:syncingEditPasswordFlags = $true
            try { $chkPasswordNeverExpires.Checked = $false }
            finally { $script:syncingEditPasswordFlags = $false }
        }
    }

    $chkPasswordNeverExpires.Add_CheckedChanged($onEditPasswordNeverExpiresChanged)
    $chkChangeAtLogon.Add_CheckedChanged($onEditChangeAtLogonChanged)

    $updateUpnNovoPreview = {
        $loginPreview = $txtNovoLogin.Text.Trim().ToLower()
        if ([string]::IsNullOrWhiteSpace($loginPreview)) {
            $lblUpnNovo.Text = if ($upnSuffix) { "E-mail/UPN novo: $upnSuffix" } else { 'E-mail/UPN novo: (nao configurado)' }
            return
        }
        if ($upnSuffix) {
            $lblUpnNovo.Text = ('E-mail/UPN novo: {0}{1}' -f $loginPreview, $upnSuffix)
        }
        else {
            $lblUpnNovo.Text = "E-mail/UPN novo: $loginPreview"
        }
    }

    $syncLoginFromNameFields = {
        if (-not $state.Verified) { return }
        if ($editFlags.LoginManuallyEdited) { return }

        $given = $txtGiven.Text.Trim()
        $sur = $txtSurname.Text.Trim()
        if ([string]::IsNullOrWhiteSpace($given) -or [string]::IsNullOrWhiteSpace($sur)) { return }

        $suggested = Get-SamAccountNameFromGivenAndSurnameFields -GivenName $given -Surname $sur
        if ([string]::IsNullOrWhiteSpace($suggested)) { return }

        $editFlags.SuppressLoginSync = $true
        try {
            $txtNovoLogin.Text = $suggested
            & $updateUpnNovoPreview
        }
        finally {
            $editFlags.SuppressLoginSync = $false
        }
    }

    $syncDisplayFromNameFields = {
        if (-not $state.Verified) { return }
        if ($editFlags.DisplayManuallyEdited) { return }

        $given = $txtGiven.Text.Trim()
        $sur = $txtSurname.Text.Trim()
        if ([string]::IsNullOrWhiteSpace($given) -and [string]::IsNullOrWhiteSpace($sur)) { return }

        $autoDisplay = ('{0} {1}' -f $given, $sur).Trim()
        if ([string]::IsNullOrWhiteSpace($autoDisplay)) { return }

        $editFlags.SuppressDisplaySync = $true
        $txtDisplay.Text = $autoDisplay
        $editFlags.SuppressDisplaySync = $false
    }

    $txtNovoLogin.Add_TextChanged({
            if (-not $editFlags.SuppressLoginSync) {
                $editFlags.LoginManuallyEdited = $true
            }
            & $updateUpnNovoPreview
        })

    $txtGiven.Add_TextChanged({
            if (-not $editFlags.SuppressLoginSync -and -not $editFlags.SuppressDisplaySync) {
                $editFlags.LoginManuallyEdited = $false
            }
            & $syncDisplayFromNameFields
            & $syncLoginFromNameFields
        })

    $txtSurname.Add_TextChanged({
            if (-not $editFlags.SuppressLoginSync -and -not $editFlags.SuppressDisplaySync) {
                $editFlags.LoginManuallyEdited = $false
            }
            & $syncDisplayFromNameFields
            & $syncLoginFromNameFields
        })

    $txtDisplay.Add_TextChanged({
            if ($editFlags.SuppressDisplaySync) { return }
            $editFlags.DisplayManuallyEdited = $true
            if (-not $editFlags.LoginManuallyEdited -and $state.Verified) {
                $given = $txtGiven.Text.Trim()
                $sur = $txtSurname.Text.Trim()
                $candidate = ''
                if (-not [string]::IsNullOrWhiteSpace($given) -and -not [string]::IsNullOrWhiteSpace($sur)) {
                    $candidate = Get-SamAccountNameFromGivenAndSurnameFields -GivenName $given -Surname $sur
                }
                if ([string]::IsNullOrWhiteSpace($candidate)) {
                    $display = $txtDisplay.Text.Trim()
                    if (-not [string]::IsNullOrWhiteSpace($display)) {
                        try {
                            $candidate = (Get-SamAccountNameCandidatesFromFullName -FullName $display)[0]
                        }
                        catch { }
                    }
                }
                if (-not [string]::IsNullOrWhiteSpace($candidate)) {
                    $editFlags.SuppressLoginSync = $true
                    try {
                        $txtNovoLogin.Text = $candidate
                        & $updateUpnNovoPreview
                    }
                    finally {
                        $editFlags.SuppressLoginSync = $false
                    }
                }
            }
        })

    $btnApply = New-Object System.Windows.Forms.Button
    $btnApply.Text = 'Aplicar alteracoes'
    $btnApply.Location = New-Object System.Drawing.Point 15, 752
    $btnApply.Size = New-Object System.Drawing.Size 150, 34
    $btnApply.Enabled = $false
    $form.Controls.Add($btnApply)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = 'Cancelar'
    $btnCancel.Location = New-Object System.Drawing.Point 175, 752
    $btnCancel.Size = New-Object System.Drawing.Size 100, 34
    $btnCancel.Add_Click({ $form.Close() })
    $form.Controls.Add($btnCancel)

    $updateAccountStatusLabel = {
        $lockText = if ($state.LockedOut) { 'Bloqueada' } else { 'Desbloqueada' }
        $enabledText = if ($state.Enabled) { 'Habilitada' } else { 'Desabilitada' }
        $lblStatusConta.ForeColor = [System.Drawing.Color]::Black
        $lblStatusConta.Text = @(
            "Usuario: $($state.DisplayName)"
            "Status da conta: $enabledText | Bloqueio: $lockText"
        ) -join [Environment]::NewLine
        $chkUnlock.Enabled = $true
        $chkUnlock.Checked = $true
        # Se a conta estiver desabilitada, sugere habilitar ao editar.
        $chkEnable.Enabled = $true
        $chkEnable.Checked = -not [bool]$state.Enabled
        $txtNovaSenha.Enabled = $true
        $btnSugerirSenha.Enabled = $true
        $chkChangeAtLogon.Enabled = $true
        $chkPasswordNeverExpires.Enabled = $true
        if ($chkPasswordNeverExpires.Checked -and $chkChangeAtLogon.Checked) {
            $chkChangeAtLogon.Checked = $false
        }
    }

    $loadUserIntoForm = {
        param($UserMatch)

        $details = Get-ADUserDetailsByLogin -SamAccountName $UserMatch.SamAccountName

        $state.Verified = $true
        $state.Login = $details.SamAccountName
        $state.GivenName = $details.GivenName
        $state.Surname = $details.Surname
        $state.DisplayName = $details.DisplayName
        $state.LockedOut = [bool]$details.LockedOut
        $state.Enabled = [bool]$details.Enabled

        $editFlags.LoginManuallyEdited = $false
        $editFlags.DisplayManuallyEdited = $false
        $editFlags.SuppressLoginSync = $false
        $editFlags.SuppressDisplaySync = $false

        $txtLoginSearch.Text = $details.SamAccountName
        $txtNomeSearch.Text = $details.DisplayName
        $editFlags.SuppressLoginSync = $true
        $editFlags.SuppressDisplaySync = $true
        $txtGiven.Text = $details.GivenName
        $txtSurname.Text = $details.Surname
        $txtDisplay.Text = $details.DisplayName
        $txtLoginAtual.Text = $details.SamAccountName
        $editFlags.SuppressLoginSync = $false
        $editFlags.SuppressDisplaySync = $false
        & $syncLoginFromNameFields
        if ([string]::IsNullOrWhiteSpace($txtNovoLogin.Text.Trim())) {
            $editFlags.SuppressLoginSync = $true
            $txtNovoLogin.Text = $details.SamAccountName
            $editFlags.SuppressLoginSync = $false
        }
        if ($details.UserPrincipalName) {
            $lblUpnAtual.Text = "E-mail/UPN atual: $($details.UserPrincipalName)"
        }
        elseif ($upnSuffix) {
            $lblUpnAtual.Text = ('E-mail/UPN atual: {0}{1}' -f $details.SamAccountName, $upnSuffix)
        }
        else {
            $lblUpnAtual.Text = "E-mail/UPN atual: $($details.SamAccountName)"
        }
        $txtNovaSenha.Text = ''

        & $updateUpnNovoPreview
        & $updateAccountStatusLabel

        $grpEdit.Enabled = $true
        $btnApply.Enabled = $true
        $txtGiven.Focus()
        $txtGiven.SelectAll()
    }

    $lstMatches.Add_SelectedIndexChanged({
            $sel = $lstMatches.SelectedItem
            if ($null -eq $sel) { return }
            try {
                & $loadUserIntoForm $sel
            }
            catch {
                Show-ErrorMessage $_.Exception.Message
            }
        })

    $btnBuscar.Add_Click({
            try {
                $lblMatches.Visible = $false
                $lstMatches.Visible = $false
                $lstMatches.Items.Clear()
                $grpEdit.Enabled = $false
                $btnApply.Enabled = $false
                $state.Verified = $false

                $matches = @(Search-ADUsersFromPortalCriteria `
                        -SamAccountName $txtLoginSearch.Text `
                        -FullName $txtNomeSearch.Text)

                if (@($matches).Count -eq 0) {
                    throw 'Nenhum usuario encontrado com os criterios informados.'
                }

                if (@($matches).Count -eq 1) {
                    & $loadUserIntoForm $matches[0]
                    return
                }

                foreach ($m in $matches) {
                    $status = if ($m.Enabled) { 'habilitado' } else { 'desabilitado' }
                    [void]$lstMatches.Items.Add([pscustomobject]@{
                            SamAccountName = $m.SamAccountName
                            DisplayName    = $m.DisplayName
                            GivenName      = $m.GivenName
                            Surname        = $m.Surname
                            Enabled        = $m.Enabled
                            Label          = ('{0} | login: {1} | {2}' -f $m.DisplayName, $m.SamAccountName, $status)
                        })
                }

                $lblMatches.Visible = $true
                $lstMatches.Visible = $true
                $lstMatches.SelectedIndex = 0
            }
            catch {
                $grpEdit.Enabled = $false
                $btnApply.Enabled = $false
                Show-ErrorMessage $_.Exception.Message
            }
        })

    $btnVerificarLogin.Add_Click({
            if (-not $state.Verified) { return }
            $candidate = $txtNovoLogin.Text.Trim().ToLower()
            if ([string]::IsNullOrWhiteSpace($candidate)) {
                Show-ErrorMessage 'Informe o novo login para verificar.'
                return
            }
            if ($candidate -eq $state.Login) {
                Show-InfoMessage "Login '$candidate' e o login atual do usuario."
                return
            }
            try {
                $check = Test-ADSamAccountNameExists -SamAccountName $candidate
                if ($check.Exists) {
                    Show-ErrorMessage "Login '$candidate' ja existe no AD (usuario: $($check.DisplayName))."
                }
                else {
                    Show-InfoMessage "Login '$candidate' esta disponivel no AD."
                }
            }
            catch {
                Show-ErrorMessage $_.Exception.Message
            }
        })

    $btnSugerirSenha.Add_Click({
            if (-not $state.Verified) { return }
            try {
                $suffix = '@2026'
                if (Test-Path -LiteralPath $settingsPath) {
                    $cfg = Import-PowerShellDataFile -Path $settingsPath
                    if ($cfg.PasswordSuffix) { $suffix = [string]$cfg.PasswordSuffix }
                }
                $nameForPwd = if ($txtDisplay.Text.Trim()) { $txtDisplay.Text.Trim() } else { $state.DisplayName }
                $txtNovaSenha.Text = Get-SuggestedPasswordFromFullName -FullName $nameForPwd -PasswordSuffix $suffix
            }
            catch {
                Show-ErrorMessage $_.Exception.Message
            }
        })

    $btnApply.Add_Click({
            if (-not $state.Verified) { return }

            $given = $txtGiven.Text.Trim()
            $sur = $txtSurname.Text.Trim()
            $display = $txtDisplay.Text.Trim()
            $newLogin = $txtNovoLogin.Text.Trim().ToLower()
            $novaSenha = $txtNovaSenha.Text
            $unlock = $chkUnlock.Checked
            $enable = $chkEnable.Checked
            $changeAtLogon = $chkChangeAtLogon.Checked
            $passwordNeverExpires = $chkPasswordNeverExpires.Checked

            if ([string]::IsNullOrWhiteSpace($display) -and -not [string]::IsNullOrWhiteSpace($given) -and -not [string]::IsNullOrWhiteSpace($sur)) {
                $display = ('{0} {1}' -f $given, $sur).Trim()
            }

            $nameChanged = ($given -ne $state.GivenName) -or ($sur -ne $state.Surname) -or ($display -ne $state.DisplayName)

            if ($nameChanged -and -not $editFlags.LoginManuallyEdited) {
                try {
                    $autoLogin = Get-SuggestedLoginFromPersonName -GivenName $given -Surname $sur -CurrentSamAccountName $state.Login
                    if (-not [string]::IsNullOrWhiteSpace($autoLogin)) {
                        $newLogin = $autoLogin
                    }
                }
                catch { }
            }

            $loginChanged = (-not [string]::IsNullOrWhiteSpace($newLogin)) -and ($newLogin -ne $state.Login)
            $passwordChanged = -not [string]::IsNullOrWhiteSpace($novaSenha)
            $unlockChanged = $unlock
            $enableChanged = $enable

            if (-not ($nameChanged -or $loginChanged -or $passwordChanged -or $unlockChanged -or $enableChanged)) {
                Show-ErrorMessage 'Nenhuma alteracao informada.'
                return
            }

            if ($nameChanged -and ([string]::IsNullOrWhiteSpace($given) -or [string]::IsNullOrWhiteSpace($sur))) {
                Show-ErrorMessage 'Informe Nome e Sobrenome.'
                return
            }

            if ($loginChanged) {
                $check = Test-ADSamAccountNameExists -SamAccountName $newLogin
                if ($check.Exists) {
                    Show-ErrorMessage "Login '$newLogin' ja existe no AD (usuario: $($check.DisplayName))."
                    return
                }
            }

            $confirmLines = @('Confirma as alteracoes abaixo?', '')
            if ($nameChanged) {
                $confirmLines += "Nome: $($state.DisplayName) -> $display"
            }
            if ($loginChanged) {
                $confirmLines += "Login: $($state.Login) -> $newLogin"
            }
            if ($enableChanged) { $confirmLines += 'Habilitar conta: Sim' }
            if ($unlockChanged) { $confirmLines += 'Desbloquear conta: Sim' }
            if ($passwordChanged) { $confirmLines += 'Redefinir senha: Sim' }
            if ($passwordChanged -and $changeAtLogon) { $confirmLines += 'Trocar senha no proximo logon: Sim' }
            if ($passwordChanged -and $passwordNeverExpires) { $confirmLines += 'Senha nunca expira: Sim' }

            $confirm = [System.Windows.Forms.MessageBox]::Show(
                ($confirmLines -join [Environment]::NewLine),
                'Confirmar alteracoes',
                'YesNo',
                'Question'
            )
            if ($confirm -ne 'Yes') { return }

            $currentLogin = $state.Login
            $auditParts = @()
            $finalDisplay = $state.DisplayName
            $nomeAnterior = $state.DisplayName
            $loginAnterior = $state.Login
            $givenAnterior = $state.GivenName
            $surnameAnterior = $state.Surname

            try {
                if ($nameChanged) {
                    $updatedName = Update-ADUserDisplayNameByLogin `
                        -SamAccountName $currentLogin `
                        -GivenName $given `
                        -Surname $sur `
                        -DisplayName $display
                    $finalDisplay = $updatedName.DisplayName
                    $auditParts += "Nome: '$($state.DisplayName)' -> '$finalDisplay'"
                    $state.GivenName = $updatedName.GivenName
                    $state.Surname = $updatedName.Surname
                    $state.DisplayName = $finalDisplay
                }

                if ($loginChanged) {
                    $renamed = Update-ADUserSamAccountNameByLogin `
                        -SamAccountName $currentLogin `
                        -NewSamAccountName $newLogin `
                        -UpnSuffix $upnSuffix
                    $auditParts += "Login: '$currentLogin' -> '$($renamed.NewSamAccountName)'"
                    $currentLogin = $renamed.NewSamAccountName
                    $state.Login = $currentLogin
                }

                if ($passwordChanged) {
                    Set-ADUserAccountPassword -SamAccountName $currentLogin -NewPassword $novaSenha `
                        -ChangePasswordAtLogon $changeAtLogon `
                        -UnlockAccount $unlock `
                        -EnableAccount $enable `
                        -PasswordNeverExpires $passwordNeverExpires
                    $auditParts += 'Senha redefinida'
                    if ($enable) {
                        $auditParts += 'Conta habilitada'
                        $state.Enabled = $true
                    }
                    if ($unlock) {
                        $auditParts += 'Conta desbloqueada'
                        $state.LockedOut = $false
                    }
                    if ($passwordNeverExpires) { $auditParts += 'Senha nunca expira' }
                    if ($changeAtLogon) { $auditParts += 'Troca obrigatoria no proximo logon' }
                }
                else {
                    if ($enableChanged) {
                        Enable-ADUserAccountByLogin -SamAccountName $currentLogin
                        $auditParts += 'Conta habilitada'
                        $state.Enabled = $true
                    }
                    if ($unlockChanged) {
                        Unlock-ADUserAccountByLogin -SamAccountName $currentLogin
                        $auditParts += 'Conta desbloqueada'
                        $state.LockedOut = $false
                    }
                }

                Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Editar Usuario' -Resultado 'Sucesso' `
                    -Login $currentLogin -Nome $finalDisplay -SenhaRegistrada $(if ($passwordChanged) { $novaSenha } else { '' }) `
                    -Observacao ($auditParts -join '; ')

                $gruposAtuais = @()
                try { $gruposAtuais = @(Get-ADUserGroupNames -SamAccountName $currentLogin) } catch { }

                # No CSV do G:, exibe transicao (antes -> depois) para facilitar leitura no Excel.
                $histNome = $finalDisplay
                if ($nameChanged -and $nomeAnterior -and $nomeAnterior -ne $finalDisplay) {
                    $histNome = "$nomeAnterior -> $finalDisplay"
                }
                $histLogin = $currentLogin
                if ($loginChanged -and $loginAnterior -and $loginAnterior -ne $currentLogin) {
                    $histLogin = "$loginAnterior -> $currentLogin"
                }

                $histOk = Register-PortalOperationInHistoryExcel -ProjectRoot $ProjectRoot `
                    -TipoSolicitacao 'Editar usuario (Portal TI)' `
                    -NomeCompleto $histNome `
                    -Login $histLogin `
                    -SenhaSolicitada $(if ($passwordChanged) { $novaSenha } else { '' }) `
                    -Observacao ($auditParts -join ' | ') `
                    -Status 'Processado' `
                    -Detalhes @{
                        NomeAnterior              = $nomeAnterior
                        NomeNovo                  = $finalDisplay
                        LoginAnterior             = $loginAnterior
                        LoginNovo                 = $currentLogin
                        GivenNameAnterior         = $givenAnterior
                        GivenNameNovo             = $given
                        SurnameAnterior           = $surnameAnterior
                        SurnameNovo               = $sur
                        DisplayNameAnterior       = $nomeAnterior
                        DisplayNameNovo           = $display
                        Alteracoes                = @($auditParts)
                        HabilitarConta            = [bool]$enableChanged
                        DesbloquearConta          = [bool]$unlockChanged
                        SenhaAlterada             = [bool]$passwordChanged
                        TrocarSenhaNoProximoLogon = $(if ($passwordChanged) { [bool]$changeAtLogon } else { $false })
                        SenhaNuncaExpira          = $(if ($passwordChanged) { [bool]$passwordNeverExpires } else { $false })
                        GruposAtuais              = @($gruposAtuais)
                    }

                $resultMsg = @("Usuario atualizado com sucesso.", "Login: $currentLogin", "Nome: $finalDisplay")
                if ($passwordChanged) {
                    $resultMsg += "Nova senha: $novaSenha"
                }
                if (-not $histOk) {
                    $resultMsg += ''
                    $resultMsg += 'AVISO: Historico CSV nao atualizado em G:\BRASILIA\OPERACIONAL\ARGUS\historico\solicitacoes-historico.csv'
                }
                Show-InfoMessage ($resultMsg -join [Environment]::NewLine)
                $form.Close()
            }
            catch {
                Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Editar Usuario' -Resultado 'Erro' `
                    -Login $currentLogin -Nome $state.DisplayName -Observacao $_.Exception.Message
                Show-ErrorMessage $_.Exception.Message
            }
        })

    [void]$form.ShowDialog()
}

function Invoke-PortalRenameUser {
    <#
    .SYNOPSIS
        Alias legado: redireciona para Editar Usuario (tela unificada).
    #>
    Invoke-PortalEditUser
}

function Invoke-PortalRequestUserDeletion {
    <#
    .SYNOPSIS
        Tela de exclusao no painel principal.
        - Operacional: so registra pedido (Pendente).
        - SUPORTE/TI: exclui no AD e marca historico do Operacional como Processado.
    #>
    $isTiMode = [bool]$script:PortalIsTiMode

    $form = New-Object System.Windows.Forms.Form
    $form.Text = if ($isTiMode) { 'Excluir Usuario (TI)' } else { 'Solicitar Exclusao de Usuario' }
    $form.Width = 560
    $form.ClientSize = New-Object System.Drawing.Size 540, 405
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false

    $state = @{
        Verified    = $false
        Login       = ''
        DisplayName = ''
        Enabled     = $true
        LockedOut   = $false
        Groups      = @()
        OuPath      = ''
    }

    $formatOuFriendlyPath = {
        param([string]$OuDn)

        if ([string]::IsNullOrWhiteSpace($OuDn)) {
            return '(nao informado)'
        }

        if ($OuDn -notmatch '(?i)OU=') {
            return $OuDn
        }

        $parts = @()
        foreach ($segment in ($OuDn -split ',')) {
            if ($segment -match '(?i)^OU=(.+)$') {
                $parts += $Matches[1]
            }
            elseif ($segment -match '(?i)^DC=') { break }
        }

        if (@($parts).Count -eq 0) {
            return $OuDn
        }

        # PS 5.1 nao suporta Select-Object -Reverse; inverte o array manualmente.
        return (($parts[($parts.Count - 1)..0]) -join '\')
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

    $grpInfo = New-Object System.Windows.Forms.GroupBox
    $grpInfo.Text = 'Dados do usuario'
    $grpInfo.Location = New-Object System.Drawing.Point 15, 52
    $grpInfo.Size = New-Object System.Drawing.Size 520, 188
    $form.Controls.Add($grpInfo)

    $lblUserInfo = New-Object System.Windows.Forms.Label
    if ($isTiMode) {
        $lblUserInfo.Text = 'Informe o login, busque o usuario e confirme a exclusao permanente no AD.'
    }
    else {
        $lblUserInfo.Text = 'Informe o login e busque o usuario. A exclusao direta esta desabilitada; envie um pedido com o motivo.'
    }
    $lblUserInfo.Location = New-Object System.Drawing.Point 12, 22
    $lblUserInfo.Size = New-Object System.Drawing.Size 492, 58
    $lblUserInfo.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $lblUserInfo.ForeColor = [System.Drawing.Color]::Gray
    $grpInfo.Controls.Add($lblUserInfo)

    $lblOuTitle = New-Object System.Windows.Forms.Label
    $lblOuTitle.Text = 'Pasta (OU):'
    $lblOuTitle.Location = New-Object System.Drawing.Point 12, 84
    $lblOuTitle.Size = New-Object System.Drawing.Size 80, 18
    $lblOuTitle.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $lblOuTitle.ForeColor = [System.Drawing.Color]::DimGray
    $lblOuTitle.Visible = $false
    $grpInfo.Controls.Add($lblOuTitle)

    $lblOuPath = New-Object System.Windows.Forms.Label
    $lblOuPath.Text = ''
    $lblOuPath.Location = New-Object System.Drawing.Point 92, 84
    $lblOuPath.Size = New-Object System.Drawing.Size 412, 18
    $lblOuPath.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $lblOuPath.ForeColor = [System.Drawing.Color]::Black
    $lblOuPath.Visible = $false
    $grpInfo.Controls.Add($lblOuPath)

    $lblGroupsTitle = New-Object System.Windows.Forms.Label
    $lblGroupsTitle.Text = 'Permissoes:'
    $lblGroupsTitle.Location = New-Object System.Drawing.Point 12, 106
    $lblGroupsTitle.Size = New-Object System.Drawing.Size 492, 18
    $lblGroupsTitle.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $lblGroupsTitle.ForeColor = [System.Drawing.Color]::DimGray
    $lblGroupsTitle.Visible = $false
    $grpInfo.Controls.Add($lblGroupsTitle)

    $lstGroups = New-Object System.Windows.Forms.ListBox
    $lstGroups.Location = New-Object System.Drawing.Point 12, 126
    $lstGroups.Size = New-Object System.Drawing.Size 492, 56
    $lstGroups.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)
    $lstGroups.IntegralHeight = $false
    $lstGroups.BorderStyle = 'FixedSingle'
    $lstGroups.Visible = $false
    $grpInfo.Controls.Add($lstGroups)

    $script:deletePanelError = ''

    $updateDeleteUserPanel = {
        if (-not $state.Verified) {
            $lblOuTitle.Visible = $false
            $lblOuPath.Visible = $false
            $lblGroupsTitle.Visible = $false
            $lstGroups.Visible = $false
            $lstGroups.Items.Clear()

            if ($script:deletePanelError) {
                $lblUserInfo.ForeColor = [System.Drawing.Color]::Red
                $lblUserInfo.Font = New-Object System.Drawing.Font('Segoe UI', 10)
                $lblUserInfo.Text = $script:deletePanelError
            }
            else {
                $lblUserInfo.ForeColor = [System.Drawing.Color]::Gray
                $lblUserInfo.Font = New-Object System.Drawing.Font('Segoe UI', 10)
                if ($isTiMode) {
                    $lblUserInfo.Text = 'Informe o login, busque o usuario e confirme a exclusao permanente no AD.'
                }
                else {
                    $lblUserInfo.Text = 'Informe o login e busque o usuario. A exclusao direta esta desabilitada; envie um pedido com o motivo.'
                }
            }
            return
        }

        $lblOuTitle.Visible = $true
        $lblOuPath.Visible = $true
        $lblGroupsTitle.Visible = $true
        $lstGroups.Visible = $true

        $statusText = if ($state.Enabled) { 'Habilitado' } else { 'Desabilitado' }
        $lockText = if ($state.LockedOut) { 'Bloqueado' } else { 'Desbloqueado' }

        $lblUserInfo.ForeColor = [System.Drawing.Color]::Black
        $lblUserInfo.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
        $lblUserInfo.Text = @(
            "Usuario: $($state.DisplayName)"
            "Login: $($state.Login)"
            "Status: $statusText | Bloqueio: $lockText"
        ) -join [Environment]::NewLine

        $lblOuPath.Text = $state.OuPath
        $lstGroups.Items.Clear()
        if (@($state.Groups).Count -eq 0) {
            [void]$lstGroups.Items.Add('(nenhum)')
        }
        else {
            foreach ($groupName in $state.Groups) {
                [void]$lstGroups.Items.Add($groupName)
            }
        }
    }

    $lblComentario = New-Object System.Windows.Forms.Label
    $lblComentario.Text = if ($isTiMode) { 'Motivo da exclusao (obrigatorio):' } else { 'Motivo / observacao:' }
    $lblComentario.Location = New-Object System.Drawing.Point 15, 252
    $lblComentario.Size = New-Object System.Drawing.Size 320, 22
    $form.Controls.Add($lblComentario)

    $txtComentario = New-Object System.Windows.Forms.TextBox
    $txtComentario.Location = New-Object System.Drawing.Point 15, 277
    $txtComentario.Size = New-Object System.Drawing.Size 510, 60
    $txtComentario.Multiline = $true
    $txtComentario.ScrollBars = 'Vertical'
    $form.Controls.Add($txtComentario)

    $btnEnviar = New-Object System.Windows.Forms.Button
    $btnEnviar.Text = if ($isTiMode) { 'Excluir no AD' } else { 'Enviar solicitacao' }
    $btnEnviar.Location = New-Object System.Drawing.Point 15, 352
    $btnEnviar.Size = New-Object System.Drawing.Size 180, 34
    $btnEnviar.Enabled = $false
    if ($isTiMode) {
        $btnEnviar.ForeColor = [System.Drawing.Color]::DarkRed
    }
    $form.Controls.Add($btnEnviar)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = 'Cancelar'
    $btnCancel.Location = New-Object System.Drawing.Point 205, 352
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
                $state.Enabled = [bool]$details.Enabled
                $state.LockedOut = [bool]$details.LockedOut
                $state.Groups = @($details.Groups | Sort-Object)
                $state.OuPath = & $formatOuFriendlyPath $details.OrganizationalUnit

                $script:deletePanelError = ''
                & $updateDeleteUserPanel
                $btnEnviar.Enabled = $true
            }
            catch {
                $state.Verified = $false
                $script:deletePanelError = $_.Exception.Message
                & $updateDeleteUserPanel
                $btnEnviar.Enabled = $false
            }
        })

    $btnEnviar.Add_Click({
            if (-not $state.Verified) { return }

            $comentario = $txtComentario.Text.Trim()
            if ([string]::IsNullOrWhiteSpace($comentario)) {
                Show-ErrorMessage 'Informe o motivo ou observacao da exclusao.'
                return
            }

            # SUPORTE/TI: exclusao real no AD + Processado no historico do Operacional.
            if ($isTiMode) {
                $confirmTi = [System.Windows.Forms.MessageBox]::Show(
                    ("EXCLUIR usuario do Active Directory?`n`n" +
                        "Login: $($state.Login)`nNome: $($state.DisplayName)`nMotivo: $comentario`n`n" +
                        "Pedidos Pendentes deste login no historico do Operacional serao marcados como Processado.`n`n" +
                        "Esta acao e permanente."),
                    'Confirmar exclusao no AD',
                    'YesNo',
                    'Warning'
                )
                if ($confirmTi -ne 'Yes') { return }

                try {
                    $queueConfig = Get-AccessRequestQueueConfig -ProjectRoot $ProjectRoot
                    Remove-ADUserAccountByLogin -SamAccountName $state.Login

                    $obsResolucao = "Exclusao no AD pelo portal TI. Motivo: $comentario"
                    $fecho = Complete-PendingExclusionRequests -QueueConfig $queueConfig `
                        -Login $state.Login `
                        -Observacao $obsResolucao

                    if ([int]$fecho.LinhasHistorico -eq 0) {
                        $null = Register-PortalOperationInHistoryExcel -ProjectRoot $ProjectRoot `
                            -TipoSolicitacao 'Excluir usuario (Portal TI)' `
                            -NomeCompleto $state.DisplayName `
                            -Login $state.Login `
                            -Observacao $obsResolucao `
                            -Status 'Processado' `
                            -Detalhes @{
                                Acao             = 'ExclusaoAD'
                                HistoricoCsvPath = [string]$fecho.HistoricoCsv
                            }
                    }

                    Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Excluir Usuario' -Resultado 'Sucesso' `
                        -Login $state.Login -Nome $state.DisplayName `
                        -Observacao "$obsResolucao | Historico CSV: $($fecho.LinhasHistorico) linha(s)"

                    $msgOk = @(
                        'Usuario excluido do AD com sucesso.'
                        "Login: $($state.Login)"
                        "Nome: $($state.DisplayName)"
                        ''
                        "Historico Operacional: $($fecho.LinhasHistorico) linha(s) marcada(s) como Processado."
                        [string]$fecho.HistoricoCsv
                    ) -join [Environment]::NewLine
                    Show-InfoMessage $msgOk
                    $form.Close()
                }
                catch {
                    Write-AccessAuditLog -LogFolder $logFolder -TipoSolicitacao 'Excluir Usuario' -Resultado 'Erro' `
                        -Login $state.Login -Observacao $_.Exception.Message
                    Show-ErrorMessage $_.Exception.Message
                }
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
                    $null = Save-AccessRequestToQueue -QueueConfig $queueConfig -Request $request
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
$main.Height = 420
$main.StartPosition = 'CenterScreen'
$main.FormBorderStyle = 'FixedDialog'
$main.MaximizeBox = $false
$main.MinimizeBox = $false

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
$btnPerm.Text = 'Gerenciar Permissao'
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

$btnEditUser = New-Object System.Windows.Forms.Button
$btnEditUser.Text = 'Editar Usuario'
$btnEditUser.Location = New-Object System.Drawing.Point 30, 252
$btnEditUser.Size = New-Object System.Drawing.Size 400, 40
$btnEditUser.Add_Click({ Invoke-PortalEditUser })
$main.Controls.Add($btnEditUser)

$btnDelete = New-Object System.Windows.Forms.Button
if ($script:PortalIsTiMode) {
    $btnDelete.Text = 'Excluir Usuario'
    $btnDelete.ForeColor = [System.Drawing.Color]::DarkRed
}
else {
    $btnDelete.Text = 'Solicitar Exclusao de Usuario'
    $btnDelete.ForeColor = [System.Drawing.Color]::DarkOrange
}
$btnDelete.Location = New-Object System.Drawing.Point 30, 300
$btnDelete.Size = New-Object System.Drawing.Size 400, 40
$btnDelete.Add_Click({ Invoke-PortalRequestUserDeletion })
$main.Controls.Add($btnDelete)

Hide-PortalConsoleWindow

$main.Add_Shown({
        Show-PortalMainWindow -Form $main
    })

try {
    [void]$main.ShowDialog()
}
catch {
    Write-PortalSessionLog -ProjectRoot $ProjectRoot -Level 'ERROR' `
        -Message "Falha no portal: $($_.Exception.Message)" -ContaAd $script:PortalAuditContaAd
    Show-ErrorMessage "Ocorreu um erro inesperado.`n`n$($_.Exception.Message)`n`nDetalhes em: $logFolder\portal-erros-*.log"
}
