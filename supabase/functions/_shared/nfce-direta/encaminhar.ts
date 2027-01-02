// Adaptador para os endpoints já usados pelo ERP. A sessão original é revalidada.
import { handler } from "../../fiscal-conector-supabase/index.ts";
export function encaminharConector(
  req: Request,
  acao: string,
  body: Record<string, unknown>,
): Promise<Response> {
  const headers = new Headers(req.headers);
  headers.delete("content-length");
  headers.set("content-type", "application/json");
  return handler(
    new Request(req.url, {
      method: "POST",
      headers,
      body: JSON.stringify({ ...body, acao }),
    }),
  );
}
