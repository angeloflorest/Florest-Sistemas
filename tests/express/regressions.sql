\set ON_ERROR_STOP on
BEGIN;
SET request.jwt.claim.sub='a0000000-0000-4000-8000-000000000001';
INSERT INTO public.empresa_modulos(empresa_id,modulo,ativo)
SELECT 'e0000000-0000-4000-8000-000000000001',x,true FROM unnest(ARRAY['bar','gastronomia','rotisseria'])x ON CONFLICT(empresa_id,modulo) DO NOTHING;
DO $$
DECLARE kind text;opened jsonb;closed jsonb;sale record;r jsonb;expense jsonb;cx uuid;
BEGIN
 FOREACH kind IN ARRAY ARRAY['PDV','BAR','GASTRONOMIA','ROTISSERIA'] LOOP
  opened:=public.caixa_abrir(kind,0);
  ASSERT opened->'caixa'->>'tipo_caixa'=kind;
  ASSERT private.caixa_pode_operar(kind);
  IF kind='PDV' THEN
   SELECT * INTO sale FROM public.registrar_venda_mista(NULL,'[{"produto_id":"b0000000-0000-4000-8000-000000000004","quantidade":1,"preco_unitario":3}]','[{"forma_pagamento":"Pix","valor":3}]');
   ASSERT (SELECT tipo IS NULL FROM public.vendas WHERE id=sale.venda_id);
   ASSERT (SELECT caixa_id=(opened->'caixa'->>'id')::uuid FROM public.vendas WHERE id=sale.venda_id);
  END IF;
  closed:=public.caixa_fechar((opened->'caixa'->>'id')::uuid);
  ASSERT (SELECT status='fechado' FROM public.caixas WHERE id=(opened->'caixa'->>'id')::uuid);
 END LOOP;
 -- Despesas do Express usam sua própria origem, sem alterar as despesas dos outros caixas.
 expense:=public.contas_pagar_criar(jsonb_build_object('descricao','Despesa Express TESTE','tipo','unica','origem','EXPRESS','valor',5,'vencimento',current_date,'quantidade',1),gen_random_uuid());
 r:=public.contas_pagar_pagar((expense->'ids'->>0)::uuid,'[{"forma_pagamento":"Dinheiro","valor":5}]',gen_random_uuid());
 ASSERT r->'caixa'->>'tipo_caixa'='EXPRESS';
 RAISE NOTICE 'Regressão: abertura/fechamento dos quatro caixas anteriores, venda PDV e despesa Express aprovados.';
END $$;
ROLLBACK;
