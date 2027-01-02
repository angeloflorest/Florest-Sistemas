// NFC-e 4.00. Contrato convertido do conector Python; sem valores fiscais presumidos.
import { z } from "npm:zod@3.25.76";

const texto = (min: number, max: number) =>
  z.string().trim().min(min).max(max).refine(
    (v) => !/[\x00-\x08\x0b\x0c\x0e-\x1f]/.test(v),
    "Caractere XML inválido.",
  );
const digitos = (n: number) => z.string().regex(new RegExp(`^\\d{${n}}$`));
export const decimal = (casas: number, max = "9999999999999") =>
  z.union([z.string(), z.number().finite()]).transform(String).refine(
    (v) =>
      new RegExp(`^\\d{1,13}(?:\\.\\d{1,${casas}})?$`).test(v) &&
      Number(v) <= Number(max),
    "Decimal inválido ou com casas excedentes.",
  );
const moeda = decimal(2);
const taxa = decimal(2, "100");
const retido = z.object({
  base: moeda,
  aliquota: taxa,
  icms_substituto: moeda,
  icms_retido: moeda,
  fcp: z.object({ base: moeda, aliquota: taxa, valor: moeda }).strict()
    .optional(),
}).strict();
const icms = z.object({
  origem: z.coerce.string().regex(/^[0-8]$/),
  cst: digitos(2).optional(),
  csosn: digitos(3).optional(),
  aliquota: taxa.optional(),
  reducao_base: taxa.optional(),
  aliquota_fcp: taxa.optional(),
  base_fcp: moeda.optional(),
  st_retido: retido.optional(),
}).strict();
const contribuicao = z.object({ cst: digitos(2), aliquota: taxa.optional() })
  .strict();
export const EmpresaSchema = z.object({
  cnpj: digitos(14),
  razao_social: texto(2, 60),
  nome_fantasia: texto(1, 60).optional(),
  inscricao_estadual: z.string().regex(/^\d{2,14}$/),
  inscricao_municipal: texto(1, 15).optional(),
  regime_tributario: z.enum([
    "SIMPLES_NACIONAL",
    "SIMPLES_EXCESSO_SUBLIMITE",
    "REGIME_NORMAL",
    "MEI",
  ]),
  endereco: z.object({
    logradouro: texto(2, 60),
    numero: texto(1, 60),
    complemento: texto(1, 60).optional(),
    bairro: texto(2, 60),
    codigo_municipio: digitos(7),
    municipio: texto(2, 60),
    uf: z.string().regex(/^[A-Z]{2}$/),
    cep: digitos(8),
  }).strict(),
  responsavel_tecnico: z.object({
    cnpj: digitos(14),
    contato: texto(2, 60),
    email: z.string().email().max(60),
    telefone: z.string().regex(/^\d{6,14}$/),
  }).strict().optional(),
}).strict();
export const NotaSchema = z.object({
  empresa_id: z.string().uuid(),
  referencia: z.string().regex(/^[a-zA-Z0-9._:-]{1,60}$/),
  serie: z.number().int().min(1).max(999),
  data_emissao: z.string().datetime({ offset: true }).optional(),
  natureza_operacao: texto(1, 60).default("VENDA"),
  itens: z.array(
    z.object({
      codigo: texto(1, 60),
      descricao: texto(1, 120),
      gtin: z.string().regex(/^(\d{8}|\d{12,14})$/).optional(),
      ncm: digitos(8),
      cest: digitos(7).optional(),
      cfop: digitos(4),
      unidade: texto(1, 6),
      quantidade: decimal(4),
      valor_unitario: decimal(10),
      desconto: moeda.default("0.00"),
      outros: moeda.default("0.00"),
      beneficio_fiscal: texto(1, 10).optional(),
      tributos_aproximados: moeda.optional(),
      impostos: z.object({
        icms,
        pis: contribuicao,
        cofins: contribuicao,
        ibs_cbs: z.object({
          cst: z.enum(["000", "410"]),
          classificacao: digitos(6),
        }).strict().optional(),
      }).strict(),
    }).strict(),
  ).min(1).max(990),
  pagamentos: z.array(
    z.object({
      meio: z.enum([
        "DINHEIRO",
        "CHEQUE",
        "CARTAO_CREDITO",
        "CARTAO_DEBITO",
        "CREDITO_LOJA",
        "BOLETO",
        "PIX",
        "TRANSFERENCIA",
        "OUTROS",
      ]),
      valor: moeda,
      descricao: texto(2, 60).optional(),
    }).strict(),
  ).min(1).max(100),
  troco: moeda.default("0.00"),
  valor_total: moeda,
  informacoes_complementares: texto(1, 5000).optional(),
  consumidor: z.object({
    cpf: digitos(11).optional(),
    cnpj: digitos(14).optional(),
    nome: texto(2, 60).optional(),
  }).strict().optional(),
}).strict();
export type Empresa = z.infer<typeof EmpresaSchema>;
export type Nota = z.infer<typeof NotaSchema>;
export const UF: Record<string, string> = {
  RO: "11",
  AC: "12",
  AM: "13",
  RR: "14",
  PA: "15",
  AP: "16",
  TO: "17",
  MA: "21",
  PI: "22",
  CE: "23",
  RN: "24",
  PB: "25",
  PE: "26",
  AL: "27",
  SE: "28",
  BA: "29",
  MG: "31",
  ES: "32",
  RJ: "33",
  SP: "35",
  PR: "41",
  SC: "42",
  RS: "43",
  MS: "50",
  MT: "51",
  GO: "52",
  DF: "53",
};
export const CRT: Record<Empresa["regime_tributario"], string> = {
  SIMPLES_NACIONAL: "1",
  SIMPLES_EXCESSO_SUBLIMITE: "2",
  REGIME_NORMAL: "3",
  MEI: "4",
};
export const PAGAMENTO: Record<string, string> = {
  DINHEIRO: "01",
  CHEQUE: "02",
  CARTAO_CREDITO: "03",
  CARTAO_DEBITO: "04",
  CREDITO_LOJA: "05",
  BOLETO: "15",
  PIX: "17",
  TRANSFERENCIA: "18",
  OUTROS: "99",
};
export function escalar(v: string | number, casas = 2): bigint {
  const s = String(v);
  if (!/^\d{1,13}(\.\d+)?$/.test(s)) throw new Error("Decimal inválido.");
  const [a, b = ""] = s.split(".");
  if (b.length > casas) throw new Error("Precisão decimal excedida.");
  return BigInt(a + b.padEnd(casas, "0"));
}
export const arredondar = (n: bigint, d: bigint) => (n + d / 2n) / d;
export const percentual = (base: bigint, taxa: string | undefined) =>
  arredondar(base * escalar(taxa ?? "0"), 10000n);
