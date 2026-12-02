create schema if not exists private;
create table private.web_lead_config(
 id boolean primary key default true check(id),
 webhook_key text not null default encode(extensions.gen_random_bytes(48),'hex') check(length(webhook_key)>=64),
 zapier_forward_url text,
 updated_at timestamptz not null default now()
);
alter table private.web_lead_config enable row level security;
revoke all on private.web_lead_config from public,anon,authenticated;
grant usage on schema private to service_role;
grant select on private.web_lead_config to service_role;
insert into private.web_lead_config(id) values(true);
-- The schema stays unexposed. Only the server credential can call this accessor.
create function public.web_lead_intake_config() returns jsonb language sql security definer set search_path='' as $$
 select jsonb_build_object('key',webhook_key,'forward_url',zapier_forward_url) from private.web_lead_config where id=true
$$;
revoke all on function public.web_lead_intake_config() from public,anon,authenticated;
grant execute on function public.web_lead_intake_config() to service_role;

create table public.web_leads(
 id uuid primary key default gen_random_uuid(), ricevuto_il timestamptz not null default now(),
 origine text not null default 'manuale' check(origine in ('landing','sito_ecommerce','sito_outsourcing','sito_en','manuale')),
 form_name text, nome text, azienda text, email text, telefono text, telefono_originale text,
 sito_web text, settore text, citta text, volume text, articoli text, dimensione_prodotti text,
 b2b text, piattaforme text, attivita_richieste text, inizio_previsto text, messaggio text,
 utm_source text,utm_medium text,utm_campaign text,utm_content text,utm_term text,gclid text,fbclid text,referrer text,landing_page text,pagina_invio text,
 canale text not null default 'Diretto / sconosciuto',
 stato text not null default 'nuovo' check(stato in ('nuovo','contattato','qualificato','preventivo_inviato','cliente','perso','non_idoneo','spam','errore_import')),
 motivo_perso text check(motivo_perso in ('prezzo','volumi_troppo_bassi','servizio_non_adatto','nessuna_risposta','ha_scelto_altro','altro')),
 valore_stimato_mensile numeric(14,2) check(valore_stimato_mensile>=0 and valore_stimato_mensile<>'NaN'::numeric),
 assegnato_a text not null default 'Commerciale',prossimo_followup date,note text not null default '',
 duplicato_di uuid references public.web_leads(id) on delete set null check(duplicato_di<>id),
 crm_lead_id uuid references public.crm_leads(id),zapier_esito text,errore_importazione text,
 payload jsonb not null default '{}',created_at timestamptz not null default now(),updated_at timestamptz not null default now(),updated_by uuid references auth.users(id),
 check(stato<>'perso' or motivo_perso is not null)
);
create table public.web_lead_attivita(
 id uuid primary key default gen_random_uuid(),lead_id uuid not null references public.web_leads(id) on delete cascade,
 tipo text not null check(tipo in ('ricezione','cambio_stato','nota','telefonata','email','whatsapp','appuntamento','preventivo')),
 descrizione text,stato_da text,stato_a text,created_at timestamptz not null default now(),created_by uuid references auth.users(id)
);
create index web_leads_stato_idx on public.web_leads(stato);
create index web_leads_canale_idx on public.web_leads(canale);
create index web_leads_origine_idx on public.web_leads(origine);
create index web_leads_ricevuto_idx on public.web_leads(ricevuto_il desc,id);
create index web_leads_email_idx on public.web_leads(email,ricevuto_il);
create index web_leads_telefono_idx on public.web_leads(telefono,ricevuto_il);
create index web_leads_duplicato_idx on public.web_leads(duplicato_di);
create index web_lead_attivita_lead_idx on public.web_lead_attivita(lead_id,created_at desc);
alter table public.web_leads enable row level security;
alter table public.web_lead_attivita enable row level security;
revoke all on public.web_leads,public.web_lead_attivita from public,anon;
grant select,insert,update,delete on public.web_leads to authenticated;
grant select,insert on public.web_lead_attivita to authenticated;
grant all on public.web_leads,public.web_lead_attivita to service_role;
create policy web_leads_admin on public.web_leads for all to authenticated using((select public.crm_is_admin())) with check((select public.crm_is_admin()));
create policy web_lead_attivita_read on public.web_lead_attivita for select to authenticated using((select public.crm_is_admin()));
create policy web_lead_attivita_insert on public.web_lead_attivita for insert to authenticated with check((select public.crm_is_admin()) and created_by=(select auth.uid()));

