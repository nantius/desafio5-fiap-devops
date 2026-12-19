variable "table_name" {
  type = string
}

variable "deletion_protection" {
  type    = bool
  default = true
}

variable "replica_regions" {
  description = "Regiões com réplica global da tabela (DR). Vazio = tabela regional."
  type        = list(string)
  default     = []
}
