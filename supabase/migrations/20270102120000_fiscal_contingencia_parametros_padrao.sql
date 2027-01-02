-- Garante a linha única de parâmetros da contingência, com MG habilitada.
-- Sem essa linha o status da contingência trata a UF como não habilitada e o botão Ativar não aparece.
-- Testado no banco de teste. O Angelo aplica em produção depois da revisão.

insert into public.fiscal_contingencia_parametros (id)
values (true)
on conflict (id) do nothing;
