variable "prefix" {
  description = "Namespace dos repositórios (ex.: solidarytech -> solidarytech/donation-service)."
  type        = string
}

variable "repositories" {
  type = list(string)
}

variable "max_image_count" {
  type    = number
  default = 15
}

variable "replication_regions" {
  description = "Regiões que recebem cópia das imagens (DR). Vazio desativa."
  type        = list(string)
  default     = []
}

variable "force_delete" {
  description = "Permite destruir o repositório com imagens dentro (útil no laboratório)."
  type        = bool
  default     = false
}
