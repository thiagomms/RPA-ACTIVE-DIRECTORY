@{

    # Fila compartilhada — MESMO caminho em todas as máquinas (RH + TI)

    QueueRoot = 'G:\BRASILIA\SUPORTE\RPA-AD\solicitacoes'



    # Fallback quando G: nao existe (sessao Administrador) — net use G: -> \\FILES\ARQUIVOS$

    QueueRootUnc = '\\FILES\ARQUIVOS$\BRASILIA\SUPORTE\RPA-AD\solicitacoes'



    PendenteFolder    = 'pendentes'

    ProcessadaFolder  = 'processadas'

    RejeitadaFolder   = 'rejeitadas'

    RequestLogFolder  = 'logs'



    # Historico CSV — pasta irma de 'solicitacoes' em RPA-AD\historico\

    HistoricoFolder    = 'historico'

    HistoricoCsvFile   = 'solicitacoes-historico.csv'

}


