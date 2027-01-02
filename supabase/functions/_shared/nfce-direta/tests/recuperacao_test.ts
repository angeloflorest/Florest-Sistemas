// Somente transporte e banco simulados: nenhum pedido é enviado à SEFAZ.
import { consultar, transmitirContingencia, inutilizar, resumo } from "../servico.ts";
import { conferirMaterial } from "../certificado.ts";
import { ambienteDoXmlAssinado } from "../ambiente.ts";
import { interpretarInutilizacao } from "../sefaz.ts";
import { montarInutilizacao, NS } from "../xml.ts";
import fixture from "./fixture.json" with { type: "json" };

function exigir(ok: unknown, mensagem = "Resultado inesperado") { if (!ok) throw Error(mensagem); }
async function bloqueia(f: () => unknown) { let erro = false; try { await f(); } catch { erro = true; } exigir(erro, "Operação deveria ser bloqueada"); }
const id = "11111111-1111-4111-8111-111111111111";
function contexto(tp = "2", atual = "producao") {
  const e = fixture.empresa, end = e.endereco;
  const config = { ...e, crt: "3", nfce_motor: "conector_supabase", nfce_ambiente: atual, nfce_serie: "1", endereco: end.logradouro, numero: end.numero, bairro: end.bairro, codigo_ibge: end.codigo_municipio, municipio: end.municipio, uf: end.uf, cep: end.cep, nfce_responsavel_tecnico: { cnpj: e.cnpj, contato: "Teste", email: "teste@example.invalid", telefone: "34999999999" } };
  const estado: any = { documento_id: id, empresa_id: fixture.nota.empresa_id, numero: 1, serie: 1, chave: "teste", emissor: e, xml_assinado: `<NFe xmlns="${NS}"><infNFe><ide><tpAmb>${tp}</tpAmb></ide></infNFe></NFe>`, situacao: "desconhecida", lease: "lease-teste" };
  const acoes: string[] = [];
  const cliente: any = {
    from(t: string) { exigir(t === "documentos_fiscais"); const q: any = { select: () => q, eq: () => q, maybeSingle: async () => ({ data: { id, tipo_documento: "nfce" }, error: null }) }; return q; },
    async rpc(nome: string, p: any) {
      if (nome === "nfce_direta_certificado") return { data: { ...fixture.material }, error: null };
      exigir(nome === "nfce_direta_operar"); acoes.push(p.p_acao);
      if (p.p_acao === "obter") return { data: { ...estado }, error: null };
      if (p.p_acao === "transmitir_contingencia") { exigir(estado.situacao === "contingencia"); estado.situacao = "enviando"; }
      if (["consultar", "transmitir_contingencia"].includes(p.p_acao)) return { data: { ocupado: false, documento: { ...estado } }, error: null };
      if (p.p_acao === "resultado") { estado.situacao = p.p_dados.resultado.situacao; estado.resultado = p.p_dados.resultado; return { data: { ...estado }, error: null }; }
      throw Error("RPC inesperado");
    },
  };
  return { c: { admin: cliente, user: cliente, empresaId: fixture.nota.empresa_id, config }, estado, acoes };
}

