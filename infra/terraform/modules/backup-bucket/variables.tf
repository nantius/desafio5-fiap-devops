variable "bucket_name" {
  type = string
}

variable "region" {
  description = "Região do bucket (a do provider usado no módulo)."
  type        = string
}

variable "retention_days" {
  description = "Prazo máximo de um objeto no bucket (deve ser maior que o TTL dos backups do Velero)."
  type        = number
  default     = 30
}

variable "force_destroy" {
  description = "Esvazia o bucket (inclusive versões) no destroy. Use só no laboratório."
  type        = bool
  default     = false
}
