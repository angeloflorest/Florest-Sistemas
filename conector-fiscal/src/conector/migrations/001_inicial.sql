-- Conector fiscal, esquema inicial (PostgreSQL 16+).
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'conector_app') THEN
    CREATE ROLE conector_app NOLOGIN;
  END IF;
  EXECUTE format('GRANT conector_app TO %I', current_user);
END $$;

CREATE TABLE integrador (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  nome text NOT NULL,
  chave_hash text NOT NULL UNIQUE,
  ativo boolean NOT NULL DEFAULT true,
  criado_em timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE empresa (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  integrador_id uuid NOT NULL REFERENCES integrador,
  cnpj text NOT NULL UNIQUE,
  dados jsonb NOT NULL,
  certificado_teste text NOT NULL,
  criada_em timestamptz NOT NULL DEFAULT now(),
  UNIQUE (id, integrador_id)
);

CREATE TABLE serie (
  integrador_id uuid NOT NULL,
  empresa_id uuid NOT NULL,
  tipo text NOT NULL CHECK (tipo IN ('NFE', 'NFCE', 'NFSE')),
  serie int NOT NULL,
  proximo bigint NOT NULL CHECK (proximo BETWEEN 1 AND 1000000000),
  PRIMARY KEY (empresa_id, tipo, serie),
  FOREIGN KEY (empresa_id, integrador_id) REFERENCES empresa (id, integrador_id)
);

CREATE TABLE documento (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  integrador_id uuid NOT NULL,
  empresa_id uuid NOT NULL,
  tipo text NOT NULL CHECK (tipo IN ('NFE', 'NFCE', 'NFSE')),
  referencia text NOT NULL,
  status text NOT NULL DEFAULT 'PROCESSANDO' CHECK (status IN ('PROCESSANDO', 'AUTORIZADO', 'REJEITADO', 'CANCELADO')),
  versao int NOT NULL DEFAULT 1,
  serie int NOT NULL,
  numero_envio bigint NOT NULL,          -- número da nota ou da DPS, reservado pelo conector
  numero bigint,                         -- número da nota; na NFS-e quem atribui é o fisco
  id_envio text NOT NULL UNIQUE,         -- chave de acesso (NF-e/NFC-e) ou identificador da DPS (NFS-e)
  chave text UNIQUE,
  protocolo text,
  retorno_codigo text,
  retorno_motivo text,
  totais jsonb NOT NULL,
  entrada jsonb NOT NULL,
  xml_envio text NOT NULL,
  xml_autorizado text,
  cenario text NOT NULL DEFAULT 'autorizar',
  emitido_em timestamptz NOT NULL,
  autorizado_em timestamptz,
  criado_em timestamptz NOT NULL DEFAULT clock_timestamp(),
  transmitido_em timestamptz,            -- gravado ANTES da rede: a partir daqui, consultar antes de reenviar
  tentativas int NOT NULL DEFAULT 0,
  trava_ate timestamptz,
  proxima_em timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (empresa_id, integrador_id) REFERENCES empresa (id, integrador_id),
  UNIQUE (empresa_id, tipo, serie, numero_envio),
  UNIQUE (id, integrador_id),
  CHECK (status NOT IN ('AUTORIZADO', 'CANCELADO') OR
         (chave IS NOT NULL AND protocolo IS NOT NULL AND numero IS NOT NULL AND xml_autorizado IS NOT NULL))
);
-- Uma venda tem no máximo um documento vivo por tipo. Depois de rejeição a referência pode ser reenviada.
CREATE UNIQUE INDEX documento_referencia_viva ON documento (empresa_id, tipo, referencia) WHERE status <> 'REJEITADO';
CREATE INDEX documento_fila ON documento (proxima_em) WHERE status = 'PROCESSANDO';
CREATE INDEX documento_lista ON documento (integrador_id, criado_em DESC, id DESC);

CREATE TABLE historico (
  integrador_id uuid NOT NULL,
  documento_id uuid NOT NULL,
  versao int NOT NULL,
  status text NOT NULL,
  detalhe text NOT NULL,
  ocorrido_em timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (documento_id, versao),
  FOREIGN KEY (documento_id, integrador_id) REFERENCES documento (id, integrador_id)
);

CREATE TABLE evento (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  integrador_id uuid NOT NULL,
  documento_id uuid NOT NULL,
  tipo text NOT NULL CHECK (tipo IN ('CANCELAMENTO', 'CARTA_CORRECAO')),
  sequencia int NOT NULL,
  status text NOT NULL CHECK (status IN ('REGISTRADO', 'REJEITADO')),
  texto text NOT NULL,
  protocolo text,
  retorno_codigo text NOT NULL,
  retorno_motivo text NOT NULL,
  xml text NOT NULL,
  registrado_em timestamptz NOT NULL DEFAULT clock_timestamp(),
  FOREIGN KEY (documento_id, integrador_id) REFERENCES documento (id, integrador_id)
);
CREATE UNIQUE INDEX evento_sequencia ON evento (documento_id, tipo, sequencia) WHERE status = 'REGISTRADO';

CREATE TABLE inutilizacao (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  integrador_id uuid NOT NULL,
  empresa_id uuid NOT NULL,
  tipo text NOT NULL,
  serie int NOT NULL,
  numero_inicial bigint NOT NULL,
  numero_final bigint NOT NULL CHECK (numero_final >= numero_inicial),
  status text NOT NULL,
  protocolo text,
  retorno_codigo text NOT NULL,
  retorno_motivo text NOT NULL,
  xml text NOT NULL,
  registrada_em timestamptz NOT NULL DEFAULT clock_timestamp(),
  FOREIGN KEY (empresa_id, integrador_id) REFERENCES empresa (id, integrador_id)
);

CREATE TABLE idempotencia (
  integrador_id uuid NOT NULL REFERENCES integrador,
  chave text NOT NULL,
  resumo text NOT NULL,
  recurso_id uuid NOT NULL,
  criado_em timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (integrador_id, chave)
);

CREATE TABLE webhook (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  integrador_id uuid NOT NULL REFERENCES integrador,
  url text NOT NULL,
  segredo text NOT NULL,
  eventos text[] NOT NULL,
  ativo boolean NOT NULL DEFAULT true,
  criado_em timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE entrega (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  integrador_id uuid NOT NULL REFERENCES integrador,
  webhook_id uuid NOT NULL REFERENCES webhook,
  corpo text NOT NULL,
  tentativas int NOT NULL DEFAULT 0,
  proxima_em timestamptz NOT NULL DEFAULT now(),
  entregue_em timestamptz,
  desistiu_em timestamptz,
  ultimo_erro text,
  criada_em timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX entrega_fila ON entrega (proxima_em) WHERE entregue_em IS NULL AND desistiu_em IS NULL;

-- Memória do autorizador simulado. Faz o papel do fisco: fica fora do alcance do integrador.
CREATE TABLE fisco_simulado (
  id_envio text PRIMARY KEY,
  digest text NOT NULL,
  codigo text NOT NULL,
  motivo text NOT NULL,
  chave text,
  numero bigint,
  protocolo text,
  xml_autorizado text,
  autorizado_em timestamptz
);
CREATE SEQUENCE fisco_protocolo;
CREATE SEQUENCE fisco_nfse;

-- Uma nota decidida nunca volta atrás, nem por erro de programa.
CREATE FUNCTION documento_transicao() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.status <> OLD.status AND (OLD.status, NEW.status) NOT IN
     (('PROCESSANDO', 'AUTORIZADO'), ('PROCESSANDO', 'REJEITADO'), ('AUTORIZADO', 'CANCELADO')) THEN
    RAISE EXCEPTION 'transição proibida: % para %', OLD.status, NEW.status;
  END IF;
  IF (NEW.integrador_id, NEW.empresa_id, NEW.tipo, NEW.serie, NEW.numero_envio, NEW.id_envio, NEW.xml_envio)
     IS DISTINCT FROM
     (OLD.integrador_id, OLD.empresa_id, OLD.tipo, OLD.serie, OLD.numero_envio, OLD.id_envio, OLD.xml_envio)
     OR (OLD.chave IS NOT NULL AND NEW.chave IS DISTINCT FROM OLD.chave)
     OR (OLD.xml_autorizado IS NOT NULL AND NEW.xml_autorizado IS DISTINCT FROM OLD.xml_autorizado) THEN
    RAISE EXCEPTION 'dados fiscais do documento são imutáveis';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER documento_transicao BEFORE UPDATE ON documento FOR EACH ROW EXECUTE FUNCTION documento_transicao();

-- Isolamento: cada transação só enxerga o integrador autenticado. O worker usa o contexto de sistema.
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['empresa', 'serie', 'documento', 'historico', 'evento', 'inutilizacao', 'idempotencia',
                           'webhook', 'entrega'] LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE %I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format($p$CREATE POLICY isolamento ON %I USING (
      integrador_id = nullif(current_setting('app.integrador', true), '')::uuid
      OR current_setting('app.sistema', true) = 'on')$p$, t);
  END LOOP;
END $$;

GRANT SELECT ON integrador TO conector_app;
GRANT SELECT, INSERT ON empresa, historico, evento, inutilizacao, idempotencia, fisco_simulado TO conector_app;
GRANT SELECT, INSERT, UPDATE ON serie, documento, webhook, entrega TO conector_app;
GRANT USAGE ON fisco_protocolo, fisco_nfse TO conector_app;
