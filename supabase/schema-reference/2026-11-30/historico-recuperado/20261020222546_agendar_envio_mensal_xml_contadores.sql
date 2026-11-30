select cron.schedule('florest-xml-contador-mensal','0 12 1-3 * *',$cron$
SELECT net.http_post(
 url := 'https://etulhyboogqhyyevpnlo.supabase.co/functions/v1/fiscal-xml-contador-automatico',
 headers := jsonb_build_object('Content-Type','application/json','x-florest-cron-secret',(SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name='fiscal_ctg_cron_secret' LIMIT 1)),
 body := '{"acao":"enviar_mensal"}'::jsonb,
 timeout_milliseconds := 30000
);
$cron$);
update public.fiscal_contadores set envio_automatico=true where email is not null and btrim(email)<>'';
