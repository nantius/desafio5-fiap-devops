# Rightsizing de CPU e memória

Os `requests` e `limits` dos pods foram ajustados com base no uso medido, não em estimativa. Eles ficam nos manifestos (`gitops/apps/*/base/deployment.yaml`) e o ArgoCD os aplica.

## Por que isso importa

- **Request** é o que o scheduler reserva no nó. Request alto demais desperdiça capacidade que a conta paga (um nó `t3.large` a mais custa ~US$ 61/mês). Request baixo demais gera pods sem reserva e vizinhos barulhentos.
- **Request de CPU** é também o denominador do HPA: com `averageUtilization: 70` e `request: 50m`, o HPA escala quando o uso médio passa de 35m.
- **Limit de memória** mata o pod (OOMKill) ao ser atingido. Deve ficar bem acima do uso normal e abaixo do que o nó aguenta.
- **Limit de CPU** apenas limita (throttling), não mata. Fica folgado para absorver picos curtos.

## Medição

Stack completa em containers (`docker compose --profile observability up -d`), com o gerador de carga k6 em duas intensidades. A imagem e o código são os mesmos que vão para o cluster. Uso lido com `docker stats`:

| Serviço | Memória (normal, 5 req/s) | Memória (pico, 80 req/s) | CPU no pico (% de 1 vCPU) |
|---|---|---|---|
| donation-service (Go) | 12 a 14 MiB | 12 a 14 MiB | 6 a 8 % |
| ngo-service (Python) | 56 MiB | 56 a 57 MiB | 1 a 1,6 % |
| volunteer-service (Python) | 75 MiB | 78 a 80 MiB | 4 a 10 % |
| self-healing (Go) | 2 MiB | 2 MiB | ~0 % |

A memória não cresceu com a carga e voltou ao mesmo valor depois do pico: sem vazamento no intervalo medido.

O tracing OpenTelemetry fica desligado no ambiente local (sem Datadog Agent). Ele acrescenta memória nos serviços, então as margens abaixo o incluem (estimativa: +10 MiB no Go, +20 MiB no Python). **Esses valores devem ser revalidados no cluster** com `scripts/rightsizing-report.sh`, que usa 7 dias de métricas do Prometheus.

## Valores aplicados

| Serviço | Antes (request / limit) | Depois (request / limit) | Redução da reserva de memória |
|---|---|---|---|
| donation-service | 50m, 64Mi / 500m, 128Mi | 50m, 48Mi / 250m, 96Mi | 25 % |
| ngo-service | 100m, 160Mi / 500m, 320Mi | 50m, 96Mi / 250m, 192Mi | 40 % |
| volunteer-service | 100m, 192Mi / 500m, 384Mi | 50m, 112Mi / 250m, 224Mi | 42 % |
| self-healing | 10m, 16Mi / 100m, 64Mi | 5m, 8Mi / 100m, 32Mi | 50 % |
| loadgen | 50m, 64Mi / 500m, 256Mi | 50m, 64Mi / 300m, 192Mi | (limit) |

Critérios: request de memória = uso medido + margem do tracing (~1,5 a 2x); limit de memória = ~2x o request; request de CPU 50m (suficiente para o uso típico e útil como base do HPA); limit de CPU 250m.

Em números absolutos o ganho é modesto (algumas centenas de MiB), porque os serviços já são leves e o custo do cluster é dominado pelos nós, não pelos pods. O que o rightsizing garante é que a reserva dos serviços não force a compra de um nó extra: a soma dos requests de toda a plataforma está em docs/finops/forecast.md, comparada à capacidade dos nós.

## Rodada 2 (27/12, EKS): tolerância à perda de um nó

O alerta `KubeCPUOvercommit` disparou no cluster real: a soma dos requests de CPU (1985m) passava a capacidade de um nó (1930m alocáveis por t3.large), ou seja, se um nó caísse, parte dos pods ficaria `Pending`. Medição do pico de CPU em 1 h com o tráfego do loadgen, por componente:

| Componente | Request | Pico em 1 h | Decisão |
|---|---|---|---|
| Prometheus | 200m | 41m | **100m** (sem limite de CPU: a compactação usa a CPU ociosa) |
| Loki | 100m | 6m | **50m** |
| CoreDNS, kube-proxy, metrics-server | 600m | ~7m | mantidos: add-ons do EKS, base do cluster |
| Datadog agent + cluster agent | 350m | 220m | mantidos: uso próximo do request |
| Serviços da aplicação | 255m | 31m | mantidos: 50m é o piso útil como base do HPA |

Resultado: requests de 1985m para **1835m**, abaixo de um nó, com ~95m de folga. O cluster passa a aguentar a perda de um nó (N-1) sem pods pendentes, sem pagar um terceiro nó (~US$ 60/mês). A janela de 1 h é curta, então a próxima medição com `WINDOW=7d` deve confirmar os valores.

## Rodada 3 (01/01, 6 h de dados): conferência do que está aplicado

`WINDOW=6h ./scripts/rightsizing-report.sh`, com o tráfego do gerador de carga (~4 req/s):

| Serviço | CPU request atual / p95 / sugerido | Memória request atual / p95 / pico / sugerido (request, limit) |
|---|---|---|
| donation-service | 50m / 8m / 25m | 48Mi / 13Mi / 14Mi / 32Mi, 64Mi |
| ngo-service | 50m / 4m / 25m | 96Mi / 66Mi / 66Mi / 80Mi, 160Mi |
| volunteer-service | 50m / 24m / 30m | 112Mi / 110Mi / 110Mi / 136Mi, 272Mi |
| self-healing | 5m / 0m / 25m | 8Mi / 5Mi / 5Mi / 32Mi, 64Mi |

Decisão: **manter os valores aplicados.** A janela de 6 h é curta e não inclui pico de carga, e o `donation-service` acabou de ganhar spans de banco e de SQS (mais memória por requisição). Os 50m de CPU são o piso útil como base do HPA, e o `self-healing` (sem HPA) fica abaixo do piso sugerido porque é um serviço quase ocioso. Um ponto a ajustar: o `volunteer-service` usa 110Mi dos 112Mi pedidos (98 % do request). Não há risco de OOMKill, porque o limit é 224Mi, mas o request fica rente ao uso; subir para ~136Mi é o candidato de menor risco da próxima rodada. O relatório deve ser repetido com `WINDOW=7d` depois de uma semana de operação.

## Como repetir no cluster

```bash
kubectl -n observability port-forward svc/kube-prometheus-stack-prometheus 9090 &
./scripts/rightsizing-report.sh              # 7 dias
```

O script imprime, por namespace, o request atual, o p95 e o pico observados e os valores sugeridos. A mudança entra por commit nos manifestos, nunca por `kubectl edit` (o ArgoCD desfaria).

O painel *CPU usada / limite* e *Memória usada / limite* do dashboard Golden Signals mostram o mesmo dado visualmente.
