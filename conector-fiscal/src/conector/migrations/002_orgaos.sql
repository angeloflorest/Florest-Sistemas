-- Conexão real com os órgãos: certificado cifrado, CT-e, MDF-e e fila de eventos.
CREATE TABLE instalacao (unica boolean PRIMARY KEY DEFAULT true CHECK (unica), ambiente text NOT NULL);
GRANT SELECT, INSERT ON instalacao TO conector_app;

ALTER TABLE empresa ALTER COLUMN certificado_teste DROP NOT NULL;
ALTER TABLE empresa
  ADD COLUMN certificado_cifrado bytea,
  ADD COLUMN certificado_validade timestamptz,
  ADD COLUMN certificado_titular text,
  ADD COLUMN producao_liberada_por text,
  ADD COLUMN producao_liberada_em timestamptz;
-- Nem ao inserir a API pode marcar uma empresa como liberada.
REVOKE INSERT ON empresa FROM conector_app;
GRANT INSERT (integrador_id, cnpj, dados, certificado_teste) ON empresa TO conector_app;
ALTER TABLE webhook ADD COLUMN pausa_ate timestamptz NOT NULL DEFAULT now();
-- A liberação de produção não está entre as colunas que a API pode alterar.
GRANT UPDATE (certificado_cifrado, certificado_validade, certificado_titular) ON empresa TO conector_app;

ALTER TABLE serie DROP CONSTRAINT serie_tipo_check;
ALTER TABLE serie ADD CONSTRAINT serie_tipo_check CHECK (tipo IN ('NFE', 'NFCE', 'NFSE', 'CTE', 'MDFE'));
ALTER TABLE documento DROP CONSTRAINT documento_tipo_check;
ALTER TABLE documento ADD CONSTRAINT documento_tipo_check CHECK (tipo IN ('NFE', 'NFCE', 'NFSE', 'CTE', 'MDFE'));
ALTER TABLE documento DROP CONSTRAINT documento_status_check;
ALTER TABLE documento ADD CONSTRAINT documento_status_check
  CHECK (status IN ('PROCESSANDO', 'AUTORIZADO', 'REJEITADO', 'CANCELADO', 'ENCERRADO'));
ALTER TABLE documento DROP CONSTRAINT documento_check;
ALTER TABLE documento ADD CONSTRAINT documento_decidido CHECK (status IN ('PROCESSANDO', 'REJEITADO') OR
  (chave IS NOT NULL AND protocolo IS NOT NULL AND numero IS NOT NULL AND xml_autorizado IS NOT NULL));
ALTER TABLE documento ADD COLUMN pendencia text;

CREATE OR REPLACE FUNCTION documento_transicao() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.status <> OLD.status AND (OLD.status, NEW.status) NOT IN
     (('PROCESSANDO', 'AUTORIZADO'), ('PROCESSANDO', 'REJEITADO'), ('AUTORIZADO', 'CANCELADO'),
      ('AUTORIZADO', 'ENCERRADO')) THEN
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

-- Eventos e inutilizações também passam a ser gravados antes da rede.
ALTER TABLE evento DROP CONSTRAINT evento_tipo_check, DROP CONSTRAINT evento_status_check;
ALTER TABLE evento
  ADD CONSTRAINT evento_tipo_check CHECK (tipo IN ('CANCELAMENTO', 'CARTA_CORRECAO', 'ENCERRAMENTO', 'CONDUTOR')),
  ADD CONSTRAINT evento_status_check CHECK (status IN ('PROCESSANDO', 'REGISTRADO', 'REJEITADO')),
  ALTER COLUMN retorno_codigo DROP NOT NULL,
  ALTER COLUMN retorno_motivo DROP NOT NULL,
  ADD COLUMN tentativas int NOT NULL DEFAULT 0,
  ADD COLUMN trava_ate timestamptz,
  ADD COLUMN proxima_em timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN pendencia text;
DROP INDEX evento_sequencia;
CREATE UNIQUE INDEX evento_sequencia ON evento (documento_id, tipo, sequencia) WHERE status <> 'REJEITADO';
-- Um evento por vez: o resultado de um pode impedir o seguinte.
CREATE UNIQUE INDEX evento_em_andamento ON evento (documento_id) WHERE status = 'PROCESSANDO';
CREATE INDEX evento_fila ON evento (proxima_em) WHERE status = 'PROCESSANDO';

ALTER TABLE inutilizacao
  ALTER COLUMN retorno_codigo DROP NOT NULL,
  ALTER COLUMN retorno_motivo DROP NOT NULL,
  ADD CONSTRAINT inutilizacao_status_check CHECK (status IN ('PROCESSANDO', 'REGISTRADO', 'REJEITADO')),
  ADD COLUMN tentativas int NOT NULL DEFAULT 0,
  ADD COLUMN trava_ate timestamptz,
  ADD COLUMN proxima_em timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN pendencia text;
CREATE INDEX inutilizacao_fila ON inutilizacao (proxima_em) WHERE status = 'PROCESSANDO';
GRANT UPDATE ON evento, inutilizacao TO conector_app;
