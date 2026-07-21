# Arquitetura — Portal de Acessos ARGUS / AD



## Fluxo final



```text

RH na sessao Windows normal (ex.: PC do Guilherme)

    ↓ Portal abre tela esmaecida e autentica no AD (senha em PortalAdmin.psd1)

    ↓ Criar / senha / permissao / editar / excluir

Active Directory (conta de dominio delegada, ex.: thiagosantosadm)

    ↓

Auditoria em G:\BRASILIA\SUPORTE\RPA-AD\logs\

    (auditoria-*.jsonl + portal-sessao-*.log)

```



O RH **nao digita** senha de administrador. A conta AD fica em `config\PortalAdmin.psd1` (nao versionar no Git).



## Como iniciar



```powershell

cd "G:\BRASILIA\SUPORTE\RPA-AD\scripts"



# Ou duplo clique em Portal-Acessos-Admin.bat

.\Start-AccessPortal-AsAdmin.ps1

```



### Configurar credenciais (uma vez por ambiente)



```powershell

copy config\PortalAdmin.psd1.example config\PortalAdmin.psd1

# Edite PortalAdmin.psd1 com SamAccountName e Password da conta AD

```



## Funcionalidades implementadas



| Requisito | Onde |

|-----------|------|

| Autenticacao AD sem UAC local | `PortalAuth.ps1` + `PortalAdmin.psd1` |

| Criar usuario | Portal + `New-ADUsersFromCsv.ps1` |

| Trocar senha | Portal → `Set-ADUserAccountPassword` |

| Atualizar permissao (Membro de) | Portal → add/remove grupo SG.ARGUS* |

| Login sem numeros (fallback) | `ADUserHelper.ps1` |

| Verificar login no AD | Botao "Verificar no AD" |

| Senha sugerida | `Settings.psd1` + botao "Sugerir senha" |

| Grupos SG.ARGUS* | `Get-ADArgusSecurityGroups` |

| Auditoria compartilhada | `auditoria-YYYYMMDD.jsonl` (Maquina, UsuarioWindows, ContaAd) |

| Log de sessao do portal | `portal-sessao-YYYYMMDD.log` |



## Regras de login



Para **Guilherme Batista Martins**:



1. `guilherme.martins`

2. `guilherme.batista`

3. `guilherme.batista.martins`



Nunca usa sufixo numerico.



## Arquivos principais



| Arquivo | Funcao |

|---------|--------|

| `Portal-Acessos-Admin.bat` | Atalho para abrir o portal |

| `Start-AccessPortal-AsAdmin.ps1` | Inicializa portal + logs em G: |

| `PortalAuth.ps1` | Tela esmaecida + autenticacao AD |

| `config\PortalAdmin.psd1` | Conta/senha de dominio (local, nao commitar) |

| `Show-AccessManagementPortal.ps1` | Interface do portal |

| `ADUserHelper.ps1` | AD: login, senha, grupos (com -Credential) |

| `Write-AccessAuditLog.ps1` | Auditoria (pasta compartilhada) |

