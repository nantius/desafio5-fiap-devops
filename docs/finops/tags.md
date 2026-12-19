# Política de tags (FinOps)

Toda tag é definida no Terraform, uma vez, no `default_tags` do provider AWS (`infra/terraform/platform/providers.tf`). Nenhum recurso é criado sem elas.

| Tag | Valor | Para que serve |
|---|---|---|
| `Project` | `SolidaryTech` | Separar o custo do projeto na conta |
| `Environment` | `Production` | Separar ambientes |
| `CostCenter` | `NGO-Core` | Centro de custo da diretoria |
| `Owner` | `platform-team` | Responsável pelo recurso |
| `ManagedBy` | `Terraform` | Distinguir de recursos criados à mão (que devem ser exceção) |
| `Repository` | URL do repositório | Rastrear a origem do código |
| `DRRole` | `primary` ou `standby` | Separar o custo do DR do custo da operação |
| `Service` | nome do serviço | Custo por serviço (RDS, tabela, fila, ECR) |

## Como a política é imposta

- **Validação no `plan`:** valores fora da política (por exemplo `Project=Outro`) fazem o `terraform plan` falhar. Testado: `project=Outro`, `environment=Prod` e `cost_center=Marketing` são rejeitados.
- **Recursos que o `default_tags` não alcança** recebem as tags por outro caminho: instâncias, volumes e interfaces de rede dos nós (`tag_specifications` do launch template), volumes EBS criados pelo Kubernetes (`extraVolumeTags` do driver EBS CSI) e snapshots do RDS (`copy_tags_to_snapshot`).
- **Evidência:** no `terraform plan` do ambiente de produção, os 33 recursos AWS que aceitam tags tinham as três tags obrigatórias (verificação feita sobre o JSON do plano). Exemplo do banco de doações:

```
Project=SolidaryTech  Environment=Production  CostCenter=NGO-Core  Owner=platform-team
ManagedBy=Terraform   DRRole=primary  Service=donation-service  Name=solidarytech-prod-donation
```

## Ver o custo por tag

1. Ativar as *cost allocation tags* (feito por `modules/budget`, `enable_budget = true`; depende de a conta permitir).
2. Cost Explorer → *Group by* → Tag → `CostCenter` ou `Service`.
3. Orçamento mensal com alertas por e-mail em 80 % do gasto real e 100 % do previsto (`modules/budget`).

Comando para listar o que existe com a tag, direto da API (evidência para o vídeo):

```bash
aws resourcegroupstaggingapi get-resources --tag-filters Key=Project,Values=SolidaryTech \
  --query 'ResourceTagMappingList[].[ResourceARN, Tags[?Key==`CostCenter`]|[0].Value]' --output table
```
