// Toda comunicação fiscal é simulada. Fixture sintética, sem valor fiscal.
import {
  calcular,
  chaveValida,
  dinheiro,
  documentoValido,
  EmpresaSchema,
  escalar,
  NotaSchema,
  percentual,
} from "../modelo.ts";
import { montarCancelamento, montarNota, NS } from "../xml.ts";
import { abrirPfx, assinar } from "../certificado.ts";
import { interpretar, interpretarCancelamento, lerXml } from "../sefaz.ts";
import fixture from "./fixture.json" with { type: "json" };
import casos from "./comparacao-python.json" with { type: "json" };
const assert = (ok: unknown, m = "Verificação falhou.") => {
  if (!ok) throw new Error(m);
};
const igual = (a: unknown, b: unknown) => {
  const s = (x: unknown) =>
    JSON.stringify(x, (_k, v) => typeof v === "bigint" ? v.toString() : v);
  assert(s(a) === s(b), `${s(a)} !== ${s(b)}`);
};
const rejeita = (f: () => unknown) => {
  let erro = false;
  try {
    f();
  } catch {
    erro = true;
  }
  assert(erro, "Era esperado bloquear a operação.");
};
const agora = new Date("2026-12-28T15:00:00Z");
const e = EmpresaSchema.parse(fixture.empresa),
  n = NotaSchema.parse(fixture.nota);
const montar = async (empresa = e, nota = n) => {
  const c = calcular(empresa, nota, agora);
  const m = await montarNota(empresa, nota, c, 1, "12345678");
  return { ...m, xml: assinar(m.xml, fixture.material) };
};
const base = await montar();
const digest = lerXml(base.xml).getElementsByTagNameNS(
  "http://www.w3.org/2000/09/xmldsig#",
  "DigestValue",
)[0].textContent;
function retorno(cStat = "100", mudancas: Record<string, string> = {}) {
  const p = {
    tpAmb: "2",
    verAplic: "LAB-TS",
    chNFe: base.chave,
    dhRecbto: "2026-12-28T12:00:01-03:00",
    nProt: "131260000000001",
    digVal: digest ?? "",
    cStat,
    xMotivo: "Retorno sintético",
    ...mudancas,
  };
  return `<retEnviNFe xmlns="${NS}" versao="4.00"><tpAmb>2</tpAmb><verAplic>LAB-TS</verAplic><cStat>104</cStat><xMotivo>Lote processado</xMotivo><cUF>31</cUF><dhRecbto>2026-12-28T12:00:01-03:00</dhRecbto><protNFe versao="4.00"><infProt>${
    Object.entries(p).map(([k, v]) => `<${k}>${v}</${k}>`).join("")
  }</infProt></protNFe></retEnviNFe>`;
}
function evento(mudancas: Record<string, string> = {}) {
  const p = {
    tpAmb: "2",
    verAplic: "LAB-TS",
    cOrgao: "31",
    cStat: "135",
    xMotivo: "Evento registrado",
    chNFe: base.chave,
    tpEvento: "110111",
    xEvento: "Cancelamento",
    nSeqEvento: "1",
    dhRegEvento: "2026-12-28T12:01:00-03:00",
    nProt: "131260000000002",
    ...mudancas,
  };
  return `<retEnvEvento xmlns="${NS}" versao="1.00"><retEvento versao="1.00"><infEvento>${
    Object.entries(p).map(([k, v]) => `<${k}>${v}</${k}>`).join("")
  }</infEvento></retEvento></retEnvEvento>`;
}

