#!/usr/bin/env python3
"""Consulta os preços na AWS Pricing API (somente leitura) e grava docs/finops/prices-aws.json.

Requer credenciais válidas (a Pricing API fica em us-east-1). O forecast.py passa a usar
esse arquivo no lugar da tabela de referência.

  python3 scripts/aws-prices.py && python3 scripts/forecast.py
"""
import json, os, pathlib, subprocess, tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
LOC = "US East (N. Virginia)"
# chave do forecast.py -> (serviço, filtros, unidade esperada, fator para a unidade do forecast)
Q = {
    "eks_hora":                 ("AmazonEKS", {"location": LOC, "usagetype": "USE1-AmazonEKS-Hours:perCluster"}),
    "t3_large_hora":            ("AmazonEC2", {"instanceType": "t3.large", "location": LOC, "operatingSystem": "Linux", "tenancy": "Shared", "preInstalledSw": "NA", "capacitystatus": "Used"}),
    "t4g_large_hora":           ("AmazonEC2", {"instanceType": "t4g.large", "location": LOC, "operatingSystem": "Linux", "tenancy": "Shared", "preInstalledSw": "NA", "capacitystatus": "Used"}),
    "nat_hora":                 ("AmazonEC2", {"location": LOC, "usagetype": "USE1-NatGateway-Hours"}),
    "nat_gb":                   ("AmazonEC2", {"location": LOC, "usagetype": "USE1-NatGateway-Bytes"}),
    "rds_t3_micro_single_hora": ("AmazonRDS", {"instanceType": "db.t3.micro", "location": LOC, "databaseEngine": "PostgreSQL", "deploymentOption": "Single-AZ"}),
    "rds_t3_micro_multi_hora":  ("AmazonRDS", {"instanceType": "db.t3.micro", "location": LOC, "databaseEngine": "PostgreSQL", "deploymentOption": "Multi-AZ"}),
}

out = {}
for key, (svc, flt) in Q.items():
    filters = [{"Type": "TERM_MATCH", "Field": k, "Value": v} for k, v in flt.items()]
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
        json.dump(filters, f)
    r = subprocess.run(["aws", "pricing", "get-products", "--region", "us-east-1", "--service-code", svc,
                        "--filters", f"file://{f.name}", "--max-results", "10", "--output", "json"],
                       capture_output=True, text=True, timeout=60)
    os.unlink(f.name)
    if r.returncode != 0:
        raise SystemExit(f"{key}: {r.stderr.strip()[:200]}")
    for item in json.loads(r.stdout)["PriceList"]:
        for term in json.loads(item)["terms"].get("OnDemand", {}).values():
            for dim in term["priceDimensions"].values():
                usd = float(dim["pricePerUnit"].get("USD", "0"))
                if usd > 0 and key not in out:
                    out[key] = usd
    print(f"{key:28} {out.get(key, 'NÃO ENCONTRADO')}")

(ROOT / "docs/finops/prices-aws.json").write_text(json.dumps(out, indent=1))
print("gravado docs/finops/prices-aws.json")
