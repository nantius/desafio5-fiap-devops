# Infraestrutura (Terraform)

Todo o ambiente AWS da SolidaryTech é criado por este código: rede, EKS, bancos, mensageria, registry, backups e a instalação do ArgoCD. Nada é criado pelo console.

```text
bootstrap/        script que cria os buckets de state (1 por região), roda uma vez por conta
platform/         módulo raiz: compõe os módulos abaixo
  envs/prod.tfvars  stack primário (us-east-1)
  envs/dr.tfvars    stack espelho / warm standby (us-west-2)
modules/
  network         VPC, subnets públicas/privadas, NAT, VPC endpoints (S3, DynamoDB)
  eks             cluster, node group, launch template (tags + IMDSv2), driver EBS CSI
  rds             PostgreSQL por serviço (ngo, donation), TLS obrigatório
  sqs             fila de doações + DLQ
  dynamodb        tabela de voluntários (on-demand, PITR)
  ecr             repositórios com tags imutáveis, scan e replicação para DR
  backup-bucket   bucket do Velero na região de DR (stack CloudFormation, ver "Decisões")
  k8s-bootstrap   namespaces + ConfigMap/Secret com endpoints e credenciais
  argocd          ArgoCD + Application root (app-of-apps)
  budget          AWS Budget + cost allocation tags (opcional)
tf.sh             wrapper: escolhe backend e tfvars do stack
```

## Política de tags (FinOps)

Todos os recursos recebem estas tags via `default_tags` do provider:

| Tag | Valor | Validação |
|---|---|---|
| `Project` | `SolidaryTech` | valor exato |
| `Environment` | `Production` | Production, Staging ou Development |
| `CostCenter` | `NGO-Core` | padrão `NGO-<Area>` |
| `Owner` | `platform-team` | não vazio |
| `ManagedBy` | `Terraform` | fixo |
| `Repository` | URL do repositório | fixo |
| `DRRole` | `primary` / `standby` | derivado do stack |

Os recursos de cada serviço recebem também `Service` (ex.: `donation-service`), o que permite ver o custo por serviço no Cost Explorer.

Os recursos que o `default_tags` não alcança recebem as mesmas tags de outra forma:
- instâncias EC2, ENIs e volumes raiz dos nós: pelo `tag_specifications` do launch template;
- volumes EBS criados pelo Kubernetes (PVCs): pelo `extraVolumeTags` do driver EBS CSI;
- snapshots do RDS: por `copy_tags_to_snapshot`.

Um valor fora da política faz o `plan` falhar:
```bash
./tf.sh prod plan -var 'project=Outro'   # Error: A tag Project deve ser exatamente "SolidaryTech".
```

## Uso

Pré-requisitos: Terraform >= 1.10, AWS CLI com as credenciais da sessão do AWS Academy (`~/.aws/credentials`) e kubectl.

```bash
# 1. Uma vez por conta: buckets de state (idempotente)
./infra/terraform/bootstrap/create-state-buckets.sh

# 2. Ambiente primário
./infra/terraform/tf.sh prod plan
./infra/terraform/tf.sh prod apply
$(./infra/terraform/tf.sh prod output -raw kubeconfig_command)

# 3. Ambiente espelho em us-west-2 (DR, opção B): um comando
./infra/terraform/tf.sh dr apply

# Destruir (economia de crédito)
./infra/terraform/tf.sh prod destroy
```

## Disaster Recovery dos dados

| Flag (`envs/prod.tfvars`) | O que cria | Módulo |
|---|---|---|
| `enable_rds_backup_replication = true` | Replica os backups automáticos (snapshots + logs) de `ngo_db` e `donation_db` para us-west-2, com chave KMS própria | `rds-backup-replication` |
| `enable_dynamodb_replica = true` | Réplica global da tabela de voluntários em us-west-2 | `dynamodb` |

No stack `dr`, o `tf.sh` descobre os backups replicados (pela API da região de DR, sem ler o state de us-east-1) e restaura os bancos a partir deles; `RESTORE=false` cria bancos vazios. Ver docs/dr/estrategia-dr.md.

## Segredos (nunca no Git)

Passados por variável de ambiente no `apply`; viram Secrets do Kubernetes pelo módulo `k8s-bootstrap`:

| Variável | Uso |
|---|---|
| `TF_VAR_datadog_api_key` | Datadog Agent (APM, logs) |
| `TF_VAR_discord_webhook_url` | Alertmanager e self-healing (notificações) |
| `TF_VAR_github_token` | self-healing dispara o workflow de rollback (permissão *Contents: read/write*, só neste repositório) |

Sem eles o ambiente sobe normalmente: o Datadog fica sem chave, as notificações usam um placeholder e o self-healing roda em simulação.

## Decisões e limitações do AWS Academy

- **IAM:** a conta não permite criar roles. A `LabRole` é usada pelo EKS e pelos nós, e os pods acessam SQS, DynamoDB e S3 com as credenciais do nó (IMDSv2 com hop limit 2). Em uma conta normal, cada serviço teria a própria role via IRSA ou EKS Pod Identity, com acesso apenas à sua fila ou tabela.
- **Segredos:** as senhas do RDS são geradas pelo Terraform e entregues ao cluster como Secret `database` em cada namespace. Não passam por tfvars nem pelo Git. Em uma conta normal, o caminho seria Secrets Manager com External Secrets.
- **Proteções:** `deletion_protection` e o snapshot final do RDS ficam ligados por padrão. Os `envs/*.tfvars` desligam essas proteções explicitamente para o laboratório, que é criado e destruído várias vezes.
- **Budget:** `enable_budget` vem desligado porque o Academy pode bloquear as APIs de Budgets e Cost Explorer.
- **S3 sem `aws_s3_bucket`:** a política (SCP) da organização do Academy nega `s3:GetBucketObjectLockConfiguration`, ação que o provider AWS executa a cada leitura de bucket (erro 403 no `apply` e no `plan`, também na série 6.x). Por isso os buckets de state são criados por script com a AWS CLI (que não faz essa leitura) e o bucket do Velero é criado por uma stack do CloudFormation gerenciada pelo Terraform (`modules/backup-bucket`). Em uma conta sem essa restrição, o equivalente seria `aws_s3_bucket` com versioning, encryption, public access block e lifecycle.
- **Provider AWS:** série 6.x (`~> 6.0`).
- **Versão do EKS:** 1.36, que tem suporte padrão até 08/2027. Uma versão em suporte estendido custa US$ 0,60/h no control plane, contra US$ 0,10/h.
