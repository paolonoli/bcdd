# WORK_REGISTER — registro di stato di lavori e decisioni

**Progetto**: Esempio
**Creato**: 2026-09-16
**Versione**: 1.0

## Conteggi

| Aperto | In corso | Chiuso | Superato | Totale |
|---|---|---|---|---|
| 4 | 0 | 464 | 18 | 486 |

I conteggi si ricalcolano a ogni modifica del registro, nello stesso turno in cui la riga cambia.

---

## 1. Il registro

| id | tipo | oggetto | stato | fonte autoritativa | prova di chiusura | aperto | ultimo riscontro |
|---|---|---|---|---|---|---|---|
| D-01 | decisione | Prima fase del progetto: adottata la proposta [A], con quattro ruoli di lavoro e la pubblicazione a un ruolo separato | Chiuso | scelta dell'operatore in sessione | registrata nel turno | 2026-09-16 | 2026-09-16 |
| D-02 | decisione | Nessuna configurazione globale: il progetto usa un file locale e lascia intatta quella dell'utente | Chiuso | scelta dell'operatore in sessione | registrata nel turno | 2026-09-16 | 2026-09-16 |
| D-27 | decisione | 2026-09-19, operatore: la domanda 28 si chiude con la scelta (a), il campo non osservato resta fuori dal controllo — 2026-09-23: **superata da D-61** | Superato | scelta dell'operatore in sessione | registrata nel turno | 2026-09-16 | 2026-09-16 |
| D-86 | decisione | 2026-10-02, operatore: l'obiettivo è riformulato come linguaggio per dichiarare le interfacce di unità logiche; superata dalle decisioni successive | Superato | scelta dell'operatore in sessione | registrata nel turno | 2026-09-16 | 2026-09-16 |
| D-412 | decisione | 2026-11-26, operatore («sì, approvo il piano»): il pacchetto è usabile da altri gruppi di lavoro; la pubblicazione attende il via dell'operatore | Aperto | scelta dell'operatore in sessione | registrata nel turno | 2026-09-16 | 2026-09-16 |
| D-420 | decisione | 2026-11-27, operatore («sì a entrambe, procedi»), sui rilievi di DESIGN_RIFERIMENTI 0.1 (BCDD/W-21): (RL-2) l'editor risolve `#ID` anche sul blocco che comincia con `**ID**`, così i documenti altrui non si toccano; (RL-1) i criteri dell'editor si rinumerano | Chiuso | richiesta dell'operatore in sessione | prove del turno | 2026-11-27 | 2026-11-27 |
| D-424 | decisione | 2026-11-29, operatore («proposta per l'editor: un menu delle decisioni del registro e una finestra per crearne una nuova»), su BCDD/W-25 (13): il modulo Approva di bcdd-editor offre (a) un menu a tendina con le decisioni del registro e (b) una finestra «Nuova decisione» con sei campi | Chiuso | richiesta dell'operatore in sessione | prove del turno | 2026-11-29 | 2026-11-29 |
| D-425 | decisione | 2026-11-29, operatore («tutto ok»), sulle scelte S16-S27 di DESIGN_RIFERIMENTI 0.4: approvate, con un file di rinvio al registro | Chiuso | richiesta dell'operatore in sessione | prove del turno | 2026-11-29 | 2026-11-29 |
| D-426 | decisione | 2026-11-29, operatore («tutto ok»), sulle scelte S28-S35 di DESIGN_RIFERIMENTI 0.5: approvate, percorso assoluto ammesso nel solo file di rinvio | Chiuso | richiesta dell'operatore in sessione | prove del turno | 2026-11-29 | 2026-11-29 |
| D-427 | decisione | 2026-11-29, operatore («ok»), sulle scelte S36-S40 di DESIGN_RIFERIMENTI 0.6: i percorsi di rete sono ammessi nel file di rinvio | Chiuso | richiesta dell'operatore in sessione | prove del turno | 2026-11-29 | 2026-11-29 |
