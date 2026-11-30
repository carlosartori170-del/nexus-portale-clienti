-- Edit only the daily totals. Raw imported items, file, client and date survive.
create function public.portal_edit_storage_values(p_id uuid,p_volume numeric,p_units bigint,p_skus integer,p_zero_skus integer,p_expected jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare target public.portal_storage_days%rowtype;
begin
 if not exists(select 1 from public.portal_admins where user_id=(select auth.uid())) then raise exception 'Accesso riservato a Nexus' using errcode='42501';end if;
 if p_volume is null or p_volume::text in ('NaN','Infinity','-Infinity') or p_volume<0 or p_volume>=10000000000 or p_volume<>round(p_volume,8) then
  raise exception 'Inserisci un volume non negativo con massimo 8 decimali';
 end if;
 if p_units is null or p_units<0 or p_units>9007199254740991 or p_skus is null or p_skus<0 or p_zero_skus is null or p_zero_skus<0 or p_zero_skus>p_skus then
  raise exception 'Pezzi e SKU devono essere interi non negativi; gli SKU con volume zero non possono superare gli SKU totali';
 end if;
 if p_expected is null or not(p_expected ?& array['client_id','observed_on','volume_m3','total_units','sku_count','zero_volume_skus','source_name','date_source','created_at']) then raise exception 'Conferma rilevazione non valida: riapri la modifica';end if;
 -- Same monthly lock as invoice validation/confirmation.
 perform pg_advisory_xact_lock(hashtextextended((p_expected->>'client_id')::uuid::text||date_trunc('month',(p_expected->>'observed_on')::date)::date::text,0));
 select * into target from public.portal_storage_days where id=p_id for update;
 if not found then raise exception 'Rilevazione non più disponibile: aggiorna la pagina';end if;
 if target.client_id is distinct from (p_expected->>'client_id')::uuid
   or target.observed_on is distinct from (p_expected->>'observed_on')::date
   or target.source_name is distinct from p_expected->>'source_name'
   or target.date_source is distinct from p_expected->>'date_source'
   or target.created_at is distinct from (p_expected->>'created_at')::timestamptz then
  raise exception 'Rilevazione modificata: aggiorna la pagina e riapri la correzione';
 end if;
 -- A lost response or an unchanged form must not reopen an already current month.
 if (target.volume_m3,target.total_units,target.sku_count,target.zero_volume_skus) is distinct from (p_volume,p_units,p_skus,p_zero_skus) then
  if target.volume_m3 is distinct from (p_expected->>'volume_m3')::numeric
    or target.total_units is distinct from (p_expected->>'total_units')::bigint
    or target.sku_count is distinct from (p_expected->>'sku_count')::integer
    or target.zero_volume_skus is distinct from (p_expected->>'zero_volume_skus')::integer then
   raise exception 'Valori già modificati: aggiorna la pagina e riapri la correzione';
  end if;
  update public.portal_storage_days set volume_m3=p_volume,total_units=p_units,sku_count=p_skus,zero_volume_skus=p_zero_skus
  where id=p_id returning * into target;
 end if;
 -- Existing triggers invalidate storage/stock quantities and reopen the month.
 return jsonb_build_object('id',target.id,'volume_m3',target.volume_m3,'total_units',target.total_units,'sku_count',target.sku_count,'zero_volume_skus',target.zero_volume_skus);
end $$;
revoke all on function public.portal_edit_storage_values(uuid,numeric,bigint,integer,integer,jsonb) from public,anon;
grant execute on function public.portal_edit_storage_values(uuid,numeric,bigint,integer,integer,jsonb) to authenticated;
