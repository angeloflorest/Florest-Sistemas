import { diagnosticarCadastroConector } from "../cadastro.ts";
import fixture from "./fixture.json" with { type: "json" };
const agora = new Date("2026-12-29T11:00:00Z");
function cadastro() {
  const e = fixture.empresa, end = e.endereco;
  return { cnpj:e.cnpj,razao_social:e.razao_social,inscricao_estadual:e.inscricao_estadual,crt:"1",endereco:end.logradouro,numero:end.numero,bairro:end.bairro,codigo_ibge:end.codigo_municipio,municipio:end.municipio,uf:end.uf,cep:end.cep,nfce_serie:"1",nfce_ambiente:"homologacao",nfce_motor:"conector_supabase",emite_nota_fiscal:true,nfce_responsavel_tecnico:{cnpj:e.cnpj,contato:"Responsavel ERP",email:"fiscal@example.invalid",telefone:"34999999999"},dadosjah_usuario_criado:false,emitente_registrado:false,certificado_status:"nao_configurado" };
}
const exigir = (ok:unknown) => {if(!ok)throw new Error("Diagnóstico de cadastro incorreto.");};
Deno.test("cadastro: usa os dados do ERP sem exigir usuário ou registro Dados Jah",()=>{
  const d=diagnosticarCadastroConector(cadastro(),fixture.material,agora);exigir(d.cadastro_compartilhado&&d.cadastro_pronto&&d.pronto_para_emitir&&d.pendencias.length===0);
});
Deno.test("cadastro: status A1 ativo da Dados Jah não substitui a chave privada",()=>{
  const c=cadastro();c.certificado_status="ativo";c.dadosjah_usuario_criado=true;c.emitente_registrado=true;
  const d=diagnosticarCadastroConector(c,null,agora);exigir(d.cadastro_pronto&&!d.pronto_para_emitir&&d.pendencias.some(p=>p.campo==="certificado_a1"));
});
Deno.test("cadastro: aponta endereço faltante no cadastro compartilhado",()=>{
  const c=cadastro();c.endereco="";const d=diagnosticarCadastroConector(c,fixture.material,agora);exigir(!d.cadastro_pronto&&!d.pronto_para_emitir&&d.pendencias.some(p=>p.mensagem.includes("logradouro")));
});
Deno.test("cadastro: identifica CNPJ inválido e município incompatível",()=>{
  const c=cadastro();c.cnpj="12345678000194";c.codigo_ibge="3550308";const d=diagnosticarCadastroConector(c,fixture.material,agora);exigir(!d.pronto_para_emitir&&d.pendencias.some(p=>p.campo==="cnpj")&&d.pendencias.some(p=>p.campo==="codigo_ibge"));
});
Deno.test("cadastro: bloqueia certificado vencido ou de outra raiz",()=>{
  exigir(!diagnosticarCadastroConector(cadastro(),{...fixture.material,validade:"2020-01-01"},agora).pronto_para_emitir);
  exigir(!diagnosticarCadastroConector(cadastro(),{...fixture.material,cnpj:"11222333000181"},agora).pronto_para_emitir);
});
Deno.test("cadastro: produção, série inválida e emissão desmarcada permanecem bloqueadas",()=>{
  for(const m of [{nfce_ambiente:"producao"},{nfce_serie:"0"},{emite_nota_fiscal:false}])exigir(!diagnosticarCadastroConector({...cadastro(),...m},fixture.material,agora).pronto_para_emitir);
});
Deno.test("cadastro: responsável técnico já configurado no ERP é reutilizado",()=>{
  const env={RESPTEC_CNPJ:fixture.empresa.cnpj,RESPTEC_CONTATO:"Responsavel ERP",RESPTEC_EMAIL:"fiscal@example.invalid",RESPTEC_FONE:"34999999999"};const antigos=Object.fromEntries(Object.keys(env).map(k=>[k,Deno.env.get(k)]));
  try{for(const[k,v]of Object.entries(env))Deno.env.set(k,v);const c:any=cadastro();delete c.nfce_responsavel_tecnico;exigir(diagnosticarCadastroConector(c,fixture.material,agora).pronto_para_emitir);}
  finally{for(const[k,v]of Object.entries(antigos)){if(v==null)Deno.env.delete(k);else Deno.env.set(k,v);}}
});
