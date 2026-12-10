variable "name" {
  description = "Nome da fila principal; a DLQ recebe o sufixo -dlq."
  type        = string
}

variable "visibility_timeout_seconds" {
  type    = number
  default = 60
}

variable "retention_seconds" {
  type    = number
  default = 345600 # 4 dias
}

variable "dlq_retention_seconds" {
  type    = number
  default = 1209600 # 14 dias (máximo), tempo para investigar e reprocessar
}

variable "max_receive_count" {
  type    = number
  default = 5
}
