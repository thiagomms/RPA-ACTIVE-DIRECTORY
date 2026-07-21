# Portal de Acessos ARGUS — Active Directory

<p align="center">
  <img src="assets/Logo-Bsb.png" alt="Logo Brasília" width="180">
</p>

Automação e portal interno para gestão de acessos no Active Directory: criação, senha, permissões, edição e solicitação de exclusão — com autenticação via conta de domínio e auditoria.

**Repositório:** [thiagomms/RPA-Active-Directory](https://github.com/thiagomms/RPA-Active-Directory)

---

## Visão geral

Portal Windows Forms para o time operacional/DP gerenciar usuários no AD sem digitar senha de administrador no dia a dia. A conta de domínio fica em `config/PortalAdmin.psd1` (não versionada).

### Menu principal

<p align="center">
  <img src="assets/imagem.png" alt="Menu - Gerenciamento de Acessos ARGUS / AD" width="520">
</p>

Operações disponíveis:

- Criar Usuário
- Trocar Senha
- Gerenciar Permissão
- Localizar Usuário
- Editar Usuário
- Solicitar Exclusão de Usuário

### Tela de edição

<p align="center">
  <img src="assets/imagem%20(1).png" alt="Editar Usuário - localizar e atualizar dados no AD" width="720">
</p>

Na edição é possível localizar por login ou nome, alterar dados, login/UPN (`@brasiliaseg.com.br`), desbloquear conta, forçar troca de senha, senha nunca expira e aplicar nova senha.

---

## Como iniciar

```powershell
cd ".\scripts"
.\Start-AccessPortal-AsAdmin.ps1
```

Ou use o atalho / `Portal-Acessos-Admin.bat`.

---

## Configuração

1. Copie o exemplo de credenciais:
   ```powershell
   copy config\PortalAdmin.psd1.example config\PortalAdmin.psd1
   ```
2. Edite `PortalAdmin.psd1` com a conta AD (SamAccountName + senha).
3. Ajuste `config\Settings.psd1` (logs, share, ambiente).

> **Não versionar** `PortalAdmin.psd1` nem logs com dados reais.

---

## Estrutura

| Pasta | Conteúdo |
|-------|----------|
| `scripts/` | Portal, autenticação, provisionamento, publicação |
| `config/` | Settings, grupos, filas (e example de PortalAdmin) |
| `docs/` | Arquitetura e implantação |
| `deploy/` | Atalhos e orientações de publicação |
| `assets/` | Logos e capturas de tela |

---

## Segurança

- Credenciais só em `PortalAdmin.psd1` local
- Conta AD com delegação mínima necessária
- Auditoria em logs (`auditoria-*.jsonl`)

---

## Documentação

- [Arquitetura do portal](docs/ARQUITETURA-PORTAL-AD.md)
- [Implantação e permissões](docs/IMPLANTACAO-PERMISSOES.md)
- [Formulário / ramificação](docs/FORMULARIO-RAMIFICACAO.md)
