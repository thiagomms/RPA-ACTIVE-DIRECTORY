# Arquitetura — Portal de Acessos ARGUS / AD

Conforme `Resumo_Conversa_Forms_AD_ARGUS.txt`.

## Fluxo final

```text
Milvus (chamado RH)
    ↓ API REST (token)
Watch-MilvusTickets.ps1 / Portal TI
    ↓ Aprovação (Aprovar | Editar | Rejeitar)
PowerShell + New-ADUsersFromCsv.ps1
    ↓
Active Directory
    ↓
Retorno ao chamado Milvus + auditoria
```

## Como iniciar

```powershell
cd "C:\Users\thiago.mendes\Desktop\RPA-ACTIVE-DIRECTORY\scripts"

# Portal gráfico TI (criar / senha / permissão / Milvus)
.\Show-AccessManagementPortal.ps1

# Monitor Milvus (popup de aprovação por chamado)
$env:MILVUS_TOKEN = 'seu_token'
.\Watch-MilvusTickets.ps1 -Once
```

## Funcionalidades implementadas

| Requisito | Onde |
|-----------|------|
| Criar usuário | Portal + Milvus + `New-ADUsersFromCsv.ps1` |
| Trocar senha | Portal → `Set-ADUserAccountPassword` |
| Atualizar permissão (Membro de) | Portal → add/remove grupo SG.ARGUS* |
| Login sem números (fallback) | `ADUserHelper.ps1` |
| Verificar login no AD | Botão "Verificar no AD" no popup |
| Senha sugerida GM@2026 | `Settings.psd1` + botão "Sugerir senha" |
| Grupos SG.ARGUS* | `Get-ADArgusSecurityGroups` |
| Aprovação TI com edição | `Show-MilvusTicketApprovalDialog.ps1` |
| Auditoria | `logs\auditoria-YYYYMMDD.jsonl` |
| Retorno Milvus | `Add-MilvusTicketReply` |

## Regras de login

Para **Guilherme Batista Martins**:

1. `guilherme.martins`
2. `guilherme.batista`
3. `guilherme.batista.martins`

Nunca usa sufixo numérico.

## Arquivos principais

| Arquivo | Função |
|---------|--------|
| `Show-AccessManagementPortal.ps1` | Interface TI |
| `ADUserHelper.ps1` | AD: login, senha, grupos |
| `Watch-MilvusTickets.ps1` | Monitor Milvus |
| `Write-AccessAuditLog.ps1` | Auditoria |
| `MilvusApiClient.ps1` | API REST Milvus |
