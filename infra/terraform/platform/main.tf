module "network" {
  source = "../modules/network"

  name               = local.name
  region             = var.region
  cidr               = var.vpc_cidr
  azs                = local.azs
  cluster_name       = local.name
  single_nat_gateway = var.single_nat_gateway
}

module "eks" {
  source = "../modules/eks"

  cluster_name        = local.name
  kubernetes_version  = var.kubernetes_version
  lab_role_arn        = data.aws_iam_role.lab.arn
  private_subnet_ids  = module.network.private_subnet_ids
  public_access_cidrs = var.eks_public_access_cidrs

  node_instance_types = var.node_instance_types
  node_capacity_type  = var.node_capacity_type
  node_desired_size   = var.node_desired_size
  node_min_size       = var.node_min_size
  node_max_size       = var.node_max_size

  propagated_tags = local.mandatory_tags
}

module "rds" {
  source = "../modules/rds"

  name                       = local.name
  vpc_id                     = module.network.vpc_id
  subnet_ids                 = module.network.private_subnet_ids
  allowed_security_group_ids = [module.eks.cluster_security_group_id]

  databases = {
    ngo = {
      service        = "ngo-service"
      db_name        = "ngo_db"
      username       = "ngo_user"
      instance_class = var.rds_instance_class
      multi_az       = false
    }
    donation = {
      service        = "donation-service"
      db_name        = "donation_db"
      username       = "donation_user"
      instance_class = var.rds_instance_class
      multi_az       = var.donation_db_multi_az
    }
  }

  backup_retention_days = var.rds_backup_retention_days
  deletion_protection   = var.deletion_protection
  skip_final_snapshot   = var.rds_skip_final_snapshot
}

module "sqs" {
  source = "../modules/sqs"

  name = "${local.name}-donations"
}

module "dynamodb" {
  source = "../modules/dynamodb"

  # Mesmo nome nas duas regiões: mantém aberta a opção de DynamoDB Global Table.
  table_name          = "${local.slug}-volunteers"
  deletion_protection = var.deletion_protection
}

# ── Recursos únicos da conta (apenas no stack prod) ──────────────────────────

module "ecr" {
  source = "../modules/ecr"
  count  = var.create_shared_resources ? 1 : 0

  prefix              = local.slug
  repositories        = local.services
  replication_regions = [var.backup_region]
  force_delete        = var.force_destroy_artifacts
}

module "backup_bucket" {
  source    = "../modules/backup-bucket"
  count     = var.create_shared_resources ? 1 : 0
  providers = { aws = aws.backup }

  bucket_name   = "${local.slug}-velero-${local.account_id}"
  force_destroy = var.force_destroy_artifacts
}

module "budget" {
  source = "../modules/budget"
  count  = var.enable_budget && var.create_shared_resources ? 1 : 0

  name              = local.slug
  project_tag       = var.project
  monthly_limit_usd = var.budget_monthly_limit_usd
  alert_emails      = var.budget_alert_emails
}

# ── Bootstrap do cluster ─────────────────────────────────────────────────────

module "k8s_bootstrap" {
  source = "../modules/k8s-bootstrap"

  namespaces = local.services

  config = {
    "donation-service" = {
      AWS_REGION  = var.region
      AWS_SQS_URL = module.sqs.queue_url
    }
    "volunteer-service" = {
      AWS_REGION         = var.region
      AWS_DYNAMODB_TABLE = module.dynamodb.table_name
    }
  }

  database_namespaces = ["ngo-service", "donation-service"]
  database_urls = {
    "ngo-service"      = module.rds.connection_urls["ngo"]
    "donation-service" = module.rds.connection_urls["donation"]
  }

  datadog_enabled = nonsensitive(var.datadog_api_key != "")
  datadog_api_key = var.datadog_api_key

  github_token        = var.github_token
  discord_webhook_url = var.discord_webhook_url

  depends_on = [module.eks]
}

module "argocd" {
  source = "../modules/argocd"

  argocd_chart_version      = var.argocd_chart_version
  argocd_apps_chart_version = var.argocd_apps_chart_version
  repo_url                  = var.gitops_repo_url
  repo_revision             = var.gitops_revision
  root_path                 = "gitops/clusters/${var.stack}"

  depends_on = [module.eks, module.k8s_bootstrap]
}
