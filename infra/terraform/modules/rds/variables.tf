variable "name" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "subnet_ids" {
  description = "Subnets privadas (no mínimo 2 AZs)."
  type        = list(string)
}

variable "allowed_security_group_ids" {
  description = "Security groups autorizados a conectar na porta 5432."
  type        = list(string)
}

variable "engine_major_version" {
  description = "Versão major do PostgreSQL; a minor é escolhida e atualizada pela AWS."
  type        = string
  default     = "16"
}

variable "databases" {
  description = "Uma instância por chave. restore_source_arn (opcional): ARN de backups automáticos replicados; se informado, a instância é restaurada ao último ponto disponível."
  type = map(object({
    service            = string
    db_name            = string
    username           = string
    instance_class     = string
    multi_az           = bool
    restore_source_arn = optional(string)
  }))
}

variable "kms_key_id" {
  description = "Chave KMS do storage. Obrigatória ao restaurar de um backup replicado (a chave da região de DR)."
  type        = string
  default     = null
}

variable "allocated_storage_gb" {
  type    = number
  default = 20
}

variable "max_allocated_storage_gb" {
  description = "Teto do storage autoscaling."
  type        = number
  default     = 50
}

variable "backup_retention_days" {
  description = "Retenção dos backups automáticos (define a janela de point-in-time recovery)."
  type        = number
  default     = 7
}

variable "deletion_protection" {
  type    = bool
  default = true
}

variable "skip_final_snapshot" {
  type    = bool
  default = false
}
