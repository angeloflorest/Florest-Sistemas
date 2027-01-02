import {
  arredondar,
  calcular,
  dinheiro,
  type Empresa,
  EmpresaSchema,
  escalar,
  type Nota,
  NotaSchema,
} from "./modelo.ts";
import {
  digitos,
  empresaParaConector,
  impostosDoProduto,
  meioPagamento,
  pendenciasProduto,
} from "../../fiscal-emitir-documento/conector-mapa.mjs";
import {
  ratearAjustesBar,
  validarSaldoBar,
} from "../../fiscal-emitir-documento/bar-financeiro.mjs";
export type Cliente = any;
export function empresaDoErp(config: Record<string, any>): Empresa {
  const m = empresaParaConector(config);
  if (m.faltas) {
    throw new Error("Complete o cadastro fiscal: " + m.faltas.join(", "));
  }
  const rt = config.nfce_responsavel_tecnico;
  const cnpj = rt?.cnpj ?? Deno.env.get("RESPTEC_CNPJ"),
    contato = rt?.contato ?? Deno.env.get("RESPTEC_CONTATO"),
    email = rt?.email ?? Deno.env.get("RESPTEC_EMAIL"),
    telefone = rt?.telefone ?? Deno.env.get("RESPTEC_FONE");
  if (!cnpj || !contato || !email || !telefone) {
    throw new Error(
      "Cadastre o responsável técnico do emissor antes de emitir.",
    );
  }
  return EmpresaSchema.parse({
    ...m.empresa,
    responsavel_tecnico: {
      cnpj: digitos(cnpj),
      contato,
      email,
      telefone: digitos(telefone),
    },
  });
}
const falha = (r: any, m: string) => {
  if (r.error) throw new Error(m);
  return r.data;
};
export async function montarVenda(
  admin: Cliente,
  user: Cliente,
  empresaId: string,
  doc: any,
  config: any,
): Promise<{ empresa: Empresa; nota: Nota; contingencia: any | null }> {
  const empresa = empresaDoErp(config);
  const venda = falha(
    await user.from("vendas").select("*,clientes(nome,cpf)").eq(
      "id",
      doc.venda_id,
    ).eq("empresa_id", empresaId).maybeSingle(),
    "Não foi possível conferir a venda.",
  );
  if (!venda || venda.cancelada_em) {
    throw new Error("Venda indisponível ou cancelada.");
  }
  const ctg = await user.rpc("fiscal_contingencia_status");
  if (ctg.error) throw new Error("Não foi possível conferir a contingência.");
  const contingencia = ctg.data?.ativa ? ctg.data : null;
  let ajuste: { desconto: number; outros: number; total: number } | null = null;
  let aPrazo = 0;
  if (venda.tipo === "bar") {
    const ctx = falha(
      await admin.rpc("bar_fiscal_saldo", {
        p_venda_id: venda.id,
        p_empresa_id: empresaId,
      }),
      "Não foi possível conferir o fechamento do Bar.",
    );
    const motivo = validarSaldoBar(ctx);
    if (motivo) throw new Error(motivo);
    ajuste = {
      desconto: Number(ctx.desconto),
      outros: Number(ctx.outros),
      total: Number(ctx.total_final),
    };
  } else if (["rotisseria", "express"].includes(venda.tipo)) {
    const ctx = falha(
      await admin.rpc(`${venda.tipo}_fiscal_contexto`, {
        p_venda_id: venda.id,
        p_empresa_id: empresaId,
      }),
      "Conclua o recebimento antes de emitir.",
    );
    if (!ctx) throw new Error("Fechamento indisponível.");
    ajuste = {
      desconto: Number(ctx.desconto),
      outros: Number(ctx.outros),
      total: Number(ctx.total),
    };
    if (venda.tipo === "express") aPrazo = Number(ctx.a_prazo ?? 0);
  } else if (venda.tipo === "gastronomia") {
    const a = falha(
      await admin.from("gastronomia_atendimentos").select(
        "id,desconto,acrescimo,taxa_servico,taxa_entrega,estado",
      ).eq("empresa_id", empresaId).eq("venda_id", venda.id).maybeSingle(),
      "Atendimento indisponível.",
    );
    if (!a || a.estado === "cancelado") {
      throw new Error("Atendimento indisponível.");
    }
    const itens = falha(
      await admin.from("gastronomia_itens").select("quantidade,preco_unitario")
        .eq("empresa_id", empresaId).eq("atendimento_id", a.id).eq(
          "cancelado",
          false,
        ),
      "Itens indisponíveis.",
    );
    const pags = falha(
      await admin.from("gastronomia_pagamentos").select("valor").eq(
        "empresa_id",
        empresaId,
      ).eq("atendimento_id", a.id).eq("estornado", false),
      "Pagamentos indisponíveis.",
    );
    const bruto = itens.reduce(
        (s: number, i: any) =>
          s + Number(i.quantidade) * Number(i.preco_unitario),
        0,
      ),
      desconto = Number(a.desconto),
      outros = Number(a.acrescimo) + Number(a.taxa_servico) +
        Number(a.taxa_entrega);
    const total = Math.round((bruto - desconto + outros) * 100) / 100;
    if (
      Math.round(
        pags.reduce((s: number, p: any) => s + Number(p.valor), 0) * 100,
      ) !== Math.round(total * 100)
    ) throw new Error("Quite todo o atendimento antes de emitir.");
    ajuste = { desconto, outros, total };
  }
  const itens = falha(
    await admin.from("itens_venda").select(
      "quantidade,preco_unitario,subtotal,produtos(*)",
    ).eq("venda_id", venda.id).eq("empresa_id", empresaId),
    "Itens da venda indisponíveis.",
  ).filter((i: any) => (i.produtos?.tipo_fiscal ?? "produto") === "produto");
  if (!itens.length) {
    throw new Error("Esta venda não contém mercadorias para NFC-e.");
  }
  const crt = String(config.crt) === "2" ? "3" : String(config.crt); // CRT 2 usa CST, conforme o conector fiscal.
  for (const i of itens) {
    let faltas = pendenciasProduto(i.produtos ?? {}, crt);
    if (String(config.crt) === "2") {
      faltas = faltas.filter((x: string) => !x.includes("IBS/CBS"));
    }
    if (faltas.length) {
      throw new Error(
        `${i.produtos?.nome ?? "Produto"}: ${faltas.join(", ")}.`,
      );
    }
  }
  if (
    ajuste &&
    (![ajuste.desconto, ajuste.outros, ajuste.total].every(Number.isFinite) ||
      ajuste.desconto < 0 || ajuste.outros < 0 || ajuste.total <= 0 ||
      escalar(ajuste.total) !== escalar(venda.total))
  ) throw new Error("Totais comerciais divergentes do fechamento.");
  const rateio = ajuste
    ? ratearAjustesBar(itens, ajuste.desconto, ajuste.outros)
    : null;
  const mercadorias = itens.map((i: any, k: number) => {
    const p = i.produtos;
    const quantidade = String(i.quantidade),
      valor_unitario = String(i.preco_unitario);
    const bruto = arredondar(
      escalar(quantidade, 4) * escalar(valor_unitario, 10),
      10n ** 12n,
    );
    if (!ajuste && bruto !== escalar(i.subtotal)) {
      throw new Error(
        "Subtotal do item diverge da quantidade e do preço. Confira a venda.",
      );
    }
    const impostos: Record<string, any> = impostosDoProduto(p, crt);
    if (String(config.crt) === "2" && !p.ibs_cst && !p.ibs_classificacao) {
      delete impostos.ibs_cbs;
    }
    return {
      codigo: String(p.codigo || p.nome).slice(0, 60),
      descricao: String(p.nome).slice(0, 120),
      ...(p.gtin && p.gtin !== "SEM GTIN" ? { gtin: digitos(p.gtin) } : {}),
      ncm: digitos(p.ncm),
      ...(p.cest ? { cest: digitos(p.cest) } : {}),
      cfop: digitos(p.cfop),
      unidade: String(p.unidade_comercial || "UN").slice(0, 6),
      quantidade,
      valor_unitario,
      desconto: rateio ? String(rateio[k].desconto) : "0.00",
      outros: rateio ? String(rateio[k].outros) : "0.00",
      impostos,
    };
  });
  let pagamentos: any[] = [];
  if (venda.tipo === "bar") {
    const pags = falha(
      await admin.from("bar_pagamentos").select(
        "bar_pagamentos_formas(forma_pagamento,valor)",
      ).eq("venda_id", venda.id).eq("empresa_id", empresaId).eq(
        "estornado",
        false,
      ),
      "Pagamentos do Bar indisponíveis.",
    );
    for (const p of pags) pagamentos.push(...(p.bar_pagamentos_formas ?? []));
  } else {
    pagamentos = falha(
      await admin.from("vendas_pagamentos").select(
        "forma_pagamento,valor,ordem",
      ).eq("venda_id", venda.id).eq("empresa_id", empresaId).order("ordem"),
      "Pagamentos da venda indisponíveis.",
    );
    if (aPrazo > 0) {
      pagamentos.push({ forma_pagamento: "Nota a Prazo", valor: aPrazo });
    }
    if (
      !pagamentos.length && venda.forma_pagamento &&
      venda.forma_pagamento !== "dividido"
    ) {
      pagamentos = [{
        forma_pagamento: venda.forma_pagamento,
        valor: venda.total,
      }];
    }
  }
  const cpf = digitos(venda.cpf_nota) || digitos(venda.clientes?.cpf);
  const consumidor = cpf
    ? {
      ...(cpf.length === 11 ? { cpf } : { cnpj: cpf }),
      ...(venda.clientes?.nome
        ? { nome: String(venda.clientes.nome).slice(0, 60) }
        : {}),
    }
    : undefined;
  const serie = Number(config.nfce_serie);
  const nota = NotaSchema.parse({
    empresa_id: empresaId,
    referencia: `erp-${doc.id}`,
    serie,
    itens: mercadorias,
    pagamentos: pagamentos.map((p) => ({
      ...meioPagamento(p.forma_pagamento),
      valor: String(p.valor),
    })),
    troco: "0.00",
    valor_total: String(venda.total),
    ...(consumidor ? { consumidor } : {}),
  });
  calcular(empresa, nota);
  return { empresa, nota, contingencia };
}
