// Usa o mesmo cadastro fiscal do ERP. Não exige cadastro de emitente na Dados Jah.
import { empresaDoErp } from "./erp.ts";
import { documentoValido, UF } from "./modelo.ts";
import type { Material } from "./certificado.ts";

export function diagnosticarCadastroConector(
  config: Record<string, any>,
  certificado: Material | null,
  agora = new Date(),
) {
  const pendencias: Array<{ campo: string; mensagem: string }> = [];
  let empresa;
  try {
    empresa = empresaDoErp(config);
    if (!documentoValido(empresa.cnpj)) {
      pendencias.push({ campo: "cnpj", mensagem: "Confira o CNPJ da empresa no cadastro fiscal." });
    }
    if (!UF[empresa.endereco.uf] || !empresa.endereco.codigo_municipio.startsWith(UF[empresa.endereco.uf])) {
      pendencias.push({ campo: "codigo_ibge", mensagem: "Confira o código IBGE e a UF no cadastro fiscal." });
    }
    if (!empresa.responsavel_tecnico || !documentoValido(empresa.responsavel_tecnico.cnpj)) {
      pendencias.push({ campo: "responsavel_tecnico", mensagem: "Confira o CNPJ do responsável técnico já configurado no ERP." });
    }
  } catch (e) {
    const erros = (e as any)?.issues;
    if (Array.isArray(erros)) {
      for (const erro of erros) pendencias.push({ campo: erro.path.join("."), mensagem: `Revise ${erro.path.join(".")}: ${erro.message}` });
    } else {
      pendencias.push({ campo: "cadastro_fiscal", mensagem: e instanceof Error ? e.message : "Confira o cadastro fiscal da empresa." });
    }
  }
  const serie = Number(config.nfce_serie);
  if (!Number.isInteger(serie) || serie < 1 || serie > 889) {
    pendencias.push({ campo: "nfce_serie", mensagem: "Informe uma série de NFC-e entre 1 e 889 no cadastro existente." });
  }
  const cadastroPronto = pendencias.length === 0;
  const ambiente = config.nfce_ambiente === "producao" ? "producao" : "homologacao";
  const versaoQr = String(config.nfce_versao_qrcode ?? "").trim();
  if (ambiente === "producao" && !["2", "3"].includes(versaoQr)) {
    pendencias.push({ campo: "nfce_versao_qrcode", mensagem: "Informe a versão 2 ou 3 do QR Code da NFC-e para produção." });
  }
  if (versaoQr === "2" && (!String(config.nfce_csc ?? "").trim() || !/^\d+$/.test(String(config.nfce_id_csc ?? "").trim()))) {
    pendencias.push({ campo: "nfce_csc", mensagem: "Informe o CSC e o idCSC do ambiente atual para o QR Code versão 2." });
  }
  if (config.emite_nota_fiscal === false) {
    pendencias.push({ campo: "emite_nota_fiscal", mensagem: "Marque Empresa emite nota fiscal nas Configurações." });
  }
  if (!certificado?.key || !certificado?.cert) {
    pendencias.push({ campo: "certificado_a1", mensagem: "Envie o A1 uma vez em Configurações → Certificado digital A1, com o conector selecionado. O arquivo enviado anteriormente à Dados Jah não ficou armazenado no ERP." });
  } else if (!Number.isFinite(Date.parse(certificado.validade)) || !Number.isFinite(Date.parse(certificado.inicio)) || Date.parse(certificado.validade) <= agora.getTime() || Date.parse(certificado.inicio) > agora.getTime()) {
    pendencias.push({ campo: "certificado_a1", mensagem: "Envie um certificado A1 dentro da validade para o conector." });
  } else if (empresa && certificado.cnpj?.slice(0, 8) !== empresa.cnpj.slice(0, 8)) {
    pendencias.push({ campo: "certificado_a1", mensagem: "O A1 do conector deve pertencer à mesma raiz de CNPJ da empresa cadastrada." });
  }
  return {
    cadastro_compartilhado: true,
    cadastro_pronto: cadastroPronto,
    pronto_para_emitir: pendencias.length === 0 && config.nfce_motor === "conector_supabase",
    pendencias,
  };
}
