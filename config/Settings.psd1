@{
    Domain                = 'lacerdapar.intranet'
    DefaultOU             = 'OU=ARGUS,OU=Argus,OU=_Usuarios,DC=lacerdapar,DC=intranet'
    # Caminho pai das OUs por permissão (_Usuarios\Argus\<pasta>)
    OuArgusParent         = 'OU=Argus,OU=_Usuarios,DC=lacerdapar,DC=intranet'
    # Grupo de segurança SG.ARGUS -> nome da pasta OU filha de Argus
    GrupoParaPastaOu      = @{
        'SG.ARGUS.USER.POSTO.FIXO'       = 'Posto Fixo'
        'SG.ARGUS.MOTORIZADO'            = 'Motorizado'
        'SG.ARGUS.CLIENTE'               = 'Cliente'
        'SG.ARGUS.CLIENTEROD'            = 'Rodovária'
        'SG.ARGUS.USER.CMG'              = 'CMG'
        'SG.ARGUS.USER.CMG.CLIENTE'      = 'CMG'
        'SG.ARGUS.USER.CML'              = 'CML'
        'SG.ARGUS.SUPERVISOR.MOTORIZADO' = 'Supervisão'
        'SG.ARGUS.INFRA'                 = 'ARGUS'
        'SG.ARGUS.MESA.CONTROLE'         = 'ARGUS'
        'SG.ARGUS.ADMIN'                 = 'ARGUS'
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
        'Rodovária'
        'Supervisão'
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
    ChangePasswordAtLogon = $true
    LogFolder             = 'logs'
}
