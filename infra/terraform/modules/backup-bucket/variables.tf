variable "bucket_name" {
  type = string
}

variable "retention_days" {
  description = "Prazo máximo de um objeto no bucket (deve ser maior que o TTL dos backups do Velero)."
  type        = number
  default     = 30
}

variable "force_destroy" {
  type    = bool
  default = false
}
