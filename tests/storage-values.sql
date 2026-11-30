-- Synthetic rows only. Run after the proposed DDL in BEGIN ... ROLLBACK.
do $claims$ begin perform set_config('request.jwt.claim.sub',(select user_id::text from public.portal_admins order by user_id limit 1),true);end $claims$;
set local role authenticated;
do $test$
declare cid uuid; rid uuid; last_id uuid; doc_id uuid:=gen_random_uuid(); expected jsonb; before_source jsonb; last_source jsonb; document_hash text; validation_before jsonb; m public.portal_months%rowtype; result jsonb; snap jsonb; failed boolean; claim text;
begin
 claim:=current_setting('request.jwt.claim.sub');
 insert into public.portal_clients(name,billing_rules,minimum_logistics,vat_rate)
 values('Test correzione spazio '||gen_random_uuid(),'[{"label":"Spazio","basis":"billable_m3","mode":"unit","rate":10,"category":"logistics"},{"label":"Stock","basis":"stock_pieces","mode":"unit","rate":0.1,"category":"logistics"}]',0,22) returning id into cid;
 insert into public.portal_storage_days(client_id,observed_on,volume_m3,total_units,sku_count,source_name,date_source,items)
 values(cid,'2099-10-01',2,100,2,'inventario-test.csv','filename_epoch','[{"sku":"TEST-1","name":"Articolo prova","qty":100,"volume":0.02},{"sku":"TEST-2","name":"Articolo zero","qty":0,"volume":0.01}]') returning id into rid;
 insert into public.portal_storage_days(client_id,observed_on,volume_m3,total_units,sku_count,source_name,items)
 values(cid,'2099-10-31',3,200,2,'inventario-fine-mese.csv','[]') returning id into last_id;
 result:=public.portal_validate_section(cid,'2099-10-01','storage',null,null,true,false,false);assert result->>'preinvoice_error' is null;
 select * into m from public.portal_months where client_id=cid and month='2099-10-01';
 result:=public.portal_build_preinvoice(cid,'2099-10-01',true,false,m.validation_versions,m.invoice_lines);
 select * into m from public.portal_months where id=m.id;
 assert m.released and m.billable_m3=2.5 and m.stock_pieces=200;
 snap:=public.portal_invoice_snapshot(m.id,'TEST-EDIT-'||rid,'2099-10-31','2099-10-31','Bonifico','',true);
 insert into public.portal_invoice_documents(id,client_id,month_id,invoice_number,issue_date,due_date,snapshot,net_amount,vat_rate,vat_amount,total_amount,object_path)
 values(doc_id,cid,m.id,snap->>'invoice_number','2099-10-31','2099-10-31',snap,45,22,9.9,54.9,cid::text||'/'||doc_id::text||'.pdf');
 select md5(to_jsonb(d)::text) into document_hash from public.portal_invoice_documents d where id=doc_id;
 select to_jsonb(s) into expected from public.portal_storage_days s where id=rid;before_source:=expected-'volume_m3'-'total_units'-'sku_count'-'zero_volume_skus';
 result:=public.portal_edit_storage_values(rid,4.12345678,120,3,0,expected);
 assert result->>'volume_m3'='4.12345678' and result->>'total_units'='120' and result->>'sku_count'='3';
 assert before_source=(select to_jsonb(s)-'volume_m3'-'total_units'-'sku_count'-'zero_volume_skus' from public.portal_storage_days s where id=rid),'Raw items/date/client/source modified';
 assert not exists(select 1 from public.portal_section_validations where client_id=cid and month='2099-10-01' and section='storage'),'Storage validation not invalidated';
 assert (select not released from public.portal_months where id=m.id),'Confirmed month not reopened';
 assert (public.portal_section_snapshot(cid,'2099-10-01','storage')->>'billable_m3')::numeric=3.56172839,'Corrected average wrong';
 result:=public.portal_validate_section(cid,'2099-10-01','storage',null,null,true,false,false);assert result->>'preinvoice_error' is null;
 select * into m from public.portal_months where id=m.id;
 assert m.invoice_lines @> '[{"basis":"billable_m3","quantity":3.56,"amount":35.6}]','Source precision or invoiced rounding wrong';
 -- Retry with the old expected values after a successful save must be harmless.
 select to_jsonb(v) into validation_before from public.portal_section_validations v where client_id=cid and month='2099-10-01' and section='storage';
 result:=public.portal_edit_storage_values(rid,4.12345678,120,3,0,expected);
 assert validation_before=(select to_jsonb(v) from public.portal_section_validations v where client_id=cid and month='2099-10-01' and section='storage'),'Unchanged/retried save invalidated month';
 failed:=false;begin perform public.portal_edit_storage_values(rid,5,120,3,0,expected);exception when others then failed:=sqlerrm like 'Valori già modificati:%';end;assert failed,'Stale correction accepted';
 select to_jsonb(s) into last_source from public.portal_storage_days s where id=last_id;
 result:=public.portal_edit_storage_values(last_id,3,240,2,0,last_source);
 assert (select stock_pieces is null from public.portal_months where id=m.id),'End-of-month stock quantity not invalidated';
 result:=public.portal_validate_section(cid,'2099-10-01','storage',null,null,true,false,false);
 select * into m from public.portal_months where id=m.id;
 assert m.stock_pieces=240 and m.invoice_total=72.71,'Stock totals/VAT not rebuilt';
 assert document_hash=(select md5(to_jsonb(d)::text) from public.portal_invoice_documents d where id=doc_id),'Archived document changed';
 select to_jsonb(s) into expected from public.portal_storage_days s where id=rid;
 failed:=false;begin perform public.portal_edit_storage_values(rid,-1,120,3,0,expected);exception when others then failed:=sqlerrm like 'Inserisci un volume%';end;assert failed;
 failed:=false;begin perform public.portal_edit_storage_values(rid,1.000000001,120,3,0,expected);exception when others then failed:=sqlerrm like 'Inserisci un volume%';end;assert failed;
 failed:=false;begin perform public.portal_edit_storage_values(rid,1,120,1,2,expected);exception when others then failed:=sqlerrm like 'Pezzi e SKU%';end;assert failed;
 failed:=false;begin perform public.portal_edit_storage_values(rid,1,120,3,0,expected||'{"observed_on":"2099-10-02"}');exception when others then failed:=sqlerrm like 'Rilevazione modificata:%';end;assert failed,'Date identity changed';
 perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
 failed:=false;begin perform public.portal_edit_storage_values(rid,1,120,3,0,expected);exception when insufficient_privilege then failed:=true;end;assert failed,'Non-admin could edit totals';
 perform set_config('request.jwt.claim.sub',claim,true);
 assert not has_function_privilege('anon','public.portal_edit_storage_values(uuid,numeric,bigint,integer,integer,jsonb)','EXECUTE');
end $test$;
reset role;
select 'Correzione spazio: precisione, media, stock, invalidazione, prefattura, archivio immutato, retry, dati scaduti e permessi verificati' as esito;
