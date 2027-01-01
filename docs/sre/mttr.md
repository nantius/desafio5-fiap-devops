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

## Medição no cluster: ensaio de rollback (01/01/2027)

O rollback real foi exercitado na AWS, de ponta a ponta e sem intervenção humana. Roteiro usado:

1. Publicar uma versão do `donation-service` que falha por commit na `main` (commit `ef1a920`): uma "análise antifraude" que consulta uma variável de ambiente inexistente e devolve HTTP 500 para toda doação acima de R$ 200 (~60 % das doações do gerador de carga). A falha é de propósito realista: passa nos testes unitários, no lint e na readiness. Um `DATABASE_URL` inválido, por exemplo, não serviria: os pods novos falham na readiness e o rolling update mantém a versão boa, sem erro algum.
2. Anotar o horário do commit de deploy (**T0**, início da falha) e acompanhar:
   - Alerta no Discord (**T0 + MTTD**);
   - Workflow `self-heal` na aba Actions e o commit `rollback(donation-service): ...`;
   - ArgoCD aplicando a versão anterior (**T0 + MTTM**);
   - Painel de SLO voltando a verde (**T0 + MTTR**).
3. Preencher a tabela:

| Fase | Horário (UTC-3) | Desde o início do impacto |
|---|---|---:|
| Push do commit defeituoso (T0) | 09:51:32 | |
| Pipeline concluído e commit `deploy(donation-service): sha-ef1a920` | 09:56:35 | |
| **Início do impacto**: ArgoCD troca os pods e os erros começam | 09:59:13 | 0 |
| `DonationAvailabilityBudgetBurnFast` *firing* (MTTD) | 10:03:16 | 4 min 03 s |
| Commit `rollback(donation-service)` pelo workflow `self-heal` | 10:03:51 | 4 min 38 s |
| ArgoCD pede a versão anterior (`sha-6181450`) | 10:05:57 | 6 min 44 s |
| **Versão anterior em produção, erros 5xx cessam (MTTR do serviço)** | 10:06:17 | **7 min 03 s** |
| Burn rate de 5 min volta a 0 e o alerta é resolvido | 10:11:08 | 11 min 55 s |

- **MTTR do serviço: 7 min 03 s**, dentro da meta de 10 min, sem intervenção humana. Do alerta ao rollback no Git foram 35 s.
- Os 11 min 55 s até o alerta resolver são dominados pela janela de 5 min da regra de burn rate, que esvazia sozinha.
- O maior trecho evitável é o intervalo entre o commit de rollback e a troca dos pods (2 min 06 s), que é o ciclo de consulta do ArgoCD ao Git (3 min por padrão). Um webhook do GitHub para o ArgoCD reduziria isso a segundos.
- Taxa de erro 5xx (janela de 5 min): 7 % no primeiro minuto, pico de 47,8 % às 10:04 e 0 % às 10:11. Total do ensaio: 723 erros.

**Consumo do error budget.** (O SLO de 99,9 % já estava violado na janela por causa do incidente de 26/12, ocorrido na fase de hardening; ver [slo-donation-service.md](slo-donation-service.md).) O painel mostra o budget esgotado (SLI de 30 dias em 5,4 %, alerta `DonationErrorBudgetExhausted` às 10:11:52), mas isso é um efeito da história curta do laboratório: a janela de 30 dias só tinha cerca de 1 hora de dados. Em regime, com ~4 req/s (~10,4 milhões de requisições e ~10,4 mil erros permitidos em 30 dias), os 723 erros consomem cerca de **7 % do budget mensal**, ou ~3 min dos 43,2 min de indisponibilidade total permitidos. A conta por tempo confirma: 7 min de incidente com ~45 % de erros equivalem a ~3,2 min.

Meta de referência: MTTR de um deploy defeituoso abaixo de **10 minutos** sem intervenção humana (detecção ~3 min, GitHub Actions ~1 min, sincronização do ArgoCD ~1 min, normalização das janelas de burn rate ~3 min). **Atingida: 7 min 03 s.**

## Outros mecanismos que encurtam a recuperação

- **Probes de readiness (`/ready`)**: pod sem banco sai do balanceamento sozinho; evita erro em cascata.
- **HPA e PDB** no `donation-service` (2 a 8 réplicas, mínimo 1 disponível em manutenção): falha de nó ou pico de tráfego não vira incidente.
- **Rolling update sem indisponibilidade** (`maxUnavailable: 0`): um deploy ruim nunca remove a versão boa antes de a nova ficar pronta.
- **Runbook por alerta** com ação para cada sintoma ([donation-service-slo.md](../runbooks/donation-service-slo.md)).
- **GitOps**: o rollback é um `git revert`: auditável, rápido e sem acesso ao cluster.
- **Failover de região** com 1 comando e RTO de 1 hora ([pcn.md](../dr/pcn.md)).
