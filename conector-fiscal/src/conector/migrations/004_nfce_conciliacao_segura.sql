-- Não altera documentos existentes nem a numeração. Migração aditiva.
ALTER TABLE documento ADD COLUMN revisao_necessaria boolean NOT NULL DEFAULT false;
CREATE INDEX documento_revisao ON documento (integrador_id, empresa_id)
  WHERE status = 'PROCESSANDO' AND revisao_necessaria;

-- NOT VALID preserva registros históricos e valida toda nova gravação.
ALTER TABLE documento ADD CONSTRAINT nfce_autorizacao_completa CHECK (
  tipo <> 'NFCE' OR status NOT IN ('AUTORIZADO', 'CANCELADO') OR
  (chave ~ '^[0-9A-Z]{44}$' AND substring(chave FROM 21 FOR 2) = '65'
   AND protocolo ~ '^([0-9]{15}|[0-9]{17})$'
   AND retorno_codigo IS NOT NULL AND retorno_codigo IN ('100', '150')
   AND numero > 0 AND length(trim(xml_autorizado)) > 0)
) NOT VALID;
