# SolidaryTech: Hackathon Fase 5 (FIAP DevOps)

Plataforma de microsserviços da SolidaryTech (ONGs, doações e voluntários) com IaC, CI/CD, GitOps, observabilidade, SRE, FinOps e Disaster Recovery.

| Serviço | Stack | Dados | Porta |
|---|---|---|---|
| `ngo-service` | Python / Flask | PostgreSQL | 8081 |
| `donation-service` (caminho crítico) | Go | PostgreSQL + SQS | 8082 |
| `volunteer-service` | Python / Flask | DynamoDB | 8083 |

## Estrutura

```text
apps/           código, Dockerfiles e testes dos 3 serviços
local/          ambiente local (docker compose): scripts de init e smoke test
infra/          Terraform (AWS): ver infra/terraform/README.md
gitops/         manifestos Kubernetes (kustomize) e Applications do ArgoCD
.github/        pipelines CI/CD com DevSecOps
observability/  dashboards, alertas, SLOs, Datadog    [em construção]
docs/           SRE, FinOps, PCN/DR, ITSM e relatório
```

## Rodando localmente

```bash
docker compose up -d --build
./local/smoke-test.sh
```

Endpoints e exemplos de chamadas: [local/README.md](local/README.md).
README original do desafio: [docs/upstream-README.md](docs/upstream-README.md).