export const dinheiro = (v: bigint) =>
  `${v / 100n}.${String(v % 100n).padStart(2, "0")}`;
export function documentoValido(s: string): boolean {
  if (!/^\d{11}$|^\d{14}$/.test(s) || /^(\d)\1+$/.test(s)) return false;
  const dv = (a: string, pesos: number[]) => {
    const r = [...a].reduce((n, x, i) => n + Number(x) * pesos[i], 0) % 11;
    return String(r < 2 ? 0 : 11 - r);
  };
  if (s.length === 11) {
    return dv(s.slice(0, 9), [10, 9, 8, 7, 6, 5, 4, 3, 2]) === s[9] &&
      dv(s.slice(0, 10), [11, 10, 9, 8, 7, 6, 5, 4, 3, 2]) === s[10];
  }
  return dv(s.slice(0, 12), [5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]) === s[12] &&
    dv(s.slice(0, 13), [6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]) === s[13];
}
export function dvChave(base: string): string {
  const soma = [...base].reverse().reduce(
    (s, x, i) => s + Number(x) * (2 + i % 8),
    0,
  );
  const r = 11 - soma % 11;
  return String(r >= 10 ? 0 : r);
}
export const chaveValida = (s: string, modelo?: "55" | "65") =>
  /^\d{44}$/.test(s) && dvChave(s.slice(0, 43)) === s[43] &&
  (modelo ? s.slice(20, 22) === modelo : ["55", "65"].includes(s.slice(20, 22)));
export type ItemCalculado = Record<
  | "bruto"
  | "liquido"
  | "base_icms"
  | "icms"
  | "base_fcp"
  | "fcp"
  | "base_pis"
  | "pis"
  | "base_cofins"
  | "cofins"
  | "base_rtc"
  | "ibs_uf"
  | "ibs_mun"
  | "cbs",
  bigint
