# volunteer-service

Inscrição de voluntários nas ONGs.

| Item | Valor |
|---|---|
| Linguagem | Python 3.14 / Flask (gunicorn, 1 worker com 8 threads) |
| Porta | 8083 |
| Dados | DynamoDB (`solidarytech-volunteers`, réplica global em us-west-2) |

## Endpoints

| Rota | Descrição |
|---|---|
| `POST /volunteers` | Inscreve um voluntário (`name`, `email`, `ngo_id`); 201, 400 se inválido |
| `GET /volunteers/<ngo_id>` | Voluntários de uma ONG |
| `GET /health` | Liveness |
| `GET /ready` | Readiness (verifica a tabela) |
| `GET /metrics` | Métricas Prometheus |

## Variáveis de ambiente

`PORT`, `AWS_REGION`, `AWS_DYNAMODB_TABLE`, `OTEL_EXPORTER_OTLP_ENDPOINT` (tracing só é ligado se definida), `LOG_LEVEL`.

## Observação

A consulta por ONG usa `Scan` com filtro (herdado do código original). Em volume maior, o correto é um índice secundário global por `ngo_id`.

## Publicação

A cada push na `main` o pipeline testa, escaneia (SAST, SCA, imagem), gera o SBOM, publica `solidarytech/volunteer-service:sha-<commit>` no ECR (tag imutável) e commita a nova tag em `gitops/apps/volunteer-service/base/kustomization.yaml`. O ArgoCD aplica a mudança.

## Desenvolvimento

```bash
pip install -r requirements-dev.txt && python -m pytest    # DynamoDB simulado (moto)
```
