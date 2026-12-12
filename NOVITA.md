# Novità di BCDD

<!-- SPDX-License-Identifier: CC-BY-4.0 -->
*Copyright 2026 Noli Paolo. Documento distribuito con licenza [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/deed.it).*

Questo file elenca le modifiche rilevanti di BCDD (il linguaggio, `bcdd` e `bcdd-editor`), dalla più recente alla più
antica. Ogni versione corrisponde a una release pubblicata su GitHub; il formato segue Keep a Changelog. La versione inglese di questo file è
[`CHANGELOG.md`](CHANGELOG.md).

## [Non ancora rilasciato]

## [1.0-beta.12] - 2026-12-12

Dodicesima beta di BCDD 1.0. Nuove funzioni in `bcdd` e `bcdd-editor`; il linguaggio non cambia (versione 1.0-beta).

### Aggiunte

- **Verifica la coerenza.** «Verifica la coerenza» in `bcdd-editor` (`bcdd consistency`) chiede al modello linguistico di
  confrontare le righe di una CSC o di un'entità con quelle delle CSC e delle entità collegate, ed elenca le coppie di
  righe in contrasto. Per ogni coppia si sceglie quale riga vale, oppure si indica che non è un contrasto. I file `.csc` non
  cambiano; l'esito resta in `NOME.csc.coerenza.json`.
- **Semplifica.** «Semplifica» in `bcdd-editor` (`bcdd simplify`), disponibile dopo una verifica senza contrasti aperti,
  propone di unire le righe che dicono la stessa regola per casi diversi e di dividere le righe con più promesse. Mostra
  dove finisce ogni parte del testo; scrive soltanto le proposte accettate, in una nuova versione, e le righe cambiate
  tornano da approvare.
- **Domande tenute per dopo.** In Completa, «Tieni per dopo» conserva una domanda del modello linguistico in
  `NOME.csc.domande.json`. La domanda resta visibile nella Scheda della CSC o dell'entità, anche se il file è cambiato, e si
  può rispondere in seguito, in un giro nuovo sul testo attuale.
- **Modello linguistico locale (sperimentale).** `bcdd` può usare un modello eseguito da `llama-server` (llama.cpp) via HTTP
  al posto di Claude Code. La scelta si fa nel file `llm.conf`; `bcdd llm` mostra la configurazione e `bcdd llm --prova`
  controlla che il server risponda. Con un modello locale è disponibile soltanto «Veloce». Non ancora provato su Windows.

### Modifiche

- **Completa legge le parti di un'entità.** Per un'entità, `bcdd refine` («Completa» in `bcdd-editor`) manda al modello
  linguistico, oltre ai confini, anche le entità elencate in `COMPOSED OF`: così il modello non chiede ciò che una parte
  dice già e segnala i contrasti con una parte. Le richieste per le entità con parti molto estese sono più lunghe.
- **Testo della verifica più lungo.** In una riga proposta dal modello linguistico il testo della verifica può avere fino a
  500 caratteri, invece di 300.
- **La Scheda torna in alto.** Dopo «Scrivi le righe accettate» di Completa la Scheda scorre all'inizio, dove si trovano le
  righe da approvare.
- **Formulazione del rapporto.** Nella sezione `DA GIUDICARE` la voce sui dettagli dice ora «coerenza fra la riga e la riga
  che essa dettaglia»: il testo inglese precedente invertiva il significato.
- **Compilazione dai sorgenti.** `bcdd` rifiuta la compilazione con Nim da 2.2.10 a 2.2.12, perché con quelle versioni
  `bcdd rename` si interrompe con un errore; va usato Nim 2.4.x.

## [1.0-beta.11] - 2026-12-10

Undicesima beta di BCDD 1.0. Modifiche a `bcdd` e a `bcdd-editor`; il linguaggio non cambia (versione del linguaggio
1.0-beta), salvo un chiarimento nella sezione 9.7 della grammatica.

### Modifiche

- **Nuova variante.** Il Banco di `bcdd-editor` ha il bottone «Nuova variante…»: aggiunge all'entità un nuovo gruppo di
  scelte (con due scelte) o una nuova scelta a un gruppo esistente. «Togli», «Copie della parte…», «Scollega» e «Affida»
  del Banco scrivono ora soltanto le righe interessate.
- **Copia per una nuova progettazione.** «Copia per una nuova progettazione…» nel riquadro «Cartelle» copia un modello in
  una nuova cartella, per partire da quel modello con una progettazione diversa. Le righe approvate tornano da approvare, con un
  commento che rimanda all'originale, e il registro delle decisioni dell'originale riceve una riga in più.
