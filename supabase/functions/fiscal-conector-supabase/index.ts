// Conector nativo: homologação e produção conforme o ambiente fiscal da empresa.
import { createClient } from "npm:@supabase/supabase-js@2.90.1";
import { abrirPfx } from "../_shared/nfce-direta/certificado.ts";
import { calcular, EmpresaSchema } from "../_shared/nfce-direta/modelo.ts";
import { montarVenda } from "../_shared/nfce-direta/erp.ts";
import { gerarDanfe } from "../_shared/nfce-direta/danfe.ts";
import { diagnosticarCadastroConector } from "../_shared/nfce-direta/cadastro.ts";
import {
  cancelar,
  consultar,
  type Contexto,
  documentoPermitido,
  emitir,
  inutilizar,
  obterXml,
  transmitirContingencia,
} from "../_shared/nfce-direta/servico.ts";
import { ambienteDaConfig } from "../_shared/nfce-direta/ambiente.ts";
const cors = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers":
    "authorization, apikey, content-type, x-client-info",
  "access-control-allow-methods": "POST, OPTIONS",
  "cache-control": "no-store",
  "x-content-type-options": "nosniff",
};
const json = (body: unknown, status = 200) =>
  Response.json(body, { status, headers: cors });
export async function handler(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: cors });
  }
  if (req.method !== "POST") return json({ error: "Use POST." }, 405);
  if (Number(req.headers.get("content-length") ?? "0") > 250000) {
    return json({ error: "Requisição acima do limite." }, 413);
  }
  try {
    const auth = req.headers.get("authorization");
    if (!auth?.startsWith("Bearer ")) {
      return json({ error: "Sessão obrigatória." }, 401);
    }
    const url = Deno.env.get("SUPABASE_URL")!,
      anon = Deno.env.get("SUPABASE_ANON_KEY")!,
      service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const user = createClient(url, anon, {
      global: { headers: { Authorization: auth } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const u = await user.auth.getUser();
    if (u.error || !u.data.user) {
      return json({ error: "Sessão inválida." }, 401);
    }
    const p = await user.from("perfis").select("empresa_id,ativo").eq(
      "id",
      u.data.user.id,
    ).single();
    if (p.error || !p.data?.ativo || !p.data.empresa_id) {
      return json({ error: "Usuário inativo ou sem empresa." }, 403);
    }
    // Ler com limite antes de JSON.parse, inclusive requisições sem Content-Length.
    const reader = req.body?.getReader();
    if (!reader) return json({ error: "Corpo obrigatório." }, 400);
    let tamanho = 0;
    const partes: Uint8Array[] = [];
    while (true) {
      const r = await reader.read();
      if (r.done) break;
      tamanho += r.value.length;
      if (tamanho > 250000) {
        await reader.cancel();
        return json({ error: "Requisição acima do limite." }, 413);
      }
      partes.push(r.value);
    }
    const bytes = new Uint8Array(tamanho);
    let pos = 0;
    for (const b of partes) {
      bytes.set(b, pos);
      pos += b.length;
    }
    let body: any;
    try {
      body = JSON.parse(new TextDecoder().decode(bytes));
    } catch {
      return json({ error: "JSON inválido." }, 400);
    }
    const acao = body?.acao;
    if (
      ![
        "diagnostico",
        "certificado",
        "responsavel_tecnico",
        "definir_motor",
        "listar",
        "vendas",
        "preparar_venda",
        "validar",
        "emitir",
        "consultar",
        "cancelar",
        "xml",
        "pdf",
        "inutilizar",
        "transmitir_contingencia",
        "listar_inutilizacoes",
        "listar_contingencia",
      ].includes(acao)
    ) return json({ error: "Ação inválida." }, 400);
    const permissao =
      ["diagnostico", "certificado", "responsavel_tecnico", "definir_motor"].includes(acao)
        ? "configurar"
        : acao === "cancelar" || acao === "inutilizar"
        ? "cancelar"
        : "emitir";
    const gate = await user.rpc("nfce_direta_autorizar", {
      p_operacao: permissao,
    });
    if (gate.error || gate.data !== true) {
      return json({ error: "Sem permissão para esta operação fiscal." }, 403);
    }
    const conf = await user.from("configuracoes_fiscais").select("*").eq(
      "empresa_id",
      p.data.empresa_id,
    ).maybeSingle();
    if (conf.error || !conf.data) {
      return json(
        { error: "Salve o cadastro fiscal desta empresa primeiro." },
        422,
      );
    }
    const admin = createClient(url, service, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const c: Contexto = {
      admin,
      user,
      empresaId: p.data.empresa_id,
      config: conf.data,
    };
    if (acao === "diagnostico") {
      const cert = await admin.rpc("nfce_direta_certificado", {
        p_empresa: c.empresaId,
      });
      if (cert.error) {
        throw new Error("Não foi possível consultar o cofre fiscal.");
      }
      return json({
        motor: c.config.nfce_motor ?? "dadosjah",
        ambiente: c.config.nfce_ambiente,
        producao_bloqueada: false,
        certificado: cert.data
          ? { validade: cert.data.validade, titular: cert.data.titular }
          : null,
        responsavel_tecnico: c.config.nfce_responsavel_tecnico ?? null,
        responsavel_tecnico_configurado: !!c.config.nfce_responsavel_tecnico || ["RESPTEC_CNPJ","RESPTEC_CONTATO","RESPTEC_EMAIL","RESPTEC_FONE"].every(k=>!!Deno.env.get(k)),
        ...diagnosticarCadastroConector(c.config, cert.data),
      });
    }
    if (acao === "definir_motor") {
      if (!["dadosjah", "conector_supabase"].includes(body.motor)) {
        return json({ error: "Emissor inválido." }, 400);
      }
      if (
        body.motor === "conector_supabase" &&
        !["homologacao", "producao"].includes(c.config.nfce_ambiente)
      ) {
        return json(
          { error: "Selecione homologação ou produção antes de escolher o conector." },
          422,
        );
      }
      const r = await admin.from("configuracoes_fiscais").update({
        nfce_motor: body.motor,
        atualizado_em: new Date().toISOString(),
      }).eq("empresa_id", c.empresaId).select("nfce_motor").single();
      if (r.error) {
        return json({
          error:
            "Há uma emissão pendente ou o ambiente não permite a troca. Consulte e concilie as NFC-e antes de mudar o emissor.",
        }, 409);
      }
      return json({ motor: r.data.nfce_motor });
    }
    if (acao === "responsavel_tecnico") {
      const rt = EmpresaSchema.shape.responsavel_tecnico.unwrap().parse(
        body.responsavel_tecnico,
      );
      const r = await admin.from("configuracoes_fiscais").update({
        nfce_responsavel_tecnico: rt,
      }).eq("empresa_id", c.empresaId).select("empresa_id").single();
      if (r.error) {
        throw new Error("Não foi possível salvar o responsável técnico.");
      }
      return json({ status: "ok" });
    }
    if (acao === "certificado") {
      if (!["homologacao", "producao"].includes(c.config.nfce_ambiente)) {
        return json(
          { error: "Selecione homologação ou produção antes de enviar o A1." },
          422,
        );
      }
      if (typeof body.arquivo !== "string" || typeof body.senha !== "string") {
        return json({
          error: "Informe o arquivo A1 e a senha pelo painel seguro.",
        }, 400);
      }
      const material = abrirPfx(
        body.arquivo,
        body.senha,
        String(c.config.cnpj).replace(/\D/g, ""),
      );
      body.arquivo = "";
      body.senha = "";
      const metadados = {
        validade: material.validade,
        titular: material.titular,
        cnpj: material.cnpj,
      };
      const r = await admin.rpc("nfce_direta_certificado", {
        p_empresa: c.empresaId,
        p_material: material,
        p_metadados: metadados,
      });
      if (r.error) {
        throw new Error("O cofre fiscal não confirmou a guarda do A1.");
      }
      return json({ status: "ok", certificado: metadados });
    }
    if (acao === "listar") {
      const r = await user.from("documentos_fiscais").select(
        "id,venda_id,numero,serie,status,valor,created_at,retorno_provedor",
      ).eq("empresa_id", c.empresaId).eq("tipo_documento", "nfce").order(
        "created_at",
        { ascending: false },
      ).limit(30);
      if (r.error) throw new Error("Não foi possível listar as NFC-e.");
      return json({
        documentos: (r.data ?? []).map((d) => ({
          ...d,
          motor: d.retorno_provedor?.motor ?? "dadosjah",
          retorno_provedor: undefined,
        })),
      });
    }
    if (acao === "vendas") {
      const r = await user.from("vendas").select("id,numero_venda,total,tipo")
        .eq("empresa_id", c.empresaId).is("cancelada_em", null).order(
          "numero_venda",
          { ascending: false },
        ).limit(30);
      if (r.error) throw new Error("Não foi possível listar as vendas.");
      return json({ vendas: r.data ?? [] });
    }
    if (acao === "preparar_venda") {
      if (c.config.nfce_motor !== "conector_supabase") {
        return json({
          error: "Selecione o conector antes de preparar a venda.",
        }, 422);
      }
      const r = await user.rpc("fiscal_emitir_nota", {
        p_venda_id: body.venda_id,
      });
      if (r.error) {
        throw new Error(
          "Não foi possível preparar a venda. Confira se há uma NFC-e existente ou pendente.",
        );
      }
      return json({ documentos: r.data, nenhum_envio_realizado: true });
    }
    const id = String(body.documento_fiscal_id ?? "");
    if (acao === "validar") {
      const doc = await documentoPermitido(c, id);
      const { empresa, nota } = await montarVenda(
        admin,
        user,
        c.empresaId,
        doc,
        c.config,
      );
      const calc = calcular(empresa, nota);
      return json({
        valido: true,
        ambiente: ambienteDaConfig(c.config),
        itens: nota.itens.length,
        total: nota.valor_total,
        emissao: calc.emissao,
        nenhuma_emissao_realizada: true,
      });
    }
    if (acao === "inutilizar") {
      return json(await inutilizar(c, {
        modelo: body.modelo === "55" ? "55" : "65",
        serie: Number(body.serie),
        inicio: Number(body.numero_inicial),
        fim: Number(body.numero_final ?? body.numero_inicial),
        justificativa: String(body.justificativa ?? ""),
      }));
    }
    if (acao === "listar_inutilizacoes") {
      const r = await user.from("fiscal_inutilizacoes").select(
        "id,modelo,serie,numero_inicial,numero_final,justificativa,ambiente,c_stat,motivo,protocolo,situacao,criado_em",
      ).eq("empresa_id", c.empresaId).order("criado_em", { ascending: false }).limit(50);
      if (r.error) throw new Error("Não foi possível listar as inutilizações.");
      return json({ inutilizacoes: r.data ?? [] });
    }
    if (acao === "listar_contingencia") {
      const r = await user.from("documentos_fiscais").select(
        "id,venda_id,numero,serie,valor,chave_acesso,status,mensagem_rejeicao,created_at,retorno_provedor",
      ).eq("empresa_id", c.empresaId).eq("tipo_documento", "nfce").eq("status", "processando").order(
        "created_at",
        { ascending: false },
      ).limit(200);
      if (r.error) throw new Error("Não foi possível listar as NFC-e em contingência.");
      return json({
        documentos: (r.data ?? []).filter((d) =>
          d.retorno_provedor?.motor === "conector_supabase" && d.retorno_provedor?.contingencia === true
        ).map((d) => ({
          id: d.id,
          venda_id: d.venda_id,
          numero: d.numero,
          serie: d.serie,
          valor: d.valor,
          chaveAcesso: d.chave_acesso,
          status: "contingencia",
          motivo: d.mensagem_rejeicao,
          created_at: d.created_at,
        })),
      });
    }
    if (acao === "emitir") return json(await emitir(c, id));
    if (acao === "consultar") return json(await consultar(c, id));
    if (acao === "transmitir_contingencia") {
      return json(await transmitirContingencia(c, id));
    }
    if (acao === "cancelar") {
      return json(await cancelar(c, id, String(body.justificativa ?? "")));
    }
    if (acao === "xml") {
      return new Response(await obterXml(c, id), {
        headers: {
          ...cors,
          "content-type": "application/xml; charset=utf-8",
          "content-disposition": `attachment; filename="nfce-${id}.xml"`,
        },
      });
    }
    if (acao === "pdf") {
      const doc = await documentoPermitido(c, id);
      const pdf = await gerarDanfe(
        await obterXml(c, id),
        doc.status === "cancelada",
      );
      return new Response(new Uint8Array(pdf).buffer, {
        headers: {
          ...cors,
          "content-type": "application/pdf",
          "content-disposition": `inline; filename="danfe-${id}.pdf"`,
        },
      });
    }
    return json({ error: "Ação inválida." }, 400);
  } catch (e) {
    if (e && typeof e === "object" && "issues" in e) {
      return json({
        error: "Revise os dados fiscais.",
        campos: (e as any).issues.map((x: any) => ({
          campo: x.path.join("."),
          mensagem: x.message,
        })),
      }, 422);
    }
    return json({
      error: e instanceof Error
        ? e.message.slice(0, 1200)
        : "Não foi possível concluir a operação fiscal.",
    }, 422);
  }
}
if (import.meta.main) Deno.serve(handler);
