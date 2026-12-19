# Estratégia de Disaster Recovery

Implementamos **as duas opções** do desafio: **A** (Velero com bucket em outra região) e **B** (ambiente espelho, warm standby, criado com 1 comando). Elas se complementam: a B recria a infraestrutura e restaura os bancos; a A restaura o que existe só dentro do cluster (Secrets, volumes).

```mermaid
flowchart LR
  subgraph P["us-east-1 (primária)"]
    EKS1["EKS + serviços<br/>(ArgoCD)"] --> RDS1[("RDS donation_db / ngo_db")]
    EKS1 --> DDB1[("DynamoDB volunteers")]
    EKS1 -- "Velero (hora/dia)" --> S3
  end
  subgraph D["us-west-2 (DR)"]
    S3[("S3 backups do Velero")]
    BK[("Backups do RDS replicados<br/>(KMS próprio)")]
    DDB2[("Réplica global DynamoDB")]
    ECR2[("ECR replicado")]
    EKS2["EKS espelho<br/>(criado só no failover)"]
  end
  RDS1 -- "replicação contínua<br/>de backups + logs" --> BK
  DDB1 -- "tabela global" --> DDB2
  GIT[("Git: Terraform + manifestos")] --> EKS1
  GIT --> EKS2
  BK -- "restore point-in-time" --> EKS2
  S3 -- "velero restore" --> EKS2
  ECR2 --> EKS2
  DDB2 --> EKS2
```

## Opção A: Velero (backup do cluster para um bucket em outra região)

| Item | Configuração |
|---|---|
| Destino | Bucket S3 `solidarytech-velero-<conta>` em **us-west-2** (criado pelo Terraform, versionado, criptografado, sem acesso público, lifecycle de 30 dias) |
| Instalação | ArgoCD (`gitops/platform/velero`), chart 12.2.5, plugin AWS v1.15.0 |
| Credenciais | Role do nó (AWS Academy não permite IRSA). Em conta normal: IRSA com acesso só a esse bucket |
| `hourly-apps` | A cada hora, namespaces `ngo-service`, `donation-service`, `volunteer-service`, `self-healing`; retenção 72 h |
| `daily-cluster` | 03h (Brasília), todos os namespaces (exceto os do sistema) **com volumes** (kopia/node-agent para o S3); retenção 7 dias |
| Alertas | `VeleroBackupFailed`, `VeleroBackupTooOld` (sem sucesso há 3 h / 30 h), `VeleroBackupLocationUnavailable` |
| DR | O Velero do cluster espelho aponta para o mesmo bucket em modo **somente leitura** e sem agendamentos |

**Por que `fs-backup` em vez de snapshot EBS:** snapshots EBS ficam na região do volume; não servem para recuperar em outra região. O conteúdo dos volumes vai para o bucket de DR.

### Ensaio de perda de namespace (evidência para o vídeo)

Cenário: alguém apaga o namespace `donation-service` por engano. O ArgoCD recria Deployment e Service a partir do Git, mas os Secrets e ConfigMaps criados pelo Terraform (`database`, `aws-resources`) somem e os pods não sobem. O Velero devolve esses objetos.

```bash
./scripts/dr-drill.sh          # backup -> apaga o namespace -> restore -> verifica; imprime os tempos
```

Passo a passo manual (mesmo ensaio):

```bash
velero backup create drill-$(date +%H%M) --include-namespaces donation-service --wait   # 1. backup
aws s3 ls s3://solidarytech-velero-<conta>/backups/backups/ --region us-west-2          # 2. prova: está em us-west-2
kubectl delete namespace donation-service                                                # 3. desastre
velero restore create --from-backup drill-<hhmm> --wait                                  # 4. restauração
kubectl -n donation-service get pods                                                     # 5. serviço volta
```

## Opção B: ambiente espelho (warm standby) com 1 comando

O Terraform está modularizado (`infra/terraform/modules/*`) e o stack `platform` aceita a região como variável. O arquivo `envs/dr.tfvars` descreve o espelho em **us-west-2**: VPC `10.1.0.0/16`, EKS com 1 nó (escala depois), bancos, fila, ArgoCD apontando para `gitops/clusters/dr`.

```bash
./infra/terraform/tf.sh dr apply        # o comando único
```

O que o comando faz sozinho no failover:
1. Descobre na própria região de DR os **backups replicados** do RDS (não lê o state de us-east-1, que pode estar fora) e restaura `donation_db` e `ngo_db` a partir deles (`restore_to_point_in_time`, último ponto disponível, chave KMS do DR).
2. Usa a **réplica global** do DynamoDB (não cria tabela nova).
3. Cria rede, EKS, fila SQS e Secrets nos namespaces.
4. Instala o ArgoCD, que aplica `gitops/clusters/dr`: serviços (imagens do **ECR replicado em us-west-2**), observabilidade e Velero em modo leitura.

`RESTORE=false ./infra/terraform/tf.sh dr apply` cria bancos vazios (simulação sem consumir os backups).

### Dados: o que está replicado e como

| Dado | Mecanismo | RPO | Recurso Terraform |
|---|---|---|---|
| `donation_db`, `ngo_db` | Replicação automática de backups entre regiões (snapshots + logs de transação) | ≤ 15 min (objetivo) | `modules/rds-backup-replication` |
| Voluntários | DynamoDB Global Table (réplica em us-west-2) | ~1 s | `modules/dynamodb` (`replica_regions`) |
| Imagens | Replicação do ECR por prefixo `solidarytech/` | minutos | `modules/ecr` |
| Estado do cluster | Velero (hora/dia) | 1 h / 24 h | `gitops/platform/velero` |
| Infra e manifestos | Git | 0 | repositório |

## Roteiro de failover (região primária indisponível)

1. **Confirmar** os critérios do PCN (seção 5) e registrar o início do incidente.
2. `./infra/terraform/tf.sh dr apply` (aprovar o plano). Acompanhar os tempos.
3. `aws eks update-kubeconfig --name solidarytech-dr --region us-west-2`.
4. Verificar: `kubectl -n argocd get applications` (tudo `Synced/Healthy`), `kubectl get pods -A`.
5. Smoke test dos serviços (`kubectl port-forward` + chamadas de `local/smoke-test.sh`).
6. Conferir o **dado mais recente** em `donation_db` (`SELECT max(created_at) FROM donations`) e registrar o RPO efetivo.
7. Redirecionar o tráfego para o cluster de DR (limitação: sem Ingress/DNS público ainda, ver PCN seção 9).
8. Comunicar (modelos em docs/itsm).

### Retorno (failback)

Quando a região primária voltar: congelar escritas no DR, copiar os dados novos de volta (dump do `donation_db`), aplicar `./infra/terraform/tf.sh prod apply` e só então desligar o DR com `./infra/terraform/tf.sh dr destroy`. Fazer em janela combinada com as ONGs.

## Custo

DR em pilot light: **~US$ 3/mês** (KMS, backups replicados, réplica do DynamoDB, ECR, S3). O stack de DR só cobra enquanto existir (~US$ 207/mês se ficar 24/7). Detalhes em [forecast.md](../finops/forecast.md).
