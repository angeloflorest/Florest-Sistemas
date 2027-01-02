// Mapeamento da venda gravada para o contrato NFC-e do Conector Fiscal.
// Não inventa NCM, CFOP, CST, CSOSN nem alíquota: o que faltar volta como pendência.

const SIMPLES = new Set(["1", "2", "4"]);

export function digitos(v) {
  return String(v ?? "").replace(/\D/g, "");
}

export function dinheiro(v) {
  const n = Number(v);
  if (!Number.isFinite(n)) return null;
  return (Math.round(n * 100) / 100).toFixed(2);
}

export function quantidade4(v) {
  const n = Number(v);
  if (!Number.isFinite(n) || n <= 0) return null;
  return n.toFixed(4);
}

export function regimeDeCrt(crt) {
  const c = String(crt ?? "").trim();
  if (c === "1") return "SIMPLES_NACIONAL";
  if (c === "2") return "SIMPLES_EXCESSO_SUBLIMITE";
  if (c === "4") return "MEI";
  if (c === "3") return "REGIME_NORMAL";
  return null;
}

export function meioPagamento(forma) {
  const chave = String(forma ?? "")
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .trim()
    .toLowerCase();
  if (!chave) return { meio: "OUTROS", descricao: "Outros" };
  if (chave === "dinheiro") return { meio: "DINHEIRO" };
  if (chave === "pix") return { meio: "PIX" };
  if (chave.includes("debito")) return { meio: "CARTAO_DEBITO" };
  if (chave.includes("credito") && chave.includes("loja")) return { meio: "CREDITO_LOJA" };
  if (chave.includes("credito") || chave === "cartao") return { meio: "CARTAO_CREDITO" };
  if (chave.includes("prazo")) return { meio: "CREDITO_LOJA" };
  if (chave === "cheque") return { meio: "CHEQUE" };
  if (chave === "boleto") return { meio: "BOLETO" };
  if (chave.includes("transfer")) return { meio: "TRANSFERENCIA" };
  if (chave.includes("sem pagamento")) return { meio: "SEM_PAGAMENTO" };
  const descricao = String(forma).trim().slice(0, 60);
  return { meio: "OUTROS", descricao: descricao.length >= 2 ? descricao : "Outros" };
}

export function pendenciasProduto(p, crt) {
  const falta = [];
  if (digitos(p?.ncm).length !== 8) falta.push("NCM");
  if (!/^\d{4}$/.test(digitos(p?.cfop))) falta.push("CFOP");
  const codigo = digitos(p?.cst_csosn);
  const simples = SIMPLES.has(String(crt ?? "").trim());
  if (simples && codigo.length !== 3) falta.push("CSOSN");
  if (!simples && codigo.length !== 2) falta.push("CST");
  if (!/^\d{2}$/.test(digitos(p?.cst_pis))) falta.push("CST PIS");
  if (!/^\d{2}$/.test(digitos(p?.cst_cofins))) falta.push("CST COFINS");
  if (["01", "02"].includes(digitos(p?.cst_pis)) && (p?.aliquota_pis == null || p?.aliquota_pis === "")) {
    falta.push("alíquota de PIS");
  }
  if (["01", "02"].includes(digitos(p?.cst_cofins)) && (p?.aliquota_cofins == null || p?.aliquota_cofins === "")) {
    falta.push("alíquota de COFINS");
  }
  if (!simples && ["00", "20"].includes(codigo) && (p?.aliquota_icms == null || p?.aliquota_icms === "")) {
    falta.push("alíquota de ICMS");
  }
  if (!simples && codigo === "20" && (p?.reducao_base_icms == null || p?.reducao_base_icms === "")) {
    falta.push("redução da base de ICMS");
  }
  if (String(crt ?? "").trim() === "3") {
    if (!/^\d{3}$/.test(digitos(p?.ibs_cst))) falta.push("CST IBS/CBS");
    if (!/^\d{6}$/.test(digitos(p?.ibs_classificacao))) falta.push("classificação IBS/CBS");
  }
  if (["60", "500"].includes(codigo) && digitos(p?.cest).length !== 7) falta.push("CEST");
  return falta;
}

