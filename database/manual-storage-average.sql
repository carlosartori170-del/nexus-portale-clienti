do $$ begin
 if md5(pg_get_functiondef('public.portal_section_snapshot(uuid,date,text,date,date)'::regprocedure)) <> 'd80ab77d81cee0f243298bdb71c86e10' then raise exception 'La funzione delle rilevazioni è cambiata'; end if;
end $$;

CREATE OR REPLACE FUNCTION public.portal_section_snapshot(p_client uuid, p_month date, p_section text, p_start date DEFAULT NULL::date, p_end date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare direct_data jsonb; direct_total numeric; direct_count integer; first_day date:=date_trunc('month',p_month)::date; last_day date:=(date_trunc('month',p_month)+interval '1 month - 1 day')::date; data jsonb; payload jsonb; n integer; missing integer; zero_count integer; stock bigint; stock_date date; average numeric; from_day date:=coalesce(p_start,date_trunc('month',p_month)::date); to_day date:=coalesce(p_end,(date_trunc('month',p_month)+interval '1 month - 1 day')::date);
begin
 if not exists(select 1 from public.portal_admins where user_id=(select auth.uid())) then raise exception 'Accesso riservato a Nexus' using errcode='42501';end if;
 if p_month is null or p_month<>first_day then raise exception 'Mese non valido';end if;
 if p_section='shipments' and exists(select 1 from public.portal_clients where id=p_client and billing_daily_shipments and billing_quantity_source='manual') then
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'date',shipped_on,'received',received_on,'supplier',supplier,'pieces',piece_count,'shipments',shipment_count,'notes',notes) order by id),'[]'),count(*),jsonb_build_object('billable_shipments',coalesce(sum(shipment_count),0),'daily_piece_count',coalesce(sum(piece_count),0)) into data,n,payload from public.portal_daily_dispatches where client_id=p_client and shipped_on between first_day and last_day;
 return payload||jsonb_build_object('source','daily','rows',n,'signature',md5(data::text));
 end if;
 if (select billing_quantity_source from public.portal_clients where id=p_client)='manual' and p_section<>'carriers' then
 select quantities into payload from public.portal_manual_billing_quantities where client_id=p_client and month=p_month and section=p_section;
 if payload is null then raise exception 'Inserisci e convalida le quantità mensili di questa sezione';end if;
 return payload||jsonb_build_object('source','manual','rows',1,'signature',md5(payload::text));
 end if;
 if p_section='storage' and not exists(select 1 from public.portal_storage_days where client_id=p_client and observed_on between first_day and last_day) then
 select quantities into payload from public.portal_manual_billing_quantities where client_id=p_client and month=p_month and section='storage';
 if payload->>'manual_storage'='true' then
 return payload||jsonb_build_object('source','manual','manual_storage',true,'rows',1,'partial',false,'zero_volume_skus',0,'signature',md5('manual_storage:'||payload::text));
 end if;
 end if;
 if p_section='shipments' then
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'code',code,'order',order_number,'date',shipped_on,'pieces',shipped_pieces,'label',label_created_on) order by id),'[]') into data from public.portal_shipments where client_id=p_client and (shipped_on between first_day and last_day or label_created_on between first_day and last_day);
 select count(*),count(*) filter(where shipped_pieces is null),jsonb_build_object('billable_shipments',count(distinct coalesce(nullif(trim(order_number),''),code)),'shipped_pieces',coalesce(sum(shipped_pieces),0)) into n,missing,payload from public.portal_shipments where client_id=p_client and shipped_on between first_day and last_day;
 payload:=payload||jsonb_build_object('created_shipments',(select count(*) from public.portal_shipments where client_id=p_client and label_created_on between first_day and last_day),'missing_pieces',missing,'missing_labels',(select count(*) from public.portal_shipments where client_id=p_client and shipped_on between first_day and last_day and label_created_on is null));
 elsif p_section='inbounds' then
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'date',received_on,'pieces',total_pieces,'code',code) order by id),'[]'),count(*),jsonb_build_object('received_pieces',coalesce(sum(total_pieces),0)) into data,n,payload from public.portal_inbounds where client_id=p_client and received_on between first_day and last_day;
 elsif p_section='returns' then
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'date',received_on,'status',status,'shipment',shipment_code) order by id),'[]'),count(*),jsonb_build_object('billable_returns',count(*) filter(where status='Chiuso'),'pending_returns',count(*) filter(where status<>'Chiuso')) into data,n,payload from public.portal_returns where client_id=p_client and received_on between first_day and last_day;
 elsif p_section='carriers' then
 select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'date',s.shipped_on,'charge',s.customer_charge,'supplier',(select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'invoice',c.invoice_number,'transport',c.transport,'fuel',c.fuel,'extras',c.extras) order by c.id),'[]') from public.portal_carrier_charges c where c.shipment_id=s.id)) order by s.id),'[]'),count(*),jsonb_build_object('carrier_total',coalesce(sum(s.customer_charge),0),'missing_charges',count(*) filter(where s.customer_charge is null),'unmatched_shipments',count(*) filter(where not exists(select 1 from public.portal_carrier_charges c where c.shipment_id=s.id))) into data,n,payload from public.portal_shipments s where s.client_id=p_client and s.shipped_on between first_day and last_day;
 elsif p_section='storage' then
 if from_day<first_day or to_day>last_day or from_day>to_day then raise exception 'Periodo spazio non valido';end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'date',observed_on,'volume',volume_m3,'units',total_units,'zero',zero_volume_skus) order by id),'[]'),count(*),round(avg(volume_m3),8),coalesce(sum(zero_volume_skus),0) into data,n,average,zero_count from public.portal_storage_days where client_id=p_client and observed_on between from_day and to_day;
 select total_units,observed_on into stock,stock_date from public.portal_storage_days where client_id=p_client and observed_on between from_day and to_day order by observed_on desc limit 1;
 payload:=jsonb_build_object('billable_m3',average,'stock_pieces',stock,'stock_date',stock_date,'period_start',from_day,'period_end',to_day,'days',n,'expected_days',to_day-from_day+1,'month_days',last_day-first_day+1,'partial',n<>last_day-first_day+1 or from_day<>first_day or to_day<>last_day,'zero_volume_skus',zero_count);
 else raise exception 'Sezione non valida';end if;
 if p_section='carriers' then
 select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'client',c.direct_client_id,'month',c.month,'invoice',c.invoice_number,'code',c.carrier_code,'transport',c.transport,'fuel',c.fuel,'extras',c.extras) order by c.id),'[]'),coalesce(sum(c.transport+c.fuel+c.extras),0),count(*)
 into direct_data,direct_total,direct_count from public.portal_carrier_charges c where c.direct_client_id=p_client and c.month=p_month and not c.nexus_owned;
 payload:=payload||jsonb_build_object('carrier_total',coalesce((payload->>'carrier_total')::numeric,0)+direct_total,'direct_carrier_total',direct_total,'direct_carrier_count',direct_count);
 if direct_count>0 then data:=data||direct_data;n:=n+direct_count;end if;
 if (select billing_quantity_source from public.portal_clients where id=p_client)='manual' then payload:=payload||jsonb_build_object('source','direct');end if;
 end if;
 return payload||jsonb_build_object('rows',n,'signature',md5(data::text));
