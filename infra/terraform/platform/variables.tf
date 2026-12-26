# ── Política de tags (FinOps) ────────────────────────────────────────────────
# As validações fazem o plan falhar se alguém tentar provisionar com valores
# fora da política, em vez de descobrir recursos sem dono na fatura.

variable "project" {
  description = "Tag Project."
  type        = string
  default     = "SolidaryTech"

  validation {
    condition     = var.project == "SolidaryTech"
    error_message = "A tag Project deve ser exatamente \"SolidaryTech\"."
  }
}

variable "environment" {
  description = "Tag Environment."
  type        = string
  default     = "Production"

  validation {
    condition     = contains(["Production", "Staging", "Development"], var.environment)
    error_message = "Environment deve ser Production, Staging ou Development."
  }
}

variable "cost_center" {
  description = "Tag CostCenter."
  type        = string
  default     = "NGO-Core"

  validation {
    condition     = can(regex("^NGO-[A-Za-z]+$", var.cost_center))
    error_message = "CostCenter deve seguir o padrão NGO-<Area> (ex.: NGO-Core)."
  }
}

variable "owner" {
  description = "Tag Owner: time responsável pelos recursos."
  type        = string
  default     = "platform-team"

  validation {
    condition     = length(trimspace(var.owner)) > 0
    error_message = "Owner não pode ser vazio."
  }
}

# ── Stack / região ───────────────────────────────────────────────────────────

variable "stack" {
  description = "prod = região primária; dr = ambiente espelho (warm standby)."
  type        = string

  validation {
    condition     = contains(["prod", "dr"], var.stack)
    error_message = "stack deve ser prod ou dr."
  }
}

variable "region" {
  type = string
}

variable "backup_region" {
  description = "Região do bucket de backups do Velero (deve ser diferente da primária)."
  type        = string
}

variable "create_shared_resources" {
  description = "Cria recursos únicos da conta: ECR (com replicação) e bucket do Velero. true só no stack prod."
  type        = bool
}

variable "lab_role_name" {
  description = "Role pré-existente do AWS Academy."
  type        = string
  default     = "LabRole"
}

# ── Rede ─────────────────────────────────────────────────────────────────────

variable "vpc_cidr" {
  type = string
}

variable "az_count" {
  type    = number
  default = 3
}

# Incidente de 2026-12-26: o reset do lab recriou os 2 nós em 1a/1b e os volumes
# do Prometheus e do Loki (EBS, presos à AZ) ficaram em 1c, sem nó. Com os nós em
# exatamente 2 AZs (= node_desired_size) o ASG mantém um nó por AZ.
variable "node_az_count" {
  description = "Quantas AZs (as primeiras da VPC) recebem nós. Manter igual ao node_desired_size."
  type        = number
  default     = 2
}

variable "single_nat_gateway" {
  type    = bool
  default = true
}

# ── EKS ──────────────────────────────────────────────────────────────────────

variable "kubernetes_version" {
  description = "1.36: suporte padrão até 08/2027 (o estendido custa US$ 0,60/h contra US$ 0,10/h)."
  type        = string
  default     = "1.36"
}

variable "eks_public_access_cidrs" {
  description = "IPs autorizados na API pública do EKS (o tf.sh preenche com o IP de quem executa)."
  type        = list(string)

  validation {
    condition     = length(var.eks_public_access_cidrs) > 0 && !contains(var.eks_public_access_cidrs, "0.0.0.0/0")
    error_message = "Informe CIDRs específicos; a API do cluster não pode ficar aberta para 0.0.0.0/0."
  }
}

variable "node_instance_types" {
  type = list(string)
}

variable "node_capacity_type" {
  type    = string
  default = "ON_DEMAND"
}

variable "node_desired_size" {
  type = number
}

variable "node_min_size" {
  type = number
}

variable "node_max_size" {
  type = number
}

# ── RDS ──────────────────────────────────────────────────────────────────────

variable "rds_instance_class" {
  type    = string
  default = "db.t3.micro"
}

variable "donation_db_multi_az" {
  description = "Multi-AZ para o banco de doações (caminho crítico). Dobra o custo da instância."
  type        = bool
  default     = false
}

variable "rds_backup_retention_days" {
  type    = number
  default = 7
}

variable "deletion_protection" {
  description = "Proteção contra exclusão de RDS e DynamoDB."
  type        = bool
  default     = true
}

variable "rds_skip_final_snapshot" {
  type    = bool
  default = false
}

variable "force_destroy_artifacts" {
  description = "Permite destruir ECR e bucket de backup com conteúdo (laboratório)."
  type        = bool
  default     = false
}

# ── GitOps ───────────────────────────────────────────────────────────────────

variable "gitops_repo_url" {
  type = string
}

variable "gitops_revision" {
  type    = string
  default = "main"
}

variable "argocd_chart_version" {
  type    = string
  default = "10.20.4"
}

variable "argocd_apps_chart_version" {
  type    = string
  default = "2.0.10"
}

# ── Datadog (APM / AIOps) ────────────────────────────────────────────────────

variable "datadog_api_key" {
  description = "API key do Datadog. Passe por TF_VAR_datadog_api_key; nunca em arquivo versionado."
  type        = string
  sensitive   = true
  default     = ""
}

# ── Disaster Recovery dos dados ──────────────────────────────────────────────

variable "enable_rds_backup_replication" {
  description = "Replica os backups automáticos do RDS para a região de DR (stack prod). Cria uma chave KMS na região de destino."
  type        = bool
  default     = false
}

variable "enable_dynamodb_replica" {
  description = "Cria réplica global da tabela de voluntários na região de DR (stack prod)."
  type        = bool
  default     = false
}

variable "dynamodb_table_exists_in_region" {
  description = "true no stack dr: a tabela já existe como réplica global, não criar outra."
  type        = bool
  default     = false
}

variable "restore_backup_arns" {
  description = "Nome do banco (ngo, donation) => ARN do backup replicado. Preenchido pelo tf.sh no stack dr; vazio cria bancos vazios."
  type        = map(string)
  default     = {}
}

# ── Alertas e self-healing ───────────────────────────────────────────────────

variable "github_token" {
  description = "Token fine-grained (Contents: read/write no repositório) para o self-healing disparar o rollback. Use TF_VAR_github_token."
  type        = string
  sensitive   = true
  default     = ""
}

variable "discord_webhook_url" {
  description = "URL do webhook do canal de alertas no Discord. Use TF_VAR_discord_webhook_url."
  type        = string
  sensitive   = true
  default     = ""
}

# ── Orçamento ────────────────────────────────────────────────────────────────

variable "enable_budget" {
  description = "Cria AWS Budget e ativa cost allocation tags (pode ser bloqueado no AWS Academy)."
  type        = bool
  default     = false
}

variable "budget_monthly_limit_usd" {
  type    = number
  default = 300
}

variable "budget_alert_emails" {
  type    = list(string)
  default = []
}
