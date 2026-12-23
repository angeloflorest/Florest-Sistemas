-- PDV principal da Triângulo do Toninho: CPF digitado na venda, sem depender de NFC-e.
CREATE OR REPLACE FUNCTION public.impressao_recibo_venda_enfileirar(p_venda_id uuid, p_reimpressao boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_venda   public.vendas%rowtype;
  v_nome    text;
  v_itens   jsonb;
  v_pag     jsonb;
  v_chave   text;
  v_id      uuid;
  v_cfg     boolean;
  v_n       integer;
  v_cabecalho jsonb := '{}'::jsonb;
begin
  if not private.perm_alguma(array['pdv', 'bar_caixa', 'configuracoes']::text[]) then
    raise exception 'Você não tem permissão para imprimir recibos.' using errcode = '42501';
  end if;
  select v.* into v_venda from public.vendas v where v.id = p_venda_id and v.empresa_id = v_empresa;
  if not found then
    raise exception 'Venda não encontrada.';
  end if;

  select coalesce(e.nome, '') into v_nome from public.empresas e where e.id = v_empresa;
  if v_empresa in ('d486bc3b-290d-4331-b1e3-b7171e8b5f0e'::uuid, '3932ac60-7c19-458a-9068-3660f2fe9322'::uuid) then
    select jsonb_build_object('cabecalho_tri',jsonb_build_object(
      'endereco', concat_ws(', ', regexp_replace(initcap(lower(btrim(f.endereco))), '^Av[.]? ', 'Avenida '), btrim(f.numero)),
      'bairro_cidade', 'Bairro ' || initcap(lower(btrim(f.bairro))) || ' - ' ||
        replace(initcap(lower(btrim(f.municipio))), 'Uberlandia', 'Uberlândia') || '-' || upper(btrim(f.uf)),
      'telefone', regexp_replace(regexp_replace(f.telefone,'[^0-9]','','g'), '^([0-9]{2})([0-9]{4,5})([0-9]{4})$', '(\1) \2-\3')
    )) into v_cabecalho
    from public.configuracoes_fiscais f
    where f.empresa_id=v_empresa
      and btrim(f.endereco)<>'' and btrim(f.numero)<>'' and btrim(f.bairro)<>''
      and btrim(f.municipio)<>'' and btrim(f.uf)<>'' and regexp_replace(f.telefone,'[^0-9]','','g') ~ '^[0-9]{10,11}$';
    if v_cabecalho is not null then v_nome := 'Triângulo Camping e Pesca'; end if;
  end if;
  -- O CPF é o que o operador informou nesta venda, mesmo sem documento fiscal associado.
  if v_empresa='d486bc3b-290d-4331-b1e3-b7171e8b5f0e'::uuid
     and coalesce(v_venda.tipo,'pdv')='pdv'
     and v_venda.cpf_nota ~ '^[0-9]{11}$' then
    v_cabecalho := coalesce(v_cabecalho,'{}'::jsonb) || jsonb_build_object('cpf_comprovante',v_venda.cpf_nota);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
           'quantidade', trim_scale(iv.quantidade), 'nome', p.nome,
           'preco_unitario', iv.preco_unitario, 'subtotal', iv.subtotal) order by iv.id), '[]'::jsonb)
    into v_itens
    from public.itens_venda iv
    join public.produtos p on p.empresa_id = iv.empresa_id and p.id = iv.produto_id
   where iv.empresa_id = v_empresa and iv.venda_id = v_venda.id;

  select coalesce(jsonb_agg(jsonb_build_object('forma', vp.forma_pagamento, 'valor', vp.valor) order by vp.ordem), '[]'::jsonb)
    into v_pag
    from public.vendas_pagamentos vp where vp.empresa_id = v_empresa and vp.venda_id = v_venda.id;
  if jsonb_array_length(v_pag) = 0 then
    v_pag := jsonb_build_array(jsonb_build_object('forma', v_venda.forma_pagamento, 'valor', v_venda.total));
  end if;

  v_chave := 'recibo_venda:' || v_venda.id::text;
  if coalesce(p_reimpressao, false) then
    select count(*) into v_n from public.impressao_jobs j
     where j.empresa_id = v_empresa and j.chave_unica like v_chave || '%';
    v_chave := v_chave || ':r' || (v_n + 1)::text;
  end if;

  select exists (select 1 from public.impressao_destino_impressora a
                  where a.empresa_id = v_empresa and a.destino_codigo = 'caixa') into v_cfg;

  v_id := private.impressao_job_criar(
    v_empresa, 'caixa', 'recibo', v_chave,
    'Recibo - Venda ' || v_venda.numero_venda::text,
    jsonb_build_object('versao', 1, 'tipo', 'recibo', 'empresa', v_nome, 'setor', 'CAIXA',
                       'venda', v_venda.numero_venda,
                       'data_hora', to_char(v_venda.criado_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI'),
                       'itens', v_itens, 'total', v_venda.total, 'pagamentos', v_pag) || coalesce(v_cabecalho, '{}'::jsonb),
    auth.uid());

  return jsonb_build_object('ok', true, 'job_id', v_id, 'impressora_configurada', v_cfg);
end;
$function$
;