for (const caso of casos) {
  Deno.test(`paridade Python: ${caso.nome}`, async () => {
    const a = EmpresaSchema.parse(caso.empresa),
      b = NotaSchema.parse(caso.nota),
      c = calcular(a, b, agora);
    igual(dinheiro(c.total), caso.totais.total);
    for (let k = 0; k < c.itens.length; k++) {
      for (const [campo, valor] of Object.entries(c.itens[k])) {
        igual(
          dinheiro(valor),
          (caso.itens[k] as Record<string, string>)[campo],
        );
      }
    }
    const m = await montar(a, b);
    assert(chaveValida(m.chave));
    assert(m.xml.includes("<tpAmb>2</tpAmb>"));
    assert(!m.xml.includes("<tpAmb>1</tpAmb>"));
  });
}
Deno.test("decimal: meio centavo e percentuais exatos", () => {
  igual(percentual(1005n, "10.00"), 101n);
  igual(escalar("0.01"), 1n);
  rejeita(() => escalar("1e3"));
  rejeita(() => escalar("0.001"));
});
Deno.test("documentos e chave: valida dígitos", () => {
  assert(documentoValido(e.cnpj));
  assert(!documentoValido("11111111111111"));
  assert(!documentoValido("12345678000194"));
  assert(
    !chaveValida(
      base.chave.slice(0, -1) + String((Number(base.chave.at(-1)) + 1) % 10),
    ),
  );
});
Deno.test("A1: abre somente chave RSA da mesma raiz", () => {
  const m = abrirPfx(fixture.pfx, fixture.senha, e.cnpj);
  assert(m.key.startsWith("-----BEGIN PRIVATE KEY-----"));
  rejeita(() => abrirPfx(fixture.pfx, "senha-errada", e.cnpj));
  rejeita(() => abrirPfx(fixture.pfx, fixture.senha, "11222333000181"));
  rejeita(() =>
    abrirPfx(fixture.pfx, fixture.senha, e.cnpj, new Date("2099-01-01"))
  );
});
for (const cStat of ["100", "150"]) {
  Deno.test(`autorização: ${cStat} exige chave, ambiente e protocolo`, () => {
    const d = interpretar(retorno(cStat), base.chave, base.xml);
    igual(d.situacao, "autorizada");
    assert(d.xml_final?.includes(base.xml));
  });
}
for (
  const [campo, valor] of Object.entries({
    tpAmb: "1",
    chNFe: "0".repeat(44),
    nProt: "123",
    digVal: "CONTEUDO-DIFERENTE",
    dhRecbto: "invalida",
  })
) {
  Deno.test(`autorização incompleta: bloqueia ${campo}`, () =>
    rejeita(() =>
      interpretar(retorno("100", { [campo]: valor }), base.chave, base.xml)
    ));
}
for (
  const codigo of [
    "204",
    "539",
    "110",
    "301",
    "302",
    "303",
    "103",
    "105",
    "108",
    "109",
    "656",
    "999",
    "123",
  ]
) {
  Deno.test(`retorno ${codigo}: nunca libera nova emissão`, () =>
    igual(
      interpretar(retorno(codigo), base.chave, base.xml).situacao,
      "desconhecida",
    ));
}
for (
  const codigo of [
    "203",
    "209",
    "213",
    "215",
    "225",
    "228",
    "252",
    "297",
    "391",
    "395",
    "441",
    "442",
    "444",
    "610",
    "753",
    "878",
  ]
) {
  Deno.test(`rejeição confirmada ${codigo}`, () =>
    igual(
      interpretar(retorno(codigo), base.chave, base.xml).situacao,
      "rejeitada",
    ));
}
for (const codigo of ["217", "561", "562", "613", "101", "539"]) {
  Deno.test(`consulta ${codigo}: não transmite e não libera outra nota`, () => {
    const xml =
      `<retConsSitNFe xmlns="${NS}" versao="4.00"><tpAmb>2</tpAmb><cStat>${codigo}</cStat><xMotivo>Teste</xMotivo></retConsSitNFe>`;
    igual(
      interpretar(xml, base.chave, base.xml, true).situacao,
      "desconhecida",
    );
  });
}
Deno.test("SOAP: rejeita entidade externa, corpo ilegível e Fault", () => {
  rejeita(() =>
    lerXml('<!DOCTYPE a [<!ENTITY x SYSTEM="file:///etc/passwd">]><a>&x;</a>')
  );
  rejeita(() => interpretar("não é XML", base.chave, base.xml));
  rejeita(() =>
    interpretar(
      '<soap:Envelope xmlns:soap="http://www.w3.org/2003/05/soap-envelope"><soap:Body><soap:Fault/></soap:Body></soap:Envelope>',
      base.chave,
      base.xml,
    )
  );
});
for (
  const campo of [
    "chNFe",
    "tpAmb",
    "tpEvento",
    "nSeqEvento",
    "nProt",
    "dhRegEvento",
  ]
) {
  Deno.test(`cancelamento incompleto: ${campo} mantém pendência`, () =>
    igual(
      interpretarCancelamento(evento({ [campo]: "invalido" }), base.chave)
        .situacao,
      "desconhecida",
    ));
}
Deno.test("cancelamento 135/155 e duplicidade 573", () => {
  igual(interpretarCancelamento(evento(), base.chave).situacao, "cancelada");
  igual(
    interpretarCancelamento(evento({ cStat: "155" }), base.chave).situacao,
    "cancelada",
  );
  igual(
    interpretarCancelamento(evento({ cStat: "573" }), base.chave).situacao,
    "desconhecida",
  );
});
for (
  const [nome, mudar] of [
    ["total divergente", (x: any) => x.valor_total = "29.81"],
    ["pagamentos divergentes", (x: any) => x.pagamentos[0].valor = "10.00"],
    ["troco sem dinheiro", (x: any) => x.pagamentos[0].meio = "PIX"],
    ["CFOP não suportado", (x: any) => x.itens[0].cfop = "6102"],
    ["NCM ausente", (x: any) => x.itens[0].ncm = ""],
    ["CST inválido", (x: any) => x.itens[0].impostos.icms.cst = "90"],
    ["RTC sem classificação", (x: any) => delete x.itens[0].impostos.ibs_cbs],
    ["data futura", (x: any) => x.data_emissao = "2027-01-30T12:00:00-03:00"],
    ["consumidor inválido", (x: any) => x.consumidor = { cpf: "11111111111" }],
    ["quantidade zero", (x: any) => x.itens[0].quantidade = "0"],
    ["desconto excessivo", (x: any) => x.itens[0].desconto = "1000.00"],
    ["precisão excedida", (x: any) => x.valor_total = "29.80001"],
  ] as const
) {
  Deno.test(`validação bloqueia ${nome}`, () => {
    const x = structuredClone(fixture.nota);
    mudar(x);
    rejeita(() => calcular(e, NotaSchema.parse(x), agora));
  });
}
Deno.test("XML: escapa texto e cancelamento exige justificativa", async () => {
  const x = structuredClone(n);
  x.itens.push({ ...x.itens[0], descricao: 'Café & Leite <teste> "x"' });
  x.valor_total = "59.60";
  x.pagamentos = [{ meio: "PIX", valor: "59.60" }];
  x.troco = "0.00";
  const xml = (await montar(e, x)).xml;
  assert(xml.includes("Café &amp; Leite &lt;teste&gt;"));
  igual(
    lerXml(xml).getElementsByTagNameNS(NS, "xProd")[1].textContent,
    x.itens[1].descricao,
  );
  rejeita(() =>
    montarCancelamento(
      base.chave,
      e.cnpj,
      "131260000000001",
      "curta",
      n.data_emissao!,
    )
  );
});
Deno.test("exporta matriz para XSD e assinatura independente", async () => {
  const pasta = new URL("./gerados/", import.meta.url);
  await Deno.mkdir(pasta, { recursive: true });
  for (const caso of casos) {
    const a = EmpresaSchema.parse(caso.empresa),
      b = NotaSchema.parse(caso.nota),
      m = await montar(a, b);
    await Deno.writeTextFile(new URL(`${caso.nome}.xml`, pasta), m.xml);
  }
  await Deno.writeTextFile(
    new URL("autorizada.xml", pasta),
    interpretar(retorno(), base.chave, base.xml).xml_final!,
  );
  await Deno.writeTextFile(
    new URL("cancelamento.xml", pasta),
    assinar(
      montarCancelamento(
        base.chave,
        e.cnpj,
        "131260000000001",
        "Cancelamento sintético para validação local",
        n.data_emissao!,
      ),
      fixture.material,
      "infEvento",
    ),
  );
});
