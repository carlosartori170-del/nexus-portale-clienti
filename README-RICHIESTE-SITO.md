# Richieste dal sito

Sezione interna separata dal CRM commerciale. Si apre dal menu sotto **CRM** oppure con `#/richieste-sito`. Stesse credenziali e stesso controllo amministratore Nexus (`crm_is_admin`); nessun nuovo utente.

## Collegamento Elementor

Per ciascuno dei quattro moduli, mantenere il nome previsto (`form LP`, `Richiesta e-commerce`, `Richiesta outsourcing`, `Request EN e-commerce`), abilitare l'azione Webhook con dati avanzati e sostituire l'indirizzo con quello completo comunicato privatamente al proprietario. Non salvare la chiave nel repository o nel frontend. L'endpoint accetta solo POST, autentica la query `key`, limita il corpo a 64 KiB e risponde 200 dopo il salvataggio.

L'inoltro sostituisce il precedente collegamento diretto a Zapier: `EdgeRuntime.waitUntil()` completa in background l'invio del corpo originale, con il Content-Type originale. Timeout 10 secondi, nessun redirect e nessun tentativo automatico aggiuntivo; l'esito resta in `zapier_esito`. Gli errori di inoltro non impediscono la ricezione. Lo spam viene conservato senza inoltro. I payload non riconosciuti vengono conservati come `errore_import`, visibili dal filtro Stato.

## Configurazione server

Migrazione aggiuntiva `database/web-leads.sql`: `web_leads`, `web_lead_attivita`, `private.web_lead_config`, indici, trigger e policy amministratore. Il CRM esistente non viene alterato. La chiave viene generata da PostgreSQL con 48 byte casuali (96 caratteri hex).

Lo schema `private` non viene esposto all'API; la tabella di configurazione ha RLS senza policy per anon/authenticated e nessun grant per questi ruoli. L'accessor `web_lead_intake_config()` è eseguibile esclusivamente da service_role: serve alla funzione per leggere la tabella senza esporre lo schema. La service role è quella fornita dal runtime Supabase, mai inviata al frontend. Non occorre aggiungere secrets dalla console. L'URL Zapier richiesto è già impostato nella configurazione privata dopo i test.

Distribuzione Edge: nome `web-lead-intake`, entrypoint `supabase/functions/web-lead-intake/index.ts`, `verify_jwt=false`; l'autenticazione è gestita dal codice con confronto SHA-256 a tempo costante. Nessuna modifica alle altre funzioni.

## Uso

- Filtri per periodo, origine, canale, campagna, stato e contatto; spam ed errori nascosti inizialmente. Aggiornamento ogni 60 secondi e badge nuove richieste.
- Duplicati email/telefono degli ultimi 30 giorni conservati e raggruppati. Nessuna eliminazione automatica; spam ed errori non diventano riferimento per richieste reali.
- Scheda con provenienza, attività manuali, note, valore, assegnatario e follow-up. Per lo stato Perso serve il motivo.
- Sposta nel CRM solo dopo anteprima e conferma esplicita: aggiunge il riepilogo alle note esistenti, preserva stato e messaggio LinkedIn. Il controllo versione blocca modifiche concorrenti.
- Report su richieste ricevute nel periodo, esclusi duplicati/spam/errori. Il percorso commerciale usa lo storico; clienti e persi indicano lo stato corrente.
- Export generale con filtri attivi, tutte le colonne tranne payload e protezione formule CSV. Export Google Ads: solo qualificati/clienti con gclid, data effettiva del cambio stato in Europe/Rome (anche ora legale); una riga senza tale attività non viene inventata.
- I collegamenti telefonici/WhatsApp/email sono azioni manuali del commerciale. Nessun invio automatico di messaggi e nessuno scraping.

## Verifiche

`npm test` e `npm run build`. Test opzionale Playwright `node tests/web-leads-browser.cjs`, con `WEB_CHROME` se il browser non è nella posizione predefinita. Il test usa esclusivamente HTTP simulato e dati sintetici. Nessuna dipendenza runtime aggiunta.

`tests/web-leads-database.sql` è stato eseguito dentro BEGIN/ROLLBACK: duplicati, ricezione e cambio stato nello storico, motivo perso obbligatorio, trasferimento CRM con conservazione stato/note/messaggio, isolamento non amministratore e segreto inaccessibile. Non lascia dati.

Test curl sul servizio pubblicato: quattro moduli, spam, duplicato, assenza/errore chiave (401), accesso anon SELECT/INSERT su entrambe le tabelle negato (401). Cinque inoltri al ricevitore temporaneo hanno restituito HTTP 200: corpo e Content-Type confrontati identici, spam non inoltrato. Le sei righe sintetiche e relative attività sono state eliminate. Nessun test inviato allo Zapier di produzione.

Il frontend rimane sul branch `feature/richieste-sito` fino all'approvazione del merge; database e ricevitore sono già distribuiti.
