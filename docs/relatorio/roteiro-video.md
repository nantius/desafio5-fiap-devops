# Roteiro do vídeo (até 20 minutos)

O enunciado pede **pitch executivo** (15 a 20 min) e **demo técnica** (fundação + Fase 5) no mesmo vídeo de até 20 min. A divisão abaixo soma 20 min: o pitch fica nos primeiros blocos, a demo mostra o ambiente operando. **Tudo que o enunciado pede precisa aparecer funcionando**; o que não for mostrado ou documentado perde pontos.

## Preparação (antes de gravar)

1. `./infra/terraform/tf.sh prod apply` (~25 min). Cadastrar no GitHub os secrets `AWS_*` (credenciais do lab) e a variável `DEPLOY_ENABLED=true`.
2. Fazer um push em cada serviço para o pipeline publicar as imagens e o ArgoCD sincronizar.
3. Conta Datadog (trial) com a chave em `TF_VAR_datadog_api_key`; deixar o gerador de carga (`loadgen`) rodando **30 minutos antes** para os painéis e o Watchdog terem dados.
4. Abas abertas: GitHub Actions, ArgoCD (`kubectl -n argocd port-forward svc/argocd-server 8080:80`), Grafana (`port-forward` do `kube-prometheus-stack-grafana`), Datadog APM, Discord, terminal.
5. Rodar o ensaio de DR **antes** de gravar e anotar os tempos no PCN.

## Linha do tempo

| Tempo | Bloco | O que mostrar | Requisito atendido |
|---|---|---|---|
| 0:00 a 2:00 | **Abertura (pitch)** | O problema: picos de acesso, doação não pode parar, custo e SLA. Arquitetura em 1 slide (diagrama do relatório). | Pitch executivo |
| 2:00 a 5:00 | **CI/CD e DevSecOps** | Um workflow rodando na aba Actions: testes, SAST, Trivy, SBOM, push. Mostrar a aba *Security* com os achados. Commit automático da tag. | Pipelines, DevSecOps |
| 5:00 a 7:00 | **GitOps (ArgoCD)** | ArgoCD com as Applications `Synced/Healthy`. Fazer uma mudança no Git (ex.: número de réplicas) e ver o ArgoCD aplicar, sem `kubectl`. | Deploy via ArgoCD |
| 7:00 a 9:00 | **Terraform e tags (FinOps)** | `terraform plan` ou `apply` mostrando módulos; `aws resourcegroupstaggingapi get-resources --tag-filters Key=Project,Values=SolidaryTech` e a tabela de tags. Mostrar o `plan` falhando com `project=Outro`. | Terraform, tags |
| 9:00 a 11:00 | **APM, traces e logs** | Uma doação (`curl POST /donations`); no Datadog, o trace distribuído (HTTP, INSERT no PostgreSQL, publicação no SQS); no Grafana/Loki, o log com o mesmo `trace_id`. | APM, Distributed Tracing |
| 11:00 a 13:00 | **Dashboard SRE** | Dashboard *SLO - donation-service*: os dois SLIs, SLO, error budget, burn rate. Explicar os números (documento de SLO). | Dashboard SRE, SLIs/SLOs |
| 13:00 a 16:00 | **Incidente: do alerta ao rollback** | Publicar um deploy defeituoso, mostrar o dashboard queimando, o alerta no Discord, o workflow `self-heal` revertendo, o ArgoCD voltando a versão e o dashboard normalizando. Mostrar o **tempo total** (MTTR). Mostrar o alerta do Watchdog (AIOps). | Alertas, automação, MTTR, AIOps |
| 16:00 a 18:00 | **DR em ação** | `scripts/dr-drill.sh`: backup do Velero, bucket em us-west-2, perda do namespace, restauração. Em seguida, mostrar o stack de DR pronto (`tf.sh dr plan`) e os backups replicados do RDS. | Backup/DR (opções A e B) |
| 18:00 a 20:00 | **Fechamento executivo** | PCN: RTO 1 h, RPO 15 min. Forecast: US$ ~276/mês ligado 24/7, ~US$ 18/mês no modelo liga/desliga, DR em US$ 3/mês. Decisão pedida à diretoria (opções de investimento do PCN). | PCN, FinOps |

## Falas-chave por bloco

- **Valor, não ferramenta.** Cada demonstração responde a uma pergunta da diretoria: "se a nuvem cair?" (DR), "quanto custa?" (forecast, tags), "como sei que está bom?" (SLO), "quão rápido voltamos?" (MTTR).
- **O número que importa:** *error budget*. "Prometemos 99,9 % de sucesso nas doações, o que dá 43 minutos de erro por mês. O painel mostra quanto desse orçamento já foi gasto."
- **Honestidade sobre limites** (reduz risco de perguntas incômodas): ambiente de laboratório (AWS Academy, sem IRSA), banco de doações em instância única fora de produção, sem entrada pública ainda.

## Checklist de evidências (print/vídeo)

- [ ] Actions com todos os jobs verdes e a aba *Security*
- [ ] ArgoCD: Applications `Synced/Healthy`
- [ ] Saída do `terraform plan/apply`; tabela de tags; `plan` rejeitando tag inválida
- [ ] Trace no Datadog com spans do PostgreSQL e do SQS; log correlacionado
- [ ] Dashboard *SLO - donation-service* com valores reais
- [ ] Alerta no Discord, workflow `self-heal` executado e commit `rollback(...)`
- [ ] Alerta/História do Watchdog no Datadog
- [ ] Saída completa do `scripts/dr-drill.sh`; bucket do Velero em us-west-2
- [ ] Backups do RDS replicados (`aws rds describe-db-instance-automated-backups --region us-west-2`)
- [ ] Tabela de tempos do PCN preenchida
