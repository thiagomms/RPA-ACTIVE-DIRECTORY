# Milvus - Integração com aprovação TI

## Configurar token (obrigatório)

**Nunca** coloque o token no código. Use variável de ambiente:

```powershell
# Sessão atual
$env:MILVUS_TOKEN = 'SEU_TOKEN_NOVO'

# Permanente (usuário Windows)
[Environment]::SetEnvironmentVariable('MILVUS_TOKEN', 'SEU_TOKEN_NOVO', 'User')
```

Gere o token em: Milvus → **Configurações → Token de API → Nova chave**

Documentação: [developers.milvus.com.br](https://developers.milvus.com.br/)

---

## Como usar

```powershell
cd "C:\Users\thiago.mendes\Desktop\RPA-ACTIVE-DIRECTORY\scripts"

# Monitorar e aprovar na tela (loop a cada 90s)
.\Watch-MilvusTickets.ps1

# Uma consulta só
.\Watch-MilvusTickets.ps1 -Once

# Chamado específico (ex.: #7263 - Edmilson)
.\Watch-MilvusTickets.ps1 -Once -TicketId 7263
```

---

## Fluxo

1. Consulta API `apiintegracao.milvus.com.br/api/chamado/listagem`
2. Filtra chamados como **"Criação de usuário argus"** (categoria Usuário / ARGUS)
3. Ignora chamados configurados em `config\Milvus.psd1` (`IgnoredTicketIds`)
4. Extrai do texto: **Nome**, **permissão** (ARGUS_POSTO_FIXO), **senha**
5. **Resolve login disponível no AD** (guilherme.martins → guilherme.batista → …)
6. **Popup na tela** para TI: editar login/senha/grupo, Verificar AD, Simular / Aprovar / Rejeitar
7. Se aprovado → `New-ADUsersFromCsv.ps1` + auditoria + retorno ao chamado Milvus

## Portal gráfico TI

```powershell
.\Show-AccessManagementPortal.ps1
```

Ver também: `docs\ARQUITETURA-PORTAL-AD.md`

---

## Exemplo de chamado (texto RH)

```
Por gentileza, solicito criação de usuário com a permissão ARGUS_POSTO_FIXO,
senha MT@2024, para o seguinte vigilante:
Nome: Edmilson Marcos da Silva
```

**Resultado automático:**

| Campo | Valor |
|-------|-------|
| Login | `edmilson.silva` |
| Senha | `MT@2024` (do chamado) ou `ES@2024` (auto) |
| Grupo | `SG.ARGUS.USER.POSTO.FIXO` |

---

## Arquivos

| Arquivo | Função |
|---------|--------|
| `config\Milvus.psd1` | Regras, mapeamento permissão, chamados ignorados |
| `Watch-MilvusTickets.ps1` | Script principal |
| `MilvusApiClient.ps1` | Cliente API |
| `MilvusTicketParser.ps1` | Lê texto do chamado |
| `Show-MilvusTicketApprovalDialog.ps1` | Popup de aprovação |
| `data\milvus-processed.json` | Chamados já tratados |

---

## Testar parser sem API

```powershell
. .\MilvusTicketParser.ps1
$config = Import-PowerShellDataFile ..\config\Milvus.psd1

Parse-MilvusUserCreationRequest `
  -Subject 'Criação de usuário argus' `
  -Description 'permissão ARGUS_POSTO_FIXO, senha MT@2024, Nome: Edmilson Marcos da Silva' `
  -PermissaoRhAliases $config.PermissaoRhAliases
```
