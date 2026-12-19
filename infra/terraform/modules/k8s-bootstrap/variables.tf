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

variable "datadog_enabled" {
  description = "Cria o Secret com a API key do Datadog (variável separada: count não aceita valores sensíveis)."
  type        = bool
}

variable "datadog_api_key" {
  type      = string
  sensitive = true
}

variable "github_token" {
  description = "Token que o self-healing usa para disparar o rollback (vazio = o serviço roda em DRY_RUN)."
  type        = string
  sensitive   = true
}

variable "discord_webhook_url" {
  description = "Webhook do Discord para notificações de alerta e de self-healing (vazio = placeholder inofensivo)."
  type        = string
  sensitive   = true
}
