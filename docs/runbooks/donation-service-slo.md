# Runbook: donation-service (alertas de SLO)

**Alertas cobertos:** `DonationAvailabilityBudgetBurn*`, `DonationLatencyBudgetBurn*`, `DonationServiceDown`, `DonationErrorBudgetExhausted`, `DonationEventsNotPublished`.
**Severidade padrão:** SEV1 quando as doações estão falhando, SEV2 quando estão lentas. Ver a classificação em docs/itsm.

## 1. Confirmar o impacto (até 5 min)

1. Grafana → *SolidaryTech / SLO - donation-service*: qual SLI está queimando (disponibilidade ou latência) e com que burn rate.
2. Grafana → *Golden Signals*: o problema está só no donation-service ou nos 3 serviços? Se está nos 3, a suspeita é infraestrutura (nós, rede, AZ).
3. Datadog → APM → `donation-service`: abrir um trace com erro e ver em qual span o tempo ou o erro está (`INSERT` no PostgreSQL, `sqs.publish`).
4. Datadog → Watchdog: verificar se há uma anomalia correlacionada (deploy, latência do RDS, aumento de tráfego).

## 2. Diagnóstico por sintoma

| Sintoma | Verificação | Ação |
|---|---|---|
| 5xx logo após um deploy | ArgoCD → `donation-service` → *History* | **Rollback:** reverter o commit `deploy(donation-service): sha-...` no Git. O ArgoCD aplica a versão anterior em ~1 min. |
| 5xx com log `Erro ao salvar doação` | `kubectl -n donation-service logs -l app.kubernetes.io/name=donation-service --tail=50` | Verificar o RDS no console ou no Performance Insights: conexões, CPU, storage. Se o banco está indisponível na região, seguir o PCN (docs/dr). |
| Readiness falhando (`/ready` 503) | `kubectl -n donation-service get pods` | O pod está vivo mas sem banco. O Kubernetes já o tira do Service, então não é preciso reiniciar à mão. Tratar o banco. |
| Latência alta, sem erros | Trace no Datadog: span do `INSERT` lento? | Se for o banco: queries lentas aparecem no log do RDS (`log_min_duration_statement=500`). Se for CPU: ver se o HPA está no máximo (`AutoscalerAtMaxReplicas`). |
| HPA no máximo de réplicas | `kubectl -n donation-service get hpa` | Aumentar `maxReplicas` no Git (`gitops/apps/donation-service/base/policies.yaml`) e, se faltar nó, o `node_max_size` no Terraform. |
| `DonationEventsNotPublished` | Log `Falha ao despachar evento SQS` | As doações estão salvas. Verificar as credenciais da LabRole e a fila. Depois de corrigir, os eventos perdidos precisam ser reenviados a partir da tabela `donations`. |

## 3. Mitigar primeiro, investigar depois

- **Rollback de versão:** reverter o commit de deploy no Git. Não use `kubectl set image`, porque o ArgoCD desfaz alterações feitas à mão (selfHeal).
- **Mais capacidade:** mudar o `minReplicas` do HPA no Git.
- **Região indisponível:** acionar o DR (`./infra/terraform/tf.sh dr apply` e a restauração; ver docs/dr).

## 4. Encerramento

1. Confirmar que o burn rate de 5 min voltou para menos de 1× e que o alerta resolveu.
2. Registrar a linha do tempo no incidente.
3. Para todo SEV1 e para todo incidente que consumiu mais de 20 % do error budget, abrir o post-mortem (modelo em docs/itsm).