- **Nuova versione su più file.** «Nuova versione» si può ora applicare a più file insieme. Quando un'azione è bloccata
  perché la riga o l'entità è già approvata, l'editor propone direttamente la nuova versione.
- **Righe proposte per intero, «Modifica e accetta».** In Completa, una riga proposta dal modello linguistico che non è
  valida non viene più tagliata: è mostrata per intero, con il motivo, e si può correggere con «Modifica e accetta»
  (`bcdd` controlla la riga corretta prima di accettarla). `bcdd refine --json` restituisce i campi interi e quelli
  corretti.
- **Le voci «Da giudicare» spariscono quando le righe sono approvate.** Una voce della sezione `DA GIUDICARE` (sezione
  9.7 della grammatica e sezione corrispondente del rapporto) è mostrata solo finché almeno una delle righe a cui si
  riferisce è ancora da approvare; quando sono tutte approvate, la voce scompare. Nell'editor le voci hanno un testo di
  aiuto ed evidenziano le righe coinvolte, e la conferma di «Approva» riporta una frase che dice che cosa si sta
  approvando.
- **Correzione: `bcdd save` e righe approvate.** `bcdd save` rifiuta ora di togliere una riga approvata, con la stessa
  regola e lo stesso messaggio che valgono per la modifica di una riga approvata; occorre una nuova versione.

La guida di bcdd-editor (`GUIDA_EDITOR.md`, e sul sito), il manuale e la grammatica descrivono queste modifiche. Sul
sito, il manuale, la grammatica e la guida di bcdd-editor hanno ora una casella di ricerca nel testo.

## [1.0-beta.10] - 2026-11-30

Decima beta di BCDD 1.0. Aggiunge le note di riscontro col codice a `bcdd` e a `bcdd-editor`; il linguaggio non cambia
(versione del linguaggio 1.0-beta).

### Modifiche

