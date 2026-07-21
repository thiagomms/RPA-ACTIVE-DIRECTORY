@{
    # Mapeamento: rotulo amigavel -> nome do grupo no Active Directory
    Grupos = @{
        'ARGUS - Posto Fixo'            = 'SG.ARGUS.USER.POSTO.FIXO'
        'ARGUS - Motorizado'            = 'SG.ARGUS.MOTORIZADO'
        'ARGUS - Cliente'               = 'SG.ARGUS.CLIENTE'
        'ARGUS - Cliente Rodovia'       = 'SG.ARGUS.CLIENTEROD'
        'ARGUS - Infraestrutura'        = 'SG.ARGUS.INFRA'
        'ARGUS - Mesa de Controle'      = 'SG.ARGUS.MESA.CONTROLE'
        'ARGUS - Supervisor Motorizado' = 'SG.ARGUS.SUPERVISOR.MOTORIZADO'
        'ARGUS - Usuario CMG'           = 'SG.ARGUS.USER.CMG'
        'ARGUS - Usuario CMG Cliente'   = 'SG.ARGUS.USER.CMG.CLIENTE'
        'ARGUS - Usuario CML'           = 'SG.ARGUS.USER.CML'
    }

    # Grupos extras no portal (Criar Usuario / Gerenciar Permissao), alem de SG.ARGUS*
    GruposExtrasPortal = @(
        'SG.BRASILIA.GRAVACOES.EDITAR'
        'SG.FS.BRASILIA'
        'SG.FS.BRASILIA.CARTAS'
        'SG.FS.BRASILIA.OPERACIONAL'
        'SG.FS.GRAVACAO'
    )

    # Grupos que NUNCA devem aparecer no portal (exceto Gerenciar Permissao com -IncludeAdmin)
    GruposBloqueadosNoPortal = @(
        'SG.ARGUS.ADMIN'
        'Domain Admins'
        'Enterprise Admins'
    )
}
