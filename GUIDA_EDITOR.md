# Guida di bcdd-editor

<!-- SPDX-License-Identifier: CC-BY-4.0 -->

`bcdd-editor` è la finestra per scrivere file BCDD senza comporre a mano le righe della grammatica: le entità e i
connettori si costruiscono sul Banco (sezione 2), le righe si compongono con moduli, e ogni scrittura avviene tramite
`bcdd`, che controlla il file subito dopo. Questa guida descrive l'uso della finestra; il linguaggio è nel manuale.

L'esempio delle schermate è la luce delle scale del capitolo 13 del manuale: le entità `LuceScale`, `Pulsante` e `Lampada` e i
connettori `Pressione`, `Luce`, `Comando` e `Alimentazione`, uno per file, nella stessa cartella. Accanto ai file
`.csc` stanno un documento di requisiti (`IMPIANTO.md`) e un registro delle decisioni (`WORK_REGISTER.md`), usati nelle
sezioni sui riferimenti e sull'approvazione.

*Copyright 2026 Noli Paolo. Documento distribuito con licenza Creative Commons Attribuzione 4.0 Internazionale ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/deed.it)).*

---

## 1. Avvio e cartelle

L'installazione è descritta nella pagina «Scaricare» del sito. `bcdd-editor` cerca `bcdd` nella stessa cartella
dell'editor: i due eseguibili vanno tenuti insieme.

Una cartella di lavoro contiene un file `.csc` per ogni entità e per ogni connettore. L'editor si avvia in uno di
questi modi:

```
bcdd-editor
bcdd-editor --dir CARTELLA
bcdd-editor --dir CARTELLA --dir ALTRA LuceScale
bcdd-editor --lang it --dir CARTELLA
```

- Senza `--dir` si apre la finestra di scelta del sistema, «Scegli una o più cartelle con i file CSC», che parte
  dall'ultima cartella usata e ammette la scelta multipla. Su Linux il percorso si scrive a mano con Ctrl+L; su
  Windows si possono scrivere anche percorsi di rete nella barra dell'indirizzo. «Annulla» chiude il programma senza
  messaggi.
- `--dir` si ripete per aprire più cartelle insieme; la stessa cartella due volte è un errore d'uso.
- L'eventuale nome di un'entità in fondo al comando apre quell'entità; senza nome il Banco mostra le entità della
  cartella.
- `--lang it` o `--lang en` sceglie la lingua (sezione 10).

Dopo la scelta delle cartelle, mentre i file si caricano, compare la schermata di avvio: il logo, il nome e la versione
del programma, una barra di avanzamento con il numero dei file caricati (per esempio «12 di 30 file»), il copyright e
le licenze. La schermata sparisce quando la finestra mostra le entità.

L'insieme delle cartelle aperte si gestisce con il bottone «Cartelle», in alto nella zona Entità (sezione 2). Il
riquadro che si apre elenca i file `.csc` di ogni cartella; la cartella evidenziata è quella in cui nascono i file nuovi, e si cambia con un
clic sulla cartella o su uno dei suoi file. «Aggiungi cartella…» riapre la finestra di scelta; «Togli cartella» toglie
dall'elenco la cartella evidenziata, senza toccarne i file. Deve restare almeno una cartella. L'editor ricorda
l'insieme e lo propone all'avvio successivo.

L'editor ricorda l'insieme per cartella principale, cioè la prima dell'elenco, e lo salva nel proprio file di
configurazione, mai nella cartella del progetto. Riaprendo quella cartella, con o senza `--dir`, anche dopo aver aperto altri
progetti, si ritrova lo stesso insieme, con le aggiunte e le esclusioni fatte. Se si indicano più `--dir`, l'insieme è
quello scritto e si ricorda per la prima cartella. La prima volta che si apre una cartella principale, l'editor aggiunge
le sue sottocartelle che contengono almeno un file `.csc` (fino a quattro livelli, escluse quelle nascoste) e lo dice in
una breve nota. «Aggiungi le sottocartelle» ripete la ricerca e aggiunge quelle nuove, utile se altre sottocartelle sono
state create nel frattempo.

**Copia per una nuova progettazione.** Il bottone «Copia per una nuova progettazione…», sotto «Aggiungi cartella…» e «Aggiungi
le sottocartelle», copia le cartelle aperte in una cartella nuova, per rivedere una progettazione senza toccare quella
approvata. Il modulo chiede «Dove» (la cartella in cui nasce la copia; proposta: quella che contiene la cartella principale;
«Scegli…» apre la finestra di scelta), il nome della cartella (proposta: il nome della principale, `-` e la data di oggi),
«Perché la copia» (una frase di una riga, al più 200 caratteri) e, se c'è un registro delle decisioni, «Chi decide».
L'anteprima dice quanti file si copiano e quante righe approvate tornano da approvare.

Nella copia ogni riga approvata (intestazioni e promesse di ogni tipo di blocco) torna `STATUS HYPOTHESIS`. Sopra
l'intestazione del blocco, un commento dice da quale file e versione viene la copia, con quale decisione e perché, e con
quali decisioni le righe erano approvate. I numeri di `VERSION` non cambiano e il resto dei file resta uguale, byte per byte.

Si copiano solo i file `.csc` delle cartelle aperte e le loro note `NOME.csc.notes.json`. Non si copiano `.prima`, `.giro`,
`.dialogo`, i documenti e le sottocartelle non aperte; i file che `bcdd` non legge sono elencati nel messaggio finale. La
cartella principale diventa la destinazione; una cartella aperta sotto di lei va allo stesso percorso sotto la destinazione;
una fuori dalla principale diventa una sottocartella col suo nome. La copia non può stare dentro una cartella aperta e il nome
non può esistere già.

Il registro delle decisioni è uno solo, quello d'origine: nella copia un file `WORK_REGISTER.md` di rinvio lo indica, e in
fondo al registro d'origine l'editor aggiunge la riga di decisione della copia, senza cambiare nessun'altra riga. Senza
registro, niente riga e niente rinvio.

La copia è tutto o niente. L'editor scrive in una cartella di lavoro `.NOME.bcdd-copia` e, a fine lavoro, la rinomina; se
qualcosa non riesce, la toglie e niente resta nella destinazione. La riga di decisione, se già scritta, resta nel registro e
il messaggio lo dice.

Alla fine «Apri la copia» sostituisce le cartelle aperte con quelle copiate (la destinazione come principale), mentre «Resta
qui» lascia l'insieme com'era; l'originale resta sul disco e si riapre con il riquadro Cartelle o con `--dir`. Il comando è
spento con una modifica non salvata, con Completa aperto e con una rinomina interrotta. La copia non si annulla con «Torna
indietro di un'azione»: una copia non voluta si cancella a mano.

Se due cartelle contengono un file con lo stesso nome, si usa quello della cartella che viene prima nell'elenco, come
fa `bcdd` quando cerca i file citati; l'altro non si apre e una barra di avviso lo segnala. Un file nuovo non può avere un nome
già usato in una delle cartelle.

