#!/usr/bin/env bash
# Mostra, de forma legível, os backups do RDS replicados para a região de DR:
# região de origem e de destino, status, retenção e o último ponto restaurável.
#
#   ./scripts/dr-backups-status.sh
#   DEST_REGION=us-west-2 ./scripts/dr-backups-status.sh
#
# Evidência do RPO dos bancos: "Atraso do último ponto" é o quanto de dado se perderia se a região
# primária caísse agora. O campo Region da API do RDS é a região de ORIGEM; a de destino é a da consulta.
set -euo pipefail

DEST=${DEST_REGION:-us-west-2}
backups=$(aws rds describe-db-instance-automated-backups --region "$DEST" --output json)

python3 - "$DEST" "$backups" <<'PY'
import json
import sys
from datetime import datetime, timezone

dest = sys.argv[1]
items = json.loads(sys.argv[2])["DBInstanceAutomatedBackups"]
now = datetime.now(timezone.utc)


def parse(ts):
    return datetime.fromisoformat(ts.replace("Z", "+00:00")) if ts else None


def show(dt):
    return f"{dt.astimezone():%Y-%m-%d %H:%M:%S %Z}" if dt else "-"


print()
print(f"Backups do RDS replicados  |  consulta na região de DESTINO: {dest}")
print("=" * 74)
if not items:
    print("Nenhum backup replicado encontrado.")
    sys.exit(1)

for b in sorted(items, key=lambda x: x["DBInstanceIdentifier"]):
    window = b.get("RestoreWindow", {})
    first = parse(window.get("EarliestTime"))
    last = parse(window.get("LatestTime"))
    lag = "-"
    if last:
        secs = int((now - last).total_seconds())
        lag = f"{secs // 60} min {secs % 60:02d} s"
    key = b.get("KmsKeyId", "").split("/")[-1][:13]
    print(f"Banco ................... {b['DBInstanceIdentifier']}")
    print(f"Origem -> Destino ....... {b['Region']} -> {dest}")
    print(f"Status .................. {b['Status']}")
    print(f"Retenção ................ {b['BackupRetentionPeriod']} dias")
    print(f"Restaurável a partir de . {show(first)}")
    print(f"Restaurável até ......... {show(last)}   (último ponto disponível)")
    print(f"Atraso do último ponto .. {lag}   (perda de dados se a região caísse agora)")
    print(f"Criptografia ............ KMS em {dest} (chave {key}...)")
    print("-" * 74)
PY
