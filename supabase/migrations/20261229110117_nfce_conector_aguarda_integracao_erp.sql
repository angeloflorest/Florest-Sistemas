-- A publicação do roteamento foi bloqueada na revisão automática.
-- Não permitir selecionar o conector enquanto o endpoint do ERP ainda usa Dados Jah.
-- Remover esta trava somente DEPOIS de implantar e verificar o roteamento aprovado.
alter table public.configuracoes_fiscais add constraint nfce_conector_aguarda_integracao_erp
  check (nfce_motor = 'dadosjah');
