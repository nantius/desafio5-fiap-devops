output "namespace" {
  value = helm_release.argocd.namespace
}

output "admin_password_command" {
  description = "Comando para obter a senha inicial do usuário admin."
  value       = "kubectl -n ${helm_release.argocd.namespace} get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d"
}
