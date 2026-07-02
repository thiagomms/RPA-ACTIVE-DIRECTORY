@{
    # URL base da API de integração Milvus (Service Desk)
    ApiBaseUrl = 'https://apiintegracao.milvus.com.br/api'

    # Nome da variável de ambiente onde está o token (NUNCA coloque o token aqui)
    TokenEnvironmentVariable = 'MILVUS_TOKEN'

    # Intervalo mínimo entre consultas à API (segundos) — respeitar limite Milvus
    PollIntervalSeconds = 90

    # Chamados ignorados permanentemente
    IgnoredTicketIds = @(
        '35167426'
    )

    # Detectar chamados de criação de usuário
    SubjectKeywords = @(
        'criação de usuário'
        'criacao de usuario'
        'criar usuário'
        'criar usuario'
        'criação de usuario'
    )

    CategoryPrimary = @('Usuário', 'Usuario')
    CategorySecondary = @('ARGUS')

    # Padrões de categoria combinada (ex.: "Usuário/ARGUS" no Milvus)
    CategoryCombinedPatterns = @(
        'Usuario/ARGUS'
        'Usuário/ARGUS'
        'Usuario/Argus'
    )

    # Status abertos/em atendimento (1=Aberto, 2=Em atendimento, 3=Aguardando, 4=Pendente)
    OpenStatusIds = @(1, 2, 3, 4)

    # Mapeamento: texto que o RH escreve no chamado -> grupo AD
    PermissaoRhAliases = @{
        'ARGUS_POSTO_FIXO'      = 'SG.ARGUS.USER.POSTO.FIXO'
        'ARGUS POSTO FIXO'      = 'SG.ARGUS.USER.POSTO.FIXO'
        'ARGUS-POSTO-FIXO'      = 'SG.ARGUS.USER.POSTO.FIXO'
        'POSTO FIXO'            = 'SG.ARGUS.USER.POSTO.FIXO'
        'ARGUS_MOTORIZADO'      = 'SG.ARGUS.MOTORIZADO'
        'ARGUS MOTORIZADO'      = 'SG.ARGUS.MOTORIZADO'
    }

    # Arquivo de controle de chamados já processados
    StateFile = 'data\milvus-processed.json'

    # Retorno automático ao chamado após criar usuário (ajuste Endpoint conforme developers.milvus.com.br)
    TicketReply = @{
        Enabled  = $true
        Endpoint = 'chamado/interacao'
    }

    # E-mail opcional (deixe vazio para desabilitar)
    NotificationEmail = @{
        Enabled  = $false
        SmtpServer = ''
        From     = ''
        To       = @()
    }
}
