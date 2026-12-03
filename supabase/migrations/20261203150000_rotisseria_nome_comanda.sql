ALTER TABLE private.rotisseria_sessoes ADD COLUMN nome_atendimento text;

DO $migration$
DECLARE
  fonte text := pg_get_functiondef('private.rotisseria_rpc(text,jsonb,uuid)'::regprocedure);
  grade text := $sql$'numero',g.numero,'id',s.id,'versao'$sql$;
  trava text := $sql$p_acao IN ('config_salvar','abrir_comanda')$sql$;
  abertura text := $sql$ELSIF p_acao='abrir_comanda' THEN$sql$;
BEGIN
  IF strpos(fonte,grade)=0 OR strpos(fonte,trava)=0 OR strpos(fonte,abertura)=0 THEN
    RAISE EXCEPTION 'A definição da RPC Rotisseria mudou.';
  END IF;
  fonte := replace(fonte,grade,$sql$'numero',g.numero,'id',s.id,'nome_atendimento',s.nome_atendimento,'versao'$sql$);
  fonte := replace(fonte,trava,$sql$p_acao IN ('config_salvar','abrir_comanda','nome_comanda')$sql$);
  fonte := replace(fonte,abertura,$sql$
 ELSIF p_acao='nome_comanda' THEN
  IF NOT private.perm('rotisseria_lancar') THEN
    RAISE EXCEPTION 'Sem permissão para editar o nome da comanda.' USING errcode='42501';
  END IF;
  n := (p_dados->>'numero')::int;
  IF n IS NULL OR n NOT BETWEEN 1 AND cfg.quantidade THEN
    RAISE EXCEPTION 'Número de comanda inválido.';
  END IF;
  IF length(btrim(p_dados->>'nome')) > 80 THEN
    RAISE EXCEPTION 'O nome deve ter até 80 caracteres.';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':rotisseria:'||n::text,0));
  SELECT * INTO s FROM private.rotisseria_sessoes
   WHERE empresa_id=e AND numero=n AND origem='comanda' AND estado='aberta'
   FOR UPDATE;
  IF s.id IS DISTINCT FROM (p_dados->>'id')::uuid THEN
    RAISE EXCEPTION 'A comanda mudou. Atualize a tela e tente novamente.';
  END IF;
  IF s.id IS NULL THEN
    IF nullif(btrim(p_dados->>'nome'),'') IS NULL THEN RETURN '{}'::jsonb; END IF;
    INSERT INTO private.rotisseria_sessoes(empresa_id,numero,criado_por,nome_atendimento)
    VALUES(e,n,u,btrim(p_dados->>'nome')) RETURNING * INTO s;
  ELSE
    UPDATE private.rotisseria_sessoes SET nome_atendimento=nullif(btrim(p_dados->>'nome'),'')
     WHERE id=s.id AND empresa_id=e RETURNING * INTO s;
  END IF;
  result := to_jsonb(s);
 ELSIF p_acao='abrir_comanda' THEN$sql$);
  EXECUTE fonte;
END;
$migration$;