create function public.web_lead_before_write() returns trigger language plpgsql security invoker set search_path='' as $$
declare lock_key text;
begin
 if TG_OP='INSERT' then
  new.email:=lower(trim(coalesce(new.email,'')));new.telefono:=trim(coalesce(new.telefono,''));
  -- Lock both contact keys in stable order, serializing simultaneous duplicate submissions.
  for lock_key in select x from unnest(array[case when new.email<>'' then 'web-email:'||new.email end,case when new.telefono<>'' then 'web-phone:'||new.telefono end]) x where x is not null order by x loop
   perform pg_advisory_xact_lock(hashtextextended(lock_key,0));
  end loop;
  if new.stato not in ('spam','errore_import') then
   select id into new.duplicato_di from public.web_leads
   where ricevuto_il>=new.ricevuto_il-interval '30 days' and stato not in ('spam','errore_import')
    and ((new.email<>'' and email=new.email) or (new.telefono<>'' and telefono=new.telefono))
   order by ricevuto_il,id limit 1;
  end if;
  new.updated_by:=auth.uid();
 elsif (to_jsonb(new)-'zapier_esito') is distinct from (to_jsonb(old)-'zapier_esito') then
  new.updated_at:=clock_timestamp();new.updated_by:=auth.uid();
 end if;
 return new;
end $$;
create trigger web_lead_before_write before insert or update on public.web_leads for each row execute function public.web_lead_before_write();
revoke all on function public.web_lead_before_write() from public,anon,authenticated;
create function public.web_lead_log_event() returns trigger language plpgsql security invoker set search_path='' as $$
begin
 if TG_OP='INSERT' then
  insert into public.web_lead_attivita(lead_id,tipo,descrizione,stato_a,created_by) values(new.id,'ricezione','Richiesta ricevuta da '||new.origine,new.stato,auth.uid());
 elsif new.stato is distinct from old.stato then
  insert into public.web_lead_attivita(lead_id,tipo,descrizione,stato_da,stato_a,created_by) values(new.id,'cambio_stato','da '||old.stato||' a '||new.stato,old.stato,new.stato,auth.uid());
 end if;
 return null;
end $$;
create trigger web_lead_log_event after insert or update on public.web_leads for each row execute function public.web_lead_log_event();
revoke all on function public.web_lead_log_event() from public,anon,authenticated;

-- Explicit, version-checked transfer. No CRM table/trigger/policy is changed.
create function public.web_lead_to_crm(p_id uuid,p_version timestamptz,p_slug text,p_azienda text,p_settore text,p_expected_crm jsonb)
returns uuid language plpgsql security invoker set search_path='' as $$
declare w public.web_leads%rowtype;c public.crm_leads%rowtype;summary text;existing boolean;
begin
 if not public.crm_is_admin() then raise exception 'Accesso riservato a Nexus' using errcode='42501';end if;
 select * into w from public.web_leads where id=p_id for update;
 if not found or w.updated_at is distinct from p_version then raise exception 'Richiesta modificata: riapri la scheda';end if;
 if w.crm_lead_id is not null then return w.crm_lead_id;end if;
 if length(trim(coalesce(p_slug,''))) not between 1 and 200 or length(trim(coalesce(p_azienda,''))) not between 1 and 500 then raise exception 'Inserisci azienda e slug validi';end if;
 perform pg_advisory_xact_lock(hashtextextended('web-crm:'||p_slug,0));
 select * into c from public.crm_leads where slug=p_slug for update;existing:=found;
 if (case when existing then to_jsonb(c) end) is distinct from p_expected_crm then raise exception 'Lead commerciale modificato: aggiorna l’anteprima';end if;
 summary:='Richiesta sito del '||to_char(w.ricevuto_il at time zone 'Europe/Rome','DD/MM/YYYY HH24:MI')||E'\n'||concat_ws(E'\n','Canale: '||w.canale,'Origine: '||w.origine,'Volume: '||w.volume,'Articoli: '||w.articoli,'Telefono: '||w.telefono,'Email: '||w.email,w.messaggio);
 if existing then
  update public.crm_leads set azienda=trim(p_azienda),referente=coalesce(nullif(w.nome,''),referente),sito=coalesce(nullif(w.sito_web,''),sito),citta=coalesce(nullif(w.citta,''),citta),
   settore=p_settore,note=concat_ws(E'\n\n',nullif(note,''),summary),updated_by=auth.uid() where id=c.id returning * into c;
 else
  insert into public.crm_leads(slug,azienda,settore,sito,citta,referente,contatto_pubblico,fonte,note,updated_by)
  values(p_slug,trim(p_azienda),p_settore,w.sito_web,w.citta,w.nome,concat_ws(' · ',nullif(w.email,''),nullif(w.telefono,'')),'Richieste dal sito',summary,auth.uid()) returning * into c;
 end if;
 insert into public.crm_attivita(lead_id,tipo,descrizione,created_by) values(c.id,'nota','Collegata richiesta dal sito '||w.id::text,auth.uid());
 insert into public.web_lead_attivita(lead_id,tipo,descrizione,created_by) values(w.id,'nota','Collegata al CRM commerciale: '||p_azienda,auth.uid());
 update public.web_leads set crm_lead_id=c.id where id=w.id;
 return c.id;
end $$;
revoke all on function public.web_lead_to_crm(uuid,timestamptz,text,text,text,jsonb) from public,anon;
grant execute on function public.web_lead_to_crm(uuid,timestamptz,text,text,text,jsonb) to authenticated;
