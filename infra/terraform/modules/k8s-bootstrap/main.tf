# Ponte entre o Terraform e o GitOps: cria os namespaces dos serviços e entrega
# a eles os valores que só existem depois do provisionamento (endpoints, URL da
# fila, senhas). Os manifestos no Git referenciam esses objetos por nome, então o
# mesmo manifesto funciona no cluster primário e no standby de DR.

terraform {
  required_providers {
    kubernetes = { source = "hashicorp/kubernetes" }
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
