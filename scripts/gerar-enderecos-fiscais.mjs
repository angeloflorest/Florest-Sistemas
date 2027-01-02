import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const raiz = join(dirname(fileURLToPath(import.meta.url)), "..");
const homolog = JSON.parse(readFileSync(join(raiz, "supabase/functions/_shared/nfce-direta/enderecos.json"), "utf8"));

const troca = (url, pares) => {
  let saida = url;
  for (const [de, para] of pares) saida = saida.replaceAll(de, para);
  return saida;
};

const paresProducao = [
  ["https://nfce-homologacao.svrs.rs.gov.br", "https://nfce.svrs.rs.gov.br"],
  ["https://hnfce.fazenda.mg.gov.br", "https://nfce.fazenda.mg.gov.br"],
  ["https://hportalsped.fazenda.mg.gov.br", "https://portalsped.fazenda.mg.gov.br"],
  ["https://homnfce.sefaz.am.gov.br", "https://nfce.sefaz.am.gov.br"],
  ["https://homologacao.nfce.fazenda.sp.gov.br", "https://nfce.fazenda.sp.gov.br"],
  ["https://www.homologacao.nfce.fazenda.sp.gov.br", "https://www.nfce.fazenda.sp.gov.br"],
  ["https://homologacao.nfce.sefa.pr.gov.br", "https://nfce.sefa.pr.gov.br"],
  ["https://nfce-homologacao.sefazrs.rs.gov.br", "https://nfce.sefazrs.rs.gov.br"],
  ["https://hom.nfce.sefaz.ms.gov.br", "https://nfce.sefaz.ms.gov.br"],
  ["https://homologacao.sefaz.mt.gov.br", "https://www.sefaz.mt.gov.br"],
  ["https://homolog.sefaz.go.gov.br", "https://nfe.sefaz.go.gov.br"],
];

const inutilizacaoNfce = (autorizacao) => {
  if (autorizacao.includes("svrs.rs.gov.br")) {
    return autorizacao.replace("/NfeAutorizacao/NFeAutorizacao4.asmx", "/nfeinutilizacao/nfeinutilizacao4.asmx");
  }
  return autorizacao
    .replace("NFeAutorizacao4", "NFeInutilizacao4")
    .replace("NfeAutorizacao4", "NfeInutilizacao4");
};

function nfceAmbiente(origem, producao) {
  const saida = {};
  for (const [uf, urls] of Object.entries(origem)) {
    const atual = {};
    for (const [k, v] of Object.entries(urls)) {
      atual[k] = producao && k !== "qrcode" && k !== "consulta" ? troca(v, paresProducao) : v;
      if (producao && (k === "qrcode" || k === "consulta")) atual[k] = troca(v, paresProducao);
    }
    atual.inutilizacao = inutilizacaoNfce(atual.autorizacao);
    saida[uf] = atual;
  }
  return saida;
}

