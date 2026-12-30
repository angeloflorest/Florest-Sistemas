-- Fiscal e Relatórios consultam o mesmo movimento comercial da tela Lançamentos.

create or replace function private.lancamentos_pode_origem(p_origem text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when p_origem not in (
      'entrada_xml','entrada_manual','pdv','pdv_movel','bar','gastronomia','rotisseria','express','pacote'
    ) then false
    when private.perm('fiscal') or private.perm('relatorios') then true
    else case p_origem
      when 'entrada_xml' then private.perm('notas_entrada')
      when 'entrada_manual' then private.perm('notas_entrada')
      when 'pdv' then private.perm('pdv') or private.perm('financeiro')
      when 'pdv_movel' then private.perm('pdv') or private.perm('financeiro')
      when 'bar' then private.perm('bar_historico_consultar') and private.empresa_tem_modulo('bar')
      when 'gastronomia' then private.perm('gastronomia_caixa') and private.empresa_tem_modulo('gastronomia')
      when 'rotisseria' then private.perm('rotisseria_caixa') and private.empresa_tem_modulo('rotisseria')
      when 'express' then private.perm('express_caixa') and private.empresa_tem_modulo('express')
      when 'pacote' then private.perm('pacotes') and private.empresa_tem_modulo('pet')
      else false
    end
  end;
$$;

revoke all on function private.lancamentos_pode_origem(text) from public, anon, authenticated;
