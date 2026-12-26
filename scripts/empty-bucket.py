#!/usr/bin/env python3
"""Esvazia um bucket S3 versionado (objetos, versões e marcadores de exclusão) com a AWS CLI.

  python3 scripts/empty-bucket.py <bucket> <região>

Usado no `terraform destroy` do bucket do Velero (o CloudFormation não apaga bucket com conteúdo).
Não faz nada se o bucket não existir.
"""
import json, subprocess, sys, tempfile, os

bucket, region = sys.argv[1], sys.argv[2]


def aws(*args):
    r = subprocess.run(["aws", *args, "--region", region, "--output", "json"], capture_output=True, text=True)
    if r.returncode != 0:
        if "NoSuchBucket" in r.stderr:
            return None
        sys.exit(f"erro: aws {' '.join(args[:3])}: {r.stderr.strip()[:300]}")
    return json.loads(r.stdout) if r.stdout.strip() else {}


total = 0
while True:
    page = aws("s3api", "list-object-versions", "--bucket", bucket, "--max-items", "1000")
    if page is None:
        print(f"bucket {bucket} não existe: nada a fazer")
        break
    objs = [{"Key": o["Key"], "VersionId": o["VersionId"]} for o in page.get("Versions", []) + page.get("DeleteMarkers", [])]
    if not objs:
        break
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
        json.dump({"Objects": objs, "Quiet": True}, f)
    try:
        aws("s3api", "delete-objects", "--bucket", bucket, "--delete", f"file://{f.name}")
    finally:
        os.unlink(f.name)
    total += len(objs)
print(f"{bucket}: {total} versões/marcadores removidos")
