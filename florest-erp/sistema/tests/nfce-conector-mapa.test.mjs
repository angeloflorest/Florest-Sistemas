import test from "node:test";
import assert from "node:assert/strict";
import {
  dinheiro,
  empresaParaConector,
  impostosDoProduto,
  meioPagamento,
  pendenciasProduto,
  regimeDeCrt,
} from "../../../supabase/functions/fiscal-emitir-documento/conector-mapa.mjs";

test("formas do PDV viram meios do conector", () => {
  assert.deepEqual(meioPagamento("Dinheiro"), { meio: "DINHEIRO" });
  assert.deepEqual(meioPagamento("Pix"), { meio: "PIX" });
  assert.deepEqual(meioPagamento("Cartão de Débito"), { meio: "CARTAO_DEBITO" });
  assert.deepEqual(meioPagamento("Cartão de Crédito"), { meio: "CARTAO_CREDITO" });
  assert.deepEqual(meioPagamento("Nota a Prazo"), { meio: "CREDITO_LOJA" });
  assert.equal(meioPagamento("Vale interno").meio, "OUTROS");
});

test("Simples usa CSOSN e não inventa alíquota de PIS", () => {
  const p = { ncm: "22021000", cfop: "5102", cst_csosn: "102", cst_pis: "49", cst_cofins: "49", origem_mercadoria: "0" };
  assert.deepEqual(pendenciasProduto(p, "1"), []);
  assert.equal(impostosDoProduto(p, "1").icms.csosn, "102");
  assert.equal(impostosDoProduto(p, "1").icms.cst, undefined);
});

test("produto sem NCM não segue para emissão", () => {
  assert.ok(pendenciasProduto({ cfop: "5102", cst_csosn: "102", cst_pis: "49", cst_cofins: "49" }, "1").includes("NCM"));
});

test("cadastro fiscal incompleto da empresa não vira emitente", () => {
  const r = empresaParaConector({ cnpj: "123", crt: "1" });
  assert.ok(r.faltas.includes("CNPJ"));
  assert.equal(regimeDeCrt("1"), "SIMPLES_NACIONAL");
  assert.equal(dinheiro(15), "15.00");
});

test("CST 01 exige alíquota de PIS e CST 20 exige redução da base", () => {
  const base = { ncm: "22021000", cfop: "5102", cst_csosn: "00", cst_pis: "01", cst_cofins: "01", aliquota_icms: 18, origem_mercadoria: "0" };
  assert.ok(pendenciasProduto(base, "3").includes("alíquota de PIS"));
  assert.ok(pendenciasProduto({ ...base, cst_csosn: "20", aliquota_pis: 1.65, aliquota_cofins: 7.6, ibs_cst: "000", ibs_classificacao: "000001" }, "3").includes("redução da base de ICMS"));
});

test("regime normal envia IBS/CBS e alíquotas sem inventar valor", () => {
  const p = {
    ncm: "22021000", cfop: "5102", cst_csosn: "00", cst_pis: "01", cst_cofins: "01",
    aliquota_icms: 18, aliquota_pis: 1.65, aliquota_cofins: 7.6, ibs_cst: "000", ibs_classificacao: "000001", origem_mercadoria: "0",
  };
  assert.deepEqual(pendenciasProduto(p, "3"), []);
  const impostos = impostosDoProduto(p, "3");
  assert.equal(impostos.pis.aliquota, "1.65");
  assert.equal(impostos.ibs_cbs.classificacao, "000001");
});
