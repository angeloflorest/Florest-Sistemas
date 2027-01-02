import forge from "npm:node-forge@1.5.0";
import { SignedXml } from "npm:xml-crypto@6.4.0";
import { DOMParser } from "npm:@xmldom/xmldom@0.9.12";
export type Material = {
  key: string;
  cert: string;
  chain: string;
  validade: string;
  inicio: string;
  titular: string;
  cnpj: string;
};
export function abrirPfx(
  base64: string,
  senha: string,
  cnpj: string,
  agora = new Date(),
): Material {
  if (
    base64.length > 140000 || !base64.length ||
    !/^[-A-Za-z0-9+/=\r\n]+$/.test(base64) || senha.length > 256
  ) throw new Error("A1 inválido ou maior que 100 KB.");
  let pfx: any;
  try {
    pfx = forge.pkcs12.pkcs12FromAsn1(
      forge.asn1.fromDer(forge.util.decode64(base64)),
      false,
      senha,
    );
  } catch {
    throw new Error(
      "Não foi possível abrir o A1. Confira o arquivo e a senha.",
    );
  }
  const bags = (oid: string) => pfx.getBags({ bagType: oid })[oid] ?? [];
  const keys = [
    ...bags(forge.pki.oids.pkcs8ShroudedKeyBag),
    ...bags(forge.pki.oids.keyBag),
  ].filter((x: any) => x.key?.n && x.key?.e);
  if (keys.length !== 1) {
    throw new Error("Use um certificado A1 com uma chave privada RSA.");
  }
  const key = keys[0].key;
  const certs = bags(forge.pki.oids.certBag).map((x: any) => x.cert).filter(
    Boolean,
  );
  const cert = certs.find((x: any) =>
    x.publicKey?.n?.equals(key.n) && x.publicKey?.e?.equals(key.e)
  );
  if (!cert || key.n.bitLength() < 2048) {
    throw new Error(
      "Chave RSA e certificado não correspondem ou são incompatíveis.",
    );
  }
  if (agora < cert.validity.notBefore || agora >= cert.validity.notAfter) {
    throw new Error("Certificado fora da validade.");
  }
  const cn = cert.subject.getField("CN")?.value ?? "";
  let dono: string | undefined;
  const procurar = (v: any): string | undefined => {
    if (typeof v === "string") return v.match(/([0-9A-Z]{12}[0-9]{2})$/)?.[1];
    if (Array.isArray(v)) {
      for (const x of v) {
        const a = procurar(x?.value ?? x);
        if (a) return a;
      }
    }
    return undefined;
  };
  const san = cert.getExtension("subjectAltName");
  for (const nome of san?.altNames ?? []) {
    if (nome.type !== 0) continue;
    try {
      const a = forge.asn1.fromDer(nome.value);
      const campos = a.value;
      if (
        Array.isArray(campos) &&
        forge.asn1.derToOid(campos[0].value) === "2.16.76.1.3.3"
      ) dono = procurar(campos[1]);
    } catch { /* Alguns exportadores expõem somente o CN. */ }
  }
  dono ??= cn.match(/:([0-9A-Z]{12}[0-9]{2})$/)?.[1];
  if (!dono || dono.slice(0, 8) !== cnpj.slice(0, 8)) {
    throw new Error("Use o e-CNPJ A1 da mesma raiz de CNPJ da empresa.");
  }
  return {
    key: forge.pki.privateKeyInfoToPem(
      forge.pki.wrapRsaPrivateKey(forge.pki.privateKeyToAsn1(key)),
    ),
    cert: forge.pki.certificateToPem(cert),
    chain: certs.filter((x: any) => x !== cert).map((x: any) =>
      forge.pki.certificateToPem(x)
    ).join(""),
    validade: cert.validity.notAfter.toISOString(),
    inicio: cert.validity.notBefore.toISOString(),
    titular: String(cn),
    cnpj: dono,
  };
}
export function conferirMaterial(m: Material, cnpj?: string): void {
  if (
    !m?.key?.startsWith("-----BEGIN PRIVATE KEY-----") ||
    !m.cert?.startsWith("-----BEGIN CERTIFICATE-----") ||
    !Number.isFinite(Date.parse(m.validade)) ||
    !Number.isFinite(Date.parse(m.inicio)) ||
    new Date(m.validade).getTime() <= Date.now() ||
    new Date(m.inicio).getTime() > Date.now()
  ) throw new Error("Certificado indisponível ou vencido. Envie um A1 válido.");
  if (cnpj && (!m.cnpj || m.cnpj.slice(0, 8) !== cnpj.slice(0, 8))) {
    throw new Error("O certificado A1 não pertence à raiz do CNPJ emitente desta nota.");
  }
}
export function assinar(
  xml: string,
  m: Pick<Material, "key" | "cert">,
  tag = "infNFe",
): string {
  if (!["infNFe", "infEvento", "infInut", "infDPS"].includes(tag)) {
    throw new Error("Elemento de assinatura inválido.");
  }
  const signer = new SignedXml({
    privateKey: m.key,
    publicCert: m.cert,
    signatureAlgorithm: "http://www.w3.org/2000/09/xmldsig#rsa-sha1",
    canonicalizationAlgorithm:
      "http://www.w3.org/TR/2001/REC-xml-c14n-20010315",
  });
  signer.addReference({
    xpath: `//*[local-name()='${tag}']`,
    transforms: [
      "http://www.w3.org/2000/09/xmldsig#enveloped-signature",
      "http://www.w3.org/TR/2001/REC-xml-c14n-20010315",
    ],
    digestAlgorithm: "http://www.w3.org/2000/09/xmldsig#sha1",
  });
  signer.computeSignature(xml);
  const resultado = signer.getSignedXml();
  const doc = new DOMParser().parseFromString(resultado, "text/xml");
  const assinatura = doc.getElementsByTagNameNS(
    "http://www.w3.org/2000/09/xmldsig#",
    "Signature",
  );
  if (assinatura.length !== 1) throw new Error("Assinatura XML inválida.");
  const verificador = new SignedXml({
    publicCert: m.cert,
    getCertFromKeyInfo: () => null,
  });
  verificador.loadSignature(assinatura[0]);
  if (!verificador.checkSignature(resultado)) {
    throw new Error("A assinatura local não confere.");
  }
  return resultado;
}
export function assinarTextoSha1(texto: string, keyPem: string): string {
  const md = forge.md.sha1.create();
  md.update(texto, "utf8");
  const key = forge.pki.privateKeyFromPem(keyPem);
  return forge.util.encode64(key.sign(md));
}
