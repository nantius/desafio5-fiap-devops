# Ponte entre o Terraform e o GitOps: cria os namespaces dos serviços e entrega
# a eles os valores que só existem depois do provisionamento (endpoints, URL da
# fila, senhas). Os manifestos no Git referenciam esses objetos por nome, então o
# mesmo manifesto funciona no cluster primário e no standby de DR.

terraform {
  required_providers {
    kubernetes = { source = "hashicorp/kubernetes" }
    random     = { source = "hashicorp/random" }
  }
}

resource "kubernetes_namespace" "this" {
  for_each = toset(var.namespaces)

  metadata {
    name = each.key
    labels = {
      "app.kubernetes.io/part-of" = "solidarytech"
      # Pod Security Standards: rejeita pods privilegiados, com root ou sem securityContext.
      "pod-security.kubernetes.io/enforce" = "restricted"
      "pod-security.kubernetes.io/warn"    = "restricted"
    }
  }
}

# Valores não sensíveis (região, URL da fila, nome da tabela).
resource "kubernetes_config_map" "aws_resources" {
  for_each = var.config

  metadata {
    name      = "aws-resources"
    namespace = kubernetes_namespace.this[each.key].metadata[0].name
  }

  data = each.value
}

# DATABASE_URL com a senha gerada pelo módulo rds.
resource "kubernetes_secret" "database" {
  for_each = toset(var.database_namespaces)

  metadata {
    name      = "database"
    namespace = kubernetes_namespace.this[each.key].metadata[0].name
  }

  data = {
    DATABASE_URL = var.database_urls[each.key]
  }

  type = "Opaque"
}

# Segredos de alertas e de self-healing (nunca passam pelo Git).
# O namespace do self-healing já existe (var.namespaces). O de observabilidade é
# criado aqui porque o Secret do Alertmanager precisa existir antes da stack
# (o ArgoCD usa CreateNamespace=true, que reaproveita o namespace existente).
resource "kubernetes_secret" "self_healing" {
  metadata {
    name      = "self-healing-secrets"
    namespace = kubernetes_namespace.this["self-healing"].metadata[0].name
  }

  data = {
    GITHUB_TOKEN        = var.github_token
    DISCORD_WEBHOOK_URL = var.discord_webhook_url
  }

  type = "Opaque"
}

resource "kubernetes_namespace" "observability" {
  metadata {
    name = "observability"
    labels = {
      "app.kubernetes.io/part-of" = "solidarytech"
    }
  }
}

# O Alertmanager lê o arquivo ao carregar a configuração e recusa subir se ele
# não existir; sem URL configurada usamos um placeholder válido (o envio só falha com 404).
resource "kubernetes_secret" "alertmanager_discord" {
  metadata {
    name      = "alertmanager-discord"
    namespace = kubernetes_namespace.observability.metadata[0].name
  }

  data = {
    url = var.discord_webhook_url != "" ? var.discord_webhook_url : "https://discord.com/api/webhooks/0/not-configured"
  }

  type = "Opaque"
}

# Senha do admin do Grafana fora do Git. Sem isto, o chart gera uma senha aleatória
# a cada renderização do ArgoCD: o Secret muda, o Grafana reinicia e a senha copiada
# deixa de valer (ocorreu em 27/12, 6 reinícios em 1 h). Lida via admin.existingSecret.
resource "random_password" "grafana_admin" {
  length  = 24
  special = false
}

resource "kubernetes_secret" "grafana_admin" {
  metadata {
    name      = "grafana-admin"
    namespace = kubernetes_namespace.observability.metadata[0].name
  }

  data = {
    admin-user     = "admin"
    admin-password = random_password.grafana_admin.result
  }

  type = "Opaque"
}

# Datadog: namespace sem Pod Security "restricted" (o agente precisa de hostPort
# e acesso ao kubelet) e Secret com a API key, que nunca passa pelo Git.
resource "kubernetes_namespace" "datadog" {
  metadata {
    name = "datadog"
    labels = {
      "app.kubernetes.io/part-of" = "solidarytech"
    }
  }
}

resource "kubernetes_secret" "datadog" {
  count = var.datadog_enabled ? 1 : 0

  metadata {
    name      = "datadog-secret"
    namespace = kubernetes_namespace.datadog.metadata[0].name
  }

  data = {
    "api-key" = var.datadog_api_key
  }

  type = "Opaque"
}