end $function$;

create function public.portal_validate_storage_average(p_client uuid,p_month date,p_volume numeric)
returns jsonb language plpgsql set search_path='' as $$
declare req jsonb;
begin
 if not exists(select 1 from public.portal_admins where user_id=(select auth.uid())) then raise exception 'Accesso riservato a Nexus' using errcode='42501';end if;
 if p_month is null or not isfinite(p_month) or p_month<>date_trunc('month',p_month)::date then raise exception 'Mese non valido';end if;
 if p_volume is null or not (p_volume between 0 and 999999999) or p_volume<>round(p_volume,8) then raise exception 'Volume non valido';end if;
 perform pg_advisory_xact_lock(hashtextextended(p_client::text||p_month::text,0));
 if not public.portal_client_active_in_month(p_client,p_month) then raise exception 'Cliente non attivo nel mese';end if;
 req:=public.portal_billing_requirements(p_client,p_month);
 if req->>'source' is distinct from 'deagor' or not coalesce((req->'sections') ? 'storage' and (req->'fields') ? 'billable_m3' and not (req->'fields') ? 'stock_pieces',false) then raise exception 'Media manuale non prevista per questa configurazione';end if;
 if exists(select 1 from public.portal_months where client_id=p_client and month=p_month and released) then raise exception 'Mese già confermato in fatturazione';end if;
 if exists(select 1 from public.portal_storage_days where client_id=p_client and observed_on>=p_month and observed_on<p_month+interval '1 month') then raise exception 'Per questo mese sono presenti rilevazioni giornaliere';end if;
 insert into public.portal_manual_billing_quantities(client_id,month,section,quantities) values(p_client,p_month,'storage',jsonb_build_object('billable_m3',p_volume,'manual_storage',true))
 on conflict(client_id,month,section) do update set quantities=excluded.quantities,updated_at=now(),updated_by=(select auth.uid());
 return public.portal_validate_section(p_client,p_month,'storage',null,null,true,true,true);
end $$;
revoke all on function public.portal_validate_storage_average(uuid,date,numeric) from public,anon;
grant execute on function public.portal_validate_storage_average(uuid,date,numeric) to authenticated;