for (const [tp, atual, esperado] of [["2", "producao", "homologacao"], ["1", "homologacao", "producao"]]) {
  Deno.test(`consulta histórica: tpAmb ${tp} preservado após empresa mudar para ${atual}`, async () => {
    const { c } = contexto(tp, atual); let chamadas = 0;
    await consultar(c, id, async (_uf, servico, corpo, _m, opcoes) => { chamadas++; exigir(servico === "consulta" && opcoes?.ambiente === esperado && corpo.includes(`<tpAmb>${tp}</tpAmb>`)); throw Error("timeout simulado"); });
    exigir(chamadas === 1);
  });
}
Deno.test("consulta: XML sem ambiente não escolhe o ambiente atual", async () => {
  const { c, estado } = contexto(); estado.xml_assinado = `<NFe xmlns="${NS}"/>`; let chamadas = 0;
  await bloqueia(() => consultar(c, id, async () => { chamadas++; return ""; })); exigir(chamadas === 0);
});
Deno.test("ambiente: aceita prefixo XML e rejeita dois ambientes", async () => {
  exigir(ambienteDoXmlAssinado(`<n:NFe xmlns:n="${NS}"><n:infNFe><n:ide><n:tpAmb>1</n:tpAmb></n:ide></n:infNFe></n:NFe>`) === "producao");
  await bloqueia(() => ambienteDoXmlAssinado(`<NFe xmlns="${NS}"><ide><tpAmb>1</tpAmb><tpAmb>2</tpAmb></ide></NFe>`));
});
Deno.test("A1: datas inválidas e raiz de CNPJ diferente bloqueiam", async () => {
  await bloqueia(() => conferirMaterial({ ...fixture.material, validade: "inválida" }));
  await bloqueia(() => conferirMaterial({ ...fixture.material, inicio: "inválida" }));
  await bloqueia(() => conferirMaterial(fixture.material, "11222333000181"));
  conferirMaterial(fixture.material, fixture.empresa.cnpj);
});
Deno.test("cancelamento recuperado por consulta preserva protocolo confirmado", () => {
  const { estado } = contexto(); estado.situacao = "cancelada";
  estado.cancelamento_resultado = { situacao: "desconhecida" };
  estado.resultado = { situacao: "cancelada", protocolo: "131260000000002", cStat: "135" };
  exigir(resumo(estado)?.protocolo === "131260000000002" && resumo(estado)?.cStat === "135");
});
Deno.test("contingência: grava envio antes do HTTP e timeout impede outra transmissão", async () => {
  const { c, estado, acoes } = contexto(); estado.situacao = "contingencia"; let chamadas = 0;
  const transporte = async () => { chamadas++; exigir(acoes.at(-1) === "transmitir_contingencia" && estado.situacao === "enviando"); throw Error("timeout"); };
  await transmitirContingencia(c, id, transporte);
  exigir(estado.situacao === "desconhecida");
  await bloqueia(() => transmitirContingencia(c, id, transporte)); exigir(chamadas === 1);
});
Deno.test("inutilização: timeout deixa registro e nova solicitação não envia novamente", async () => {
  const { c } = contexto(); let iniciado = false, chamadas = 0;
  c.admin.rpc = async (nome: string, p: any) => {
    if (nome === "nfce_direta_certificado") return { data: fixture.material };
    exigir(nome === "nfce_direta_inutilizar");
    if (p.p_acao === "iniciar") { const novo = !iniciado; iniciado = true; return { data: { iniciado: novo, documento: { id, situacao: "desconhecida" } } }; }
    exigir(p.p_dados.situacao === "desconhecida"); return { data: { id } };
  };
  const transporte = async () => { exigir(iniciado); chamadas++; throw Error("timeout"); };
  const dados = { modelo: "65" as const, serie: 1, inicio: 100, fim: 101, justificativa: "Numeracao nao utilizada no teste" };
  await inutilizar(c, dados, transporte); await inutilizar(c, dados, transporte); exigir(chamadas === 1);
});
const pedido = montarInutilizacao({ uf: "MG", cnpj: fixture.empresa.cnpj, modelo: "65", serie: 1, inicio: 100, fim: 101, justificativa: "Numeracao nao utilizada no teste", ambiente: "homologacao", ano: "27" });
const campos = { tpAmb: "2", cUF: "31", ano: "27", CNPJ: fixture.empresa.cnpj, mod: "65", serie: "1", nNFIni: "100", nNFFin: "101", cStat: "102", xMotivo: "Inutilizada", dhRecbto: "2027-01-02T10:00:00-03:00", nProt: "131270000000001" };
const resposta = (m: Record<string, string> = {}) => `<retInutNFe xmlns="${NS}"><infInut>${Object.entries({ ...campos, ...m }).map(([k,v])=>`<${k}>${v}</${k}>`).join("")}</infInut></retInutNFe>`;
Deno.test("inutilização: confirma somente a faixa, emitente, ambiente e protocolo pedidos", () => { exigir(interpretarInutilizacao(resposta(), "2", pedido).situacao === "inutilizada"); });
for (const campo of ["tpAmb", "nProt", "CNPJ", "serie", "nNFIni", "nNFFin", "ano", "mod", "dhRecbto"]) {
  Deno.test(`inutilização: ${campo} divergente ou ausente não confirma`, () => bloqueia(() => interpretarInutilizacao(resposta({ [campo]: "" }), "2", pedido)));
}
