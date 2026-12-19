# Forecast de custos mensais

> Gerado por `scripts/forecast.py`. Fonte dos preços: **tabela de referência (preços de lista)**, região us-east-1, sob demanda, em USD. Refaça com `python3 scripts/forecast.py` depois de ajustar as premissas.
> Os preços de lista devem ser confirmados no AWS Pricing Calculator antes de apresentar valores como definitivos: o script `scripts/aws-prices.py` consulta a API oficial e o forecast passa a usá-la.
> A tag `CostCenter=NGO-Core` e `Project=SolidaryTech` em todos os recursos permitem ver estes mesmos números no Cost Explorer (filtro por tag, depois de ativadas como *cost allocation tags*).

## Resumo

| Cenário | USD/mês | Quando usar |
|---|---:|---|
| **A. Ambiente como provisionado, 24/7** | **276** | Referência: tudo ligado o mês inteiro |
| **B. Laboratório ligado só durante testes e gravação (40 h/mês)** | **18** | Uso real do hackathon: `terraform destroy` fora da janela de uso |
| **C. Produção real (3 nós, 3 NATs, RDS Multi-AZ no banco de doações)** | **425** | Meta de 99,95 % e alta disponibilidade por AZ |
| **D. Nós Graviton (t4g) no cenário A** | **252** | Economia de 23 USD/mês (8%) sem mudar a arquitetura |
| **DR em "pilot light" (padrão)** | **3** | Só o que replica dados e imagens: sobe em 1 comando |
| **DR "warm standby" ligado 24/7** | **207** (somar ao cenário escolhido) | Se o RTO exigir região secundária já em execução |

O orçamento da conta está parametrizado em `budget_monthly_limit_usd` (padrão 300 USD, cobre o cenário A), com alertas por e-mail em 80 % do gasto real e 100 % do previsto.

## Cenário A: como provisionado, 24/7

| Grupo | Item | USD/mês |
|---|---|---:|
| Kubernetes | EKS control plane | 73.00 |
| Kubernetes | 2 nós (t3.large) | 121.47 |
| Kubernetes | EBS raiz dos nós (2 x 30 GB gp3) | 4.80 |
| Kubernetes | Volumes Prometheus/Loki (30 GB gp3) | 2.40 |
| Kubernetes | Logs do control plane (CloudWatch) | 1.00 |
| Rede | NAT Gateway (1 un.) | 32.85 |
| Rede | Tráfego pelo NAT (50 GB) | 2.25 |
| Rede | IPv4 público do NAT (1 un.) | 3.65 |
| Dados | RDS ngo_db (t3.micro, Single-AZ) | 13.14 |
| Dados | RDS donation_db | 13.14 |
| Dados | Storage RDS (2 x 20 GB gp3) | 4.60 |
| DR dos dados | DynamoDB (on-demand, PITR e réplica global) | 1.34 |
| DR dos dados | Backups RDS replicados (4 GB: transferência + storage) | 0.54 |
| DR dos dados | Chave KMS do DR | 1.00 |
| Registry e backups | ECR + réplica no DR (1.2 GB x 2) | 0.24 |
| Registry e backups | S3 do Velero (5 GB) | 0.11 |
| Mensageria | SQS (1 milhão de requisições) | 0.00 |
| | **Total** | **275.53** |

## Cenário B: laboratório com ciclo liga/desliga

Fatores que dependem do tempo de existência (cluster, nós, NAT, bancos, volumes) são cobrados por 40 h em vez de 730 h. Ficam sempre cobrados apenas os itens da tabela de "fixos".

| Grupo | Item | USD/mês |
|---|---|---:|
| Kubernetes | EKS control plane | 4.00 |
| Kubernetes | 2 nós (t3.large) | 6.66 |
| Kubernetes | EBS raiz dos nós (2 x 30 GB gp3) | 0.26 |
| Kubernetes | Volumes Prometheus/Loki (30 GB gp3) | 0.13 |
| Kubernetes | Logs do control plane (CloudWatch) | 0.05 |
| Rede | NAT Gateway (1 un.) | 1.80 |
| Rede | Tráfego pelo NAT (50 GB) | 0.12 |
| Rede | IPv4 público do NAT (1 un.) | 0.20 |
| Dados | RDS ngo_db (t3.micro, Single-AZ) | 0.72 |
| Dados | RDS donation_db | 0.72 |
| Dados | Storage RDS (2 x 20 GB gp3) | 0.25 |
| DR dos dados | DynamoDB (on-demand, PITR e réplica global) | 1.34 |
| DR dos dados | Backups RDS replicados (4 GB: transferência + storage) | 0.54 |
| DR dos dados | Chave KMS do DR | 1.00 |
| Registry e backups | ECR + réplica no DR (1.2 GB x 2) | 0.24 |
| Registry e backups | S3 do Velero (5 GB) | 0.11 |
| Mensageria | SQS (1 milhão de requisições) | 0.00 |
| | **Total** | **18.15** |

## Itens fixos (existem mesmo com o cluster desligado)

| Grupo | Item | USD/mês |
|---|---|---:|
| DR dos dados | DynamoDB (on-demand, PITR e réplica global) | 1.34 |
| DR dos dados | Backups RDS replicados (4 GB: transferência + storage) | 0.54 |
| DR dos dados | Chave KMS do DR | 1.00 |
| Registry e backups | ECR + réplica no DR (1.2 GB x 2) | 0.24 |
| Registry e backups | S3 do Velero (5 GB) | 0.11 |
| Mensageria | SQS (1 milhão de requisições) | 0.00 |
| | **Total** | **3.23** |

Esse é também o custo do DR em pilot light: a infraestrutura de DR é código (Terraform) e só custa quando é criada; o que está sempre ligado é a replicação de dados (backups do RDS, réplica do DynamoDB, imagens do ECR e backups do Velero).