const nfeProducaoPropria = {
  AM: {
    autorizacao: "https://nfe.sefaz.am.gov.br/services2/services/NfeAutorizacao4",
    consulta_soap: "https://nfe.sefaz.am.gov.br/services2/services/NfeConsulta4",
    evento: "https://nfe.sefaz.am.gov.br/services2/services/RecepcaoEvento4",
    situacao: "https://nfe.sefaz.am.gov.br/services2/services/NfeStatusServico4",
    inutilizacao: "https://nfe.sefaz.am.gov.br/services2/services/NfeInutilizacao4",
  },
  BA: {
    autorizacao: "https://nfe.sefaz.ba.gov.br/webservices/NFeAutorizacao4/NFeAutorizacao4.asmx",
    consulta_soap: "https://nfe.sefaz.ba.gov.br/webservices/NFeConsultaProtocolo4/NFeConsultaProtocolo4.asmx",
    evento: "https://nfe.sefaz.ba.gov.br/webservices/NFeRecepcaoEvento4/NFeRecepcaoEvento4.asmx",
    situacao: "https://nfe.sefaz.ba.gov.br/webservices/NFeStatusServico4/NFeStatusServico4.asmx",
    inutilizacao: "https://nfe.sefaz.ba.gov.br/webservices/NFeInutilizacao4/NFeInutilizacao4.asmx",
  },
  GO: {
    autorizacao: "https://nfe.sefaz.go.gov.br/nfe/services/NFeAutorizacao4",
    consulta_soap: "https://nfe.sefaz.go.gov.br/nfe/services/NFeConsultaProtocolo4",
    evento: "https://nfe.sefaz.go.gov.br/nfe/services/NFeRecepcaoEvento4",
    situacao: "https://nfe.sefaz.go.gov.br/nfe/services/NFeStatusServico4",
    inutilizacao: "https://nfe.sefaz.go.gov.br/nfe/services/NFeInutilizacao4",
  },
  MG: {
    autorizacao: "https://nfe.fazenda.mg.gov.br/nfe2/services/NFeAutorizacao4",
    consulta_soap: "https://nfe.fazenda.mg.gov.br/nfe2/services/NFeConsultaProtocolo4",
    evento: "https://nfe.fazenda.mg.gov.br/nfe2/services/NFeRecepcaoEvento4",
    situacao: "https://nfe.fazenda.mg.gov.br/nfe2/services/NFeStatusServico4",
    inutilizacao: "https://nfe.fazenda.mg.gov.br/nfe2/services/NFeInutilizacao4",
  },
  MS: {
    autorizacao: "https://nfe.sefaz.ms.gov.br/ws/NFeAutorizacao4",
    consulta_soap: "https://nfe.sefaz.ms.gov.br/ws/NFeConsultaProtocolo4",
    evento: "https://nfe.sefaz.ms.gov.br/ws/NFeRecepcaoEvento4",
    situacao: "https://nfe.sefaz.ms.gov.br/ws/NFeStatusServico4",
    inutilizacao: "https://nfe.sefaz.ms.gov.br/ws/NFeInutilizacao4",
  },
  MT: {
    autorizacao: "https://nfe.sefaz.mt.gov.br/nfews/v2/services/NfeAutorizacao4",
    consulta_soap: "https://nfe.sefaz.mt.gov.br/nfews/v2/services/NfeConsulta4",
    evento: "https://nfe.sefaz.mt.gov.br/nfews/v2/services/RecepcaoEvento4",
    situacao: "https://nfe.sefaz.mt.gov.br/nfews/v2/services/NfeStatusServico4",
    inutilizacao: "https://nfe.sefaz.mt.gov.br/nfews/v2/services/NfeInutilizacao4",
  },
  PE: {
    autorizacao: "https://nfe.sefaz.pe.gov.br/nfe-service/services/NFeAutorizacao4",
    consulta_soap: "https://nfe.sefaz.pe.gov.br/nfe-service/services/NFeConsultaProtocolo4",
    evento: "https://nfe.sefaz.pe.gov.br/nfe-service/services/NFeRecepcaoEvento4",
    situacao: "https://nfe.sefaz.pe.gov.br/nfe-service/services/NFeStatusServico4",
    inutilizacao: "https://nfe.sefaz.pe.gov.br/nfe-service/services/NFeInutilizacao4",
  },
  PR: {
    autorizacao: "https://nfe.sefa.pr.gov.br/nfe/NFeAutorizacao4",
    consulta_soap: "https://nfe.sefa.pr.gov.br/nfe/NFeConsultaProtocolo4",
    evento: "https://nfe.sefa.pr.gov.br/nfe/NFeRecepcaoEvento4",
    situacao: "https://nfe.sefa.pr.gov.br/nfe/NFeStatusServico4",
    inutilizacao: "https://nfe.sefa.pr.gov.br/nfe/NFeInutilizacao4",
  },
  RS: {
    autorizacao: "https://nfe.sefazrs.rs.gov.br/ws/NfeAutorizacao/NFeAutorizacao4.asmx",
    consulta_soap: "https://nfe.sefazrs.rs.gov.br/ws/NfeConsulta/NfeConsulta4.asmx",
    evento: "https://nfe.sefazrs.rs.gov.br/ws/recepcaoevento/recepcaoevento4.asmx",
    situacao: "https://nfe.sefazrs.rs.gov.br/ws/NfeStatusServico/NfeStatusServico4.asmx",
    inutilizacao: "https://nfe.sefazrs.rs.gov.br/ws/nfeinutilizacao/nfeinutilizacao4.asmx",
  },
  SP: {
    autorizacao: "https://nfe.fazenda.sp.gov.br/ws/nfeautorizacao4.asmx",
    consulta_soap: "https://nfe.fazenda.sp.gov.br/ws/nfeconsultaprotocolo4.asmx",
    evento: "https://nfe.fazenda.sp.gov.br/ws/nferecepcaoevento4.asmx",
    situacao: "https://nfe.fazenda.sp.gov.br/ws/nfestatusservico4.asmx",
    inutilizacao: "https://nfe.fazenda.sp.gov.br/ws/nfeinutilizacao4.asmx",
  },
};