![Il riquadro Cartelle aperto sopra l'albero delle entità, che resta coperto: la nota sulla cartella unica, la cartella d'esempio con il suo percorso, l'elenco dei suoi file .csc e i bottoni «Aggiungi cartella…» e «Togli cartella»](immagini/editor-01-cartelle-it.png)

## 2. La finestra

La finestra ha una barra in alto e quattro zone.

- **Barra in alto**: il nome del programma («Editor BCDD»), il percorso dell'entità scelta (cartella, entità ed
  eventuali parti; un clic su un elemento che non sia l'ultimo riporta lì), il bottone «Ricarica», le due viste del Banco
  («Vista da fuori» e «Vista da dentro»), la scelta della lingua («English», «Italiano») e l'interruttore del tema.
- **Entità** (a sinistra): l'albero delle entità. In cima compaiono, in ordine alfabetico, le entità che non sono
  parte di un'altra. Sotto un'entità composta compaiono le sue parti. Il **nome della parte** è il nome con cui una parte
  compare nell'entità che la contiene, per esempio `pulsante` nella riga `pulsante : Pulsante`; nell'albero una parte
  si mostra come «nome della parte — Entità», per esempio «piano1 — Pulsante» per la riga `piano1 : Pulsante`. Se i due nomi
  differiscono solo per le maiuscole, compare solo il nome dell'entità, come per `Pulsante` e `Lampada` nell'esempio.
  Il campo di ricerca («Cerca un'entità o una parte») filtra per nome di entità o di parte. Il colore dell'indicatore accanto al nome mostra lo stato
  di chiusura (sezione 3). Il bottone «‹ Entità» nasconde l'albero e «› Entità» lo riapre. Il bottone «+ Profilo»
  crea il file di un profilo di estensioni (capitolo 27).
- **Banco** (al centro): il disegno dell'entità scelta e i bottoni che la costruiscono (sezione 3).
- **Scheda** (a destra): il testo del file dell'entità o del connettore scelto, con i bottoni che lo scrivono
  (sezione 4). Le righe da approvare sono gialle, le righe approvate verdi, gli errori rossi; la legenda è in fondo
  alla Scheda.
- **Stato** (in basso): lo stato di chiusura dell'entità scelta, i problemi trovati da `bcdd check` e l'ora
  dell'ultima lettura.

I divisori fra le zone si trascinano per cambiarne la larghezza. Un clic su una scatola o su un connettore del Banco
apre la sua Scheda.

L'editor rilegge i file `.csc` quando la finestra torna attiva, se sono cambiati sul disco. «Ricarica» rilegge sempre le
cartelle e rifà il controllo; con una modifica non salvata chiede conferma («Ricarica e perdi la modifica» oppure
«Annulla e tieni la modifica»).

![La finestra con l'entità LuceScale nella vista da dentro: l'albero delle entità a sinistra, il Banco con le due parti al centro, la Scheda con il testo di LuceScale a destra, lo stato «Chiusa» in basso](immagini/editor-02-finestra-it.png)

## 3. Entità e connettori sul Banco

Il Banco mostra l'entità scelta in due viste. Nella **vista da fuori** l'entità è una scatola nera con i suoi
connettori pubblici (quelli che l'entità mostra all'esterno): la pallina piena indica un connettore che l'entità offre, il semicerchio uno che usa. Nella
**vista da dentro** compaiono le parti, le linee piene dei collegamenti fra due parti e le linee tratteggiate dei
connettori pubblici affidati a una parte. Un connettore senza collegamento è un cerchio rosso. Il significato di
entità, parte e chiusura è nei capitoli 12 e 13.

Quando il disegno è più grande della zona del Banco, si scorre con le barre di scorrimento. Scegliendo un elemento (una parte, una linea, un
connettore) il Banco mantiene la posizione di scorrimento; cambiando entità o vista («Vista da fuori», «Vista da dentro»)
il disegno nuovo riparte dall'alto.

Il connettore scelto, nell'albero o sul Banco, è evidenziato in blu: linee, etichette e palline. Le linee degli altri
connettori si attenuano.

Il bottone «↑ Contenitore» della barra del Banco porta all'entità che contiene quella mostrata: il Banco apre il
contenitore nella vista da dentro e punta la parte da cui si proviene. Se l'entità è stata raggiunta dall'albero, il
bottone risale di un livello lungo quel percorso; altrimenti cerca i contenitori fra tutte le entità delle cartelle aperte.
Se sono più d'uno compare un menu «Contenitore — parte»; per un'entità che non è parte di nessun'altra (di primo livello)
il bottone è spento. Se la parte sta in una variante, il Banco seleziona quella variante. Il percorso in alto resta
cliccabile anche quando si arriva all'entità senza passare dall'albero, purché a ogni livello il contenitore sia uno
solo. La navigazione non scrive alcun file.

Se l'entità ha varianti (capitolo 20), sopra il disegno della vista da dentro compare una fila di bottoni per ogni
gruppo di scelte. Il Banco mostra le parti comuni e quelle delle scelte correnti, con i soli collegamenti di quella
combinazione. Per le parti che stanno dentro una variante le azioni scrivono la riga di quella parte e nessun'altra,
anche quando lo stesso nome compare in altre scelte. Valgono quindi anche per le parti della scelta mostrata: «Togli la
parte», «Copie della parte…», «Scollega …», «Affida un connettore pubblico a una parte» e «Nuovo connettore fra due parti». «Togli la
parte» rifiuta di togliere l'unica riga di una scelta, che resterebbe vuota: perché la parte possa mancare in una scelta, si
danno alla parte le copie [0 .. 1]. «Rinomina la parte…», «Sposta in…» e «Togli l'entità…» restano spenti o rifiutano
l'azione per le parti dentro una variante: queste modifiche si fanno a mano nel file.

«Nuova variante…» (vista da dentro, accanto a «+ Parte») aggiunge all'entità un segmento `VARIANT gruppo = scelta`. Il
modulo ha due modi. Con «Gruppo nuovo» (il modo di partenza se l'entità non ha varianti) si danno il nome del gruppo e due
scelte, ciascuna con una parte (nome ed entità, esistente o nuova, e le copie facoltative): due scelte insieme, perché un
gruppo con una sola scelta è un errore. Con «Scelta nuova in un gruppo esistente» (il modo di partenza se l'entità
ha varianti) si danno il gruppo, il nome della scelta e una parte; il nome della parte propone quelli delle altre scelte
del gruppo. Una scelta non può essere vuota: ha sempre almeno una parte. Il modulo non scrive `OFFERS`, `USES`, promesse
né storie nel segmento; si aggiungono dopo con la Scheda o a mano. Un gruppo nuovo va in fondo all'entità, prima di
`END`; le parti e le righe che l'entità ha già restano comuni a tutte le scelte. Una scelta nuova va in coda al suo gruppo. Il
nome di una parte non può essere quello di una parte comune né di un altro gruppo; può essere quello di una parte di
un'altra scelta dello stesso gruppo. Un'entità con una riga `VARIANT` scritta male non si modifica da qui. Dopo la
scrittura il selettore mostra la scelta nuova.

Ogni bottone del Banco, tranne «Dividi in parti», scrive tramite `bcdd save` (o crea un connettore con `bcdd new`) e
cambia solo le righe necessarie:

| Bottone | Che cosa chiede | Che cosa scrive |
|---|---|---|
| «+ Nuova entità» | nome e scopo in una frase | il file `NOME.csc` con `ENTITY`, `PURPOSE` e `END` |
| «+ Connettore pubblico» | il connettore, scelto dall'elenco della cartella o con un nome nuovo, e il lato («Offre o usa») | la riga `OFFERS` o `USES` nell'entità; il file del connettore, se manca |
| «Collega a…» (vista da fuori) | l'altra entità e il connettore | le righe mancanti: una riga `OFFERS` in un'entità e una riga `USES` nell'altra |
| «Dividi in parti» | niente | apre la vista da dentro |
| «+ Parte» (vista da dentro) | nome della parte ed entità, esistente o nuova | `COMPOSED OF`, se manca, e la riga `nome : Entità` |
| «Nuova variante…» (vista da dentro) | gruppo nuovo (nome del gruppo, due scelte, una parte per scelta) o scelta nuova in un gruppo esistente (gruppo, scelta, una parte); le copie (facoltative) | le righe `VARIANT gruppo = scelta` e `parte : Entità` per ogni scelta, prima di `END` (gruppo nuovo) o in coda al gruppo (scelta nuova); un'entità nuova con `bcdd new` |
| «Affida un connettore pubblico a una parte» | il connettore e la parte | nel file dell'entità della parte, la stessa riga `OFFERS` o `USES` dell'entità |
| «Nuovo connettore fra due parti» | nome, chi offre e chi usa | `OFFERS` in una parte e `USES` nell'altra; il file del connettore, se manca |

Nell'elenco di «+ Connettore pubblico» ogni connettore della cartella riporta chi lo offre e chi lo usa; scegliendo
un connettore, il modulo propone il lato mancante.

Un clic su una linea, su una parte o su un connettore sul bordo dell'entità lo seleziona e aggiunge fra le azioni del Banco il
bottone che lo toglie («Scollega …», «Togli la parte …», «Togli …»); quando la barra del Banco non ha spazio, il bottone
sta nel menù «Altro…». Queste azioni chiedono conferma con una frase e tolgono solo righe: il file del connettore e
quello dell'entità della parte restano. «Torna indietro di un'azione» riscrive i file com'erano prima dell'ultima
azione, finché la finestra resta aperta; se nel frattempo un file è cambiato fuori dall'editor, non scrive e lo dice.

Alcune azioni scrivono più file:

- «Nuovo connettore fra due parti»;
- «Collega a…», quando aggiunge due righe;
- «Scollega …», su un connettore fra due parti;
- «+ Connettore pubblico», con un connettore nuovo;
- «+ Parte», con un'entità nuova;
- «Nuova variante…», con un'entità nuova;
- «Sposta in…»;
- «Togli l'entità…».

Queste azioni o vengono eseguite per intero, o i file già scritti tornano com'erano; se una scrittura non riesce, il
messaggio lo segnala. Un file `.csc` creato dall'azione non viene tolto, e il messaggio lo nomina. Dopo un'azione non
riuscita, «Torna indietro di un'azione» annulla l'ultima azione riuscita prima di quella, non l'azione non riuscita.

Le parti si gestiscono anche dall'albero: trascinare un'entità su un'altra la mette dentro come parte; nella Scheda di
un'entità ci sono «Metti dentro…», «Sposta in…» e «Porta fuori…» (quest'ultimo la riporta al primo livello).

Tre azioni tolgono un file, sempre con conferma e tramite `bcdd save`, che lascia accanto il file `.prima` (sezione 10):

- «Togli l'entità…», nella Scheda di un'entità: elenca le parti in cui l'entità è usata, le toglie insieme al file
  dell'entità e lascia i connettori;
- «Togli il connettore…», nella Scheda di un connettore che nessuna entità offre né usa (nell'albero, nel gruppo
  «Connettori non usati»): toglie il file del connettore;
- «Togli il profilo…», nella Scheda di un profilo che nessun file importa: toglie il file del profilo.

Un file con righe approvate non si toglie, e una parte non si toglie da un'entità con righe approvate. Quando un'azione
(«Togli l'entità…», «Togli il connettore…», «Sposta in…», «Porta fuori…», l'ordine delle parti) è rifiutata per righe approvate,
il messaggio elenca tutti i file che la bloccano, non solo il primo, e porta il bottone «Nuova versione di questi N file…» (con
un file solo, «Nuova versione di FILE…»), che apre il modulo di «Nuova versione» (sezione 8). Le tre azioni che tolgono un file
rientrano in «Torna indietro di un'azione».

Lo stato di un'entità, in basso e nell'indicatore dell'albero, è uno di questi: «Senza parti», «Chiusa» (i connettori
delle parti rimasti senza collegamento sono esattamente i connettori pubblici), «Non chiusa» (con l'elenco di ciò che
manca), «Parte mancante» (una parte non si trova nelle cartelle aperte).

![Il modulo «Connettore pubblico di Pulsante» aperto sopra il Banco, con l'elenco dei connettori della cartella e, per ciascuno, chi lo offre e chi lo usa](immagini/editor-03-connettore-pubblico-it.png)

## 4. Scrivere nella Scheda

Nella Scheda non si scrive la grammatica: si riempiono i campi di un modulo e l'editor compone le righe. I bottoni
sono:

- «Cambia lo scopo» e «+ Promessa», per entità e connettori;
- «+ Presupposto», «+ Evento» e «+ Stato», solo per i connettori (in un'entità presupposti, eventi e stati non si
  scrivono);
- «+ Forme concrete» e «+ Piano di prova», solo per i connettori (capitoli 25 e 26).

Il modulo di una promessa chiede «Cosa promette», «Come si controlla» («a giudizio di qualcuno», «guardando qualcosa»
oppure «scritta come formula») e «Chi lo giudica, o che cosa si guarda». L'identificativo lo sceglie l'editor, con il
prefisso delle promesse già presenti e il primo numero libero (per esempio, dopo `c1` viene `c2`). Ogni campo segnala
ciò che la grammatica non ammette, per esempio le virgolette dentro una frase, e finché un campo non è valido
«Salva» non scrive. «Cosa promette» (o «Cosa si suppone») e «Chi lo giudica» sono caselle a più righe, alte quanto il testo fino a un
massimo e poi con la barra di scorrimento; Invio non va a capo, perché nel file la frase sta su una riga sola. La frase può avere al
massimo 1000 caratteri e la verifica 500; se il testo di partenza è già più lungo, il limite è la sua lunghezza, così una riga lunga si
corregge sempre senza allungarla, e il messaggio d'errore dice il limite in vigore.

Un clic su una riga gialla apre il suo modulo già compilato, con «Salva», «Togli» e «Annulla»; per promesse e
presupposti anche «Approva» (sezione 8) e «Rinomina l'identificativo…» (sezione 9). Le righe che nessun
modulo conosce (l'intestazione, `COMPOSED OF`, le formule, i commenti, le righe non riconosciute) aprono una casella
con il testo com'è nel file: «Scrivi» sostituisce solo quelle righe; se la casella è vuota, le righe vengono tolte. Le righe `OFFERS` e
`USES` si cambiano dal Banco. Nella casella un testo con errori si scrive comunque, e le righe diventano rosse con il messaggio di
`bcdd` (sezione 5).

Una riga approvata non apre né modulo né casella: fa parte del contratto. Per cambiarla si prepara una versione nuova con
«Nuova versione» (sezione 8).

I moduli della Scheda e i bottoni del Banco scrivono un file solo se è ancora com'era quando la finestra lo ha mostrato.
Se nel frattempo un altro programma lo ha cambiato, l'editor non lo scrive e lo dice («NOME è cambiato dopo che l'hai
letto: guarda com'è adesso e riprova»): la Scheda mostra il file com'è sul disco, il modulo aperto si chiude e i valori
scritti nel modulo vanno persi. La casella di testo fa la stessa verifica.

«Completa (chiede all'LLM)» chiede a un modello linguistico che cosa manca all'entità o al connettore scelto,
tramite `bcdd refine` (capitolo 8). «Veloce» e «Accurato» scelgono il modello. Si risponde alle domande, si accettano o si scartano le
proposte («Accetta», «Scarta») e solo «Scrivi le righe accettate» scrive: le righe nuove restano da approvare.
Una sessione di Completa, dalla prima domanda alla scrittura delle righe, si chiama **giro**. Completa non parte se
il file ha errori, e richiede Claude Code o un modello linguistico locale, come descritto nella pagina «Scaricare».

Una domanda a cui non si vuole rispondere subito si conserva con «Tieni per dopo». La Scheda mostra poi il riquadro «Domande tenute
per dopo», anche se nel frattempo il file è cambiato: in questo caso il riquadro avvisa che la domanda potrebbe non valere più.
«Rispondi» apre la casella della risposta e «Chiedi all'LLM con queste risposte» comincia un giro nuovo sul testo attuale; «Scarta»
elimina la domanda senza possibilità di recupero.

«Verifica la coerenza (chiede all'LLM)», accanto a «Completa», chiede a un modello linguistico di confrontare le righe della
CSC o dell'entità scelta con quelle delle CSC e delle entità che essa cita o da cui è citata, in tutte le cartelle aperte, e di
segnalare i contrasti (`bcdd consistency`). Usa lo stesso «Veloce» o «Accurato» di Completa, può richiedere alcuni minuti e si
interrompe con «Ferma». Non parte se il file ha errori; mentre lavora, Completa è spento. L'esito sta nel riquadro «Coerenza» della
Scheda: per ogni contrasto, la domanda, il motivo e le due righe per intero, con la CSC o l'entità e il file. «Vale questa riga» registra la
scelta e propone «Correggi…» per l'altra riga: se è da approvare si apre il modulo della riga, se è approvata si apre «Nuova versione»,
già compilata. «Non è un contrasto» sposta la coppia in «Esclusi», da dove «Riapri» la riporta fra gli aperti. Nessun contrasto
trovato non prova che non ce ne siano. L'esito resta nel file `NOME.csc.coerenza.json`; se dopo la verifica cambia il testo di
una CSC o di un'entità confrontata, il riquadro dice «Da rifare» e la verifica va ripetuta.

Le carte restano nell'ordine dell'esito: decidere non le sposta, solo quelle «cambiato» vanno in fondo. Nella Scheda di una CSC o di
un'entità che non ha una verifica propria il riquadro «Coerenza» c'è lo stesso, se la verifica di un'altra CSC o entità ha trovato
contrasti che la riguardano: mostra solo il gruppo «Contrasti trovati verificando altre CSC o entità», con un bottone «Torna ai
contrasti di…» per ogni CSC o entità verificata, che riporta alla sua Scheda sul riquadro; il contatore «Contrasti» li conta. Se la
riga da correggere perde in più contrasti decisi, «Correggi…» scrive una sola frase con tutte le righe che prevalgono e, scritta la
nuova versione, apre subito il modulo della riga, con sopra i testi interi di quelle righe; se la riga è già da approvare il modulo si
apre direttamente, e annullando la nuova versione non si apre niente. Approvare una riga che perde in un contrasto deciso, da sola o
con altre, è possibile: la conferma avvisa che la riga è ancora in contrasto con le righe che prevalgono e che il testo non è cambiato
dopo la scelta, e non blocca.
Mentre nella Scheda è aperto un modulo, «Nuova versione» o un'approvazione, i riquadri «Coerenza» e «Semplifica» sono ridotti al titolo,
al contatore e a un bottone «Mostra» (resta anche «Torna ai contrasti di…»), così il modulo resta in alto anche se i risultati arrivano
dopo; «Mostra» li riapre e, chiuso il modulo, tornano per intero. Le righe della stessa CSC o entità si scrivono insieme: «g2 e g3 di
Termostato».

«Semplifica (chiede all'LLM)», accanto a «Verifica la coerenza», propone di **unire** righe che dicono la stessa regola per casi
diversi e di **dividere** una riga con più promesse indipendenti (`bcdd simplify`). Vale per le righe di una CSC o di un'entità
scritte a parole, al più sei proposte per volta. È spento, con il motivo scritto sotto il bottone, se manca la verifica («Prima premi
“Verifica la coerenza”»), se il testo è cambiato dopo la verifica, se restano contrasti aperti (anche decisi ma non corretti) o se una
CSC o un'entità collegata ha errori. Usa lo stesso «Veloce» o «Accurato», si interrompe con «Ferma» e, mentre lavora, gli altri bottoni sono
spenti. Ogni proposta è una carta: le righe di partenza e il risultato, per intero e affiancati; la tabella «Dove finisce ogni parte
del testo», con le parti tolte perché ripetono un'altra e, in evidenza, quelle il cui testo è diverso; le righe che citano un
identificatore che sparisce. `bcdd` controlla che ogni parte abbia una destinazione dichiarata, non che il testo nuovo dica la stessa
cosa: lo giudica la persona. **Nessuna proposta è accettata da sé**: «Accetta» e «Scarta» per ciascuna, poi frase e numero della
versione e «Scrivi la nuova versione», acceso con almeno una proposta accettata. Una proposta non valida mostra la ragione e non si
può accettare. Le righe cambiate tornano da approvare; «Torna indietro» rimette il file com'era. «Lascia stare» chiude senza scrivere.
Le proposte non scritte restano nel file `NOME.csc.semplifica`: riaperta la cartella, la Scheda dice che ci sono proposte non ancora
scritte e offre «Riprendi» e «Chiudi». Se il file è cambiato dopo le proposte, `bcdd` non scrive niente e va rifatta la verifica.

Nel riquadro «Coerenza», i contrasti che hanno una riga in comune stanno insieme, sotto un titolo con quella riga, la sua CSC o entità e il numero
dei contrasti; i gruppi più grandi vengono prima e gli altri contrasti restano in fondo, senza titolo. È solo una presentazione: nel
file non cambia niente.

**Righe proposte per intero e «Modifica e accetta».** Ogni riga proposta mostra la frase, il modo di controllo e il testo della
verifica per intero, a capo dove serve, senza parole tagliate. Quando `bcdd` scarta una riga perché la frase o il testo della
verifica non rispetta un limite (vuoto, con virgolette doppie, su più righe, troppo lungo), la ragione sta sopra la riga, il
campo che sfora ha il bordo rosso e sotto compare il conteggio («612 caratteri, al più 500»). «Modifica e accetta» apre, dentro
il riquadro, il modulo della promessa o del presupposto già compilato con la proposta. Il nome breve e la riga che si precisa
sono scritti sopra i campi e non si cambiano. Il modulo controlla mentre si scrive ciò che controllerà `bcdd`: frase non vuota,
al più 1000 caratteri, senza virgolette doppie e su una riga; testo della verifica al più 500 caratteri. «Accetta questa riga» si
attiva solo quando i controlli passano; «Annulla» riporta la proposta com'era. La riga modificata mostra le righe come
diventeranno e la nota «modificata», e si può riaprire o scartare. «Modifica e accetta» c'è anche sulle proposte valide e
sulle sostituzioni. Tipo, nome breve e riga che si precisa restano quelli della proposta. «Scrivi le righe accettate» manda a
`bcdd` le righe accettate e quelle modificate, e `bcdd` rifà tutti i controlli. Se una riga modificata non passa, non viene
scritto niente, il giro resta aperto e il modulo di quella riga si riapre con il messaggio di `bcdd`.

![Il modulo «Nuova promessa di Comando» nella Scheda, compilato: la frase della promessa, il modo di controllo «guardando qualcosa» e che cosa si guarda](immagini/editor-04-promessa-it.png)

## 5. Il controllo di bcdd

Il controllo non ha un bottone: l'editor esegue `bcdd check --json` su ogni file `.csc` delle cartelle aperte,
all'apertura, dopo ogni scrittura e a ogni «Ricarica». A `bcdd` passa tutte le cartelle, nell'ordine dell'elenco
«Cartelle». Il risultato compare in tre punti:

- nella Scheda, la riga che contiene un errore è rossa e il messaggio di `bcdd` sta sotto la riga;
- nella zona Stato, l'elenco dei problemi dell'entità o del connettore;
- nell'albero, il colore dell'indicatore.

I messaggi sono quelli di `bcdd`, senza i codici d'errore. Un errore non impedisce di scrivere né di continuare il
lavoro; impedisce l'approvazione (sezione 8) e l'uso di «Completa». «Chiusa» e l'assenza di errori valgono solo per ciò che `bcdd check`
controlla: quando il file contiene formule sulle storie (`SCENARIO`), che `bcdd check` non valuta, lo stato dice «Nessun errore;
formule non valutate» e il riquadro «Controlli che bcdd non esegue» elenca le righe interessate. I controlli di
`bcdd check` sono elencati nell'appendice B.

**File non controllati.** Se `bcdd` non riesce a controllare un file (per esempio perché non si può leggere, non è
codificato in UTF-8 o è troppo grande), l'editor lo salta e continua con gli altri. Finito il caricamento, la finestra
«File non controllati» elenca i file saltati, ciascuno con la cartella e la prima riga dell'errore, e ha il bottone
«Chiudi». Un file saltato resta fuori dal modello: non compare nell'albero né sul Banco, e l'editor non lo scrive. Nel
riquadro «Cartelle» resta nell'elenco della sua cartella con la nota «non controllato», e l'errore compare al
passaggio del mouse. Dopo aver corretto il file, «Ricarica» lo riporta nel modello. La finestra ricompare solo se tra i
file saltati ce n'è uno nuovo.

**Tempo massimo.** Ogni comando `bcdd` lanciato dall'editor ha 30 secondi per rispondere. Fa eccezione «Completa», che
ha un proprio limite di tempo per la risposta del modello linguistico (in modo predefinito 120 secondi). Il caso tipico
è una cartella di rete che non risponde. Allo scadere compare la finestra «bcdd non risponde», che nomina il comando e
offre due bottoni. «Riprova» aspetta altri 30 secondi lo stesso comando, senza lanciarlo di nuovo, e allo scadere la
finestra ricompare. «Interrompi» ferma il comando. Durante l'avvio, «Interrompi» chiude l'editor. Dopo l'avvio,
l'azione non viene completata; se l'azione scrive più file, i file già scritti tornano com'erano (sezione 3); infine
l'editor rilegge le cartelle.

**Da giudicare.** Il riquadro «Da giudicare (N)» elenca ciò che `bcdd check` non può stabilire da solo e che resta al giudizio
di una persona; le voci non sono errori e non impediscono l'approvazione. Per un dettaglio scritto a parole la voce dice, per
esempio, «g1a precisa g1, ma una delle due è scritta solo a parole: `bcdd` non può confrontarle», e sotto spiega che cosa fare:
leggere le due righe, verificare che la riga che precisa dica la stessa cosa dell'altra, ma in modo più preciso, senza
contraddirla e senza aggiungere nulla di nuovo, e poi approvare le due righe. L'approvazione vale come giudizio: quando tutte
le righe della voce sono approvate, la voce sparisce, e con lei il riquadro se non ne restano altre. Un clic sulla voce evidenzia
nel testo del file le due righe, quella che precisa e quella precisata. Le voci delle estensioni di un profilo hanno la stessa
forma e spariscono quando il profilo è approvato.

Per vedere lo stesso rapporto in un terminale si lancia il comando dalla cartella del file:

```
bcdd check --dir . LuceScale.csc
```

L'immagine mostra la luce delle scale dopo «Scollega Alimentazione da lampada» (clic sulla linea tratteggiata di
`Alimentazione`, poi la voce nel menù «Altro…» del Banco): `LuceScale` dichiara di usare
`Alimentazione`, ma nessuna sua parte la usa più. L'entità è «Non chiusa», il connettore, ancora selezionato, è un cerchio rosso, e
«Torna indietro di un'azione» ripristina il file.

![La vista da dentro di LuceScale dopo lo scollegamento: il connettore Alimentazione come cerchio rosso sul bordo, con l'anello blu della selezione, la sua Scheda a destra e, nella zona Stato, «Non chiusa» con il messaggio che il connettore pubblico Alimentazione non è affidato a nessuna parte](immagini/editor-05-non-chiusa-it.png)

## 6. Riferimenti

Nei testi liberi della Scheda (le stringhe di `PURPOSE`, `VERBAL` e `VERIFY` e i commenti `--`) l'editor riconosce tre
tipi di riferimento. Un riferimento è sottolineato a puntini: al passaggio del mouse un'anteprima ne mostra il
contenuto, e un clic la tiene aperta.

**Riferimenti interni.** Una parola uguale al nome di una promessa, di un presupposto, di un connettore, di
un'entità, di un tipo o di un evento dichiarati nelle cartelle aperte è un riferimento. L'anteprima mostra la
dichiarazione; un clic porta alla sua riga. Il confronto è esatto sulla parola intera, maiuscole comprese: nel
commento di `LuceScale` la parola `Comando` porta al connettore `Comando`.

**Riferimenti a documenti esterni.** Un'etichetta fra parentesi quadre, definita in un commento dello stesso file,
porta a un documento Markdown o a un indirizzo web:

```
-- [REQ-2]: IMPIANTO.md#REQ-2
...
  -- la2 viene dal requisito [REQ-2] dell'impianto.
```

- La definizione occupa da sola una riga di commento e vale per tutto il file `.csc`. La destinazione è un percorso
  relativo alla cartella del file, con `/` come separatore, verso un file `.md`, con o senza `#ID`; oppure un indirizzo
  `http://` o `https://`.
- Il punto di arrivo `#ID` si trova con un'ancora `<a id="ID"></a>` nel documento o, in assenza di ancore, con il
  blocco che comincia con `**ID**`. L'anteprima mostra quel blocco (al più 40 righe), con il bottone «Apri il file»,
  che apre il file con l'applicazione predefinita del sistema; per un indirizzo web, «Apri nel browser».
- È ammessa anche la forma in linea `[testo](IMPIANTO.md#REQ-2)`.
- Un riferimento non risolto (file assente, punto di arrivo assente o ripetuto, destinazione non valida, etichetta
  senza definizione o definita due volte, decisione assente dal registro) è sottolineato con
  una linea ondulata e l'anteprima ne dice il motivo. Il contatore «riferimenti non risolti: N», sotto il nome nella
  Scheda, porta al primo. Un riferimento non risolto non blocca nulla.

I documenti Markdown si leggono all'apertura delle cartelle e a ogni «Ricarica», in sola lettura: dopo una modifica di
`IMPIANTO.md` serve «Ricarica».

**Decisioni.** `D-` seguito da un numero (per esempio `D-1` in `STATUS RATIFIED BY D-1`) è un riferimento al registro
delle decisioni, e l'anteprima mostra la sua riga. Il registro è il file indicato dalla definizione
`-- [Registro delle decisioni]: percorso.md` nel file `.csc` (vale anche la forma inglese `[Decision register]:`).
Senza definizione, il registro è il primo `WORK_REGISTER.md` con righe di decisione che si incontra cercando a partire
dalla cartella del file. La ricerca parte dalla cartella del file e sale fino alla cartella principale compresa, e non
va oltre. La cartella principale è la prima dell'elenco «Cartelle» (sezione 1). Per un file di una cartella aperta
fuori dalla cartella principale si guarda solo quella cartella. Un registro fuori da queste cartelle si indica con la
definizione nel file `.csc` o con un file di rinvio. Un `WORK_REGISTER.md` senza righe di decisione e senza rinvio si
salta. Un `WORK_REGISTER.md` che non si può leggere (oltre 4 MB, non codificato in UTF-8) ferma la ricerca; il
riferimento non risolto ne dice il motivo. Una riga di decisione comincia con `| D-` e un numero:

```
| D-1 | 2026-11-28 | Approvata la CSC Pressione 0.1: chi preme tiene premuto almeno un decimo di secondo |
```

Sotto la riga del registro l'anteprima dice dove la decisione è usata, con la frase «approva N righe in M file delle
cartelle aperte». Segue un file per riga, con il nome del blocco e gli identificativi delle righe approvate con quella
decisione (`intestazione` per l'intestazione di un blocco). Se nessuna riga usa la decisione, compare «nessuna riga
delle cartelle aperte cita D-n».

**File di rinvio.** Un progetto può tenere il registro in un'altra cartella. Un file di rinvio è un `WORK_REGISTER.md`
senza decisioni, di solito nella cartella dei file `.csc`, che indica dove sta il registro con una riga come
`[Registro delle decisioni]: ../docs/WORK_REGISTER.md` (vale anche la forma inglese `[Decision register]:`). La
destinazione è un file `.md` con righe di decisione. Si indica con un percorso relativo alla cartella del rinvio o con
un percorso assoluto. Non può essere a sua volta un rinvio. Un rinvio sbagliato è un riferimento non risolto, e la
ricerca non prosegue verso un registro più in alto. L'anteprima dice quale registro ha usato e, se c'è, il rinvio. Un
rinvio si può creare dalla finestra «Nuova decisione» (sezione 8).

![La Scheda di Lampada con l'anteprima del riferimento REQ-2 aperta sul commento: il percorso IMPIANTO.md#REQ-2, il testo del requisito e il bottone «Apri il file»](immagini/editor-06-riferimento-it.png)

## 7. Note di riscontro

Una nota di riscontro registra il confronto fra una riga di una CSC e il codice del sistema che la CSC descrive: dichiara
se il codice conferma la riga, la smentisce o la lascia incompleta, e cita il punto del codice da cui lo ricava. Le
note di un file `NOME.csc` stanno nel file `NOME.csc.notes.json`, accanto al `.csc`; «Note di riscontro» è anche il
nome del riquadro che le elenca nella Scheda.

Il file è scritto da un programma o da una persona esterni all'editor. L'editor lo legge e lo mostra; non lo scrive,
non lo crea e non lo cancella. Non scrive nemmeno i file sorgenti citati. Il formato del file, gli stati e il comando
`bcdd notes`, che fa lo stesso controllo da riga di comando, sono nella sezione 16 della grammatica
(`GRAMMATICA_F1.md`) e non sono ripetuti qui.

Esempio. `Luce.csc` contiene le promesse `g2` («La luce si spegne da sola dopo un po'») e `g3` («Poco prima di spegnersi,
la luce dà un avviso a chi sta sulle scale»). Il codice è in `luce.c`, e alla riga 17 c'è `lampada_spegni();`. Il file
`Luce.csc.notes.json` contiene due note: `g2` confermata dalla riga 16, `g3` smentita dalla riga 17, con il motivo
«la lampada si spegne senza alcun avviso prima». Il campo `sorgenti` del file (`../src`) indica dove cercare `luce.c`.
Nella Scheda di Luce la promessa `g3` mostra l'etichetta «smentita dal codice» e il bordo viola.

**Sulle righe della Scheda.** Alla fine della prima riga di una promessa che ha una nota compare un'etichetta con lo
stato della nota. Gli stati sono elencati dal più importante al meno importante:

- «smentita dal codice»: etichetta piena e, sul lato destro delle righe della promessa, un bordo viola;
- «incompleta»: etichetta con il solo contorno viola e lo stesso bordo;
- «prova non trovata» e «nota superata: la riga è cambiata»: etichetta tratteggiata e attenuata, senza bordo. Sono i due
  stati da rivedere: la prova citata non si trova dove la nota dice, oppure la riga della CSC è cambiata dopo la nota;
- «non verificabile» e «confermata dal codice»: etichetta con il testo attenuato, senza contorno e senza bordo.

Se la riga ha più note, l'etichetta mostra lo stato più importante, secondo l'ordine appena elencato, e il numero delle
altre. Lo sfondo della riga non cambia mai: resta giallo (da approvare), verde (approvata) o rosso (con un errore),
perché dipende dall'approvazione e dal controllo, non dalle note. Le etichette compaiono solo nella Scheda, non
nell'albero né sul Banco.

**Anteprima.** Al passaggio del mouse sull'etichetta compare un'anteprima; un clic la tiene aperta, come per i
riferimenti (sezione 6). Per ogni nota (al più quattro; per le altre «… e altre N note: vedi l'elenco») l'anteprima
mostra lo stato e, se diverso, l'esito dichiarato dalla nota («(la nota dice: smentita)»), la fonte e la data, il
motivo e la proposta («Proposta: …»). Per ogni prova mostra il file e la riga citati e le righe del sorgente attorno al
punto trovato («testo trovato alla riga M»); se la prova non si trova, ne dice il motivo.

In fondo l'anteprima riporta «Controllo fatto all'ultimo caricamento: dopo aver cambiato il codice, premi Ricarica».
Per una nota che non riporta il testo della riga aggiunge «la nota non riporta il testo della riga: non si può
stabilire se la riga è cambiata dopo la nota».

Il bottone «Apri il file» apre il sorgente con l'applicazione predefinita del sistema, senza posizionarsi sulla riga.

**Riquadro delle note.** Nella Scheda di un'entità o di un connettore con note compare il riquadro «Note di riscontro
(N)», sotto le righe. Elenca le note dell'entità o del connettore, una per riga, dalla più importante alla meno
importante secondo lo stato. Ogni riga riporta stato, identificativo della riga (o «intestazione»), motivo, fonte e
data. Un clic su una nota evidenzia la riga e apre la sua anteprima. Sotto il nome nella Scheda, accanto al contatore
dei riferimenti non risolti, c'è un contatore del tipo «note: 1 smentita, 1 da rivedere», che porta al riquadro.
Nella Scheda del primo elemento di ogni file (la prima entità o il primo connettore) compare anche il gruppo «Note da
rivedere nel file (K)», per le note che non hanno una riga e per i problemi del file di note:

- una nota non valida o con un campo mancante («nota non valida»);
- una nota la cui entità, il cui connettore o il cui identificativo non esiste nel `.csc` («nota senza riga
  (orfana)»), per esempio dopo una rinomina: `bcdd rename` non aggiorna le note;
- un file di note che non si può usare, o con troppe note: il gruppo ne dice il motivo.

Nel riquadro «Cartelle» (sezione 1), accanto a ogni file con note compare il numero delle note («1 nota», «2 note») e,
se ce ne sono, quello delle smentite («(1 smentita)»).

**Quando l'editor rilegge.** Le note si leggono e si controllano a ogni caricamento delle cartelle. Se cambia il file
di note, l'editor lo vede quando la finestra torna attiva, come per un file `.csc` cambiato (sezione 2), e ricarica
automaticamente. I sorgenti citati non sono sorvegliati: dopo aver cambiato il codice serve «Ricarica», e l'anteprima
ricorda che il controllo è stato fatto all'ultimo caricamento.

Le note sono solo avvisi. Non bloccano «Approva», il salvataggio, «Rinomina» né le altre azioni dell'editor, e non
cambiano lo stato dell'entità («Chiusa», «Non chiusa»…) né il colore dell'indicatore nell'albero. Le note non entrano
in «Completa» e non vengono inviate all'LLM.

## 8. Approvare

Approvare rende contratto una riga da approvare, con il riferimento a una decisione del registro (capitolo 7 del manuale).
L'approvazione è eseguita da `bcdd ratify`; l'editor prepara il comando e mostra l'esito.

- Nella Scheda di un'entità o di un connettore con righe gialle compare l'elenco «Da approvare», con una casella di
  controllo per riga, e il bottone «Approva le righe scelte». In cima all'elenco «Da approvare» il bottone «Riduci» lo riduce a una
  sola riga, con la frase «Approvazione ridotta: riaprila per decidere». «Riapri» lo riporta com'era. L'elenco resta
  ridotto finché la finestra è aperta; alla riapertura del programma torna esteso.
- Il modulo di una promessa o di un presupposto da approvare ha il bottone «Approva», per quella sola riga.
- Nella Scheda di un connettore, «Approva il connettore intero» mostra prima l'elenco delle righe che diventano
  contratto («Saranno approvate:») e di quelle che restano da approvare una per una, poi chiede il riferimento. In
  un'entità si approvano le promesse, non l'intestazione.
- Se le righe scelte chiudono voci di «Da giudicare» (sezione 5), la conferma ha un capoverso in più: «Approvando si conferma anche
  che:», con una riga per voce, per esempio «g1a dice la stessa cosa di g1, più in dettaglio.». Chi approva giudica quella
  coerenza. Il capoverso compare per una riga, per le righe scelte e per il connettore intero, e si aggiorna a ogni casella
  scelta o tolta.

Il modulo indica il registro del file (sezione 6), per esempio «Registro delle decisioni: WORK_REGISTER.md». Sopra il
campo «Riferimento della decisione (per esempio D-12)» c'è il menu «Scegli una decisione del registro»: una tendina con
un campo di ricerca che filtra per numero o titolo, con la decisione più recente in alto.

Ogni voce del menu riporta il numero, un titolo breve, lo stato se non è chiuso e quante righe la decisione ha già
approvato (per esempio «· 3 righe in 2 file»). Le decisioni con stato `Superato` (o `Superseded`) non compaiono. La
scelta di una voce scrive il numero nel campo e non cambia il registro: l'approvazione risulta dalla riga
`STATUS RATIFIED BY` che `bcdd ratify` scrive nel file `.csc`.

Sotto il campo compaiono la riga del registro e, come nell'anteprima, «approva N righe in M file delle cartelle aperte»
con l'elenco dei file. Il campo resta scrivibile a mano, ma il bottone di approvazione si attiva solo se il numero ha
la forma `D-` seguita da cifre ed è una decisione del registro, in qualunque stato. Per un numero assente dal registro
il modulo lo dice e offre il bottone «Nuova decisione D-n», con il numero già scritto; una decisione appena aggiunta a
mano al registro si vede dopo «Ricarica». Per un numero già usato in un file `.csc` delle cartelle aperte ma assente
dal registro, il bottone «Nuova decisione D-n» non viene offerto: il significato del numero va scritto a mano nel
registro. Senza registro si approva solo passando da «Nuova decisione». Con un registro che non si può usare (per
esempio un rinvio sbagliato o un file che non si può leggere) il bottone di approvazione resta disattivato, con il
motivo, finché il registro non viene corretto. Quando si preme il bottone, l'editor rilegge il registro dal disco: se
il numero non c'è più, non approva e lo dice. Sotto il campo l'editor mostra anche il primo numero libero, per esempio
«Primo numero libero: D-3», senza scriverlo nel campo: il numero non è prenotato.

**Nuova decisione.** Il bottone «Nuova decisione», accanto al menu, apre una finestra con sei campi:

- «ID»: proposto con il primo numero libero;
- «Data (AAAA-MM-GG)»: la data di oggi;
- «Chi decide»: l'ultimo valore usato;
- «Cosa approva»: ricavato da ciò che si approva, per esempio `Comando.csc, Comando: connettore intero`;
- «Perché»;
- «Stato»: «Chiuso», «Aperto» o «In corso».

«Registra e approva» resta disattivato finché un campo è vuoto o non valido. Un ID già presente nel registro, o già
usato come `RATIFIED BY` in un file delle cartelle aperte, è rifiutato. Premendo il bottone, l'editor scrive una riga
dopo l'ultima decisione del registro, salva il testo precedente del registro in `WORK_REGISTER.md.prima` e poi approva
con quel numero. Se l'approvazione non riesce, la riga resta nel registro e il messaggio lo dice; «Torna indietro di
un'azione» riporta il file `.csc` com'era e non toglie la riga dal registro. «Annulla» chiude senza scrivere. L'editor
non modifica né toglie le righe esistenti del registro.

**Senza registro.** Se il file non ha un registro, la finestra offre due scelte: «Il registro non c'è: lo creo in
PERCORSO», che crea un registro nuovo, e «Il registro è in un'altra cartella…», che usa un registro esistente.

Con la prima scelta l'editor crea `WORK_REGISTER.md` nella cartella principale, non nella cartella del file. Le
sottocartelle lo trovano salendo: un modello diviso in sottocartelle ha quindi un solo registro e una sola numerazione
delle decisioni. Per un file di una cartella aperta fuori dalla cartella principale, il registro viene creato nella
cartella del file. Dopo la scrittura l'editor avverte se alcune cartelle aperte non trovano il registro creato. Il
registro nuovo è nella lingua dell'editor; le righe successive seguono la lingua del registro.

La seconda scelta apre la finestra di scelta di un file `.md` con decisioni. L'editor scrive nella cartella principale
un rinvio verso quel file (sezione 6) e registra la decisione nel registro indicato. Se un'altra cartella aperta ha già
un registro, la finestra propone per prima questa scelta, con quel registro, e avverte: «nelle cartelle aperte c'è già
il registro PERCORSO: un registro nuovo ricomincerebbe da D-1». «Cambia…» sceglie un altro file, e la creazione di un
registro nuovo resta possibile. Se nella cartella principale c'è già un `WORK_REGISTER.md` senza decisioni, l'editor
non lo sostituisce. Con la seconda scelta aggiunge un rinvio in fondo al file («Aggiungo un rinvio in fondo a
WORK_REGISTER.md»); senza la seconda scelta, la prima decisione va aggiunta a mano.

L'approvazione non viene eseguita se il file ha errori o righe non riconosciute: l'editor lo dice ed elenca i problemi. Più
righe approvate insieme contano come una sola azione per «Torna indietro di un'azione».

Una riga approvata non si cambia. «Nuova versione», nella Scheda di un'entità o di un connettore con righe approvate,
chiede «Che cosa cambia» (una frase), il «Numero della versione» (proposto con l'ultima cifra aumentata) e quali righe
approvate tornano da approvare. «Prepara la versione» scrive sopra l'intestazione il commento `-- VERSION` con il
numero e la frase, mette il numero nuovo nell'intestazione e riporta a `STATUS HYPOTHESIS` l'intestazione di un
connettore e le righe scelte. Queste righe si cambiano e si approvano di nuovo come le altre (capitolo 10).

«Nuova versione» può riguardare più file insieme. Nella Scheda di un'entità, sotto il modulo, la sezione «Anche i file
collegati» elenca le entità delle parti e i connettori offerti e usati che hanno righe approvate, uno per blocco, con il nome del
file. Ogni voce ha la casella «Includi» (l'entità della Scheda è inclusa, le altre no), il proprio «Numero della versione» e le
proprie righe approvate, con la casella «Tutte le righe approvate»; la frase «Che cosa cambia» è una sola e finisce nel commento
`-- VERSION` di ogni blocco incluso. L'editor prepara tutti i file prima di scriverne uno: se un controllo non passa, non scrive
niente. Se una scrittura non riesce dopo le prime, rimette com'erano i file già scritti. Tutta la «Nuova versione» è una sola
azione per «Torna indietro di un'azione»: se uno dei file è stato cambiato da un altro programma dopo la scrittura, non se ne
rimette nessuno.

Quando un'azione è rifiutata per righe approvate (sezioni 3 e 9), il bottone «Nuova versione di questi N file…» apre lo
stesso modulo con già incluse le voci dei blocchi che la bloccano e già scelte le righe da rimettere da approvare; se con le
scelte fatte l'azione resterebbe bloccata, il modulo lo dice («Con queste scelte … resta bloccata da: …»). Dopo la scrittura
l'azione non si ripete da sola: il messaggio dice «Ora si può ripetere: …». Le righe che «Nuova versione» non rimette
(per esempio una riga `BIND` approvata) non hanno l'offerta: il messaggio le nomina, e vanno rimesse a mano nel file.

![Il modulo «Approva il connettore intero: Comando» con l'elenco «Saranno approvate:», il registro delle decisioni WORK_REGISTER.md con il menu «Scegli una decisione del registro» e il bottone «Nuova decisione», il campo «Riferimento della decisione» con D-3, l'avviso che D-3 non è nel registro con il bottone «Nuova decisione D-3», «Approva» disattivato e «Annulla»](immagini/editor-07-approva-it.png)

**Dopo una copia per una nuova progettazione.** Nella copia (sezione 1) le righe approvate sono tornate da approvare e si approvano
di nuovo come le altre. Con «Apri la copia» «Torna indietro di un'azione» si spegne: l'ultima azione era sull'originale e non deve agire sui file della copia. Il registro delle decisioni è quello d'origine, indicato da un file di rinvio: il menu delle decisioni di
«Approva» mostra le decisioni d'origine, compresa quella della copia, e il primo numero libero continua la numerazione dell'originale.

## 9. Rinominare

Un nome si cambia in tutti i file delle cartelle aperte con un solo comando, `bcdd rename`, dopo un'anteprima. I
bottoni sono tre:

- «Rinomina…», nella Scheda di un connettore o di un'entità: cambia il nome del connettore o dell'entità e quello
  del suo file;
- «Rinomina la parte…», sul Banco: cambia il nome della parte scelta nella vista da dentro;
- «Rinomina l'identificativo…», nel modulo di una promessa o di un presupposto e nella casella di una riga
  `GUARANTEE`, `ASSUME` o `SCENARIO`: cambia l'identificativo.

Il modulo ha il campo «Nome nuovo». «Mostra che cosa cambia» elenca i file rinominati e le righe prima e dopo; i
testi che contengono il nome vecchio (commenti e stringhe) hanno una casella di controllo, preimpostata secondo la
proposta di `bcdd`, per scegliere se cambiarli. Le righe approvate restano invariate («resta …: riga approvata»), e l'anteprima conferma che
il controllo di `bcdd` resta uguale. «Rinomina» scrive tutte le modifiche oppure nessuna; i file fuori dalle cartelle aperte non
cambiano.

Se il nome compare in righe approvate, la rinomina è rifiutata: il modulo elenca le righe approvate che la bloccano e offre
«Nuova versione di questi N file…» (con un file solo, «Nuova versione di FILE…») per i file che le contengono, anche diversi
da quello dell'elemento (sezione 8). Chi rinomina un connettore o un'entità deve rimettere da approvare anche le righe approvate
con una decisione propria del blocco: anche quelle bloccano la rinomina, una volta rimessa da approvare l'intestazione. Una rinomina non rientra in
«Torna indietro di un'azione»: per tornare al nome di prima si rinomina di nuovo, come indica il messaggio mostrato a rinomina eseguita.
Se una rinomina si ferma a metà (per esempio per un'interruzione del programma), una barra lo segnala all'apertura e
blocca ogni scrittura finché non si sceglie «Ripristina», che rimette i file com'erano. Le regole complete sono nella
sezione 15 della grammatica.

![L'anteprima della rinomina del connettore Comando in ComandoLampada: il file rinominato, le righe cambiate in Comando.csc, Lampada.csc e Pulsante.csc, il commento di LuceScale con la casella di controllo e il bottone «Rinomina»](immagini/editor-08-rinomina-it.png)

## 10. Lingua, tema e file

**Lingua.** I bottoni «English» e «Italiano» della barra in alto cambiano la lingua dell'interfaccia e dei messaggi di
`bcdd`; la scelta viene ricordata. All'avvio vale, nell'ordine: `--lang`, la scelta ricordata, la variabile
d'ambiente `BCDD_LANG`, la lingua del sistema, l'inglese. La lingua non si può cambiare mentre c'è una modifica non
salvata o un giro di Completa aperto.

**Tema.** L'interruttore «Cambia tema chiaro/scuro», accanto alla lingua, passa dal tema scuro, che è il predefinito,
al tema chiaro e viceversa; la scelta viene ricordata e vale anche agli avvii successivi, schermata di avvio compresa.

**Che cosa scrive l'editor.** I file `.csc` sono scritti solo tramite `bcdd` (`save`, `new`, `ratify`, `rename`,
`refine`). L'editor scrive direttamente solo il registro delle decisioni e i rinvii (sezioni 6 e 8) e, nella copia per una nuova progettazione (sezione 1), le cartelle, i file di note copiati e i rinvii; i `.csc` della copia si scrivono con `bcdd save`. Accanto ai
file possono comparire:

| File | Chi lo scrive e perché |
|---|---|
| `NOME.csc.prima` | `bcdd save`: il testo com'era prima dell'ultima scrittura (o il file tolto), usato da «Torna indietro di un'azione» |
| `NOME.csc.giro` | `bcdd refine`: un giro di Completa rimasto aperto; alla riapertura dell'entità o del connettore l'editor propone di riprenderlo o di chiuderlo |
| `NOME.csc.dialogo` | `bcdd refine`: domande e risposte di Completa |
| `NOME.csc.domande.json` | `bcdd refine`: le domande di Completa tenute per dopo |
| `NOME.csc.coerenza.json` | `bcdd consistency`: l'esito di «Verifica la coerenza» per la CSC o l'entità scelta, con le scelte sui contrasti |
| `NOME.csc.semplifica` | `bcdd simplify`: le proposte di «Semplifica» non ancora scritte né chiuse; si toglie con «Scrivi la nuova versione» o «Lascia stare» |
| `.bcdd-rinomina` | `bcdd rename`: il giornale di una rinomina in corso; resta solo se la rinomina si è fermata a metà |
| `WORK_REGISTER.md` | l'editor, con «Nuova decisione»: una riga di decisione aggiunta al registro, o un registro nuovo con la prima riga. Con «Il registro è in un'altra cartella…», un rinvio nuovo o un rinvio aggiunto in fondo a un `WORK_REGISTER.md` senza decisioni |
| `WORK_REGISTER.md.prima` | l'editor: il registro com'era prima dell'ultima riga aggiunta, per rimetterlo a mano; non serve a «Torna indietro di un'azione» |
| `.NOME.bcdd-copia` (con dentro `.bcdd-copia`) | l'editor, durante «Copia per una nuova progettazione…»: la cartella di lavoro in cui nasce la copia; a fine lavoro diventa la cartella `NOME`, e se la copia si interrompe si toglie da sola alla copia successiva verso lo stesso nome |
| `WORK_REGISTER.md` nella copia | l'editor, con «Copia per una nuova progettazione…»: un file di rinvio verso il registro d'origine; nel registro d'origine si aggiunge la riga di decisione della copia |

L'editor non crea file di posizioni: il disegno del Banco si ricalcola ogni volta dal testo. I documenti Markdown si
leggono soltanto; nel registro delle decisioni l'editor aggiunge righe, senza modificare né togliere quelle esistenti e
senza cambiare lo stato di una decisione.

**Configurazione.** L'editor ricorda le proprie impostazioni nella cartella `bcdd-editor`, in `$XDG_CONFIG_HOME` o
`~/.config` su Linux e in `%APPDATA%` su Windows, mai nella cartella del progetto. I file sono `lingua` (la lingua),
`tema` (il tema, `notte` o `giorno`), `cartella` (le cartelle dell'ultima apertura), `cartelle-memoria` (l'insieme
delle cartelle per ogni cartella principale, sezione 1) e `chi` (l'ultimo valore di «Chi decide», sezione 8).

**Rete.** L'editor non usa la rete. Solo «Completa», «Verifica la coerenza» e «Semplifica», tramite `bcdd refine`, `bcdd consistency` e
`bcdd simplify`, inviano dati al modello linguistico: con Claude Code oppure, se è configurato, con un modello locale; i dati inviati sono descritti nella pagina «Informazioni su questo sito».
