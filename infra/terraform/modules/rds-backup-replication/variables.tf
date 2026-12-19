variable "name" {
  description = "Prefixo do alias da chave KMS (ex.: solidarytech)."
  type        = string
}

variable "source_db_instance_arns" {
  description = "Nome lógico => ARN da instância RDS de origem (região primária)."
  type        = map(string)
}

variable "retention_days" {
  description = "Retenção dos backups replicados (define a janela de restauração no DR)."
  type        = number
  default     = 7
}
