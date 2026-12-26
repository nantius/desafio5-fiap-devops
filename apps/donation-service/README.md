# donation-service

Caminho crítico da plataforma: registra as doações e publica um evento por doação no SQS.

| Item | Valor |
|---|---|
| Linguagem | Go (biblioteca padrão + pgx, AWS SDK v2, OpenTelemetry, Prometheus) |
| Porta | 8082 |
| Dados | PostgreSQL (`donation_db`) |
| Mensageria | SQS (`solidarytech-prod-donations`, com DLQ) |
| SLOs | disponibilidade 99,9 % e latência (POST ≤ 300 ms) 99 %: [docs/sre/slo-donation-service.md](../../docs/sre/slo-donation-service.md) |

## Endpoints

| Rota | Descrição |
|---|---|
| `POST /donations` | Registra uma doação (`ngo_id`, `amount`, `donor_name`); 201 com a doação, 400 se inválida |
| `GET /donations` | Últimas 100 doações |
| `GET /health` | Liveness |
| `GET /ready` | Readiness (verifica o banco) |
| `GET /metrics` | Métricas Prometheus (golden signals) |

## Variáveis de ambiente

`PORT`, `DATABASE_URL`, `AWS_REGION`, `AWS_SQS_URL`, `OTEL_EXPORTER_OTLP_ENDPOINT` (tracing só é ligado se definida) e `AWS_ENDPOINT_URL` (somente no ambiente local, para o LocalStack).

## Publicação

A cada push na `main` o pipeline testa, escaneia (SAST, SCA, imagem), gera o SBOM, publica `solidarytech/donation-service:sha-<commit>` no ECR (tag imutável) e commita a nova tag em `gitops/apps/donation-service/base/kustomization.yaml`. O ArgoCD aplica a mudança.

## Desenvolvimento

```bash
go test ./...                       # testes unitários (banco simulado)
docker compose up -d --build        # ambiente completo, na raiz do repositório
```
