@{

    # Fila compartilhada - UNICO ponto (Operacional + painel TI no SUPORTE)
    # O painel em G:\BRASILIA\SUPORTE\RPA-AD le/grava esta fila do Operacional.
    QueueRoot = 'G:\BRASILIA\OPERACIONAL\ARGUS\solicitacoes'

    # Fallback quando G: nao existe (sessao Administrador) - net use G: -> \\FILES\ARQUIVOS$
    QueueRootUnc = '\\FILES\ARQUIVOS$\BRASILIA\OPERACIONAL\ARGUS\solicitacoes'

    PendenteFolder    = 'pendentes'
    ProcessadaFolder  = 'processadas'
    RejeitadaFolder   = 'rejeitadas'
    RequestLogFolder  = 'logs'

    # Historico CSV (mesmo arquivo visto pelo painel do Operacional)
    # G:\BRASILIA\OPERACIONAL\ARGUS\historico\solicitacoes-historico.csv
    HistoricoFolder    = 'historico'
    HistoricoCsvFile   = 'solicitacoes-historico.csv'

}
