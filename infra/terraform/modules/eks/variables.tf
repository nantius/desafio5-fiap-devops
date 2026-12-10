variable "cluster_name" {
  type = string
}

variable "kubernetes_version" {
  description = "Versão do Kubernetes. Manter dentro do suporte padrão: o suporte estendido custa 6x mais no control plane."
  type        = string
}

variable "lab_role_arn" {
  description = "ARN da LabRole (AWS Academy), usada pelo control plane e pelos nós."
  type        = string
}

variable "private_subnet_ids" {
  type = list(string)
}

variable "public_access_cidrs" {
  description = "CIDRs que podem acessar o endpoint público da API do cluster."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "control_plane_log_types" {
  description = "Logs do control plane enviados ao CloudWatch (cada tipo gera custo de ingestão)."
  type        = list(string)
  default     = ["api", "audit", "authenticator"]
}

variable "log_retention_days" {
  type    = number
  default = 7
}

variable "node_instance_types" {
  type = list(string)
}

variable "node_capacity_type" {
  description = "ON_DEMAND ou SPOT."
  type        = string
  default     = "ON_DEMAND"

  validation {
    condition     = contains(["ON_DEMAND", "SPOT"], var.node_capacity_type)
    error_message = "node_capacity_type deve ser ON_DEMAND ou SPOT."
  }
}

variable "node_disk_size_gb" {
  type    = number
  default = 30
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

variable "propagated_tags" {
  description = "Tags obrigatórias repassadas a recursos que o default_tags não alcança (instâncias, ENIs, volumes EBS)."
  type        = map(string)
}
