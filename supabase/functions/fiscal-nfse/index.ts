import { createClient } from "npm:@supabase/supabase-js@2.90.1";
import { conferirMaterial } from "../_shared/nfce-direta/certificado.ts";
import { assinar, consultarDps, dadosNfseDaVenda, enviarDps, montarDps } from "../_shared/nfce-direta/nfse.ts";
import { ambienteDaConfig, tpAmbiente } from "../_shared/nfce-direta/ambiente.ts";

const cors = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers": "authorization, apikey, content-type, x-client-info",
  "access-control-allow-methods": "POST, OPTIONS",
  "cache-control": "no-store",
};
const json = (body: unknown, status = 200) => Response.json(body, { status, headers: cors });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (req.method !== "POST") return json({ error: "Use POST." }, 405);
  try {
    const auth = req.headers.get("authorization");
    if (!auth?.startsWith("Bearer ")) return json({ error: "Sessão obrigatória." }, 401);
    const url = Deno.env.get("SUPABASE_URL")!;
    const user = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
      global: { headers: { Authorization: auth } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const u = await user.auth.getUser();
    if (u.error || !u.data.user) return json({ error: "Sessão inválida." }, 401);
    const p = await user.from("perfis").select("empresa_id,ativo").eq("id", u.data.user.id).single();
    if (p.error || !p.data?.ativo || !p.data.empresa_id) return json({ error: "Usuário inativo ou sem empresa." }, 403);
    const body = await req.json().catch(() => null);
    const acao = body?.acao;
    if (!["emitir", "consultar", "xml"].includes(acao)) return json({ error: "Ação inválida." }, 400);
    const gate = await user.rpc("nfce_direta_autorizar", { p_operacao: "emitir" });
    if (gate.error || gate.data !== true) return json({ error: "Sem permissão fiscal." }, 403);
    const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const config = (await user.from("configuracoes_fiscais").select("*").eq("empresa_id", p.data.empresa_id).maybeSingle()).data;
    if (!config) return json({ error: "Salve o cadastro fiscal primeiro." }, 422);
    if (config.nfce_motor !== "conector_supabase") {
      return json({ error: "Selecione o conector para emitir NFS-e por este caminho." }, 422);
    }
    const vendaId = String(body.venda_id ?? "");
    if (!/^[a-f0-9-]{36}$/i.test(vendaId)) return json({ error: "Venda inválida." }, 400);
    const existente = await admin.from("fiscal_nfse_emissoes").select("*").eq("empresa_id", p.data.empresa_id).eq("venda_id", vendaId).maybeSingle();
    if (acao === "consultar" || acao === "xml") {
      if (!existente.data) return json({ error: "Nenhuma NFS-e desta venda." }, 404);
      if (acao === "xml") {
        if (!existente.data.xml_nfse) return json({ error: "XML da NFS-e ainda indisponível." }, 409);
        return new Response(existente.data.xml_nfse, { headers: { ...cors, "content-type": "application/xml; charset=utf-8" } });
      }
      if (existente.data.status === "autorizada") return json(existente.data);
      const cert = await admin.rpc("nfce_direta_certificado", { p_empresa: p.data.empresa_id });
      if (cert.error || !cert.data) throw new Error("Envie o A1 do conector.");
      conferirMaterial(cert.data);
      const consulta = await consultarDps(existente.data.dps_id, cert.data, existente.data.ambiente);
      if (consulta.situacao === "autorizada") {
        await admin.from("fiscal_nfse_emissoes").update({
          status: "autorizada",
          chave_acesso: consulta.chave,
          motivo: "NFS-e localizada na consulta da DPS.",
          atualizado_em: new Date().toISOString(),
        }).eq("id", existente.data.id);
        return json({ ...existente.data, status: "autorizada", chave_acesso: consulta.chave });
      }
      return json({ ...existente.data, consulta: consulta.situacao });
    }
    if (existente.data) return json({ error: "Já existe tentativa de NFS-e para esta venda. Consulte sem retransmitir.", registro: existente.data }, 409);
    const venda = (await user.from("vendas").select("*,clientes(*)").eq("id", vendaId).eq("empresa_id", p.data.empresa_id).maybeSingle()).data;
    if (!venda || venda.cancelada_em) return json({ error: "Venda indisponível." }, 422);
    const itens = (await user.from("itens_venda").select("*,produtos(*)").eq("venda_id", vendaId)).data ?? [];
    const base = dadosNfseDaVenda(config, venda, itens, venda.clientes);
    const num = await admin.from("contadores_fiscais").select("ultimo_numero").eq("empresa_id", p.data.empresa_id).eq("tipo_documento", "nfse").eq("serie", base.serie).maybeSingle();
    const proximo = Number(num.data?.ultimo_numero ?? config.nfse_ultimo_rps ?? 0) + 1;
    const montada = montarDps({ ...base, numero: proximo });
    const cert = await admin.rpc("nfce_direta_certificado", { p_empresa: p.data.empresa_id });
    if (cert.error || !cert.data) throw new Error("Envie o A1 do conector.");
    conferirMaterial(cert.data);
    const xml = assinar(montada.xml, cert.data, "infDPS");
    await admin.from("contadores_fiscais").upsert({
      empresa_id: p.data.empresa_id,
      tipo_documento: "nfse",
      serie: base.serie,
      ultimo_numero: proximo,
    }, { onConflict: "empresa_id,tipo_documento,serie" });
    const inserido = await admin.from("fiscal_nfse_emissoes").insert({
      empresa_id: p.data.empresa_id,
      venda_id: vendaId,
      serie: base.serie,
      numero: proximo,
      dps_id: montada.id,
      tp_amb: tpAmbiente(base.ambiente),
      ambiente: base.ambiente,
      status: "processando",
      xml_dps: xml,
    }).select("*").single();
    if (inserido.error) throw new Error("Não foi possível gravar a tentativa de NFS-e.");
    const retorno = await enviarDps(xml, cert.data, ambienteDaConfig(config));
    await admin.from("fiscal_nfse_emissoes").update({
      status: retorno.situacao === "autorizada" ? "autorizada" : retorno.situacao === "rejeitada" ? "rejeitada" : "desconhecida",
      chave_acesso: retorno.chave || null,
      motivo: retorno.motivo,
      xml_nfse: retorno.situacao === "autorizada" ? retorno.xml : null,
      atualizado_em: new Date().toISOString(),
    }).eq("id", inserido.data.id);
    return json({
      status: retorno.situacao,
      numero: proximo,
      serie: base.serie,
      chaveAcesso: retorno.chave || null,
      xMotivo: retorno.motivo,
      ambiente: base.ambiente,
    });
  } catch (e) {
    return json({ error: e instanceof Error ? e.message.slice(0, 1200) : "Não foi possível emitir a NFS-e." }, 422);
  }
});
