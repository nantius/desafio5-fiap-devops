# ngo-service

Cadastro e consulta das ONGs parceiras.

| Item | Valor |
|---|---|
| Linguagem | Python 3.14 / Flask (gunicorn, 1 worker com 8 threads) |
| Porta | 8081 |
| Dados | PostgreSQL (`ngo_db`) |

## Endpoints

| Rota | Descrição |
|---|---|
| `POST /ngos` | Cria uma ONG (`name`, `email`, `cause`, `city`); 201, 400 se faltar campo, 409 se o e-mail já existe |
| `GET /ngos` | Lista as ONGs |
| `GET /health` | Liveness |
| `GET /ready` | Readiness (verifica o banco) |
| `GET /metrics` | Métricas Prometheus |

## Variáveis de ambiente

`PORT`, `DATABASE_URL`, `OTEL_EXPORTER_OTLP_ENDPOINT` (tracing só é ligado se definida), `LOG_LEVEL`.

A conexão com o banco usa `connect_timeout=3`: com o banco fora do ar, o serviço responde 500 em ~3 s em vez de segurar a thread.

## Publicação

A cada push na `main` o pipeline testa, escaneia (SAST, SCA, imagem), gera o SBOM, publica `solidarytech/ngo-service:sha-<commit>` no ECR (tag imutável) e commita a nova tag em `gitops/apps/ngo-service/base/kustomization.yaml`. O ArgoCD aplica a mudança.

## Desenvolvimento

```bash
pip install -r requirements-dev.txt && python -m pytest
```