## Cenário C: produção real

Difere do A em: 3 nós (um por AZ), 3 NAT Gateways (um por AZ) e RDS Multi-AZ no `donation_db`.

| Grupo | Item | USD/mês |
|---|---|---:|
| Kubernetes | EKS control plane | 73.00 |
| Kubernetes | 3 nós (t3.large) | 182.21 |
| Kubernetes | EBS raiz dos nós (3 x 30 GB gp3) | 7.20 |
| Kubernetes | Volumes Prometheus/Loki (30 GB gp3) | 2.40 |
| Kubernetes | Logs do control plane (CloudWatch) | 1.00 |
| Rede | NAT Gateway (3 un.) | 98.55 |
| Rede | Tráfego pelo NAT (50 GB) | 2.25 |
| Rede | IPv4 público do NAT (3 un.) | 10.95 |
| Dados | RDS ngo_db (t3.micro, Single-AZ) | 13.14 |
| Dados | RDS donation_db | 26.28 |
| Dados | Storage RDS (2 x 20 GB gp3) | 4.60 |
| DR dos dados | DynamoDB (on-demand, PITR e réplica global) | 1.34 |
| DR dos dados | Backups RDS replicados (4 GB: transferência + storage) | 0.54 |
| DR dos dados | Chave KMS do DR | 1.00 |
| Registry e backups | ECR + réplica no DR (1.2 GB x 2) | 0.24 |
| Registry e backups | S3 do Velero (5 GB) | 0.11 |
| Mensageria | SQS (1 milhão de requisições) | 0.00 |
| | **Total** | **424.81** |

## DR "warm standby" ligado 24/7 (opcional)

| Grupo | Item | USD/mês |
|---|---|---:|
| Kubernetes | EKS control plane (DR) | 73.00 |
| Kubernetes | 1 nó t3.large | 60.74 |
| Kubernetes | EBS raiz + volumes (60 GB gp3) | 4.80 |
| Rede | NAT + IPv4 + 20 GB de tráfego | 37.40 |
| Dados | 2 x RDS t3.micro restaurados (+ 40 GB) | 30.88 |
| | **Total** | **206.82** |

## Capacidade: os requests cabem nos nós?

Soma dos requests de toda a plataforma (valores de `gitops/` e dos `values.yaml`; ArgoCD e kube-system usam estimativa de uso típico, porque os charts não definem requests):

| Recurso | Soma dos requests | Capacidade alocável de 2 nós t3.large | Ocupação |
|---|---:|---:|---:|
| CPU | 2195 m | 3860 m | 57% |
| Memória | 4728 Mi | 14000 Mi | 34% |

2 nós `t3.large` comportam a plataforma com folga para o HPA do donation-service chegar a 8 réplicas (8 x 50m, 8 x 48Mi). Um terceiro nó só se justifica pelo SLO (tolerar a perda de uma AZ), não por falta de capacidade: é a diferença entre os cenários A e C.

## Recomendações de otimização

1. **Destruir o ambiente fora da janela de uso (aplicada).** Tudo é Terraform e GitOps: `./infra/terraform/tf.sh prod destroy` e `apply` recriam o ambiente. É a maior economia do projeto: de 276 para 18 USD/mês (**93%**). Os dados duráveis (backups do RDS replicados, réplica do DynamoDB, imagens, state) ficam fora do ciclo.
2. **Nós Graviton (`t4g.large`).** Menos 0.0160 USD/h por nó (**-19%**), 23 USD/mês no cenário A. Exige imagens `linux/arm64` (os Dockerfiles já são multi-stage e as bases oficiais têm variante arm64; falta publicar manifest multi-arch com `docker buildx`). Não aplicada ainda: depende de ajuste no pipeline.
3. **Compute Savings Plan ou Reserved Instances para a base estável (produção).** O EKS control plane e o RDS são contínuos; um compromisso de 1 ano costuma reduzir o custo de nós e RDS de forma relevante. O percentual exato depende da oferta vigente e deve ser simulado no Pricing Calculator. Não se aplica ao laboratório (ciclo liga/desliga).
4. **Spot para cargas stateless de baixa criticidade.** `ngo-service`, `volunteer-service` e `loadgen` toleram interrupção (várias réplicas e PDB). O `donation-service` fica em On-Demand. Exige um segundo node group; `node_capacity_type = "SPOT"` já é suportado pelo módulo `eks`.
5. **Já aplicadas no código:** VPC endpoints gratuitos de S3 e DynamoDB (tiram esse tráfego do NAT, cobrado por GB), 1 NAT em vez de 3 no laboratório, gp3 em vez de gp2, retenção de 7 dias nos logs do EKS, retenção de 7 dias nos backups, lifecycle no ECR e no bucket do Velero, versão do Kubernetes dentro do suporte padrão (estendido custa 6x mais no control plane) e rightsizing de pods (docs/finops/rightsizing.md).

## Fora da fatura AWS

- **Datadog:** APM e AIOps (Watchdog). Trial de 14 dias; depois, plano pago por host monitorado (2 nós). Valor não incluído.
- **GitHub Actions:** minutos gratuitos do plano do repositório.

## Premissas de uso

- `nos` = 2
- `nat_gb` = 50
- `ebs_no_gb` = 30
- `pvc_gb` = 30
- `rds_storage_gb_cada` = 20
- `bancos` = 2
- `cwlogs_gb` = 2
- `ddb_gravacoes_m` = 0.1
- `ddb_leituras_m` = 0.5
- `ddb_gb` = 1
- `sqs_m` = 1
- `ecr_gb` = 1.2
- `velero_gb` = 5
- `backup_replicado_gb` = 4
- `horas_uso_lab` = 40
