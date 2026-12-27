# Instala o ArgoCD e uma única Application "root" (padrão app-of-apps).
# Daqui em diante, tudo o que roda no cluster (serviços, observabilidade,
# Velero) é declarado no Git e sincronizado pelo ArgoCD. Não há kubectl apply manual.

terraform {
  required_providers {
    helm = { source = "hashicorp/helm" }
  }
}

resource "helm_release" "argocd" {
  name             = "argocd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = var.argocd_chart_version
  namespace        = var.namespace
  create_namespace = true
  wait             = true
  timeout          = 600

  values = [yamlencode({
    # Acesso à UI por port-forward; sem Dex (login com o usuário admin).
    dex = { enabled = false }
    configs = {
      params = { "server.insecure" = true }
      cm = {
        # Os Backups criados pelos Schedules do Velero entram na árvore do app "velero".
        # Pela regra padrão, um único backup falho no histórico deixa o app Degraded até
        # expirar (TTL de 30 dias). Falha de backup é tratada pelo alerta VeleroBackupFailed;
        # aqui o Backup só indica se está em andamento.
        "resource.customizations.health.velero.io_Backup" = <<-EOT
          hs = { status = "Healthy", message = "" }
          if obj.status ~= nil and obj.status.phase ~= nil then
            hs.message = "fase: " .. obj.status.phase
            if obj.status.phase == "New" or obj.status.phase == "InProgress" then
              hs.status = "Progressing"
            end
          end
          return hs
        EOT
      }
    }
    server = {
      service = { type = "ClusterIP" }
      metrics = { enabled = true }
    }
    controller = {
      metrics = { enabled = true }
    }
    repoServer = {
      metrics = { enabled = true }
    }
  })]
}

# O chart argocd-apps cria a Application depois que as CRDs do ArgoCD existem
# (um kubernetes_manifest falharia no plan, antes das CRDs).
resource "helm_release" "root_app" {
  name       = "argocd-root"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = var.argocd_apps_chart_version
  namespace  = var.namespace

  values = [yamlencode({
    applications = {
      root = {
        namespace = var.namespace
        project   = "default"
        # Sem resources-finalizer de propósito: com ele, o destroy espera o ArgoCD apagar
        # todos os apps em cascata e estoura o timeout do Helm (ocorreu em 26/12). No
        # destroy o cluster inteiro é apagado logo depois; os volumes dos PVCs são
        # limpos pelo tf.sh.
        source = {
          repoURL        = var.repo_url
          targetRevision = var.repo_revision
          path           = var.root_path
          directory      = { recurse = true }
        }
        destination = {
          server    = "https://kubernetes.default.svc"
          namespace = var.namespace
        }
        syncPolicy = {
          automated = { prune = true, selfHeal = true }
          retry = {
            limit   = 5
            backoff = { duration = "10s", factor = 2, maxDuration = "3m" }
          }
        }
      }
    }
  })]

  depends_on = [helm_release.argocd]
}
