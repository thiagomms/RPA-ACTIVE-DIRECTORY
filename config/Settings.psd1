@{
    Domain                = 'lacerdapar.intranet'
    DefaultOU             = 'OU=ARGUS,OU=Argus,OU=_Usuarios,DC=lacerdapar,DC=intranet'
    # Caminho pai das OUs por permissao (_Usuarios\Argus\<pasta>)
    OuArgusParent         = 'OU=Argus,OU=_Usuarios,DC=lacerdapar,DC=intranet'
    # Grupo de seguranca SG.ARGUS -> nome da pasta OU filha de Argus
    GrupoParaPastaOu      = @{
        'SG.ARGUS.USER.POSTO.FIXO'       = 'Posto Fixo'
        'SG.ARGUS.MOTORIZADO'            = 'Motorizado'
        'SG.ARGUS.CLIENTE'               = 'Cliente'
        'SG.ARGUS.CLIENTEROD'            = 'Rodoviaria'
        'SG.ARGUS.USER.CMG'              = 'CMG'
        'SG.ARGUS.USER.CMG.CLIENTE'      = 'CMG'
        'SG.ARGUS.USER.CML'              = 'CML'
        'SG.ARGUS.SUPERVISOR.MOTORIZADO' = 'Supervisao'
        'SG.ARGUS.INFRA'                 = 'ARGUS'
        'SG.ARGUS.MESA.CONTROLE'         = 'ARGUS'
        'SG.ARGUS.ADMIN'                 = 'ARGUS'
        'SG.BRASILIA.GRAVACOES.EDITAR'   = 'ARGUS'
        'SG.FS.BRASILIA'                 = 'ARGUS'
        'SG.FS.BRASILIA.CARTAS'          = 'ARGUS'
        'SG.FS.BRASILIA.OPERACIONAL'     = 'ARGUS'
        'SG.FS.GRAVACAO'                 = 'ARGUS'
    }
    # Pastas disponiveis em _Usuarios\Argus\ (selecao manual no portal)
    PastasOuArgus         = @(
        'ARGUS'
        'Cliente'
        'CMG'
        'CML'
        'CMR'
        'i9PARTNER'
        'Motorizado'
        'Posto Fixo'
        'Rodoviaria'
        'Supervisao'
    )
    UPNSuffix             = '@brasiliaseg.com.br'
    PasswordSuffix        = '@2026'
    BlacklistedGroups     = @(
        'Domain Admins'
        'Enterprise Admins'
        'Schema Admins'
        'Administrators'
        'Account Operators'
        'Backup Operators'
        'Server Operators'
        'Denied RODC Password Replication Group'
    )
    ChangePasswordAtLogon = $false
    PasswordNeverExpires  = $true

    # Dados compartilhados - UNICO ponto (VM + portal + painel)
    # Historico CSV: G:\BRASILIA\OPERACIONAL\ARGUS\historico\solicitacoes-historico.csv
    LogFolder             = 'G:\BRASILIA\OPERACIONAL\ARGUS\logs'
    LogFolderUnc          = '\\FILES\ARQUIVOS$\BRASILIA\OPERACIONAL\ARGUS\logs'
    # Raiz do share para remapear G: na sessao Administrador (UAC)
    LogDriveUnc           = '\\FILES\ARQUIVOS$'

    # Raiz do projeto no share (portal Operacional / dados unificados)
    PortalShareRoot       = 'G:\BRASILIA\OPERACIONAL\ARGUS'
}
