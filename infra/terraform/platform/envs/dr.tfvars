# Stack de DR (warm standby): us-west-2
# Mesmo código do primário, capacidade mínima. Em um failover, escala-se o node
# group e restaura-se o estado (Velero + backups dos bancos).
stack                   = "dr"
region                  = "us-west-2"
backup_region           = "us-west-2"
create_shared_resources = false # ECR (replicado) e bucket do Velero já vêm do stack prod

# A tabela de voluntários já existe aqui como réplica global criada pelo stack prod.
dynamodb_table_exists_in_region = true

vpc_cidr = "10.1.0.0/16" # faixa distinta da primária (permite peering)

node_instance_types = ["t3.large"]
node_desired_size   = 1
node_min_size       = 1
node_max_size       = 4
node_az_count       = 1 # 1 nó: AZ fixa, os volumes EBS nunca ficam numa AZ sem nó

gitops_repo_url = "https://github.com/nantius/desafio5-fiap-devops"

# ── Ajustes de laboratório (AWS Academy) ─────────────────────────────────────
deletion_protection     = false
rds_skip_final_snapshot = true
force_destroy_artifacts = true
