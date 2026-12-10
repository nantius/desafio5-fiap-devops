variable "name" {
  description = "Prefixo dos nomes dos recursos (ex.: solidarytech-prod)."
  type        = string
}

variable "region" {
  description = "Região AWS (usada no nome dos VPC endpoints)."
  type        = string
}

variable "cidr" {
  description = "CIDR da VPC. Use faixas diferentes por região para permitir peering futuro."
  type        = string
}

variable "azs" {
  description = "Zonas de disponibilidade (uma subnet pública e uma privada por AZ)."
  type        = list(string)

  validation {
    condition     = length(var.azs) >= 2
    error_message = "São necessárias ao menos 2 AZs (exigência do RDS e do EKS)."
  }
}

variable "cluster_name" {
  description = "Nome do cluster EKS, usado nas tags de descoberta de subnets."
  type        = string
}

variable "single_nat_gateway" {
  description = "true = 1 NAT compartilhado (economia); false = 1 NAT por AZ (alta disponibilidade)."
  type        = bool
  default     = true
}

variable "gateway_endpoints" {
  description = "Serviços com VPC gateway endpoint (gratuitos)."
  type        = list(string)
  default     = ["s3", "dynamodb"]
}
