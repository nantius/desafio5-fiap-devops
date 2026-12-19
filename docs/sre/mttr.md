# MTTR: como a observabilidade e a automação reduzem o tempo de recuperação

**MTTR** (Mean Time To Recovery) é o tempo médio entre o início de uma falha e a volta ao normal. Ele é a soma de quatro fases, e cada peça da plataforma ataca uma delas:

```
início da falha ─► DETECTAR ─► RECONHECER ─► DIAGNOSTICAR/MITIGAR ─► VERIFICAR ─► normal
                    MTTD        MTTA              MTTM                   MTTV
```

| Fase | Sem observabilidade | Com a plataforma | O que age |
|---|---|---|---|
| **Detectar (MTTD)** | Descoberta por reclamação de ONG ou doador | Alerta em minutos, mesmo com poucos erros absolutos | Alertas de **burn rate** em duas janelas (curta e longa), alertas preditivos, Datadog Watchdog |
| **Reconhecer (MTTA)** | Alguém precisa ver o e-mail/mensagem | Notificação imediata no Discord com resumo e link do runbook | Alertmanager → Discord |
| **Diagnosticar e mitigar (MTTM)** | Procurar logs em cada pod; adivinhar a causa | 1 painel de SLO mostra *qual* SLI queima; trace mostra *onde* (banco, SQS); log e trace se ligam por `trace_id`; **o rollback do último deploy é automático** | Grafana, Datadog APM, Loki, runbook, `self-healing` + ArgoCD |
| **Verificar (MTTV)** | Teste manual | O burn rate de 5 min cai sozinho para ~0 e o alerta "resolvido" chega ao canal | Mesmas regras de SLO |

## Evidência medida: cadeia de alertas e automação (ambiente local)

Teste de falha injetada: com tráfego sintético constante (k6, ~5 req/s), o PostgreSQL do `donation-service` foi parado. A mesma configuração de regras e roteamento que roda no cluster (`gitops/platform/monitoring`, `values.yaml` do Alertmanager) foi usada.

| Evento | Horário (UTC) | Decorrido |
|---|---|---:|
| Falha injetada (PostgreSQL parado) | 17:48:13 | 0 |
| Alertas `DonationAvailabilityBudgetBurnFast` e `DonationLatencyBudgetBurnFast` em *firing* no Alertmanager, roteados a `oncall` | antes de 17:51:06 | < 2 min 53 s |
| **Ação do `self-healing` registrada** (rollback solicitado, em modo simulação) | **17:51:06** | **2 min 53 s** |
| Segundo alerta, mesmo serviço: **suprimido pelo cooldown** (sem ação duplicada) | 17:51:06 | |
| `ngo-service` com banco fora do ar responde 500 em | | **3,9 s** (antes da correção ficava pendurado até o timeout do cliente) |
| Banco religado; primeira doação aceita (HTTP 201) | em até 45 s | |

Isso mede **MTTD + MTTA + decisão automática** em menos de 3 minutos, sem intervenção humana. O limite de ~3 minutos vem das próprias regras: janela curta de 5 min com `for: 2m` evita falso positivo e ainda assim detecta uma falha total em menos de 3 minutos.

**Reprodução:** `docker compose --profile observability up -d`, esperar 90 s de tráfego, `docker compose stop postgres` e acompanhar o Alertmanager em http://localhost:9093 e o log do `self-healing` (`docker compose logs -f self-healing`). A ação do `self-healing` local é simulada (`DRY_RUN`); no cluster, ela dispara o workflow `self-heal`.

## O que ainda precisa ser medido no cluster (depois do primeiro deploy)

O rollback real ainda não foi exercitado (precisa de um commit de deploy para reverter). Roteiro de medição, que também serve de demonstração no vídeo:

1. Publicar uma versão do `donation-service` que falha (por exemplo, uma imagem com `DATABASE_URL` inválida) por commit na `main`: o pipeline faz o deploy.
2. Anotar o horário do commit de deploy (**T0**, início da falha) e acompanhar:
   - Alerta no Discord (**T0 + MTTD**);
   - Workflow `self-heal` na aba Actions e o commit `rollback(donation-service): ...`;
   - ArgoCD aplicando a versão anterior (**T0 + MTTM**);
   - Painel de SLO voltando a verde (**T0 + MTTR**).
3. Preencher a tabela:

| Fase | Horário | Duração |
|---|---|---:|
| Falha (deploy defeituoso) | | |
| Alerta *firing* (Discord) | | |
| Rollback disparado (Actions) | | |
| Versão anterior em produção (ArgoCD) | | |
| SLI normalizado (burn rate de 5 min < 1x) | | |
| **MTTR total** | | |

Meta de referência: MTTR de um deploy defeituoso abaixo de **10 minutos** sem intervenção humana (detecção ~3 min, GitHub Actions ~1 min, sincronização do ArgoCD ~1 min, normalização das janelas de burn rate ~3 min).

## Outros mecanismos que encurtam a recuperação

- **Probes de readiness (`/ready`)**: pod sem banco sai do balanceamento sozinho; evita erro em cascata.
- **HPA e PDB** no `donation-service` (2 a 8 réplicas, mínimo 1 disponível em manutenção): falha de nó ou pico de tráfego não vira incidente.
- **Rolling update sem indisponibilidade** (`maxUnavailable: 0`): um deploy ruim nunca remove a versão boa antes de a nova ficar pronta.
- **Runbook por alerta** com ação para cada sintoma ([donation-service-slo.md](../runbooks/donation-service-slo.md)).
- **GitOps**: o rollback é um `git revert`: auditável, rápido e sem acesso ao cluster.
- **Failover de região** com 1 comando e RTO de 1 hora ([pcn.md](../dr/pcn.md)).
