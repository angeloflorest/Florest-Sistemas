"""Fixtures sintéticas: nenhum A1 real, senha de cliente ou chamada à SEFAZ."""
import copy, json, sys
from pathlib import Path
from datetime import datetime, timezone
from cryptography import x509
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.serialization import pkcs12
sys.path.insert(0, str(Path(__file__).resolve().parents[2]/"conector-fiscal/src"))
from conector import exemplos
from conector.modelos import EmpresaEntrada, NFCeEntrada
from conector.fiscal.assinatura import certificado_teste
from conector.fiscal.calculo import calcular_mercadoria
from conector.config import config

root=Path(__file__).resolve().parents[2]
out=root/"supabase/functions/_shared/nfce-direta/tests"
out.mkdir(parents=True,exist_ok=True)
e=EmpresaEntrada.model_validate(exemplos.EMPRESA).model_dump(mode="json",exclude_none=True)
n=NFCeEntrada.model_validate(exemplos.NFCE|{"serie":1,"data_emissao":"2026-12-28T12:00:00-03:00"}).model_dump(mode="json",exclude_none=True)
pem=certificado_teste("FIXTURE PUBLICA SEM VALOR",e["cnpj"])
key=serialization.load_pem_private_key(pem.encode(),None)
cert=x509.load_pem_x509_certificate(pem.encode())
material={"key":key.private_bytes(serialization.Encoding.PEM,serialization.PrivateFormat.PKCS8,serialization.NoEncryption()).decode(),"cert":cert.public_bytes(serialization.Encoding.PEM).decode(),"chain":"","validade":cert.not_valid_after_utc.isoformat(),"inicio":cert.not_valid_before_utc.isoformat(),"titular":"FIXTURE PUBLICA SEM VALOR","cnpj":e["cnpj"]}
import base64
pfx=base64.b64encode(pkcs12.serialize_key_and_certificates(b"fixture-publica",key,cert,None,serialization.BestAvailableEncryption(b"senha-publica-teste"))).decode()
(out/"fixture.json").write_text(json.dumps({"empresa":e,"nota":n,"material":material,"pfx":pfx,"senha":"senha-publica-teste"},ensure_ascii=False,indent=2),encoding="utf-8")
casos=[]
def add(nome,empresa,nota):
    pe=EmpresaEntrada.model_validate(empresa);pn=NFCeEntrada.model_validate(nota)
    calc,erros=calcular_mercadoria(pe,pn)
    assert not erros,(nome,erros)
    casos.append({"nome":nome,"empresa":empresa,"nota":nota,"totais":{k:str(v) for k,v in calc.totais.items()},"itens":[{k:str(v) for k,v in vars(x).items()} for x in calc.itens]})
add("normal-00-rtc",e,n)
for crt,regime in [("1","SIMPLES_NACIONAL"),("4","MEI")]:
    for csosn in ["102","103","300","400","500"]:
        a,b=copy.deepcopy(e),copy.deepcopy(n);a["regime_tributario"]=regime;b["itens"][0]["impostos"]={"icms":{"origem":"0","csosn":csosn},"pis":{"cst":"49"},"cofins":{"cst":"99"}}
        if csosn=="500":b["itens"][0]["cest"]="1700100"
        add(f"crt{crt}-csosn{csosn}",a,b)
for cst in ["20","40","41","50","60"]:
    a,b=copy.deepcopy(e),copy.deepcopy(n);icms=b["itens"][0]["impostos"]["icms"]={"origem":"0","cst":cst}
    if cst=="20":icms.update(aliquota="18.00",reducao_base="33.33",aliquota_fcp="2.00",base_fcp="29.80")
    if cst=="60":
        b["itens"][0]["cest"]="1700100";icms["st_retido"]={"base":"29.80","aliquota":"18.00","icms_substituto":"1.00","icms_retido":"5.36","fcp":{"base":"29.80","aliquota":"2.00","valor":"0.60"}}
    add(f"cst{cst}",a,b)
a,b=copy.deepcopy(e),copy.deepcopy(n);a["regime_tributario"]="SIMPLES_EXCESSO_SUBLIMITE";add("crt2-cst00",a,b)
for cst in ["04","05","06","07","08","09","49","99"]:
    a,b=copy.deepcopy(e),copy.deepcopy(n)
    b["itens"][0]["impostos"]["pis"]={"cst":cst};b["itens"][0]["impostos"]["cofins"]={"cst":cst}
    add(f"pis-cofins-{cst}",a,b)
a,b=copy.deepcopy(e),copy.deepcopy(n);b["itens"][0]["impostos"]["ibs_cbs"]={"cst":"410","classificacao":"410001"};add("rtc410",a,b)
a,b=copy.deepcopy(e),copy.deepcopy(n);b["itens"][0].update(quantidade="0.0010",valor_unitario="5.0000000000");b.update(valor_total="0.01",pagamentos=[{"meio":"PIX","valor":"0.01"}],troco="0.00");add("arredondamento-meio-centavo",a,b)
a,b=copy.deepcopy(e),copy.deepcopy(n);b["itens"][0].update(beneficio_fiscal="MG123456",tributos_aproximados="3.14");b["itens"][0]["impostos"]["icms"]["aliquota_fcp"]="2.00";add("fcp-cbenef-tribaprox",a,b)
a,b=copy.deepcopy(e),copy.deepcopy(n);b["itens"]=b["itens"]*3;b.update(valor_total="89.40",pagamentos=[{"meio":"CARTAO_CREDITO","valor":"30.00"},{"meio":"CARTAO_DEBITO","valor":"30.00"},{"meio":"PIX","valor":"29.40"}],troco="0.00",consumidor={"cpf":"12345678909","nome":"Maria Exemplo"});add("multiplos-itens-pagamentos",a,b)
(out/"comparacao-python.json").write_text(json.dumps(casos,ensure_ascii=False,indent=2),encoding="utf-8")
print(f"{len(casos)} cenários de referência Python; certificado sintético público gerado.")
