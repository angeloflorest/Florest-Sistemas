"""Valida XML TypeScript com XSD nfelib e assinatura signxml, independentes do gerador."""
import json,sys
from pathlib import Path
root=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(root/"conector-fiscal/src"))
from conector.fiscal.assinatura import falhas_leiaute,conferir,ler
from signxml import XMLVerifier, SignatureConfiguration, SignatureMethod, DigestAlgorithm
from cryptography import x509
from base64 import b64decode
out=[]
for p in sorted((root/"supabase/functions/_shared/nfce-direta/tests/gerados").glob("*.xml")):
    s=p.read_text(encoding="utf-8");tipo="procnfe" if p.name=="autorizada.xml" else "nfe_cancelamento" if p.name=="cancelamento.xml" else "nfe"
    erros=falhas_leiaute(s,tipo)
    if erros:
        print(p.name,erros);continue
    a=ler(s)
    if tipo=="procnfe":
        from lxml import etree
        a=a.find("{*}NFe");s=etree.tostring(a,encoding="unicode")
    cert=x509.load_der_x509_certificate(b64decode(a.findtext(".//{*}X509Certificate")))
    XMLVerifier().verify(s.encode(),x509_cert=cert,id_attribute="Id",expect_config=SignatureConfiguration(signature_methods=frozenset({SignatureMethod.RSA_SHA1}),digest_algorithms=frozenset({DigestAlgorithm.SHA1})))
    out.append(p.name)
print(json.dumps({"xml_validados":len(out),"esperados":31,"xsd_e_assinatura_independentes":len(out)==31},ensure_ascii=False))
assert len(out)==31