const svrsNfe = (homologacao) => homologacao
  ? {
    autorizacao: "https://nfe-homologacao.svrs.rs.gov.br/ws/NfeAutorizacao/NFeAutorizacao4.asmx",
    consulta_soap: "https://nfe-homologacao.svrs.rs.gov.br/ws/NfeConsulta/NfeConsulta4.asmx",
    evento: "https://nfe-homologacao.svrs.rs.gov.br/ws/recepcaoevento/recepcaoevento4.asmx",
    situacao: "https://nfe-homologacao.svrs.rs.gov.br/ws/NfeStatusServico/NfeStatusServico4.asmx",
    inutilizacao: "https://nfe-homologacao.svrs.rs.gov.br/ws/nfeinutilizacao/nfeinutilizacao4.asmx",
  }
  : {
    autorizacao: "https://nfe.svrs.rs.gov.br/ws/NfeAutorizacao/NFeAutorizacao4.asmx",
    consulta_soap: "https://nfe.svrs.rs.gov.br/ws/NfeConsulta/NfeConsulta4.asmx",
    evento: "https://nfe.svrs.rs.gov.br/ws/recepcaoevento/recepcaoevento4.asmx",
    situacao: "https://nfe.svrs.rs.gov.br/ws/NfeStatusServico/NfeStatusServico4.asmx",
    inutilizacao: "https://nfe.svrs.rs.gov.br/ws/nfeinutilizacao/nfeinutilizacao4.asmx",
  };

const svanNfe = (homologacao) => homologacao
  ? {
    autorizacao: "https://hom.sefazvirtual.fazenda.gov.br/NFeAutorizacao4/NFeAutorizacao4.asmx",
    consulta_soap: "https://hom.sefazvirtual.fazenda.gov.br/NFeConsultaProtocolo4/NFeConsultaProtocolo4.asmx",
    evento: "https://hom.sefazvirtual.fazenda.gov.br/NFeRecepcaoEvento4/NFeRecepcaoEvento4.asmx",
    situacao: "https://hom.sefazvirtual.fazenda.gov.br/NFeStatusServico4/NFeStatusServico4.asmx",
    inutilizacao: "https://hom.sefazvirtual.fazenda.gov.br/NFeInutilizacao4/NFeInutilizacao4.asmx",
  }
  : {
    autorizacao: "https://www.sefazvirtual.fazenda.gov.br/NFeAutorizacao4/NFeAutorizacao4.asmx",
    consulta_soap: "https://www.sefazvirtual.fazenda.gov.br/NFeConsultaProtocolo4/NFeConsultaProtocolo4.asmx",
    evento: "https://www.sefazvirtual.fazenda.gov.br/NFeRecepcaoEvento4/NFeRecepcaoEvento4.asmx",
    situacao: "https://www.sefazvirtual.fazenda.gov.br/NFeStatusServico4/NFeStatusServico4.asmx",
    inutilizacao: "https://www.sefazvirtual.fazenda.gov.br/NFeInutilizacao4/NFeInutilizacao4.asmx",
  };

