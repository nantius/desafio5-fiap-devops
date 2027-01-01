#!/usr/bin/env python3
"""Gera docs/finops/forecast.md: projeção mensal de custos da arquitetura.

Os preços são de lista (on-demand, us-east-1). Para conferir/atualizar com a AWS Pricing API
(credenciais válidas): scripts/aws-prices.py grava docs/finops/prices-aws.json e este script
passa a usar esses valores no lugar da tabela de referência abaixo.

  python3 scripts/forecast.py
"""
import json, pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
HOURS = 730  # horas por mês

# ── Preços de referência (USD, us-east-1, on-demand). Confirmar com scripts/aws-prices.py ──
PRICE = {
    "eks_hora": 0.10,
    "t3_large_hora": 0.0832,
    "t4g_large_hora": 0.0672,
    "nat_hora": 0.045,
    "nat_gb": 0.045,
    "ipv4_hora": 0.005,
    "ebs_gp3_gb_mes": 0.08,
    "rds_t3_micro_single_hora": 0.018,
    "rds_t3_micro_multi_hora": 0.036,
    "rds_gp3_gb_mes": 0.115,
    "cwlogs_gb": 0.50,
    "kms_chave_mes": 1.00,
    "ecr_gb_mes": 0.10,
    "s3_gb_mes": 0.023,
    "ddb_gravacao_milhao": 1.25,
    "ddb_leitura_milhao": 0.25,
    "ddb_replicada_milhao": 1.875,
    "ddb_gb_mes": 0.25,
    "ddb_pitr_gb_mes": 0.20,
    "sqs_milhao": 0.40,
    "xregion_gb": 0.02,
}
override = ROOT / "docs/finops/prices-aws.json"
FONTE = "tabela de referência (preços de lista)"
if override.exists():
    PRICE.update(json.loads(override.read_text()))
    FONTE = "AWS Pricing API (docs/finops/prices-aws.json)"

# ── Premissas de uso (mensais) ────────────────────────────────────────────────
A = dict(
    nos=2, nat_gb=50, ebs_no_gb=30, pvc_gb=30, rds_storage_gb_cada=20, bancos=2,
    cwlogs_gb=2, ddb_gravacoes_m=0.1, ddb_leituras_m=0.5, ddb_gb=1, sqs_m=1,
    ecr_gb=1.2, velero_gb=5, backup_replicado_gb=4, horas_uso_lab=40,
)

def itens(nos=A["nos"], no_hora=PRICE["t3_large_hora"], rds_donation_hora=PRICE["rds_t3_micro_single_hora"],
          nats=1, horas=HOURS):
    """Itens que só custam enquanto o ambiente existe: (grupo, descrição, custo mensal se ligado 24/7)."""
    h = horas
    return [
        ("Kubernetes", "EKS control plane", PRICE["eks_hora"] * h),
        ("Kubernetes", f"{nos} nós ({'t4g' if no_hora == PRICE['t4g_large_hora'] else 't3'}.large)", nos * no_hora * h),
        ("Kubernetes", f"EBS raiz dos nós ({nos} x {A['ebs_no_gb']} GB gp3)", nos * A["ebs_no_gb"] * PRICE["ebs_gp3_gb_mes"] * h / HOURS),
        ("Kubernetes", f"Volumes Prometheus/Loki ({A['pvc_gb']} GB gp3)", A["pvc_gb"] * PRICE["ebs_gp3_gb_mes"] * h / HOURS),
        ("Kubernetes", "Logs do control plane (CloudWatch)", A["cwlogs_gb"] * PRICE["cwlogs_gb"] * h / HOURS),
        ("Rede", f"NAT Gateway ({nats} un.)", nats * PRICE["nat_hora"] * h),
        ("Rede", f"Tráfego pelo NAT ({A['nat_gb']} GB)", A["nat_gb"] * PRICE["nat_gb"] * h / HOURS),
        ("Rede", f"IPv4 público do NAT ({nats} un.)", nats * PRICE["ipv4_hora"] * h),
        ("Dados", "RDS ngo_db (t3.micro, Single-AZ)", PRICE["rds_t3_micro_single_hora"] * h),
        ("Dados", "RDS donation_db", rds_donation_hora * h),
        ("Dados", f"Storage RDS ({A['bancos']} x {A['rds_storage_gb_cada']} GB gp3)", A["bancos"] * A["rds_storage_gb_cada"] * PRICE["rds_gp3_gb_mes"] * h / HOURS),
    ]

