@{
    # Mapeamento: texto exibido no Microsoft Forms -> nome do grupo no Active Directory
    Grupos = @{
        'ARGUS - Posto Fixo'            = 'SG.ARGUS.USER.POSTO.FIXO'
        'ARGUS - Motorizado'            = 'SG.ARGUS.MOTORIZADO'
        'ARGUS - Cliente'               = 'SG.ARGUS.CLIENTE'
        'ARGUS - Cliente Rodovia'       = 'SG.ARGUS.CLIENTEROD'
        'ARGUS - Infraestrutura'        = 'SG.ARGUS.INFRA'
        'ARGUS - Mesa de Controle'      = 'SG.ARGUS.MESA.CONTROLE'
        'ARGUS - Supervisor Motorizado' = 'SG.ARGUS.SUPERVISOR.MOTORIZADO'
        'ARGUS - Usuário CMG'           = 'SG.ARGUS.USER.CMG'
        'ARGUS - Usuário CMG Cliente'   = 'SG.ARGUS.USER.CMG.CLIENTE'
        'ARGUS - Usuário CML'           = 'SG.ARGUS.USER.CML'
        
    }

    # Grupos que NUNCA devem aparecer no Forms (apenas TI atribui manualmente)
    GruposBloqueadosNoForms = @(
        'SG.ARGUS.ADMIN'
        'Domain Admins'
        'Enterprise Admins'
    )
}
