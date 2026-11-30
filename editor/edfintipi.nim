# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Noli Paolo
# 007:2:1 edfintipi: i tipi dell'interfaccia fra `edfinestra` e il livello di piattaforma. Il livello è uno solo per eseguibile:
# `edgtkfin` (GTK3 + WebKit2GTK 4.1, Linux) oppure `edwebview2` (WebView2, Windows); entrambi offrono le stesse procedure, le sole che
# `edfinestra` usa per la finestra, la vista web e i processi. Nessuna chiusura: gli ascoltatori sono procedure `nimcall` senza ambiente.
import std/strutils
when defined(bcddEditorProva): import std/os
type
  RispostaJs* = proc(valore: string, haValore: bool, errore: string, dato: int) {.nimcall.}
    ## Come è finita una valutazione di JavaScript nella pagina: `valore` è il risultato in testo (se `haValore`), `errore` il messaggio
    ## se la pagina ha lanciato un'eccezione, `dato` il numero passato a `valuta`.
  FineProcesso* = proc(uscita, errori: string, codice: int, segnalato: bool) {.nimcall.}
    ## La fine del processo asincrono: standard output, standard error, codice d'uscita (255 se non è uscito da sé) e se è morto per un segnale.
  Gestori* = object
    ## Quello che la finestra vuole sapere dalla vista.
    messaggio*: proc(testo: string) {.nimcall.}     ## un messaggio della pagina, come JSON in testo
    attiva*: proc(attiva: bool) {.nimcall.}         ## la finestra è diventata attiva o inattiva
    caricata*: proc() {.nimcall.}                   ## la pagina è stata caricata (una volta)
    chiusa*: proc() {.nimcall.}                     ## la finestra è stata chiusa dalla persona
  Scheda* = object
    ## Come aprire la finestra.
    titolo*: string
    html*: string                                   ## la pagina, senza i programmi JavaScript
    script*: seq[string]                            ## i programmi JavaScript da eseguire a pagina costruita, in ordine
    giorno*: bool                                   ## il tema ricordato è «giorno»: il colore di fondo della vista prima del disegno lo segue
    dimensioniProva*: string                        ## solo la versione di prova: "LxA" (BCDD_EDITOR_PROVA_DIM), vuoto per quella di partenza

  Scelta* = object
    ## La scelta della finestra di cartelle. `ok` falso: il display non si apre. `cartelle`: i percorsi locali scelti (vuoto = annullato).
    ## `rifiutate`: le cartelle scelte che non hanno un percorso locale (di rete e non montate), con l'indirizzo che il sistema dà.
    ok*: bool
    cartelle*: seq[string]
    rifiutate*: seq[string]

proc dividiElenco*(s: string): seq[string] =
  ## L'elenco delle cartelle di un gancio di prova: separate da `|`, senza voci vuote.
  for p in s.split('|'):
    if p.len > 0: result.add p

proc sceltaDaGancio*(finta: string): Scelta =
  ## Solo la versione di prova: la scelta dell'ambiente (cartelle separate da `|`; `-` annulla; una voce che comincia con `!` è una cartella
  ## senza percorso locale, come una di rete non montata).
  result.ok = true
  if finta == "-": return
  for p in dividiElenco(finta):
    if p[0] == '!': result.rifiutate.add p[1 .. ^1] else: result.cartelle.add p

# 007:2:2 il tempo massimo dei comandi `bcdd` che la finestra aspetta. Il livello di piattaforma aspetta il processo fino al limite
# (30 s per lancio, orologio monotono); allo scadere mostra una finestra di dialogo nativa e modale con «Riprova» e «Interrompi» (il ciclo della pagina è fermo
# dentro il lancio: una finestra della pagina non si disegnerebbe, LESSON-TECH-053).
type
  EsitoLancio* = enum
    elNormale                     ## il processo è finito (entro il limite o dopo «Riprova»)
    elInterrotto                  ## la persona ha scelto «Interrompi» e il processo era ancora vivo: è stato fermato (o abbandonato)
    elInterrottoFinito            ## «Interrompi», ma intanto il processo era finito: il suo esito è vero (TM6)

var
  attesaBcdd*: bool               ## TM9: dentro un lancio, anche con la finestra di dialogo aperta: i messaggi della pagina e il cambio di fuoco non si eseguono
  esitoLancio*: EsitoLancio       ## com'è finito l'ultimo `lanciaSincrono`
  inApertura*: bool               ## TM7: dal primo `check` del caricamento al primo disegno del modello: «Interrompi» chiude l'editor

const limiteLancioPredefinitoMs* = 30_000

when defined(bcddEditorProva):
  var sequenzaAttesa = getEnv("BCDD_EDITOR_PROVA_ATTESA")          # nomi solo nella versione di prova (TM10)

  proc limiteLancioMs*(): int =
    ## Il limite di un lancio in millisecondi: 30 000; la versione di prova lo legge da BCDD_EDITOR_PROVA_LIMITE.
    result = limiteLancioPredefinitoMs
    let v = getEnv("BCDD_EDITOR_PROVA_LIMITE")
    if v.len > 0:
      try:
        let n = parseInt(v)
        if n > 0: result = n
      except ValueError: discard

  proc rispostaAttesaProva*(): char =
    ## La risposta alla finestra di dialogo: la prossima lettera di BCDD_EDITOR_PROVA_ATTESA (`R` Riprova, `I` Interrompi); finita la sequenza, `I`.
    if sequenzaAttesa.len == 0: return 'I'
    result = if sequenzaAttesa[0] == 'R': 'R' else: 'I'
    sequenzaAttesa = sequenzaAttesa[1 .. ^1]

  proc messaggioProvaAttesa*(): string =
    ## TM9/AC-640: un messaggio della pagina (JSON) che la prova consegna al programma mentre la finestra di dialogo è aperta.
    getEnv("BCDD_EDITOR_PROVA_MSG_ATTESA")
else:
  proc limiteLancioMs*(): int = limiteLancioPredefinitoMs
  proc rispostaAttesaProva*(): char = 'I'
  proc messaggioProvaAttesa*(): string = ""

proc secondiDi*(ms: int): int = max(1, (ms + 500) div 1000)