def fixos():
    """Itens que existem sempre (inclusive com o cluster desligado): DR dos dados, registry, backups."""
    ddb = (A["ddb_gravacoes_m"] * PRICE["ddb_gravacao_milhao"] + A["ddb_leituras_m"] * PRICE["ddb_leitura_milhao"]
           + A["ddb_gb"] * (PRICE["ddb_gb_mes"] + PRICE["ddb_pitr_gb_mes"]) * 2)  # x2: tabela + réplica
    return [
        ("DR dos dados", "DynamoDB (on-demand, PITR e réplica global)", ddb + A["ddb_gravacoes_m"] * PRICE["ddb_replicada_milhao"]),
        ("DR dos dados", f"Backups RDS replicados ({A['backup_replicado_gb']} GB: transferência + storage)", A["backup_replicado_gb"] * (PRICE["xregion_gb"] + PRICE["rds_gp3_gb_mes"])),
        ("DR dos dados", "Chave KMS do DR", PRICE["kms_chave_mes"]),
        ("Registry e backups", f"ECR + réplica no DR ({A['ecr_gb']} GB x 2)", A["ecr_gb"] * 2 * PRICE["ecr_gb_mes"]),
        ("Registry e backups", f"S3 do Velero ({A['velero_gb']} GB)", A["velero_gb"] * PRICE["s3_gb_mes"]),
        ("Mensageria", "SQS (1 milhão de requisições)", max(0, A["sqs_m"] - 1) * PRICE["sqs_milhao"]),
    ]

def total(its):
    return sum(c for _, _, c in its)

def tabela(its):
    out = ["| Grupo | Item | USD/mês |", "|---|---|---:|"]
    for g, d, c in its:
        out.append(f"| {g} | {d} | {c:,.2f} |")
    out.append(f"| | **Total** | **{total(its):,.2f}** |")
    return "\n".join(out)

# ── Cenários ──────────────────────────────────────────────────────────────────
ligado = itens()
cen_a = ligado + fixos()
frac = A["horas_uso_lab"] / HOURS
cen_b = [(g, f"{d}", c * frac) for g, d, c in ligado] + fixos()
cen_c = (itens(nos=3, rds_donation_hora=PRICE["rds_t3_micro_multi_hora"], nats=3) + fixos())
cen_g = itens(no_hora=PRICE["t4g_large_hora"]) + fixos()

# DR: standby ligado 24/7 com 1 nó (restaura bancos do backup replicado)
dr_ligado = [
    ("Kubernetes", "EKS control plane (DR)", PRICE["eks_hora"] * HOURS),
    ("Kubernetes", "1 nó t3.large", PRICE["t3_large_hora"] * HOURS),
    ("Kubernetes", "EBS raiz + volumes (60 GB gp3)", 60 * PRICE["ebs_gp3_gb_mes"]),
    ("Rede", "NAT + IPv4 + 20 GB de tráfego", (PRICE["nat_hora"] + PRICE["ipv4_hora"]) * HOURS + 20 * PRICE["nat_gb"]),
    ("Dados", "2 x RDS t3.micro restaurados (+ 40 GB)", 2 * PRICE["rds_t3_micro_single_hora"] * HOURS + 40 * PRICE["rds_gp3_gb_mes"]),
]

# ── Capacidade: soma dos requests x alocável dos nós ──────────────────────────
# (nome, réplicas, CPU m por réplica, memória Mi por réplica). Valores de gitops/ e dos values.yaml;
# componentes sem request definido (ArgoCD, kube-system) usam estimativa de uso típico.
PODS = [
    ("kube-system (coredns, kube-proxy, aws-node, ebs-csi, metrics-server)", 1, 700, 700),
    ("ArgoCD (6 pods, sem requests no chart; estimativa de uso)", 1, 400, 900),
    # Prometheus 100m após o rightsizing de 27/12 (era 200m); Loki 50m (era 100m). Ver docs/finops/rightsizing.md.
    ("Prometheus + Operator + Alertmanager + kube-state-metrics", 1, 140, 960),
    ("Grafana", 1, 50, 192),
    ("Loki", 1, 50, 256),
    ("Alloy", 1, 20, 96),
    ("node-exporter (DaemonSet, 2 nós)", 2, 10, 32),
    ("Datadog Agent (DaemonSet, 2 nós)", 2, 150, 352),
    ("Datadog Cluster Agent", 1, 50, 128),
    ("Velero + node-agent (2 nós)", 1, 60, 352),
    ("donation-service (2 réplicas)", 2, 50, 48),
    ("ngo-service", 1, 50, 96),
    ("volunteer-service", 1, 50, 112),
    ("self-healing + loadgen", 1, 55, 72),
]
cpu_req = sum(n * c for _, n, c, _ in PODS)
mem_req = sum(n * m for _, n, _, m in PODS)
alloc_cpu_2, alloc_mem_2 = 2 * 1930, 2 * 7000  # t3.large no EKS: ~1,93 vCPU e ~7 GiB alocáveis (aprox.)

a, b, c, g = total(cen_a), total(cen_b), total(cen_c), total(cen_g)
dr_total, fixo_total = total(dr_ligado), total(fixos())
economia_g = total(cen_a) - total(cen_g)

md = f"""# Forecast de custos mensais

> Gerado por `scripts/forecast.py`. Fonte dos preços: **{FONTE}**, região us-east-1, sob demanda, em USD. Refaça com `python3 scripts/forecast.py` depois de ajustar as premissas.
> Os preços de lista devem ser confirmados no AWS Pricing Calculator antes de apresentar valores como definitivos: o script `scripts/aws-prices.py` consulta a API oficial e o forecast passa a usá-la.
> A tag `CostCenter=NGO-Core` e `Project=SolidaryTech` em todos os recursos permitem ver estes mesmos números no Cost Explorer (filtro por tag, depois de ativadas como *cost allocation tags*).

## Resumo

| Cenário | USD/mês | Quando usar |
|---|---:|---|
| **A. Ambiente como provisionado, 24/7** | **{a:,.0f}** | Referência: tudo ligado o mês inteiro |
| **B. Laboratório ligado só durante testes e gravação ({A["horas_uso_lab"]} h/mês)** | **{b:,.0f}** | Uso real do hackathon: `terraform destroy` fora da janela de uso |
| **C. Produção real (3 nós, 3 NATs, RDS Multi-AZ no banco de doações)** | **{c:,.0f}** | Meta de 99,95 % e alta disponibilidade por AZ |
| **D. Nós Graviton (t4g) no cenário A** | **{g:,.0f}** | Economia de {economia_g:,.0f} USD/mês ({economia_g / a:.0%}) sem mudar a arquitetura |
| **DR em "pilot light" (padrão)** | **{fixo_total:,.0f}** | Só o que replica dados e imagens: sobe em 1 comando |
| **DR "warm standby" ligado 24/7** | **{dr_total:,.0f}** (somar ao cenário escolhido) | Se o RTO exigir região secundária já em execução |

O orçamento da conta está parametrizado em `budget_monthly_limit_usd` (padrão 300 USD, cobre o cenário A), com alertas por e-mail em 80 % do gasto real e 100 % do previsto.

## Cenário A: como provisionado, 24/7

{tabela(cen_a)}

## Cenário B: laboratório com ciclo liga/desliga

Fatores que dependem do tempo de existência (cluster, nós, NAT, bancos, volumes) são cobrados por {A["horas_uso_lab"]} h em vez de {HOURS} h. Ficam sempre cobrados apenas os itens da tabela de "fixos".

{tabela(cen_b)}

## Itens fixos (existem mesmo com o cluster desligado)

{tabela(fixos())}

Esse é também o custo do DR em pilot light: a infraestrutura de DR é código (Terraform) e só custa quando é criada; o que está sempre ligado é a replicação de dados (backups do RDS, réplica do DynamoDB, imagens do ECR e backups do Velero).

## Cenário C: produção real

Difere do A em: 3 nós (um por AZ), 3 NAT Gateways (um por AZ) e RDS Multi-AZ no `donation_db`.

{tabela(cen_c)}

## DR "warm standby" ligado 24/7 (opcional)

{tabela(dr_ligado)}

## Capacidade: os requests cabem nos nós?

Soma dos requests de toda a plataforma (valores de `gitops/` e dos `values.yaml`; ArgoCD e kube-system usam estimativa de uso típico, porque os charts não definem requests):

| Recurso | Soma dos requests | Capacidade alocável de 2 nós t3.large | Ocupação |
|---|---:|---:|---:|
| CPU | {cpu_req} m | {alloc_cpu_2} m | {cpu_req / alloc_cpu_2:.0%} |
| Memória | {mem_req} Mi | {alloc_mem_2} Mi | {mem_req / alloc_mem_2:.0%} |

2 nós `t3.large` comportam a plataforma com folga para o HPA do donation-service chegar a 8 réplicas (8 x 50m, 8 x 48Mi). Um terceiro nó só se justifica pelo SLO (tolerar a perda de uma AZ), não por falta de capacidade: é a diferença entre os cenários A e C.

## Recomendações de otimização

1. **Destruir o ambiente fora da janela de uso (aplicada).** Tudo é Terraform e GitOps: `./infra/terraform/tf.sh prod destroy` e `apply` recriam o ambiente. É a maior economia do projeto: de {a:,.0f} para {b:,.0f} USD/mês (**{1 - b / a:.0%}**). Os dados duráveis (backups do RDS replicados, réplica do DynamoDB, imagens, state) ficam fora do ciclo.
2. **Nós Graviton (`t4g.large`).** Menos {PRICE["t3_large_hora"] - PRICE["t4g_large_hora"]:.4f} USD/h por nó (**-{1 - PRICE["t4g_large_hora"] / PRICE["t3_large_hora"]:.0%}**), {economia_g:,.0f} USD/mês no cenário A. Exige imagens `linux/arm64` (os Dockerfiles já são multi-stage e as bases oficiais têm variante arm64; falta publicar manifest multi-arch com `docker buildx`). Não aplicada ainda: depende de ajuste no pipeline.
3. **Compute Savings Plan ou Reserved Instances para a base estável (produção).** O EKS control plane e o RDS são contínuos; um compromisso de 1 ano costuma reduzir o custo de nós e RDS de forma relevante. O percentual exato depende da oferta vigente e deve ser simulado no Pricing Calculator. Não se aplica ao laboratório (ciclo liga/desliga).
4. **Spot para cargas stateless de baixa criticidade.** `ngo-service`, `volunteer-service` e `loadgen` toleram interrupção (várias réplicas e PDB). O `donation-service` fica em On-Demand. Exige um segundo node group; `node_capacity_type = "SPOT"` já é suportado pelo módulo `eks`.
5. **Já aplicadas no código:** VPC endpoints gratuitos de S3 e DynamoDB (tiram esse tráfego do NAT, cobrado por GB), 1 NAT em vez de 3 no laboratório, gp3 em vez de gp2, retenção de 7 dias nos logs do EKS, retenção de 7 dias nos backups, lifecycle no ECR e no bucket do Velero, versão do Kubernetes dentro do suporte padrão (estendido custa 6x mais no control plane) e rightsizing de pods (docs/finops/rightsizing.md).

## Fora da fatura AWS

- **Datadog:** APM e AIOps (Watchdog). Trial de 14 dias; depois, plano pago por host monitorado (2 nós). Valor não incluído.
- **GitHub Actions:** minutos gratuitos do plano do repositório.

## Premissas de uso

{chr(10).join(f"- `{k}` = {v}" for k, v in A.items())}
"""
(ROOT / "docs/finops/forecast.md").write_text(md, encoding="utf-8")
print(f"A={a:.2f} B={b:.2f} C={c:.2f} Graviton={g:.2f} fixos/DR pilot={fixo_total:.2f} DR24x7={dr_total:.2f}")
print(f"requests: {cpu_req}m CPU ({cpu_req/alloc_cpu_2:.0%}), {mem_req}Mi MEM ({mem_req/alloc_mem_2:.0%})")
