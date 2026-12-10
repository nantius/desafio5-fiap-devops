variable "namespaces" {
  type = list(string)
}

variable "config" {
  description = "namespace => dados do ConfigMap aws-resources."
  type        = map(map(string))
}

variable "database_namespaces" {
  description = "Namespaces que recebem o Secret database (lista separada porque chaves de mapas sensíveis não podem ser usadas em for_each)."
  type        = list(string)
}

variable "database_urls" {
  description = "namespace => DATABASE_URL."
  type        = map(string)
  sensitive   = true
}
