#!/usr/bin/env python3
"""Monta o relatório de entrega em PDF a partir dos documentos do repositório.

  python3 scripts/build-report.py            # gera docs/relatorio/relatorio.pdf

Etapas: (1) concatena os documentos na ordem do relatório; (2) renderiza os diagramas Mermaid
em PNG (Kroki); (3) troca imagens de evidência ausentes por um aviso; (4) gera o PDF com
pandoc + XeLaTeX em container Docker (não instala nada na máquina).

Diagramas: enviados ao Kroki (https://kroki.io), que devolve o PNG. Eles só descrevem a
arquitetura de um repositório público. Para não usar o serviço externo, suba uma instância
local e aponte para ela:
  docker run -d -p 8000:8000 yuzutech/kroki   # + yuzutech/kroki-mermaid, ver docs do Kroki
  KROKI_URL=http://localhost:8000 python3 scripts/build-report.py
Se o Kroki estiver inacessível, o diagrama permanece como bloco de código no PDF.

Os placeholders {{...}} da capa devem ser preenchidos antes da entrega: o script avisa.
"""
import os, pathlib, re, subprocess, shutil, sys, urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
BUILD = ROOT / "docs/relatorio/.build"
OUT = ROOT / "docs/relatorio/relatorio.pdf"

# Ordem das seções (a capa traz a identificação, a visão geral e a fundação DevOps).
ORDER = [
    "relatorio/capa.md",
    "sre/slo-donation-service.md",
    "sre/mttr.md",
    "finops/tags.md",
    "finops/rightsizing.md",
    "finops/forecast.md",
    "dr/pcn.md",
    "dr/estrategia-dr.md",
    "itsm/ciclo-de-vida-incidente.md",
    "postmortems/2026-12-26-primeiro-deploy-aws.md",
    "runbooks/donation-service-slo.md",
    "relatorio/evidencias.md",
]

PANDOC_IMAGE = "pandoc/extra:latest"
KROKI_URL = os.environ.get("KROKI_URL", "https://kroki.io").rstrip("/")


def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"falhou: {' '.join(cmd[:6])}...\n{r.stdout[-1500:]}\n{r.stderr[-1500:]}")
    return r


def render_mermaid(text, name):
    """Troca cada bloco ```mermaid por uma imagem PNG."""
    count = 0

    def repl(m):
        nonlocal count
        count += 1
        png = BUILD / f"{name}-{count}.png"
        try:
            req = urllib.request.Request(f"{KROKI_URL}/mermaid/png", data=m.group(1).encode("utf-8"),
                                         headers={"Content-Type": "text/plain", "User-Agent": "build-report"})
            png.write_bytes(urllib.request.urlopen(req, timeout=60).read())
        except Exception as e:  # noqa: BLE001
            print(f"AVISO: diagrama {name}-{count} não renderizado ({e}); mantido como código.")
            return m.group(0)
        # Altura limitada (proporção mantida): diagramas altos não empurram a página inteira.
        return f"\n![]({png.name}){{ width=100% height=55% }}\n"

    return re.sub(r"```mermaid\n(.*?)```", repl, text, flags=re.S)


def clean_links(text):
    """Links relativos entre documentos viram texto simples (no PDF não há para onde ir)."""
    return re.sub(r"\[([^\]]+)\]\((?!https?://|#)[^)]*\.md[^)]*\)", r"\1", text)


def fix_images(text, base):
    """Imagens de evidência: copia as que existem; troca as ausentes por um aviso visível."""
    def repl(m):
        alt, path = m.group(1), m.group(2)
        src = (base / path).resolve()
        if src.exists():
            dst = BUILD / src.name
            shutil.copy(src, dst)
            return f"![{alt}]({dst.name}){{ width=95% }}"
        return f"> **[evidência a capturar]** {alt}"
    return re.sub(r"!\[([^\]]*)\]\((evidencias/[^)]+)\)", repl, text)


def main():
    if BUILD.exists():
        shutil.rmtree(BUILD)
    BUILD.mkdir(parents=True)

    parts = []
    for i, rel in enumerate(ORDER):
        p = DOCS / rel
        text = p.read_text(encoding="utf-8")
        if i > 0:
            text = re.sub(r"\A---\n.*?\n---\n", "", text, flags=re.S)
            text = "\\newpage\n\n" + text
        text = fix_images(text, p.parent)
        text = clean_links(text)
        text = render_mermaid(text, p.stem)
        parts.append(text)

    md = "\n\n".join(parts)
    pend = sorted(set(re.findall(r"\{\{[A-Z_0-9]+\}\}", md)))
    (BUILD / "relatorio.md").write_text(md, encoding="utf-8")

    # A imagem do pandoc (Alpine) não traz a DejaVu, que cobre setas e símbolos (→, ≈, ≤):
    # instala no próprio container antes de gerar o PDF.
    pandoc = ("apk add --no-cache font-dejavu >/dev/null && fc-cache -f >/dev/null && "
              "pandoc relatorio.md -o relatorio.pdf --pdf-engine=xelatex --toc --toc-depth=2 "
              "-V papersize=a4 -V geometry:margin=1.8cm -V fontsize=10pt -V 'mainfont=DejaVu Sans' "
              "-V 'monofont=DejaVu Sans Mono' -V colorlinks=true -V linkcolor=blue "
              "--syntax-highlighting=tango")
    run(["docker", "run", "--rm", "-v", f"{BUILD}:/data", "-w", "/data", "--entrypoint", "sh",
         PANDOC_IMAGE, "-c", pandoc])
    shutil.copy(BUILD / "relatorio.pdf", OUT)
    print(f"PDF gerado: {OUT.relative_to(ROOT)} ({OUT.stat().st_size // 1024} KB)")
    if pend:
        print("ATENÇÃO: preencher antes da entrega:", ", ".join(pend))
    ausentes = len(re.findall(r"evidência a capturar", md))
    if ausentes:
        print(f"ATENÇÃO: {ausentes} evidência(s) visual(is) ainda não capturada(s) (docs/relatorio/evidencias/).")


if __name__ == "__main__":
    main()
