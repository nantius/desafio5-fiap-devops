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

## Como repetir no cluster

```bash
kubectl -n observability port-forward svc/kube-prometheus-stack-prometheus 9090 &
./scripts/rightsizing-report.sh              # 7 dias
```

O script imprime, por namespace, o request atual, o p95 e o pico observados e os valores sugeridos. A mudança entra por commit nos manifestos, nunca por `kubectl edit` (o ArgoCD desfaria).

O painel *CPU usada / limite* e *Memória usada / limite* do dashboard Golden Signals mostram o mesmo dado visualmente.
