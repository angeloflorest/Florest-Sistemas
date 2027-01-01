-- Autorização explícita para integrar ao ERP publicado, preservando Dados Jah.
-- Aplicar somente após conferir os endpoints de emissão, consulta, cancelamento e A1.
-- O guard nfce_direta_motor_guard continua impedindo usar o conector em produção fiscal.
alter table public.configuracoes_fiscais drop constraint if exists nfce_conector_aguarda_integracao_erp;
