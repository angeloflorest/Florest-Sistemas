-- Apenas ambiente local. Nunca inserir estas empresas no ERP publicado.
INSERT INTO public.empresas(id,nome,status_conta,bloqueado) VALUES
('e0000000-0000-4000-8000-000000000001','Express TESTE A','aprovado',false),
('e0000000-0000-4000-8000-000000000002','Express TESTE B','aprovado',false);
INSERT INTO public.perfis(id,empresa_id,nome,papel,permissoes) VALUES
('a0000000-0000-4000-8000-000000000001','e0000000-0000-4000-8000-000000000001','Operador A','proprietario','{}'),
('a0000000-0000-4000-8000-000000000002','e0000000-0000-4000-8000-000000000002','Operador B','proprietario','{}'),
('a0000000-0000-4000-8000-000000000003','e0000000-0000-4000-8000-000000000001','Somente leitura','funcionario',ARRAY['express_visualizar']);
INSERT INTO public.empresa_modulos(empresa_id,modulo,ativo) SELECT id,'express',true FROM public.empresas WHERE nome LIKE 'Express TESTE%';
INSERT INTO public.produtos(id,empresa_id,nome,preco_venda,quantidade_estoque,unidade_comercial) VALUES
('b0000000-0000-4000-8000-000000000001','e0000000-0000-4000-8000-000000000001','Prato feito',30,10000,'UN'),
('b0000000-0000-4000-8000-000000000002','e0000000-0000-4000-8000-000000000001','Arroz',5,10000,'KG'),
('b0000000-0000-4000-8000-000000000003','e0000000-0000-4000-8000-000000000001','Feijão',5,10000,'KG'),
('b0000000-0000-4000-8000-000000000004','e0000000-0000-4000-8000-000000000001','Ovo',3,10000,'UN'),
('b0000000-0000-4000-8000-000000000005','e0000000-0000-4000-8000-000000000001','Combo 10',35,10000,'UN'),
('b0000000-0000-4000-8000-000000000006','e0000000-0000-4000-8000-000000000002','Produto empresa B',10,10000,'UN');
INSERT INTO public.clientes(id,empresa_id,nome) VALUES('c0000000-0000-4000-8000-000000000001','e0000000-0000-4000-8000-000000000001','Cliente de teste');
