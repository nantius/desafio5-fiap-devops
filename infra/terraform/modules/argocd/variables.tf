variable "namespace" {
  type    = string
  default = "argocd"
}

variable "argocd_chart_version" {
  type = string
}

variable "argocd_apps_chart_version" {
  type = string
}

variable "repo_url" {
  description = "Repositório Git observado pelo ArgoCD."
  type        = string
}

variable "repo_revision" {
  type    = string
  default = "main"
}

variable "root_path" {
  description = "Pasta com as Applications deste cluster (ex.: gitops/clusters/prod)."
  type        = string
}
