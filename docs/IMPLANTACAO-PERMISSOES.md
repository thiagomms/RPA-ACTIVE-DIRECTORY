# Implantação — Permissões e execução como Administrador

## Erro "Acesso negado"

Pode ser **duas coisas diferentes**:

| Causa | O que significa |
|-------|-----------------|
| **1. UAC / PowerShell sem elevação** | Sessão normal do Windows, sem "Executar como administrador" |
| **2. Permissão no Active Directory** | Conta Windows não tem direito de **criar usuário na OU** ou **alterar grupo SG.ARGUS.*** |

O UAC sozinho **não basta** se a conta logada não for delegada no AD (ex.: usuário comum do domínio).

---

## Implantação recomendada (TI)

### Opção A — Atalho elevado (mais simples)

1. Crie atalho para:
   ```text
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\...\scripts\Start-AccessPortal-AsAdmin.ps1"
   ```
2. Propriedades do atalho → **Avançado** → marque **Executar como administrador**
3. TI abre o portal por esse atalho

Ou execute direto:

```powershell
cd "C:\Users\thiago.mendes\Desktop\RPA-ACTIVE-DIRECTORY\scripts"
.\Start-AccessPortal-AsAdmin.ps1
```

Confirme o **UAC** quando aparecer.

---

### Opção B — Conta de serviço no AD (produção)

Para não depender de conta pessoal de admin:

1. Criar conta de serviço, ex.: `svc.rpa.ad@lacerdapar.intranet`
2. **Delegar permissões** no AD (sem Domain Admin):

| Onde | Permissão |
|------|-----------|
| OU `OU=ARGUS,OU=Argus,OU=_Usuarios,...` | Criar objetos de usuário |
| Grupos `SG.ARGUS.*` | Gravação em **Membro de** |
| (opcional) | Redefinir senha em usuários existentes |

3. Agendar **Tarefa do Windows**:
   - Executar: `Watch-MilvusTickets.ps1`
   - Executar com: `svc.rpa.ad`
   - Executar com privilégios mais altos: **Sim**

---

### Opção C — Delegação para grupo TI (sem conta de serviço)

No **Usuários e Computadores do AD**:

1. OU `_Usuarios\Argus\ARGUS` → Propriedades → **Delegação**
2. Assistente → Adicionar grupo **TI_ARGUS** (ou similar)
3. Tarefa: **Criar, excluir e gerenciar contas de usuário**
4. Repetir para OU de grupos `Grupos de Seguranca\Argus` → **Gerenciar membros do grupo**

---

## Checklist antes de criar usuário

```powershell
# 1) PowerShell elevado?
([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).
  IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

# 2) Módulo AD ok?
Import-Module ActiveDirectory
Get-ADOrganizationalUnit -Identity "OU=ARGUS,OU=Argus,OU=_Usuarios,DC=lacerdapar,DC=intranet"

# 3) Teste se CONSEGUE criar (DryRun do script)
.\New-ADUsersFromCsv.ps1 -CsvPath "..\data\exemplo-usuarios.csv" -DryRun
```

Se (1) for `False` → use `Start-AccessPortal-AsAdmin.ps1`  
Se (1) for `True` e ainda der **Acesso negado** → falta **delegação no AD** (Opção B ou C)

---

## Resumo

```text
RH / Milvus → Portal ou Watch-MilvusTickets
                    ↓
         PowerShell ELEVADO (UAC Admin)
                    ↓
         Conta com permissão na OU ARGUS + grupos SG.ARGUS.*
                    ↓
              Active Directory
```

Para o seu caso (`apolo.mendes` + `SG.ARGUS.SUPERVISOR.MOTORIZADO`):

1. Rode `.\Start-AccessPortal-AsAdmin.ps1` e confirme o UAC
2. Se persistir "Acesso negado", peça ao AD a delegação na OU ARGUS e no grupo supervisor
