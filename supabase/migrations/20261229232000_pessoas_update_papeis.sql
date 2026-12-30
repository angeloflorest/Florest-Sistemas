-- Quem edita fornecedor precisa conseguir salvar uma pessoa que também é cliente,
-- sem ganhar o direito de marcar ou desmarcar o papel de cliente.
drop policy if exists pessoas_update on public.pessoas;

create policy pessoas_update on public.pessoas
  for update to authenticated
  using (
    empresa_id = (select private.empresa_id_ativa())
    and (
      (select private.eh_proprietario())
      or (eh_cliente and (select private.perm_alguma(array['clientes'])))
      or (eh_fornecedor and (select private.perm_alguma(array['fornecedores'])))
    )
  )
  with check (
    empresa_id = (select private.empresa_id_ativa())
    and (eh_cliente or eh_fornecedor or eh_garcom or perfil_id is not null)
    and (
      (select private.eh_proprietario())
      or (eh_cliente and (select private.perm_alguma(array['clientes'])))
      or (eh_fornecedor and (select private.perm_alguma(array['fornecedores'])))
    )
    and (not eh_garcom or (select private.eh_proprietario()))
  );
