# Executado uma vez por conta: cria um bucket de state por região.
# O state do stack DR fica em us-west-2 para que o ambiente espelho possa ser
# criado mesmo se us-east-1 estiver indisponível.
# O lock usa o arquivo .tflock nativo do S3 (Terraform >= 1.10): sem tabela DynamoDB.
#
#   cd infra/terraform/bootstrap && terraform init && terraform apply

terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.80" }
  }
}

locals {
  tags = {
    Project     = "SolidaryTech"
    Environment = "Production"
    CostCenter  = "NGO-Core"
    Owner       = "platform-team"
    ManagedBy   = "Terraform"
    Service     = "terraform-state"
  }
}

provider "aws" {
  region = var.primary_region
  default_tags { tags = local.tags }
}

provider "aws" {
  alias  = "dr"
  region = var.dr_region
  default_tags { tags = local.tags }
}

data "aws_caller_identity" "current" {}

module "state_primary" {
  source = "./state-bucket"
  name   = "solidarytech-tfstate-${data.aws_caller_identity.current.account_id}-${var.primary_region}"
}

module "state_dr" {
  source    = "./state-bucket"
  providers = { aws = aws.dr }
  name      = "solidarytech-tfstate-${data.aws_caller_identity.current.account_id}-${var.dr_region}"
}

variable "primary_region" {
  type    = string
  default = "us-east-1"
}

variable "dr_region" {
  type    = string
  default = "us-west-2"
}

output "state_buckets" {
  value = {
    (var.primary_region) = module.state_primary.bucket
    (var.dr_region)      = module.state_dr.bucket
  }
}
