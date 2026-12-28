-- Alíquotas e classificação usadas pelo cupom 65 no Conector Fiscal.
-- Sem estes campos o conector recusa CST 01/02, CST 20 e regime normal.
set local lock_timeout = '5s';

alter table public.produtos
  add column if not exists aliquota_pis numeric(7,4),
  add column if not exists aliquota_cofins numeric(7,4),
  add column if not exists reducao_base_icms numeric(7,4),
  add column if not exists ibs_cst text,
  add column if not exists ibs_classificacao text;

alter table public.produtos
  drop constraint if exists produtos_aliquota_pis_check,
  drop constraint if exists produtos_aliquota_cofins_check,
  drop constraint if exists produtos_reducao_base_icms_check,
  drop constraint if exists produtos_ibs_cst_check,
  drop constraint if exists produtos_ibs_classificacao_check;

alter table public.produtos
  add constraint produtos_aliquota_pis_check check (aliquota_pis is null or (aliquota_pis >= 0 and aliquota_pis <= 100)),
  add constraint produtos_aliquota_cofins_check check (aliquota_cofins is null or (aliquota_cofins >= 0 and aliquota_cofins <= 100)),
  add constraint produtos_reducao_base_icms_check check (reducao_base_icms is null or (reducao_base_icms >= 0 and reducao_base_icms <= 100)),
  add constraint produtos_ibs_cst_check check (ibs_cst is null or ibs_cst ~ '^[0-9]{3}$'),
  add constraint produtos_ibs_classificacao_check check (ibs_classificacao is null or ibs_classificacao ~ '^[0-9]{6}$');

comment on column public.produtos.aliquota_pis is 'Alíquota de PIS (%) exigida nos CST 01 e 02.';
comment on column public.produtos.aliquota_cofins is 'Alíquota de COFINS (%) exigida nos CST 01 e 02.';
comment on column public.produtos.reducao_base_icms is 'Redução da base de ICMS (%) exigida no CST 20.';
comment on column public.produtos.ibs_cst is 'CST de IBS/CBS no regime normal: 000 ou 410.';
comment on column public.produtos.ibs_classificacao is 'cClassTrib de IBS/CBS no regime normal.';
