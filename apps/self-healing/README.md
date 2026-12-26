# self-healing

Primeira resposta automática a um incidente. Recebe o webhook do Alertmanager e, para alertas críticos de SLO da lista de permissão, dispara um `repository_dispatch` no GitHub; o workflow `self-heal` reverte o último deploy do serviço afetado e o ArgoCD aplica a versão anterior.

Fluxo e justificativa: [docs/itsm/ciclo-de-vida-incidente.md](../../docs/itsm/ciclo-de-vida-incidente.md).

| Item | Valor |
|---|---|
| Linguagem | Go (somente biblioteca padrão) |
| Porta | 8080 |
| Estado | nenhum (o cooldown fica em memória; por isso 1 réplica) |

## Endpoints

| Rota | Descrição |
|---|---|
| `POST /alert` | Payload do webhook do Alertmanager |
| `GET /health`, `GET /ready` | Sondas |

## Variáveis de ambiente

| Variável | Descrição |
|---|---|
| `GITHUB_REPO` | `owner/repo` (obrigatória) |
| `GITHUB_TOKEN` | Token com permissão de escrita em *Contents*. Vazio = modo `DRY_RUN` |
| `DISCORD_WEBHOOK_URL` | Opcional: avisa cada ação no Discord |
| `HEAL_ALERTS`, `HEAL_SERVICES` | Listas de permissão de alertas e serviços |
| `COOLDOWN` | Intervalo mínimo entre ações no mesmo serviço (padrão 30m) |
| `DRY_RUN` | `true` apenas registra a ação |

## Desenvolvimento

```bash
go test ./...
```
