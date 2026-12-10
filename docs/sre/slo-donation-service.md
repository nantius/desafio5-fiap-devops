# SLI, SLO e SLA: donation-service

O `donation-service` é o caminho crítico da SolidaryTech. Se ele falha, a doação não acontece. Este documento define formalmente como a confiabilidade dele é medida, qual é o objetivo interno e o que é prometido às ONGs parceiras.

| Termo | O que é | Quem usa |
|---|---|---|
| **SLI** (indicador) | Medida da experiência do doador, calculada a partir das métricas do serviço | Engenharia |
| **SLO** (objetivo) | Meta interna para o SLI em uma janela de tempo | Engenharia e produto |
| **SLA** (acordo) | Compromisso externo com as ONGs, mais folgado que o SLO, com consequência se violado | Diretoria e ONGs |

## SLIs (baseados nas Golden Signals)

### SLI 1: Disponibilidade (sinal de erros)

> Proporção de requisições à API de doações (`/donations`) respondidas **sem erro de servidor (5xx)**.

```promql
1 - (
  sum(rate(http_requests_total{job="donation-service", route="/donations", code=~"5.."}[30d]))
  /
  sum(rate(http_requests_total{job="donation-service", route="/donations"}[30d]))
)
```

- **Respostas boas:** 2xx, 3xx e 4xx. Um 4xx indica payload inválido enviado pelo cliente, ou seja, o serviço funcionou corretamente ao recusar.
- **Respostas ruins:** 5xx. Exemplos: banco indisponível, timeout, erro interno.
- **Ponto de medição:** o próprio serviço (middleware `instrument` em `apps/donation-service/telemetry.go`), coletado pelo Prometheus a cada 15 s.

### SLI 2: Latência (sinal de latência)

> Proporção de **registros de doação** (`POST /donations`) respondidos em **até 300 ms**.

```promql
sum(rate(http_request_duration_seconds_bucket{job="donation-service", route="/donations", method="POST", le="0.3"}[30d]))
/
sum(rate(http_request_duration_seconds_count{job="donation-service", route="/donations", method="POST"}[30d]))
```

O SLI usa uma proporção com limiar, não uma média nem um p99, porque assim o cálculo de error budget fica igual ao do SLI 1. O limiar de 300 ms corresponde ao bucket `le="0.3"` do histograma, então o valor é exato, sem interpolação.

## SLOs

| SLI | SLO | Janela | Error budget | Em tempo |
|---|---|---|---|---|
| Disponibilidade | **99,9 %** | 30 dias móveis | 0,1 % das requisições | ~43 min/mês de indisponibilidade total |
| Latência (POST ≤ 300 ms) | **99 %** | 30 dias móveis | 1 % dos registros | ~7 h/mês com todas as doações lentas |

**Por que esses números:**
- **Disponibilidade 99,9 %:** o ponto de falha único é o RDS single-AZ, cuja disponibilidade de referência da AWS é 99,5 %. A meta de 99,9 % só se sustenta porque as falhas do banco costumam ser curtas (manutenção e failover) e por causa do plano de DR. Para subir a meta para 99,95 %, o RDS precisa ser Multi-AZ (`donation_db_multi_az = true`), o que dobra o custo da instância. A decisão fica registrada no relatório de FinOps.
- **Latência 99 % em 300 ms:** no ambiente local, o registro leva ~2 ms (INSERT + resposta). Os 300 ms dão margem para a rede, para a latência do RDS e para picos. Acima disso, o doador percebe lentidão no checkout.

### Política de error budget

| Budget restante (30 dias) | Ação |
|---|---|
| > 50 % | Deploys normais |
| 25 % a 50 % | Deploys com revisão extra e canário manual (1 réplica primeiro) |
| < 25 % | Apenas correções de confiabilidade e segurança |
| Esgotado (0 %) | Congelamento de funcionalidades até o budget voltar a ser positivo. O alerta `DonationErrorBudgetExhausted` dispara. |

## SLA com as ONGs parceiras

| Compromisso | Valor | Medição |
|---|---|---|
| Disponibilidade mensal da API de doações | **99,5 %** (≈ 3 h 36 min/mês) | SLI 1, mês calendário |
| Tempo de resposta a incidentes críticos (SEV1) | 15 minutos para reconhecimento e 1 hora para a primeira comunicação | Registro do incidente (ver docs/itsm) |
| Perda de doações confirmadas | Nenhuma doação confirmada (HTTP 201) é perdida (RPO de doações) | PCN (docs/dr) |

Se o SLA for violado, a SolidaryTech publica um relatório de incidente (post-mortem) às ONGs afetadas em até 5 dias úteis, com causa raiz e plano de ação. Como a SolidaryTech é sem fins lucrativos, a compensação é de transparência e prioridade de correção, não financeira.

**SLA abaixo do SLO:** a diferença entre 99,9 % e 99,5 % é a margem de segurança. A equipe é alertada e age (SLO) bem antes de o compromisso externo (SLA) correr risco.

## Alertas (multi-window, multi-burn-rate)

Burn rate é a velocidade com que o budget está sendo consumido. Burn rate 1 esgota o budget exatamente em 30 dias.

| Alerta | Condição | Severidade | Significado |
|---|---|---|---|
| `DonationAvailabilityBudgetBurnFast` | burn > 14,4× em 1 h **e** em 5 min | critical (page) | 2 % do budget mensal consumido em 1 hora |
| `DonationAvailabilityBudgetBurnSlow` | burn > 6× em 6 h **e** em 30 min | critical (page) | 5 % do budget em 6 horas |
| `DonationAvailabilityBudgetBurnTrend` | burn > 1× em 3 d **e** em 6 h | warning (ticket) | Tendência de violar o SLO no mês |
| `DonationLatencyBudgetBurnFast` / `Slow` | mesmas janelas, SLI de latência | critical | Doações lentas |
| `DonationErrorBudgetExhausted` | budget restante < 0 | warning | Aplicar a política de error budget |
| `DonationServiceDown` | nenhuma réplica respondendo por 2 min | critical | Doações paradas. Os alertas de burn rate do serviço são suprimidos para não duplicar o page. |

A janela curta (5 min ou 30 min) garante que o alerta pare logo que o problema é resolvido, em vez de continuar disparando por 1 hora com dados antigos. O comportamento é testado em `gitops/platform/monitoring/tests/slo.test.yaml` (`promtool test rules`), que roda no CI.

## Onde ver

- **Grafana:** dashboard *SolidaryTech / SLO - donation-service*, exclusivo para SLOs e error budget. Fonte: `gitops/platform/monitoring/dashboards/slo-donation-service.json`.
- **Grafana:** dashboard *SolidaryTech / Golden Signals*, com tráfego, erros, latência e saturação dos 3 serviços.
- **Regras:** `gitops/platform/monitoring/rules-slo.yaml`.
