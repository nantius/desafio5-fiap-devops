# SLI, SLO e SLA: donation-service

O `donation-service` é o caminho crítico da SolidaryTech. Se ele falha, a doação não acontece. Este documento define formalmente como a confiabilidade dele é medida, qual é o objetivo interno e o que é prometido às ONGs parceiras.

> **Estado do SLO: violado em 26/12/2026, durante a fase de hardening.** O SLO de disponibilidade de 99,9 % em 30 dias **não foi cumprido** na janela que inclui o primeiro deploy na AWS (26/12/2026), por causa de uma cadeia de defeitos de configuração que o incidente revelou e que já foi corrigida (ver [post-mortem](../postmortems/2026-12-26-primeiro-deploy-aws.md) e a seção "Apuração do SLO" abaixo). A meta **não foi reduzida** para acomodar o resultado: o SLO continua em 99,9 %, e a violação fica registrada como aconteceu. O SLA de 99,5 % com as ONGs foi mantido.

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

## Apuração do SLO no ambiente de laboratório (26/12/2026 a 01/01/2027)

**Resultado: o SLO de disponibilidade (99,9 % em 30 dias) não foi cumprido na janela que inclui 26/12, e o SLA (99,5 %) foi mantido.** O dashboard confirma o SLO violado: SLI de 30 dias em 97,567 % e o alerta `DonationErrorBudgetExhausted` em *firing* depois do ensaio de 01/01.

**Contexto: fase de hardening.** O incidente de 26/12 ocorreu no **primeiro deploy** da plataforma na AWS, ainda na fase de hardening do ambiente: tráfego sintético do gerador de carga, sem doadores reais, e com defeitos que só aparecem rodando no cluster real (os testes locais usavam o docker-compose, que escondia a diferença). A equipe avaliou baixar o SLO para 99 % depois do ensaio e **decidiu manter 99,9 %**, por três razões: o ensaio mostrou que o sistema, corrigido, cabe na meta (um deploy defeituoso custa ~7 % do budget, e o budget comporta cerca de 13 incidentes assim por mês); um SLO de 99 % ficaria mais frouxo que o SLA de 99,5 % prometido às ONGs, invertendo a hierarquia; e reduzir a meta por causa de um resultado ruim, sem mudar a capacidade do sistema, esconderia o aprendizado. A meta de 99,9 % continua condicionada a um passo de arquitetura já identificado: o RDS do `donation-service` em Multi-AZ (`donation_db_multi_az = true`), porque o RDS single-AZ tem referência de 99,5 % na AWS.

| Incidente | Duração do impacto | Erros 5xx | Parte do budget de 30 dias |
|---|---|---:|---:|
| Primeiro deploy na AWS (26/12): rollback indevido, bancos sem tabelas, observabilidade sem nó ([post-mortem](../postmortems/2026-12-26-primeiro-deploy-aws.md)) | ~1 h 48 min | ~26 mil (estimativa) | ~250 % |
| Ensaio de rollback (01/01): falha proposital, recuperação automática ([mttr.md](mttr.md)) | 7 min 03 s | 723 (medido) | ~7 % |
| **Total na janela** | | **~26,6 mil** | **~2,6× o budget** |

- **SLO violado:** ~26,6 mil erros contra ~10,4 mil permitidos (0,1 % de ~10,4 milhões de requisições em 30 dias, a ~4 req/s do gerador de carga). Disponibilidade estimada da janela: ~99,74 %.
- **SLA mantido:** o SLA de 99,5 % admite ~52 mil erros no mês. Com ~26,6 mil, a disponibilidade de ~99,74 % ainda cumpre o compromisso com as ONGs. É exatamente a margem de segurança que o SLA abaixo do SLO existe para dar.
- **Política de error budget aplicada:** com o budget esgotado, só entram correções de confiabilidade. Tudo o que entrou desde 26/12 foi isso: guards do rollback automático, schema criado pela própria aplicação, nós em AZs fixas, alertas de DR corrigidos, `lab-wake.sh`, dashboards e rightsizing. Nenhuma funcionalidade nova.
- **Lição da política:** o ensaio de 01/01 consumiu ~7 % do budget em uma janela que já estava esgotada. Em produção, ensaios de falha só devem rodar com budget restante acima de 50 % (faixa de "deploys normais"), ou em um ambiente de staging.

**Limites desta apuração.** (1) O Prometheus do laboratório é recriado a cada subida do ambiente, e a janela de 30 dias do dashboard só tem a história desde a última subida (cerca de 1 h de dados). Por isso o painel mostra o budget muito além de esgotado (−5317 %), enquanto o consumo real do ensaio foi ~7 %. (2) Os números de 26/12 são estimados a partir do tempo de indisponibilidade do post-mortem e do tráfego do gerador de carga, porque as métricas daquela época foram apagadas com o `destroy`. (3) O tráfego é sintético: em produção, o peso de um incidente no budget depende do volume real de doações.

## Onde ver

- **Grafana:** dashboard *SolidaryTech / SLO - donation-service*, exclusivo para SLOs e error budget. Fonte: `gitops/platform/monitoring/dashboards/slo-donation-service.json`.
- **Grafana:** dashboard *SolidaryTech / Golden Signals*, com tráfego, erros, latência e saturação dos 3 serviços.
- **Regras:** `gitops/platform/monitoring/rules-slo.yaml`.
