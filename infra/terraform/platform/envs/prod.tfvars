# Stack primário: us-east-1
stack                   = "prod"
region                  = "us-east-1"
backup_region           = "us-west-2"
create_shared_resources = true

# DR dos dados: backups do RDS e tabela do DynamoDB replicados para us-west-2.
enable_rds_backup_replication = true
enable_dynamodb_replica       = true

vpc_cidr = "10.0.0.0/16"

# 2 nós t3.large (2 vCPU / 8 GiB): serviços + Prometheus/Grafana/Loki + Datadog + ArgoCD.
# Ajustar após o rightsizing com as métricas reais.
node_instance_types = ["t3.large"]
node_desired_size   = 2
node_min_size       = 1
node_max_size       = 4

gitops_repo_url = "https://github.com/nantius/desafio5-fiap-devops"

# ── Ajustes de laboratório (AWS Academy) ─────────────────────────────────────
# Em produção real estes valores ficariam nos defaults (proteções ligadas).
# Aqui o ambiente é criado e destruído várias vezes para economizar crédito.
deletion_protection     = false
rds_skip_final_snapshot = true
force_destroy_artifacts = true
