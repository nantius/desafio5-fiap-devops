data "aws_caller_identity" "current" {}

data "aws_iam_role" "lab" {
  name = var.lab_role_name
}

# Exclui Local Zones / Wavelength (opt-in) e usa as primeiras N AZs padrão.
data "aws_availability_zones" "available" {
  state = "available"
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

locals {
  slug       = lower(var.project)           # solidarytech
  name       = "${local.slug}-${var.stack}" # solidarytech-prod | solidarytech-dr
  account_id = data.aws_caller_identity.current.account_id
  azs        = slice(data.aws_availability_zones.available.names, 0, var.az_count)

  # Tags obrigatórias, presentes em todos os recursos.
  mandatory_tags = {
    Project     = var.project
    Environment = var.environment
    CostCenter  = var.cost_center
    Owner       = var.owner
    ManagedBy   = "Terraform"
    Repository  = var.gitops_repo_url
    DRRole      = var.stack == "prod" ? "primary" : "standby"
  }

  # Cada item vira repositório ECR (solidarytech/<nome>) e namespace no cluster.
  services = ["ngo-service", "donation-service", "volunteer-service", "self-healing"]

  dynamodb_table_name = "${local.slug}-volunteers"
}
