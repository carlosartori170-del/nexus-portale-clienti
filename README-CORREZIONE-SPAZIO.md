# Correzione dei valori delle rilevazioni giornaliere

In Spazio occupato → Rilevazioni giornaliere l'amministratore trova **Modifica valori** accanto a Dettaglio e Modifica data.

Il modulo corregge il totale del giorno: volume m³ (fino a otto decimali), pezzi e numero di SKU. Nei controlli SKU avanzati si può correggere anche il conteggio degli SKU con volume zero. Accetta la virgola italiana per il volume e impedisce quantità negative, frazionarie per pezzi/SKU, precisione eccessiva o SKU a volume zero superiori al totale.

Le correzioni interessano i totali della rilevazione; data, cliente, file e articoli importati rimangono invariati. In Dettaglio si vedono sia i totali correnti sia una segnalazione se differiscono dai totali ricavati dagli articoli originali. La tabella e il CSV usano i totali correnti.

## Fatturazione

La media visualizzata si aggiorna al caricamento dei dati dopo il salvataggio. I trigger esistenti rimuovono la convalida Spazio occupato e riportano il mese in bozza. Se cambia lo stock dell'ultimo giorno, si invalida anche quella quantità. Occorre riconvalidare la sezione e aggiornare la prefattura prima della nuova conferma finale. I PDF archiviati non vengono riscritti.

Un modulo salvato senza cambiamenti o ritentato dopo una risposta persa non riapre inutilmente il mese.

## Attivazione e controlli

Applicare `database/storage-values-edit.sql` prima di pubblicare il frontend. Aggiunge solo una RPC SECURITY INVOKER con search_path vuoto, verifica amministratore, lock mensile e confronto dei valori attesi. Nessuna nuova colonna, tabella, policy o modifica ai record esistenti nella migrazione. Nessuna chiave segreta nel frontend.

Il confronto riguarda identità della rilevazione e totali mostrati all'apertura del modulo. Il dettaglio articoli non viene inviato nuovamente né sovrascritto; anche un nuovo import con gli stessi totali conserva i propri articoli.

Verifiche: `npm test`, `npm run build`; DDL proposta e `tests/storage-values.sql` in una transazione con ROLLBACK. Fixture sintetiche verificano precisione a otto decimali, nuova media, quantità fatturata arrotondata, aggiornamento stock di fine mese, invalidazione, prefattura/IVA, documento archiviato invariato, retry, dati scaduti e permessi. Nessuna rilevazione o documento reale viene modificato durante i test.
