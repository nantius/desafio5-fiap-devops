# default_tags aplica as tags obrigatórias de FinOps em TODO recurso AWS
# criado por este código. Recursos que o provider não alcança (instâncias do
# node group, volumes EBS criados pelo Kubernetes) recebem local.mandatory_tags
# explicitamente nos módulos eks e k8s-bootstrap.

provider "aws" {
  region = var.region

  default_tags {
    tags = local.mandatory_tags
  }
}

# Região de backup/DR (bucket do Velero).
provider "aws" {
  alias  = "backup"
  region = var.backup_region

  default_tags {
    tags = local.mandatory_tags
  }
}

provider "kubernetes" {
  host                   = module.eks.cluster_endpoint
  cluster_ca_certificate = base64decode(module.eks.cluster_ca_certificate)

  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = ["eks", "get-token", "--cluster-name", module.eks.cluster_name, "--region", var.region]
  }
}

provider "helm" {
  kubernetes {
    host                   = module.eks.cluster_endpoint
    cluster_ca_certificate = base64decode(module.eks.cluster_ca_certificate)

    exec {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", module.eks.cluster_name, "--region", var.region]
    }
  }
}