>;
export type Calculo = {
  emissao: string;
  regra: { cbs: string; ibs_uf: string; ibs_mun: string };
  itens: ItemCalculado[];
  total: bigint;
};
export function dataFiscal(uf: string, agora = new Date()): string {
  const h = ({ AC: -5, AM: -4, RR: -4, RO: -4, MT: -4, MS: -4 } as Record<
    string,
    number
  >)[uf] ?? -3;
  return new Date(agora.getTime() + h * 3600000).toISOString().slice(0, 19) +
    `-${String(-h).padStart(2, "0")}:00`;
}
export function calcular(
  e: Empresa,
  n: Nota,
  agora = new Date(),
  opcoes: { nfe?: boolean } = {},
): Calculo {
  const erros: string[] = [];
  const exigir = (ok: unknown, erro: string) => {
    if (!ok) erros.push(erro);
  };
  exigir(documentoValido(e.cnpj), "CNPJ do emitente inválido.");
  exigir(
    UF[e.endereco.uf] &&
      e.endereco.codigo_municipio.startsWith(UF[e.endereco.uf]),
    "Município incompatível com a UF.",
  );
  if (e.responsavel_tecnico) {
    exigir(
      documentoValido(e.responsavel_tecnico.cnpj),
      "CNPJ do responsável técnico inválido.",
    );
  }
  const emissao = n.data_emissao
    ? dataFiscal(e.endereco.uf, new Date(n.data_emissao))
    : dataFiscal(e.endereco.uf, agora);
  exigir(
    new Date(emissao).getTime() <= agora.getTime() + 300000 &&
      new Date(emissao).getTime() >= agora.getTime() - 86400000,
    "Data de emissão fora da janela permitida.",
  );
  const dia = emissao.slice(0, 10);
  const regra = dia >= "2026-01-01" && dia <= "2026-12-31"
    ? { cbs: "0.90", ibs_uf: "0.10", ibs_mun: "0.00" }
    : dia >= "2027-01-01" && dia <= "2027-02-28"
    ? { cbs: "10.40", ibs_uf: "0.05", ibs_mun: "0.05" }
    : null;
  exigir(
    regra,
    "Não há regra RTC vigente para esta data. Atualize as vigências antes de emitir.",
  );
  const simples = ["1", "4"].includes(CRT[e.regime_tributario]);
  const itens = n.itens.map((i, k) => {
    const t = i.impostos.icms;
    const codigo = simples ? t.csosn : t.cst;
    const p = `Item ${k + 1}: `;
    const c: ItemCalculado = {
      bruto: arredondar(
        escalar(i.quantidade, 4) * escalar(i.valor_unitario, 10),
        10n ** 12n,
      ),
      liquido: 0n,
      base_icms: 0n,
      icms: 0n,
      base_fcp: 0n,
      fcp: 0n,
      base_pis: 0n,
      pis: 0n,
      base_cofins: 0n,
      cofins: 0n,
      base_rtc: 0n,
      ibs_uf: 0n,
      ibs_mun: 0n,
      cbs: 0n,
    };
    exigir(
      escalar(i.quantidade, 4) > 0n && escalar(i.valor_unitario, 10) > 0n,
      p + "quantidade e preço precisam ser positivos.",
    );
    exigir(escalar(i.desconto) <= c.bruto, p + "desconto maior que o item.");
    c.liquido = c.bruto - escalar(i.desconto) + escalar(i.outros);
    exigir(
      (opcoes.nfe
        ? /^(5|6)\d{3}$/.test(i.cfop)
        : ["5101", "5102", "5103", "5104", "5115", "5405", "5656", "5667", "5933"]
          .includes(i.cfop)),
      p + (opcoes.nfe ? "CFOP não suportado na NF-e." : "CFOP não suportado na NFC-e."),
    );
    if (i.gtin) {
      const a = [...i.gtin].map(Number);
      const dv = (10 - a.slice(0, -1).reverse().reduce((s, x, j) =>
            s + x * (j % 2 ? 1 : 3), 0) % 10) % 10;
      exigir(dv === a.at(-1), p + "GTIN inválido.");
    }
    exigir(
      (simples
        ? ["102", "103", "300", "400", "500"]
        : ["00", "20", "40", "41", "50", "60"]).includes(codigo ?? "") &&
        !(simples ? t.cst : t.csosn),
      p + "CST/CSOSN incompatível ou não suportado.",
    );
    const tributado = ["00", "20"].includes(codigo ?? "");
    exigir(
      tributado
        ? escalar(t.aliquota ?? "0") > 0n
        : escalar(t.aliquota ?? "0") === 0n,
      p + "alíquota de ICMS incompatível com CST.",
    );
    exigir(
      (codigo === "20") === (escalar(t.reducao_base ?? "0") > 0n),
      p + "redução de base obrigatória somente no CST 20.",
    );
    exigir(
      !t.st_retido || ["60", "500"].includes(codigo ?? ""),
      p + "ST retido somente no CST 60/CSOSN 500.",
    );
    exigir(
      !["60", "500"].includes(codigo ?? "") || i.cest,
      p + "informe o CEST.",
    );
    exigir(
      t.aliquota_fcp == null || tributado,
      p + "FCP próprio exige CST 00/20.",
    );
    exigir(
      !(codigo === "20" && t.aliquota_fcp != null) || t.base_fcp != null,
      p + "base do FCP obrigatória no CST 20.",
    );
    exigir(
      t.base_fcp == null || codigo === "20" && t.aliquota_fcp != null,
      p + "base do FCP não permitida neste CST.",
    );
    if (t.st_retido?.fcp) {
      exigir(
        escalar(t.st_retido.fcp.valor) ===
          percentual(escalar(t.st_retido.fcp.base), t.st_retido.fcp.aliquota),
        p + "FCP retido divergente.",
      );
    }
    if (tributado) {
      c.base_icms = arredondar(
        c.liquido * (10000n - escalar(t.reducao_base ?? "0")),
        10000n,
      );
      c.icms = percentual(c.base_icms, t.aliquota);
      c.base_fcp = codigo === "20" ? escalar(t.base_fcp ?? "0") : c.base_icms;
      c.fcp = percentual(c.base_fcp, t.aliquota_fcp);
    }
    for (const nome of ["pis", "cofins"] as const) {
      const v = i.impostos[nome];
      exigir(
        ["01", "02", "04", "05", "06", "07", "08", "09", "49", "99"].includes(
          v.cst,
        ),
        p + `CST ${nome} não suportado.`,
      );
      const trib = ["01", "02"].includes(v.cst);
      exigir(
        trib
          ? escalar(v.aliquota ?? "0") > 0n
          : escalar(v.aliquota ?? "0") === 0n,
        p + `alíquota de ${nome} incompatível.`,
      );
      if (trib) {
        c[`base_${nome}`] = c.liquido;
        c[nome] = percentual(c.liquido, v.aliquota);
      }
    }
    const r = i.impostos.ibs_cbs;
    exigir(
      CRT[e.regime_tributario] !== "3" || r,
      p + "classificação IBS/CBS obrigatória.",
    );
    if (r) {
      exigir(
        r.classificacao.startsWith(r.cst),
        p + "classificação IBS/CBS incompatível.",
      );
    }
    if (r?.cst === "000" && regra) {
      c.base_rtc = c.liquido - c.icms - c.fcp - c.pis - c.cofins;
      if (c.base_rtc < 0n) c.base_rtc = 0n;
      c.ibs_uf = percentual(c.base_rtc, regra.ibs_uf);
      c.ibs_mun = percentual(c.base_rtc, regra.ibs_mun);
      c.cbs = percentual(c.base_rtc, regra.cbs);
    }
    if (i.beneficio_fiscal) {
      exigir(
        i.beneficio_fiscal === "SEM CBENEF" ||
          new RegExp(`^${e.endereco.uf}[0-9]{6,8}$`).test(i.beneficio_fiscal),
        p + "cBenef incompatível com a UF.",
      );
    }
    return c;
  });
  const total = itens.reduce((s, c) => s + c.liquido, 0n);
  exigir(
    total > 0n && total === escalar(n.valor_total),
    "Total informado diverge dos itens.",
  );
  exigir(
    n.pagamentos.reduce((s, p) => s + escalar(p.valor), 0n) -
        escalar(n.troco) === total,
    "Pagamentos menos troco divergem do total.",
  );
  exigir(
    escalar(n.troco) <=
      n.pagamentos.filter((p) => p.meio === "DINHEIRO").reduce(
        (s, p) => s + escalar(p.valor),
        0n,
      ),
    "Troco maior que o pagamento em dinheiro.",
  );
  for (const p of n.pagamentos) {
    exigir(
      p.meio !== "OUTROS" || p.descricao,
      "Descreva o meio de pagamento OUTROS.",
    );
  }
  const aprox = n.itens.filter((i) => i.tributos_aproximados != null).length;
  exigir(
    aprox === 0 || aprox === n.itens.length,
    "Informe tributos aproximados em todos os itens ou em nenhum.",
  );
  exigir(total < 20000000n, "A partir de R$ 200.000,00 emita NF-e.");
  exigir(
    total < 1000000n || n.consumidor,
    "Identifique o consumidor a partir de R$ 10.000,00.",
  );
  if (n.consumidor) {
    exigir(
      Boolean(n.consumidor.cpf) !== Boolean(n.consumidor.cnpj) &&
        documentoValido(n.consumidor.cpf ?? n.consumidor.cnpj ?? ""),
      "CPF/CNPJ do consumidor inválido.",
    );
  }
  if (erros.length) throw new Error(erros.join("\n"));
  return { emissao, regra: regra!, itens, total };
}
