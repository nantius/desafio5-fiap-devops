# SolidaryTech: Hackathon Fase 5 (FIAP DevOps)

Plataforma de microsserviços da SolidaryTech (ONGs, doações e voluntários) com IaC, CI/CD, GitOps, observabilidade, SRE, FinOps e Disaster Recovery.

| Serviço | Stack | Dados | Porta |
|---|---|---|---|
| `ngo-service` | Python / Flask | PostgreSQL | 8081 |
| `donation-service` (caminho crítico) | Go | PostgreSQL + SQS | 8082 |
| `volunteer-service` | Python / Flask | DynamoDB | 8083 |
| `self-healing` | Go | sem estado | 8080 |

## Estrutura

```text
apps/           código, Dockerfiles e testes dos serviços
local/          ambiente local (docker compose): scripts de init e smoke test
infra/          Terraform (AWS): ver infra/terraform/README.md
gitops/         manifestos Kubernetes (kustomize), Applications do ArgoCD e plataforma
                (Prometheus, Grafana, Loki, Datadog, Velero, gerador de carga)
scripts/        rightsizing, forecast de custos, ensaio de DR, build do relatório
.github/        pipelines CI/CD com DevSecOps e o workflow de self-healing
docs/           documentação técnica e de negócio (abaixo)
```

## Documentação

| Tema | Documento |
|---|---|
| SRE: SLI, SLO, SLA e error budget | [docs/sre/slo-donation-service.md](docs/sre/slo-donation-service.md) |
| SRE: MTTR e evidências | [docs/sre/mttr.md](docs/sre/mttr.md) |
| FinOps: política de tags | [docs/finops/tags.md](docs/finops/tags.md) |
| FinOps: rightsizing | [docs/finops/rightsizing.md](docs/finops/rightsizing.md) |
| FinOps: forecast de custos | [docs/finops/forecast.md](docs/finops/forecast.md) |
| Continuidade de negócios (PCN, RTO/RPO) | [docs/dr/pcn.md](docs/dr/pcn.md) |
| Disaster Recovery (Velero e standby Terraform) | [docs/dr/estrategia-dr.md](docs/dr/estrategia-dr.md) |
| ITSM: ciclo de vida de incidentes e AIOps | [docs/itsm/ciclo-de-vida-incidente.md](docs/itsm/ciclo-de-vida-incidente.md) |
| Runbook dos alertas de SLO | [docs/runbooks/donation-service-slo.md](docs/runbooks/donation-service-slo.md) |
| Relatório de entrega e roteiro do vídeo | [docs/relatorio/](docs/relatorio/) |

## Rodando localmente

```bash
docker compose up -d --build
./local/smoke-test.sh
docker compose --profile observability up -d     # Grafana :3000, Prometheus :9090, Alertmanager :9093
```

Endpoints e exemplos de chamadas: [local/README.md](local/README.md).
README original do desafio: [docs/upstream-README.md](docs/upstream-README.md).

## Subindo na AWS (laboratório)

Requer as credenciais da sessão do AWS Academy em `~/.aws/credentials`. Detalhes e decisões em [infra/terraform/README.md](infra/terraform/README.md).

```bash
cd infra/terraform/bootstrap && terraform init && terraform apply    # uma vez: buckets de state
export TF_VAR_datadog_api_key=... TF_VAR_discord_webhook_url=... TF_VAR_github_token=...
./infra/terraform/tf.sh prod apply                                    # ambiente primário (us-east-1)
./infra/terraform/tf.sh dr apply                                      # ambiente espelho (us-west-2)
./infra/terraform/tf.sh prod destroy                                  # desliga (economia de crédito)
```
