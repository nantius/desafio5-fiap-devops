---
title: "SolidaryTech: Hackathon Fase 5"
subtitle: "SRE, FinOps, Segurança, DR e ITSM/AIOps sobre uma plataforma de microsserviços na AWS"
lang: pt-BR
---

# 1. Identificação

| Integrante | RM | Usuário (GitHub) |
|---|---|---|
| {{NOME_1}} | {{RM_1}} | {{USUARIO_1}} |

| Entrega | Link |
|---|---|
| Repositório de código | https://github.com/nantius/desafio5-fiap-devops |
| Vídeo de demonstração (até 20 min) | {{LINK_DO_VIDEO}} |

# 2. Visão geral

A SolidaryTech conecta ONGs a doadores e voluntários. Após aparecer em rede nacional, a plataforma passou a ter picos de acesso imprevisíveis. Este projeto entrega um ambiente em nuvem que a diretoria pode **operar com garantias**: deploy automatizado, confiabilidade medida, custo controlado, incidentes detectados antes do doador e continuidade se a região cair.

| Serviço | Papel | Stack | Dados |
|---|---|---|---|
| `donation-service` | **Caminho crítico**: registra doações | Go | PostgreSQL (RDS) + eventos no SQS |
| `ngo-service` | Cadastro de ONGs | Python / Flask | PostgreSQL (RDS) |
| `volunteer-service` | Voluntários | Python / Flask | DynamoDB |
| `self-healing` | Primeira resposta automática a incidentes | Go | (sem estado) |

```mermaid
flowchart TB
  DEV["Desenvolvedor"] -->|"push"| GH["GitHub"]
  GH --> CI["GitHub Actions<br/>testes, SAST, SCA, Trivy,<br/>SBOM, build, push"]
  CI --> ECR[("ECR<br/>us-east-1 → replica us-west-2")]
  CI -->|"commit da tag<br/>(GitOps)"| GH
  GH -->|"observa"| ARGO["ArgoCD (no cluster)"]
  TF["Terraform<br/>(tags FinOps)"] --> AWS["VPC, EKS, RDS, SQS, DynamoDB,<br/>S3, KMS, ECR"]
  ARGO --> K8S["EKS: serviços + Prometheus, Grafana,<br/>Loki, Datadog Agent, Velero"]
  ECR --> K8S
  K8S --> RDS[("RDS")]
  K8S --> DDB[("DynamoDB")]
  K8S --> SQS[("SQS")]
  K8S -->|"métricas e traces"| OBS["Grafana + Datadog APM"]
  OBS -->|"alertas"| DISC["Discord + self-healing"]
  DISC -->|"rollback via Git"| GH
```

# 3. Fundação DevOps (Fases 1 a 4)

Tudo é código e passa por pipeline: **não há deploy manual com `kubectl` nem infraestrutura criada no console.**

| Disciplina | Como foi aplicada | Onde |
|---|---|---|
| **Docker** | Dockerfiles *multi-stage*, versões fixas de base, usuário não-root, `distroless` no Go, sem `pip` na imagem final. Imagens: 17 MB (self-healing), 42 MB (donation), ~290 MB (Python) | `apps/*/Dockerfile` |
| **Kubernetes** | EKS 1.36; probes, HPA, PDB, *topology spread* por AZ, `securityContext` (Pod Security *restricted*), `NetworkPolicy` | `gitops/apps/*` |
| **IaC (Terraform)** | VPC, EKS, RDS, SQS, DynamoDB, ECR, KMS, S3, ArgoCD; módulos reutilizáveis; *state* remoto com lock; as mesmas peças sobem o ambiente de DR | `infra/terraform` |
| **CI/CD e DevSecOps** | Testes, lint, **SAST** (gosec/bandit), **SCA e segredos** (Trivy), scan da imagem, **SBOM** (CycloneDX), push com tag imutável, resultados na aba *Security* do GitHub; pipeline de plataforma valida Terraform, manifestos e regras de alerta | `.github/workflows` |
| **GitOps** | ArgoCD (*app-of-apps*) sincroniza `gitops/clusters/{prod,dr}`; o pipeline apenas commita a nova tag; `selfHeal` desfaz alterações manuais | `gitops/` |
| **Observabilidade e APM** | Prometheus, Grafana, Loki (logs JSON com `trace_id`), OpenTelemetry com *distributed tracing* para o Datadog APM | `gitops/platform`, `apps/*/telemetry.*` |

# 4. Índice das seções da Fase 5

Cada seção abaixo reproduz o documento técnico correspondente do repositório:

1. **SRE**: definição formal de SLI, SLO e SLA do serviço de doações; MTTR.
2. **FinOps**: política de tags, rightsizing e forecast de custos.
3. **Segurança e DR**: PCN (com RPO e RTO) e estratégia de Disaster Recovery.
4. **ITSM e AIOps**: ciclo de vida de incidentes e detecção preditiva.
5. **Evidências visuais**.