const nfeHomologPropria = {
  AM: {
    autorizacao: "https://homnfe.sefaz.am.gov.br/services2/services/NfeAutorizacao4",
    consulta_soap: "https://homnfe.sefaz.am.gov.br/services2/services/NfeConsulta4",
    evento: "https://homnfe.sefaz.am.gov.br/services2/services/RecepcaoEvento4",
    situacao: "https://homnfe.sefaz.am.gov.br/services2/services/NfeStatusServico4",
    inutilizacao: "https://homnfe.sefaz.am.gov.br/services2/services/NfeInutilizacao4",
  },
  BA: {
    autorizacao: "https://hnfe.sefaz.ba.gov.br/webservices/NFeAutorizacao4/NFeAutorizacao4.asmx",
    consulta_soap: "https://hnfe.sefaz.ba.gov.br/webservices/NFeConsultaProtocolo4/NFeConsultaProtocolo4.asmx",
    evento: "https://hnfe.sefaz.ba.gov.br/webservices/NFeRecepcaoEvento4/NFeRecepcaoEvento4.asmx",
    situacao: "https://hnfe.sefaz.ba.gov.br/webservices/NFeStatusServico4/NFeStatusServico4.asmx",
    inutilizacao: "https://hnfe.sefaz.ba.gov.br/webservices/NFeInutilizacao4/NFeInutilizacao4.asmx",
  },
  GO: {
    autorizacao: "https://homolog.sefaz.go.gov.br/nfe/services/NFeAutorizacao4",
    consulta_soap: "https://homolog.sefaz.go.gov.br/nfe/services/NFeConsultaProtocolo4",
    evento: "https://homolog.sefaz.go.gov.br/nfe/services/NFeRecepcaoEvento4",
    situacao: "https://homolog.sefaz.go.gov.br/nfe/services/NFeStatusServico4",
    inutilizacao: "https://homolog.sefaz.go.gov.br/nfe/services/NFeInutilizacao4",
  },
  MG: {
    autorizacao: "https://hnfe.fazenda.mg.gov.br/nfe2/services/NFeAutorizacao4",
    consulta_soap: "https://hnfe.fazenda.mg.gov.br/nfe2/services/NFeConsultaProtocolo4",
    evento: "https://hnfe.fazenda.mg.gov.br/nfe2/services/NFeRecepcaoEvento4",
    situacao: "https://hnfe.fazenda.mg.gov.br/nfe2/services/NFeStatusServico4",
    inutilizacao: "https://hnfe.fazenda.mg.gov.br/nfe2/services/NFeInutilizacao4",
  },
  MS: {
    autorizacao: "https://hom.nfe.sefaz.ms.gov.br/ws/NFeAutorizacao4",
    consulta_soap: "https://hom.nfe.sefaz.ms.gov.br/ws/NFeConsultaProtocolo4",
    evento: "https://hom.nfe.sefaz.ms.gov.br/ws/NFeRecepcaoEvento4",
    situacao: "https://hom.nfe.sefaz.ms.gov.br/ws/NFeStatusServico4",
    inutilizacao: "https://hom.nfe.sefaz.ms.gov.br/ws/NFeInutilizacao4",
  },
  MT: {
    autorizacao: "https://homologacao.sefaz.mt.gov.br/nfews/v2/services/NfeAutorizacao4",
    consulta_soap: "https://homologacao.sefaz.mt.gov.br/nfews/v2/services/NfeConsulta4",
    evento: "https://homologacao.sefaz.mt.gov.br/nfews/v2/services/RecepcaoEvento4",
    situacao: "https://homologacao.sefaz.mt.gov.br/nfews/v2/services/NfeStatusServico4",
    inutilizacao: "https://homologacao.sefaz.mt.gov.br/nfews/v2/services/NfeInutilizacao4",
  },
  PE: {
    autorizacao: "https://nfehomolog.sefaz.pe.gov.br/nfe-service/services/NFeAutorizacao4",
    consulta_soap: "https://nfehomolog.sefaz.pe.gov.br/nfe-service/services/NFeConsultaProtocolo4",
    evento: "https://nfehomolog.sefaz.pe.gov.br/nfe-service/services/NFeRecepcaoEvento4",
    situacao: "https://nfehomolog.sefaz.pe.gov.br/nfe-service/services/NFeStatusServico4",
    inutilizacao: "https://nfehomolog.sefaz.pe.gov.br/nfe-service/services/NFeInutilizacao4",
  },
  PR: {
    autorizacao: "https://homologacao.nfe.sefa.pr.gov.br/nfe/NFeAutorizacao4",
    consulta_soap: "https://homologacao.nfe.sefa.pr.gov.br/nfe/NFeConsultaProtocolo4",
    evento: "https://homologacao.nfe.sefa.pr.gov.br/nfe/NFeRecepcaoEvento4",
    situacao: "https://homologacao.nfe.sefa.pr.gov.br/nfe/NFeStatusServico4",
    inutilizacao: "https://homologacao.nfe.sefa.pr.gov.br/nfe/NFeInutilizacao4",
  },
  RS: {
    autorizacao: "https://nfe-homologacao.sefazrs.rs.gov.br/ws/NfeAutorizacao/NFeAutorizacao4.asmx",
    consulta_soap: "https://nfe-homologacao.sefazrs.rs.gov.br/ws/NfeConsulta/NfeConsulta4.asmx",
    evento: "https://nfe-homologacao.sefazrs.rs.gov.br/ws/recepcaoevento/recepcaoevento4.asmx",
    situacao: "https://nfe-homologacao.sefazrs.rs.gov.br/ws/NfeStatusServico/NfeStatusServico4.asmx",
    inutilizacao: "https://nfe-homologacao.sefazrs.rs.gov.br/ws/nfeinutilizacao/nfeinutilizacao4.asmx",
  },
  SP: {
    autorizacao: "https://homologacao.nfe.fazenda.sp.gov.br/ws/nfeautorizacao4.asmx",
    consulta_soap: "https://homologacao.nfe.fazenda.sp.gov.br/ws/nfeconsultaprotocolo4.asmx",
    evento: "https://homologacao.nfe.fazenda.sp.gov.br/ws/nferecepcaoevento4.asmx",
    situacao: "https://homologacao.nfe.fazenda.sp.gov.br/ws/nfestatusservico4.asmx",
    inutilizacao: "https://homologacao.nfe.fazenda.sp.gov.br/ws/nfeinutilizacao4.asmx",
  },
};

const ufs = Object.keys(homolog);
const svan = new Set(["MA"]);
function nfeUf(uf, homologacao) {
  if (nfeHomologPropria[uf] && homologacao) return nfeHomologPropria[uf];
  if (nfeProducaoPropria[uf] && !homologacao) return nfeProducaoPropria[uf];
  if (svan.has(uf)) return svanNfe(homologacao);
  return svrsNfe(homologacao);
}

const saida = { homologacao: { nfce: {}, nfe: {} }, producao: { nfce: {}, nfe: {} } };
saida.homologacao.nfce = nfceAmbiente(homolog, false);
saida.producao.nfce = nfceAmbiente(homolog, true);
for (const uf of ufs) {
  saida.homologacao.nfe[uf] = nfeUf(uf, true);
  saida.producao.nfe[uf] = nfeUf(uf, false);
}

writeFileSync(
  join(raiz, "supabase/functions/_shared/nfce-direta/enderecos.json"),
  JSON.stringify(saida, null, 2) + "\n",
);
console.log("enderecos.json atualizado com homologação e produção para NFC-e e NF-e.");