export function impostosDoProduto(p, crt) {
  const simples = SIMPLES.has(String(crt ?? "").trim());
  const codigo = digitos(p.cst_csosn);
  const icms = { origem: /^[0-8]$/.test(digitos(p.origem_mercadoria)) ? digitos(p.origem_mercadoria) : "0" };
  if (simples) icms.csosn = codigo;
  else {
    icms.cst = codigo;
    if (["00", "20"].includes(codigo) && p.aliquota_icms != null && p.aliquota_icms !== "") {
      icms.aliquota = Number(p.aliquota_icms).toFixed(2);
    }
    if (codigo === "20" && p.reducao_base_icms != null && p.reducao_base_icms !== "") {
      icms.reducao_base = Number(p.reducao_base_icms).toFixed(2);
    }
  }
  const pis = { cst: digitos(p.cst_pis) };
  const cofins = { cst: digitos(p.cst_cofins) };
  if (["01", "02"].includes(pis.cst) && p.aliquota_pis != null && p.aliquota_pis !== "") {
    pis.aliquota = Number(p.aliquota_pis).toFixed(2);
  }
  if (["01", "02"].includes(cofins.cst) && p.aliquota_cofins != null && p.aliquota_cofins !== "") {
    cofins.aliquota = Number(p.aliquota_cofins).toFixed(2);
  }
  const impostos = { icms, pis, cofins };
  if (String(crt ?? "").trim() === "3") {
    impostos.ibs_cbs = { cst: digitos(p.ibs_cst), classificacao: digitos(p.ibs_classificacao) };
  }
  return impostos;
}

export function empresaParaConector(config) {
  const cnpj = digitos(config?.cnpj);
  const ie = digitos(config?.inscricao_estadual);
  const cep = digitos(config?.cep);
  const ibge = digitos(config?.codigo_ibge);
  const regime = regimeDeCrt(config?.crt);
  const faltas = [];
  if (cnpj.length !== 14) faltas.push("CNPJ");
  if (String(config?.razao_social ?? "").trim().length < 2) faltas.push("razão social");
  if (ie.length < 2) faltas.push("inscrição estadual");
  if (!regime) faltas.push("CRT");
  if (!String(config?.endereco ?? "").trim()) faltas.push("logradouro");
  if (!String(config?.bairro ?? "").trim()) faltas.push("bairro");
  if (ibge.length !== 7) faltas.push("código IBGE");
  if (!String(config?.municipio ?? "").trim()) faltas.push("município");
  if (!/^[A-Z]{2}$/.test(String(config?.uf ?? "").trim().toUpperCase())) faltas.push("UF");
  if (cep.length !== 8) faltas.push("CEP");
  if (faltas.length) return { faltas };
  const razao = String(config.razao_social).trim().slice(0, 60);
  const fantasia = String(config.nome_fantasia ?? "").trim().slice(0, 60);
  return {
    empresa: {
      cnpj,
      razao_social: razao,
      ...(fantasia ? { nome_fantasia: fantasia } : {}),
      inscricao_estadual: ie,
      ...(config.inscricao_municipal ? { inscricao_municipal: String(config.inscricao_municipal).trim().slice(0, 15) } : {}),
      regime_tributario: regime,
      endereco: {
        logradouro: String(config.endereco).trim().slice(0, 60),
        numero: String(config.numero ?? "").trim().slice(0, 60) || "S/N",
        ...(String(config.complemento ?? "").trim() ? { complemento: String(config.complemento).trim().slice(0, 60) } : {}),
        bairro: String(config.bairro).trim().slice(0, 60),
        codigo_municipio: ibge,
        municipio: String(config.municipio).trim().slice(0, 60),
        uf: String(config.uf).trim().toUpperCase(),
        cep,
      },
    },
  };
}
