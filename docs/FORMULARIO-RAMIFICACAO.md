# Formulário AD – Ramificação (Microsoft Forms)

Título sugerido: **FORMULÁRIO DE USUARIOS**  
Subtítulo: **Criação de usuário / Troca de senha / Atualização de permissão**

> Use **Formulário** (não Quiz). Marque campos com * como **Obrigatória**.

---

## Estrutura completa das perguntas

| # | Pergunta | Tipo | Obrigatório | Observação |
|---|----------|------|-------------|------------|
| 1 | Tipo de solicitação | Escolha | Sim | Início da ramificação |
| 2 | Nome completo | Texto | Sim | Só criação |
| 3 | Primeiro nome | Texto | Sim | Só criação |
| 4 | Sobrenome | Texto | Sim | Só criação |
| 5 | Departamento | Texto | Não | Só criação |
| 6 | Cargo | Texto | Não | Só criação |
| 7 | Permissão / grupo | Escolha | Sim | Criação e alteração |
| 8 | Usuário modelo (copiar acessos de) | Texto | Não | Ex.: joao.silva |
| 9 | Qual é o login? | Texto | Sim | Senha / permissão |
| 10 | Observações | Texto longo | Não | Todas as rotas |
| 11 | Mensagem final | Texto (descrição) | — | Confirmação |

---

## Pergunta 1 – Tipo de solicitação (opções)

```
○ Criar novo usuário
○ Trocar senha
○ Alterar permissão / grupo
```

---

## Pergunta 7 – Permissão / grupo (opções no Forms)

Use **sem duplicatas**:

```
○ ARGUS - Posto Fixo
○ ARGUS - Motorizado
○ ARGUS - Cliente
○ ARGUS - Cliente Rodovia
○ ARGUS - Infraestrutura
○ ARGUS - Mesa de Controle
○ ARGUS - Supervisor Motorizado
○ ARGUS - Usuário CMG
○ ARGUS - Usuário CMG Cliente
○ ARGUS - Usuário CML
○ Outra (informar na observação)
```

Mapeamento técnico: `config\Grupos-OP.psd1`

---

## Diagrama de ramificação

```mermaid
flowchart TD
    A[1. Tipo de solicitação] -->|Criar novo usuário| B[2. Nome completo]
    A -->|Trocar senha| I[9. Qual é o login?]
    A -->|Alterar permissão| I

    B --> C[3. Primeiro nome]
    C --> D[4. Sobrenome]
    D --> E[5. Departamento]
    E --> F[6. Cargo]
    F --> G[7. Permissão / grupo]
    G --> H[8. Usuário modelo opcional]
    H --> J[10. Observações]
    J --> K[11. Mensagem final]

    I -->|Trocar senha| J
    I -->|Alterar permissão| G
    G -->|Alterar permissão| J

    K --> L[Fim / Enviar]
```

---

## Como configurar no Microsoft Forms

### Passo 1 – Criar todas as perguntas
Crie as perguntas **2 a 11** antes de configurar ramificação.

### Passo 2 – Ramificação da pergunta 1
1. Pergunta **1. Tipo de solicitação**
2. **`...` → Ramificação**

| Opção | Ir para |
|-------|---------|
| Criar novo usuário | **2. Nome completo** |
| Trocar senha | **9. Qual é o login?** |
| Alterar permissão / grupo | **9. Qual é o login?** |

### Passo 3 – Ramificação da criação

| Pergunta | Ir para |
|----------|---------|
| 2. Nome completo | 3. Primeiro nome |
| 3. Primeiro nome | 4. Sobrenome |
| 4. Sobrenome | 5. Departamento |
| 5. Departamento | 6. Cargo |
| 6. Cargo | **7. Permissão / grupo** |
| 7. Permissão / grupo | 8. Usuário modelo |
| 8. Usuário modelo | 10. Observações |
| 10. Observações | 11. Mensagem final |
| 11. Mensagem final | **Fim do formulário** |

### Passo 4 – Ramificação login

| Pergunta | Ir para |
|----------|---------|
| 9. Qual é o login? | 10. Observações *(trocar senha)* |

Para **alterar permissão**, na pergunta 9 configure:

| Opção / regra | Ir para |
|---------------|---------|
| Após login | **7. Permissão / grupo** |
| 7. Permissão / grupo | 10. Observações |
| 10. Observações | 11. Mensagem final |

> **Limitação do Forms:** a pergunta 9 atende duas rotas. Se não der para separar, use **dois formulários** (Criação | Alterações) ou peça na observação: *"Só trocar senha"*.

---

## Correções no formulário atual

1. Remover **duplicatas** (Motorizado e Posto Fixo repetidos)
2. Remover subtítulo `SG.ARGUS.USER.POSTO.FIXO` da pergunta
3. **Login** só em Trocar senha / Alterar permissão — **não** na criação
4. Modo **Formulário**, não Quiz

---

## Exemplo – Criar usuário (Marilene)

| Campo | Valor |
|-------|-------|
| Tipo | Criar novo usuário |
| Nome completo | MARILENE PEREIRA EVANGELISTA |
| Primeiro nome | MARILENE |
| Sobrenome | PEREIRA EVANGELISTA |
| Permissão | ARGUS - Posto Fixo |

**Script gera:** `marilene.evangelista` / `MT@2024` / `SG.ARGUS.USER.POSTO.FIXO`
