"""Gera docs/openapi.json, docs/referencia.html e exemplos/*.json a partir do código. Use --conferir na esteira."""

import json
import sys
from pathlib import Path

from conector import exemplos
from conector.api import app

RAIZ = Path(__file__).resolve().parents[1]
SWAGGER = "https://cdn.jsdelivr.net/npm/swagger-ui-dist@5.17.14"
PAGINA = """<!DOCTYPE html>
<html lang="pt-BR"><head><meta charset="utf-8"><title>Conector Fiscal: referência da API</title>
<meta name="claude:search" content="Referência da API do Conector Fiscal em Swagger. Mostra como emitir NF-e, NFC-e, NFS-e, CT-e e MDF-e, com campos, exemplos, erros, eventos e webhooks. Página só de leitura.">
<meta name="viewport" content="width=device-width,initial-scale=1">
<link rel="stylesheet" href="%s/swagger-ui.css">
<style>:root{color-scheme:light}body{margin:0;background:#fff;color:#1b1f24;font:16px/1.5 system-ui,sans-serif}
#ref{overflow-x:auto}#aviso{padding:12px 20px;background:#00463c;color:#fff}.swagger-ui .scheme-container{display:none}
.swagger-ui .wrapper{padding:0 16px}.swagger-ui table{display:block;overflow-x:auto}</style></head><body>
<div id="aviso">Referência para leitura. Para testar as chamadas, abra <b>/docs</b> no endereço publicado do conector.</div>
<div id="ref"><p style="padding:20px">Carregando a referência...</p></div>
<script id="spec" type="application/json">%s</script>
<script src="%s/swagger-ui-bundle.js"></script>
<script>{
const spec=JSON.parse(document.getElementById('spec').textContent);
if(window.SwaggerUIBundle)SwaggerUIBundle({spec,dom_id:'#ref',supportedSubmitMethods:[],defaultModelsExpandDepth:0,docExpansion:'list'});
else document.getElementById('ref').textContent='Não foi possível carregar o Swagger. Verifique a conexão com cdn.jsdelivr.net.';
}</script></body></html>
"""


def arquivos() -> dict[Path, str]:
    spec = app.openapi()
    compacto = json.dumps(spec, ensure_ascii=False, separators=(",", ":")).replace("<", "\\u003c")
    saida = {
        RAIZ / "docs/openapi.json": json.dumps(spec, ensure_ascii=False, indent=2) + "\n",
        RAIZ / "docs/referencia.html": PAGINA % (SWAGGER, compacto, SWAGGER),
    }
    for nome in ("EMPRESA", "NFE", "NFCE", "NFSE", "CTE", "MDFE"):
        texto = json.dumps(getattr(exemplos, nome), ensure_ascii=False, indent=2) + "\n"
        saida[RAIZ / f"exemplos/{nome.lower()}.json"] = texto
    return saida


if __name__ == "__main__":
    novos = arquivos()
    if "--conferir" in sys.argv:
        velhos = [str(p.relative_to(RAIZ)) for p, t in novos.items() if not p.exists() or p.read_text("utf-8") != t]
        if velhos:
            sys.exit("Desatualizado, rode python scripts/gerar_docs.py: " + ", ".join(velhos))
    else:
        for p, t in novos.items():
            p.write_text(t, "utf-8")
