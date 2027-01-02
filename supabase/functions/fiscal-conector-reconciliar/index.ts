// Consumidor de consulta, autenticado por token próprio guardado no Vault.
// verify_jwt=false porque pg_net não dispõe da sessão do usuário.
import { createClient } from "npm:@supabase/supabase-js@2.90.1";
import { consultar } from "../_shared/nfce-direta/servico.ts";
export async function handler(req: Request): Promise<Response> {
  if (req.method !== "POST") {
    return Response.json({ error: "Use POST." }, { status: 405 });
  }
  const reader = req.body?.getReader();
  if (!reader) {
    return Response.json({ error: "Acesso recusado." }, { status: 401 });
  }
  let texto = "", n = 0;
  const decoder = new TextDecoder();
  while (true) {
    const r = await reader.read();
    if (r.done) break;
    n += r.value.length;
    if (n > 1000) {
      await reader.cancel();
      return Response.json({ error: "Acesso recusado." }, { status: 401 });
    }
    texto += decoder.decode(r.value, { stream: true });
  }
  let token: string;
  try {
    token = JSON.parse(texto).token;
  } catch {
    return Response.json({ error: "Acesso recusado." }, { status: 401 });
  }
  if (typeof token !== "string" || !/^[a-f0-9]{64}$/.test(token)) {
    return Response.json({ error: "Acesso recusado." }, { status: 401 });
  }
  const admin = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    { auth: { persistSession: false, autoRefreshToken: false } },
  );
  const lote = await admin.rpc("nfce_direta_worker_lote", { p_token: token });
  if (lote.error) {
    return Response.json({ error: "Acesso recusado." }, { status: 401 });
  }
  let consultados = 0, pendentes = 0;
  for (const item of lote.data ?? []) {
    try {
      const config = await admin.from("configuracoes_fiscais").select(
        "nfce_motor,nfce_ambiente",
      ).eq("empresa_id", item.empresa_id).single();
      if (config.error) throw new Error("Configuração indisponível.");
      await consultar({
        admin,
        user: admin,
        empresaId: item.empresa_id,
        config: config.data,
      }, item.documento_id);
      consultados++;
    } catch {
      pendentes++;
    } // Nenhuma credencial ou XML entra em logs ou na resposta do worker.
  }
  return Response.json({ consultados, pendentes, nenhum_reenvio: true });
}
if (import.meta.main) Deno.serve(handler);