- **Note di riscontro col codice.** Un programma o una persona che confronta un file `.csc` con il codice può scrivere i
  propri rilievi in un file di note accanto al `.csc`, `NOME.csc.notes.json`. Ogni nota si riferisce a una riga della CSC
  (o all'intestazione di un blocco), riporta un esito (`smentita`, `incompleta`, `non_verificabile`, `confermata`), un
  motivo, una proposta facoltativa e fino a 10 elementi di prova (file, riga, testo citato). Il formato è descritto nella
  sezione 16 della grammatica (`GRAMMATICA_F1.md`). Le note sono solo avvisi: non modificano mai la CSC, le approvazioni o
  la maturità di un'entità.
- **`bcdd notes [--strict] [--json] FILE`.** Nuovo comando che controlla le note di un file `.csc`. Per ogni elemento di
  prova verifica che il testo citato esista davvero nel file sorgente, vicino alla riga citata; una nota la cui prova non
  si trova, la cui riga è cambiata dopo la scrittura della nota o la cui riga non esiste più è segnalata come da rivedere.
  L'ultima riga conta gli esiti (`esito: 1 smentita, 0 incomplete, …; 2 da rivedere`). Codice d'uscita 1 quando almeno una
  nota è da rivedere; con `--strict`, 3 quando una nota è smentita o incompleta; 2 quando il file di note c'è ma non è
  utilizzabile. `--json` dà lo stesso risultato per i programmi.
- **Note in `bcdd-editor`.** Nella Scheda, le righe con una nota mostrano un'etichetta con il suo stato; una riga smentita
  ha anche un bordo viola. Passando il puntatore sull'etichetta si vedono il motivo, la proposta e le righe citate del
  file sorgente; un clic tiene aperta l'anteprima e offre «Apri il file». Un riquadro «Note di riscontro (N)» elenca le
  note dell'entità e il riquadro «Cartelle» mostra quante note ha ogni file. L'editor si ricarica da solo quando il file
  di note cambia e non lo scrive mai.
- **Posizione di scorrimento del Banco.** La scelta di un elemento del disegno mantiene la posizione di scorrimento; la
  vista riparte dall'inizio solo quando cambiano l'entità o la vista.
- **Riquadro di approvazione riducibile.** Il riquadro «Da approvare» ha un bottone «Riduci» che lo riduce a una riga e
  «Riapri» che lo riporta com'era.

La guida di bcdd-editor (`GUIDA_EDITOR.md`, e sul sito) descrive tutto questo nella nuova sezione 7.

## [1.0-beta.9] - 2026-11-30

Nona beta di BCDD 1.0. Modifiche solo a `bcdd-editor`; il linguaggio, la grammatica e `bcdd` non cambiano (versione del
linguaggio 1.0-beta).

### Modifiche

- **Un solo registro delle decisioni per un modello in sottocartelle.** Quando non esiste ancora un registro, «Nuova
  decisione» crea `WORK_REGISTER.md` nella cartella principale (la prima aperta), non nella cartella del file che si
  approva: le sottocartelle lo trovano cercando verso l'alto, così un modello diviso in sottocartelle ha un solo registro
  e una sola numerazione. La finestra propone per primo un registro già esistente nelle cartelle aperte e avverte che
  uno nuovo ripartirebbe da D-1. I registri esistenti non vengono spostati.
- **Ricerca del registro limitata al progetto.** La ricerca di `WORK_REGISTER.md` sale dalla cartella del file fino alla
  cartella principale compresa, mai oltre. Un registro fuori da queste cartelle si raggiunge con una definizione nel file
  `.csc` o con un file di rinvio. Un registro che non si può leggere (oltre 4 MB, o non UTF-8) ferma la ricerca ed è
  mostrato come riferimento non risolto.
- **Approvare solo con una decisione nel registro.** Il bottone di approvazione è attivo solo quando il numero della
  decisione è una riga del registro. Per un numero che non c'è, il modulo offre «Nuova decisione D-n»; un numero già usato
  in un file `.csc` ma assente dal registro va scritto nel registro a mano. Il registro è riletto dal disco al clic sul
  bottone. La scelta di una decisione esistente dal menu non scrive il registro, e la sua anteprima dice quante righe in
  quanti file la decisione approva già.
- **Schermata di avvio.** Dopo la scelta delle cartelle, una schermata di avvio mostra il logo, la versione, il copyright
  e una barra di avanzamento («N di M file») mentre i file vengono caricati.
- **Limite di tempo per i comandi di `bcdd`.** Ogni comando di `bcdd` avviato dall'editor, tranne Completa, ha 30 secondi
  per rispondere (per esempio su una cartella di rete che non risponde). Scaduto il tempo, una finestra offre «Riprova»,
  che attende di nuovo lo stesso comando, e «Interrompi».
- **I file che `bcdd` non riesce a controllare sono esclusi dal controllo.** Un file che non si può leggere, che non è UTF-8 o che è
  troppo grande non blocca più l'avvio: è elencato nella finestra «File non controllati», segnato «non controllato» nel
  riquadro «Cartelle», e torna con «Ricarica» una volta corretto.
- **Azioni che scrivono più file.** Nuovo connettore fra due parti, Collega, Scollega, un nuovo connettore pubblico, una
  nuova parte, Sposta e Togli l'entità vengono eseguiti per intero oppure i file già scritti tornano com'erano; un file
  `.csc` creato dall'azione resta e il messaggio lo nomina.
- **Un file modificato fuori dall'editor non viene sovrascritto.** I moduli e i bottoni del Banco scrivono un file solo se
  è invariato rispetto a quando la finestra lo ha mostrato; altrimenti l'editor lo dice e mostra il file com'è sul disco.
- **Il tema viene ricordato** nella configurazione dell'editor (file `tema`), a partire dalla schermata di avvio.

La guida di bcdd-editor (`GUIDA_EDITOR.md`, e sul sito) descrive tutto quanto sopra.

## [1.0-beta.8] - 2026-11-29

Ottava beta di BCDD 1.0. Modifiche solo a `bcdd-editor`; il linguaggio, la grammatica e `bcdd` non cambiano (versione
del linguaggio 1.0-beta).

### Modifiche

- **Righe di un connettore che seguono lo stato dell'intestazione.** In un connettore la cui intestazione è ancora da approvare, le
  dichiarazioni `EVENT`, `STATE`, `CAPABILITY` e `TYPE` (e `DEFINE`/`SCENARIO` senza `DETAILS`) non hanno uno stato
  proprio: seguono lo stato dell'intestazione. Il conteggio della maturità le contava già come da approvare, ma la Scheda non le
  colorava e il riquadro «Da approvare» non le elencava, così un connettore poteva mostrare «1 da approvare» senza alcuna
  riga visibile. Ora prendono il colore dell'intestazione (giallo o verde, riga `STATUS` compresa), e il riquadro «Da
  approvare» le nomina e rimanda a «Approva il connettore intero». Conteggio e colori derivano dalla stessa regola.
- **Sottocartelle e cartelle ricordate.** L'insieme delle cartelle aperte è ricordato per cartella principale (la prima
  dell'elenco), nel file di configurazione dell'editor: riaprendo quella cartella, anche con `--dir` e dopo altri
  progetti, si ripristina lo stesso insieme, con le aggiunte e le rimozioni. La prima volta che si apre una cartella, le
  sue sottocartelle che contengono file `.csc` (fino a quattro livelli, escluse quelle nascoste) sono aggiunte
  automaticamente; «Aggiungi le sottocartelle» nel riquadro «Cartelle» ripete la ricerca.
- **La Scheda tiene in vista il file.** Il riquadro «Da approvare» ha un'altezza massima e scorre al suo interno, così il
  testo del file `.csc` resta visibile; la decisione del registro si sceglie da un menu a tendina di una riga, con
  ricerca per numero o titolo (mouse e tastiera).
- **Salire al contenitore.** Un bottone «↑ Contenitore» nella barra del Banco apre l'entità che contiene quella mostrata,
  nella vista da dentro, con la parte indicata; con più contenitori un menu permette di scegliere, e dentro una variante
  si seleziona la variante giusta. Il percorso in alto è ricostruito anche quando l'entità non è stata raggiunta
  passando dall'albero, se ogni livello ha un solo contenitore.

## [1.0-beta.7] - 2026-11-29

Settima beta di BCDD 1.0. Due modifiche al disegno di `bcdd-editor`; il linguaggio, la grammatica e `bcdd` non cambiano
(versione del linguaggio 1.0-beta).

### Modifiche

- **Varianti nella vista da dentro.** Per un'entità con blocchi `VARIANT`, la vista da dentro disegnava insieme le parti
  di tutte le varianti e collegava ogni parte che offre un connettore con ogni parte che lo usa, anche fra varianti
  diverse: un'entità con 7 varianti mostrava 49 linee per un connettore che ha 7 collegamenti, uno per variante, e le
  parti con lo stesso nome in varianti diverse apparivano come un unico riquadro. Ora una fila di bottoni sopra il
  disegno sceglie un'alternativa per ogni gruppo di scelte: il Banco mostra le parti comuni e quelle delle varianti
  scelte, con i soli loro collegamenti, gli stessi che `bcdd check` riporta per quella variante. Lo stato di chiusura e i
  suoi messaggi sono calcolati sulla combinazione mostrata. Dal Banco, una parte dentro una variante non si può più
  togliere, rinominare, scollegare né cambiarne il numero di copie (queste azioni avrebbero cambiato la riga di
  un'altra variante con lo stesso nome di parte); «Affida un connettore pubblico a una parte» e «Nuovo connettore fra due
  parti» offrono solo le parti comuni. Queste modifiche si fanno nel file. «+ Parte» scrive ora la nuova parte fra quelle
  comuni, non dentro l'ultima variante.
- **Connettore selezionato evidenziato.** Come l'entità selezionata ha una cornice blu, il connettore selezionato è ora
  evidenziato in blu sul Banco: linee, etichette, punti e nomi delle porte, nella vista da dentro e in quella da fuori;
  le linee degli altri connettori sono attenuate.

## [1.0-beta.6] - 2026-11-29

Sesta beta di BCDD 1.0. La grammatica ha una forma breve in più e un errore più chiaro (la versione del linguaggio resta
1.0-beta); `bcdd-editor` aggiunge un registro delle decisioni e la rinomina delle parti; si aggiunge un pacchetto per
Linux ARM a 64 bit.

### Modifiche

- **Molteplicità `[n]`.** Una parte si può scrivere `speaker : Speaker [4]`, equivalente in tutto a `[4 .. 4]` (chiusura,
  composizioni, rapporto, JSON). Una molteplicità scritta male (`[4 ..]`, `[a]`, `[]`, `[0]`, `[1 .. *]`…) dà ora l'errore
  E19 con il testo trovato e le forme corrette, invece di una riga non riconosciuta in cui la parte spariva in silenzio.
  `bcdd-editor` scrive `[n]` quando il minimo e il massimo coincidono.
- **Registro delle decisioni in `bcdd-editor`.** Il modulo «Approva» offre un menu delle decisioni del `WORK_REGISTER.md`
  del progetto (numero e titolo breve, con ricerca), oppure una finestra «Nuova decisione» con sei campi (numero, data,
  chi decide, che cosa si approva, perché, stato), precompilati dove possibile: l'editor scrive la riga nel registro e
  poi approva. Senza registro, ne crea uno accanto al file `.csc`, nella lingua dell'editor.
- **File di rinvio al registro.** Un `WORK_REGISTER.md` può contenere solo la riga `[Registro delle decisioni]: percorso.md`
  e rimandare al registro ufficiale in un'altra cartella (percorso relativo, assoluto o, su Windows, di rete). L'editor
  può scrivere il rinvio («Il registro è in un'altra cartella…»).
- **Rinomina delle parti insieme all'entità.** Quando si rinomina un'entità, l'editor propone di rinominare anche le parti
  che prendono il suo nome con l'iniziale minuscola (`measuringSpeaker : MeasuringSpeaker` → `exciterSpeaker`), tutte
  selezionate; `bcdd rename` non cambia.
- **Segni di maturità colorati:** grigio (vuota), giallo (bozza), metà verde e metà giallo (approvata in parte), verde
  (approvata).
- **Versione** nel titolo della finestra dell'editor e in `bcdd --version` (`-V`).

## [1.0-beta.5] - 2026-11-29

Quinta beta di BCDD 1.0. Il linguaggio e la grammatica non cambiano (versione 1.0-beta); questa release aggiunge a
`bcdd-editor` un indicatore di maturità e corregge due problemi di disposizione.

### Modifiche

- **Indicatore di maturità.** Ogni connettore ed entità mostra a che punto è il suo contratto: ○ vuoto (solo
  l'intestazione e lo scopo), ◔ bozza (righe contrattuali, nessuna approvata), ◑ approvata in parte, ● approvata. Il
  segno segue il nome nell'albero (anche per i connettori non usati), nei riquadri delle parti e sui nomi dei connettori
  del Banco; la Scheda mostra un riepilogo con il numero di righe approvate, di righe da approvare e di righe non
  riconosciute, e delle promesse e dei presupposti formali e verbali. È calcolato da ciò che riporta `bcdd check`: per
  un'entità contano solo le sue promesse, non i suoi connettori e le sue parti.
- **Le voci lunghe degli elenchi vanno a capo.** Nei moduli con un elenco (connettori pubblici, «Metti dentro», «Sposta
  in», «Collega a», cartelle, rinomina) una voce che richiede due righe ora cresce in altezza invece di sovrapporsi alla
  successiva.
- **Posizione di scorrimento mantenuta.** Dopo ogni scelta nella revisione di Completa (Accetta, Scarta, Salta…) la
  Scheda, il Banco e l'albero mantengono la posizione di scorrimento invece di tornare in cima.
- **Formulazione:** «Banco» nel suggerimento inglese di «Sposta prima» / «Sposta dopo».

## [1.0-beta.4] - 2026-11-28

Quarta beta di BCDD 1.0. Il linguaggio e la grammatica non cambiano (versione 1.0-beta); questa release aggiunge
funzioni di modifica a `bcdd-editor` e rende `bcdd refine` più tollerante verso la risposta del modello.

### Modifiche

- **Copie delle parti nell'editor.** La molteplicità di una parte (`parte : Entità [m .. n]`) si può scrivere quando la
  parte viene aggiunta (campi «Copie: da … a …») e cambiare o togliere in seguito con «Copie della parte…».
- **Un connettore pubblico, più parti.** «Affida un connettore pubblico a una parte» offre ora anche i connettori già
  affidati, verso le parti che non li hanno ancora; si disegna un filo per ogni parte.
- **Riordino delle parti sul Banco.** «Sposta prima» e «Sposta dopo» scambiano una parte con la precedente o con la successiva nel
  file (entro lo stesso segmento di `VARIANT`); il Banco segue il nuovo ordine. L'ordine delle parti non cambia il significato.
- **`bcdd refine`.** Nella risposta del modello linguistico, una chiave di elenco mancante (`domande`, `proposte`, `nuove_csc`,
  `sostituzioni`, `interfaccia`) vale come elenco vuoto invece di rendere illeggibile l'intera risposta; `formato` resta
  obbligatorio.
- **Formulazione dei messaggi** rivista in italiano e in inglese.

## [1.0-beta.3] - 2026-11-28

Terza beta di BCDD 1.0. Il linguaggio e la grammatica non cambiano (versione 1.0-beta); questa release aggiunge una guida
all'uso e nuove funzioni a `bcdd-editor`, e un comando a `bcdd`.

### Modifiche

- **Guida di `bcdd-editor`**, in italiano e in inglese, con schermate: <https://bcdd.nolisoft.it/it/guida-editor/>
  (sorgenti `GUIDA_EDITOR.md` e `GUIDA_EDITOR.en.md` nel repository).
- **Riferimenti nell'editor.** Riferimenti interni (un nome dichiarato nelle cartelle, in una stringa o in un commento porta
  al suo blocco) ed esterni (rimandi a sezioni di documenti Markdown e a decisioni, mostrati in
  un'anteprima); i riferimenti non risolti sono contati e non bloccano mai il salvataggio né l'approvazione.
- **Primo numero di decisione libero.** Nell'approvazione l'editor mostra il primo numero `D-nnn` libero: uno più del
  numero più alto nel registro delle decisioni del progetto e nelle righe `RATIFIED BY` delle cartelle aperte.
- **Rinomina nell'editor.** Il comando «Rinomina» rinomina connettori, entità, parti e identificatori: prima
  un'anteprima, poi la scrittura; una rinomina interrotta si può ripristinare.
- **`bcdd rename`.** Rinomina un nome in tutti i file CSC delle cartelle, con un'anteprima (`--dry-run`) e lo stesso esito
  di `check --strict` richiesto prima e dopo.
- **Messaggi più chiari** nell'editor e in `bcdd`, in italiano e in inglese.

## [1.0-beta.2] - 2026-11-26

Seconda beta di BCDD 1.0. Il linguaggio e la grammatica non cambiano (versione 1.0-beta); questa release modifica
`bcdd-editor` e aggiunge documenti al repository.

### Modifiche

- **`bcdd-editor` lavora su più cartelle.** Avviato senza `--dir`, apre la finestra di scelta della cartella del sistema
  (su Windows la finestra in stile Esplora risorse, con percorsi di rete, barra dell'indirizzo per i percorsi scritti e
  selezione multipla; su Linux la finestra GTK, anch'essa con percorsi scritti e selezione multipla). Le cartelle si
  aggiungono e si tolgono dalla finestra, l'insieme è ricordato e `--dir` si può ripetere sulla riga di comando. I file
  sono elencati per cartella, ogni cartella è passata a `bcdd` con `--dir` e un file nuovo è creato nella cartella
  selezionata.
- **Manuale nella radice del repository**, in inglese (`MANUALE_BCDD.en.md`) e in italiano (`MANUALE_BCDD.md`), accanto
  alla grammatica.
- **Profili dei subagenti di Claude Code** in `claude-code/agents/`: `bcdd-csc-author` scrive file CSC e li controlla con
  `bcdd`; `bcdd-csc-reviewer` li rivede per ciò che `bcdd check` non vede, senza modificarli. CC BY 4.0.
- **`CITATION.cff`** per citare BCDD.

`bcdd` in sé non cambia.

## [1.0-beta] - 2026-11-26

Prima release pubblica di BCDD (*Behavioural Contract-Driven Design*), un linguaggio per scrivere il comportamento di un
sistema come contratti: un *capability state contract* (CSC) per file.

È una **beta**: il linguaggio e i programmi funzionano, ma non sono ancora stati provati abbastanza su casi reali. Si
cercano sperimentatori: vedere le [Discussions](https://github.com/paolonoli/bcdd/discussions) e
[`CONTRIBUTING.md`](https://github.com/paolonoli/bcdd/blob/main/CONTRIBUTING.md).

### Contenuto

- `bcdd`, il programma a riga di comando: `new`, `check`, `refine`, `ratify`.
- `bcdd-editor`, una finestra per modificare i file CSC, che si appoggia a `bcdd`. Avviato senza `--dir` (per esempio con un doppio
  clic), chiede la cartella che contiene i file CSC e la ricorda.
- Il manuale e la grammatica, in inglese e in italiano, in `doc/`.

I messaggi di `bcdd` sono in inglese per impostazione predefinita, in italiano con `--lang it` o `BCDD_LANG=it`.
`bcdd-editor` senza queste impostazioni segue la lingua del sistema.

[Non ancora rilasciato]: https://github.com/paolonoli/bcdd/compare/v1.0-beta.11...HEAD
[1.0-beta.11]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.11
[1.0-beta.10]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.10
[1.0-beta.9]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.9
[1.0-beta.8]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.8
[1.0-beta.7]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.7
[1.0-beta.6]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.6
[1.0-beta.5]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.5
[1.0-beta.4]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.4
[1.0-beta.3]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.3
[1.0-beta.2]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.2
[1.0-beta]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta
