# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Noli Paolo
# 011:1:2: il registro e il rinvio nuovi vanno nella cartella del progetto (U3a), non sempre nella cartella del `.csc`.
# 011:1:1 edreg: scrivere una decisione nel registro (§6.6.3-§6.6.5, §6.7.3-§6.7.4..).
# Funzioni senza GTK, così le regole F, W, V si provano senza finestra. Tutto sta nella riga che l'editor aggiunge al registro
# (F1-F4) e, se serve, nel file di rinvio (V16, V17): niente altro si scrive. La scrittura è `safeReplace` di bcdd (tutto o niente).
# La risoluzione del registro (G1, G2, rinvio) è di edrif: qui la si rifà sul disco al momento di scrivere (W5, V10).
import std/[json, strutils, tables, os, sets, unicode]
import ../src/bcddsafe
import edrif, edtesti

type
  Nuova* = object
    ## I campi della finestra «Nuova decisione» (§6.6.3), com'è arrivato dalla pagina; `stato` è chiuso | aperto | incorso.
    id*, data*, chi*, cosa*, perche*, stato*: string
    rinvio*: string                    ## V13: il file del registro scelto (percorso assoluto); "" se il registro si crea nella cartella (U3)
  Ganci* = object
    ## Solo per le prove: ciò che succede fra la rilettura di W5 e la sostituzione (AC-503, AC-518, AC-530).
    dopoRilettura*: proc(dove: string) {.closure.}
    dopoRinvio*: proc() {.closure.}
    falliscaRiga*: bool                ## la scrittura della riga nel registro fallisce, dopo il rinvio (AC-530)
  EsitoReg* = object
    ok*: bool
    errore*: string                    ## il rifiuto, nella lingua dell'editor
    libero*: int                       ## se l'ID è stato preso nel frattempo: il nuovo primo libero (W5), altrimenti 0
    registro*: string                  ## il file in cui è finita la riga (assoluto)
    mostra*: string                    ## lo stesso, come lo vede la persona
    rinvioScritto*: string             ## il percorso scritto nel rinvio, se l'editor ne ha scritto uno
    rinvioFatto*: bool                 ## il rinvio è stato scritto (anche se poi la riga non lo è stata)
    creato*: bool                      ## il registro non c'era ed è stato creato (U5)

# ---- i campi (W1, W2, W3, §6.6.3)

proc senzaFineRiga*(s: string): (string, bool) =
  ## W2: ogni fine riga (LF, CR, CR LF) e ogni tabulatore diventano uno spazio; gli altri caratteri di controllo (U+0000-U+001F, U+007F)
  ## sono rifiutati (secondo valore falso); gli spazi ai bordi si tolgono.
  var r = ""
  var i = 0
  while i < s.len:
    let c = s[i]
    if c == '\r':
      r.add ' '
      if i + 1 < s.len and s[i + 1] == '\n': inc i
    elif c in {'\n', '\t'}: r.add ' '
    elif ord(c) < 32 or ord(c) == 127: return ("", false)
    else: r.add c
    inc i
  (r.strip(chars = {' '}), true)

proc escapeBarre*(s: string): string =
  ## W1: ogni barra verticale diventa barra rovesciata e barra verticale.
  s.replace("|", "\\|")

proc dataValida*(d: string): bool =
  ## `AAAA-MM-GG`, una data che esiste nel calendario.
  if d.len != 10 or d[4] != '-' or d[7] != '-': return false
  for k in [0, 1, 2, 3, 5, 6, 8, 9]:
    if d[k] notin {'0'..'9'}: return false
  let a = parseInt(d[0 ..< 4])
  let m = parseInt(d[5 ..< 7])
  let g = parseInt(d[8 ..< 10])
  if a < 1 or m < 1 or m > 12 or g < 1: return false
  let bisestile = (a mod 4 == 0 and a mod 100 != 0) or a mod 400 == 0
  let giorni = [31, (if bisestile: 29 else: 28), 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
  g <= giorni[m - 1]

proc idValido*(s: string): bool =
  ## K1 senza qualificatore: `D-` e da 1 a 6 cifre.
  if not s.startsWith("D-") or s.len < 3 or s.len > 8: return false
  for c in s[2 .. ^1]:
    if c notin {'0'..'9'}: return false
  true

proc statoScritto*(canonico, lingua: string): string =
  ## Q3, Q4: lo stato nella lingua del registro.
  case canonico
  of "chiuso": (if lingua == "en": "Closed" else: "Chiuso")
  of "aperto": (if lingua == "en": "Open" else: "Aperto")
  of "incorso": (if lingua == "en": "In progress" else: "In corso")
  else: ""

proc campiPuliti*(n: Nuova): (Nuova, string) =
  ## §6.6.3, W2, W3: i campi dopo W2, o il rifiuto (la frase nella lingua dell'editor). Non guarda il registro.
  var r = n
  r.id = n.id.strip
  r.data = n.data.strip
  if not idValido(r.id): return (r, tx(kRegIdNonValido))
  if not dataValida(r.data): return (r, tx(kRegDataNonValida))
  if r.stato notin ["chiuso", "aperto", "incorso"]: return (r, tx(kRegStatoNonValido))
  proc uno(x: string, nome: string, massimo: int, dest: var string): string =
    let (t, ok) = senzaFineRiga(x)
    if not ok: return tx(kRegCarattereControllo, nome)
    if t.len == 0: return tx(kRegCampoVuoto, nome)
    if t.runeLen > massimo: return tx(kRegCampoLungo, nome, massimo)
    dest = t
    ""
  var e = uno(n.chi, tx(kRegCampoChi), 60, r.chi)
  if e.len > 0: return (r, e)
  e = uno(n.cosa, tx(kRegCampoCosa), 2000, r.cosa)
  if e.len > 0: return (r, e)
  e = uno(n.perche, tx(kRegCampoPerche), 1000, r.perche)
  if e.len > 0: return (r, e)
  (r, "")

# ---- la riga e il file nuovo (F1, F2, U5)

proc colonne*(lingua: string): string =
  if lingua == "en": "| id | type | subject | status | authoritative source | closing evidence | opened | last checked |"
  else: "| id | tipo | oggetto | stato | fonte autoritativa | prova di chiusura | aperto | ultimo riscontro |"

proc separatoreColonne*(): string = "|---|---|---|---|---|---|---|---|"

proc rigaDecisioneNuova*(n: Nuova, lingua: string): string =
  ## F2: `| ID | decisione | DATA, CHI: COSA | STATO | PERCHÉ | registrata da bcdd-editor | DATA | DATA |`; `n` ha già i campi puliti (campiPuliti).
  let tipo = if lingua == "en": "decision" else: "decisione"
  let prova = if lingua == "en": "recorded by bcdd-editor" else: "registrata da bcdd-editor"
  "| " & n.id & " | " & tipo & " | " & n.data & ", " & escapeBarre(n.chi) & ": " & escapeBarre(n.cosa) & " | " & statoScritto(n.stato, lingua) &
    " | " & escapeBarre(n.perche) & " | " & prova & " | " & n.data & " | " & n.data & " |"

proc testoRegistroNuovo*(lingua, oggi, riga: string): string =
  ## U5: il file nuovo, UTF-8 con LF, nella lingua `lingua`.
  if lingua == "en":
    "# WORK_REGISTER — decision register\n\nCreated by bcdd-editor on " & oggi &
      ". Every row that starts with «| D-» is a decision (BcddTool/DESIGN_RIFERIMENTI.md §6.4).\n\n" &
      colonne("en") & "\n" & separatoreColonne() & "\n" & riga & "\n"
  else:
    "# WORK_REGISTER — registro delle decisioni\n\nCreato da bcdd-editor il " & oggi &
      ". Ogni riga che comincia con «| D-» è una decisione (BcddTool/DESIGN_RIFERIMENTI.md §6.4).\n\n" &
      colonne("it") & "\n" & separatoreColonne() & "\n" & riga & "\n"

proc fineRigaDi*(testo: string): string =
  ## W8: CR LF se la prima riga del file finisce con CR LF, altrimenti LF.
  let k = testo.find('\n')
  if k > 0 and testo[k - 1] == '\r': "\r\n" else: "\n"

proc cellaPiu1(c: string): string =
  let t = c.strip
  if t.len == 0 or not t.allCharsInSet({'0'..'9'}): return c
  let a = c.find(t)
  c[0 ..< a] & $(parseInt(t) + 1) & c[a + t.len .. ^1]

proc aggiornaConteggi(parti: var seq[string], stato: string) =
  ## W9: la tabella `| Aperto | In corso | Chiuso | Superato | Totale |` (o inglese), la riga di separazione, la riga di cinque numeri:
  ## +1 nella colonna dello stato e in Totale. Solo incremento; se la forma non è esattamente questa non si tocca niente.
  proc senzaCoda(s: string): string = s.strip(leading = false, chars = {'\r', ' ', '\t'})
  for i in 0 ..< parti.len - 2:
    let h = senzaCoda(parti[i])
    if h != "| Aperto | In corso | Chiuso | Superato | Totale |" and h != "| Open | In progress | Closed | Superseded | Total |": continue
    let sep = senzaCoda(parti[i + 1])
    if not sep.startsWith("|") or sep.strip(chars = {'|', '-', ':', ' '}).len != 0: continue
    let cel = parti[i + 2].split('|')
    if cel.len != 7 or cel[0].strip.len != 0 or cel[6].strip(chars = {'\r', ' ', '\t'}).len != 0: continue
    var tuttiNumeri = true
    for k in 1 .. 5:
      if cel[k].strip.len == 0 or not cel[k].strip.allCharsInSet({'0'..'9'}): tuttiNumeri = false
    if not tuttiNumeri: continue
    let col = case stato
      of "aperto": 1
      of "incorso": 2
      of "chiuso": 3
      else: 0
    if col == 0: return
    var nuovo = cel
    nuovo[col] = cellaPiu1(cel[col])
    nuovo[5] = cellaPiu1(cel[5])
    parti[i + 2] = nuovo.join("|")
    return

proc conRigaAggiunta*(testo: string, ultimaRiga: int, riga, stato: string): string =
  ## W4, W8, W9: la riga nuova subito dopo l'ultima riga di decisione, con il fine riga del file; i conteggi aggiornati se la tabella c'è;
  ## il resto del file byte per byte.
  var parti = testo.split('\n')
  let crlf = fineRigaDi(testo) == "\r\n"
  aggiornaConteggi(parti, stato)
  if ultimaRiga == parti.len - 1:
    # l'ultima riga del file non finisce con un fine riga: se ne aggiunge uno prima, e la nuova non ne ha (come il file)
    if crlf and not parti[^1].endsWith("\r"): parti[^1].add "\r"
    parti.add riga
  else:
    parti.insert(riga & (if crlf: "\r" else: ""), ultimaRiga + 1)
  parti.join("\n")

proc testoRinvio*(percorso, lingua: string): string =
  ## V16: il file di rinvio nuovo (UTF-8, LF): titolo, riga vuota, la frase, riga vuota, la riga di rinvio.
  if lingua == "en":
    "# WORK_REGISTER — pointer\n\nThe decision register of this folder is " & percorso & " (BcddTool/DESIGN_RIFERIMENTI.md §6.7).\n\n[Decision register]: " & percorso & "\n"
  else:
    "# WORK_REGISTER — rinvio\n\nIl registro delle decisioni di questa cartella è " & percorso & " (BcddTool/DESIGN_RIFERIMENTI.md §6.7).\n\n[Registro delle decisioni]: " & percorso & "\n"

proc righeAggiunteRinvio*(percorso, lingua: string): seq[string] =
  ## V17: ciò che si aggiunge in fondo a un `WORK_REGISTER.md` senza decisioni: riga vuota, la frase, riga vuota, la riga di rinvio.
  let t = testoRinvio(percorso, lingua).split('\n')
  @["", t[2], "", t[4]]

proc conRinvioAggiunto*(testo, percorso, lingua: string): string =
  ## V17, W8: le righe di V17 in fondo, con il fine riga del file; il resto uguale byte per byte.
  let eol = fineRigaDi(testo)
  result = testo
  if result.len > 0 and not result.endsWith("\n"): result.add eol
  for r in righeAggiunteRinvio(percorso, lingua): result.add r & eol

# ---- i controlli sul file scelto (V14)

proc controllaRinvioScelto*(scelto, dirProgetto: string): string =
  ## V14 (0.8: `dirProgetto` è la cartella del progetto, U3a; senza principale è quella del `.csc`): "" se il file scelto è un registro valido per un rinvio, altrimenti il codice del motivo
  ## (`non_md`, `assente`, `grande`, `utf8`, `senza_decisioni`, `a_rinvio`, `stesso`). Rilegge dal disco (azzera la memoria di edrif).
  if not scelto.toLowerAscii.endsWith(".md") or scelto.len <= 3: return "non_md"
  if not fileExists(scelto): return "assente"
  azzeraRif()
  let r = leggiRegistro(scelto)
  if not r.leggibile: return (if r.motivoNo.len > 0: r.motivoNo else: "assente")
  var stesso = false
  try: stesso = expandFilename(scelto) == (if fileExists(dirProgetto / "WORK_REGISTER.md"): expandFilename(dirProgetto / "WORK_REGISTER.md") else: "")
  except OSError: discard
  if stesso: return "stesso"
  if r.rinvii.len > 0: return "a_rinvio"
  if r.voci.len == 0: return "senza_decisioni"
  ""

proc testoRifiutoRinvio*(codice: string): string =
  case codice
  of "non_md": tx(kRinvioNonMd)
  of "assente": tx(kRinvioAssente)
  of "grande": tx(kRinvioGrande)
  of "utf8": tx(kRinvioUtf8)
  of "senza_decisioni": tx(kRinvioNoDecisioni)
  of "a_rinvio": tx(kRinvioARinvio)
  of "stesso": tx(kRinvioStesso)
  else: tx(kRinvioPercorso)

# ---- il rifiuto di un piano (U2-U4)

proc testoMotivoPiano(m: JsonNode): string =
  case m["cod"].getStr
  of "u2_dir": tx(kRegDirNonEsiste, m["a"].getStr)
  of "u4": tx(kRegU4, m["a"].getStr)
  of "g1_vuoto": tx(kRegG1Vuoto, m["a"].getStr)
  else:
    let e = m["err"]
    tx(kRegNonValido, e["cod"].getStr & (if e["a"].getStr.len > 0 and e["cod"].getStr in ["RF-11", "RF-12"]: " " & e["a"].getStr else: ""))

# ---- la scrittura

proc scriviSicuro(path, contenuto, atteso: string, attesoEsiste: bool): string =
  ## W6: tutto o niente (`safeReplace`). "" se riuscita, altrimenti la frase del rifiuto.
  var perche = ""
  let r = safeReplace(path, contenuto, atteso, attesoEsiste, perche)
  case r
  of wrOk: ""
  of wrChanged: tx(kRegCambiato)
  of wrMultiLink: tx(kRegNonScrivo, path, "più collegamenti fisici")
  of wrJournal: tx(kRegNonScrivo, path, "giornale di rinomina")
  of wrFailed: tx(kRegNonScrivo, path, perche)

proc copiaDiSicurezza(path, testo: string): string =
  ## W7: il testo che c'era, byte per byte, in `path.prima`, sovrascritto a ogni registrazione.
  try:
    writeFile(path & ".prima", testo)
    ""
  except CatchableError:
    tx(kRegCopiaNo, path & ".prima")

proc passoDi(fin: seq[FileIn], file: string, parole: openArray[string], sis: SistemaRif, principale: string): (Passo, HashSet[int], bool) =
  ## Il passo del file e i numeri usati dal suo registro (P2), sul disco com'è adesso.
  azzeraRif()
  var passi: seq[Passo]
  var mio = -1
  for f in fin:
    passi.add passoFile(f, parole, sis, principale)
    if f.nome == file: mio = passi.len - 1
  if mio < 0: return (Passo(), initHashSet[int](), false)
  let usati = usatiPerChiave(passi)
  (passi[mio], usati.getOrDefault(chiaveScrittura(passi[mio]), initHashSet[int]()), true)

proc registra*(fin: seq[FileIn], file: string, n: Nuova, oggi: string, parole: openArray[string], lingEd: string, atteso: string,
               g: Ganci = Ganci(), sis = sistemaCorrente(), principale = ""): EsitoReg =
  ## §6.6.5 e §6.7.4: rilegge dal disco, rifà i controlli (W5), scrive la riga (W6-W9) e, con `n.rinvio`, prima il file di rinvio (V16-V18).
  ## `fin`: i file `.csc` come l'editor li ha letti adesso (`FileIn`); `file`: quello che si approva; `atteso`: il file del registro che la pagina
  ## mostrava (il suo `scrive.dove`), per accorgersi di un registro cambiato fra la finestra e la scrittura (V10). `lingEd`: it | en (U5, V16).
  ## `principale`: la cartella principale assoluta (U3a, 0.8), o "": il registro nuovo e il rinvio nuovo stanno nella cartella del progetto.
  var campi = Nuova()
  block:
    let (r, e) = campiPuliti(n)
    if e.len > 0: return EsitoReg(errore: e)
    campi = r
  var (passo, usati, trovato) = passoDi(fin, file, parole, sis, principale)
  if not trovato: return EsitoReg(errore: tx(kNonTrovoNelFile, file))
  let dirProg = passo.dirProgetto                     # U3a: dove vanno il registro nuovo e il rinvio
  var rinvioScrittoFatto = false
  var percorsoRinvio = ""
  proc doppio(e: string): EsitoReg =
    ## un rifiuto dopo che il rinvio è stato scritto: il rinvio resta e il messaggio lo dice (V18)
    if rinvioScrittoFatto: EsitoReg(errore: tx(kRegRinvioScritto, percorsoRinvio, e), rinvioFatto: true, rinvioScritto: percorsoRinvio)
    else: EsitoReg(errore: e)
  let piano0 = pianoScrittura(passo.ris)
  # ---- V12-V18: il registro è in un'altra cartella
  if n.rinvio.len > 0:
    if not piano0.offriRinvio: return EsitoReg(errore: tx(kRegRinvioNonOfferto))
    let cod = controllaRinvioScelto(n.rinvio, dirProg)
    if cod.len > 0: return EsitoReg(errore: testoRifiutoRinvio(cod))
    var scelto = n.rinvio
    try: scelto = expandFilename(n.rinvio)
    except OSError: discard
    let (okP, perc, _) = percorsoRinvioScritto(dirProg, scelto, sis)       # V15: relativo alla cartella del file di rinvio, cioè del progetto
    if not okP: return EsitoReg(errore: tx(kRinvioPercorso))
    percorsoRinvio = perc
    let wr = dirProg / "WORK_REGISTER.md"
    var err = ""
    if piano0.stato == "rifiuto":
      # U4: un WORK_REGISTER.md senza decisioni né rinvio: si aggiunge in fondo, mai si sostituisce (V17)
      var vecchio = ""
      try: vecchio = readFile(wr)
      except CatchableError: return EsitoReg(errore: tx(kRegNonLeggo, wr))
      let nuovoT = conRinvioAggiunto(vecchio, perc, lingEd)
      err = copiaDiSicurezza(wr, vecchio)
      if err.len == 0: err = scriviSicuro(wr, nuovoT, vecchio, true)
    else:
      err = scriviSicuro(wr, testoRinvio(perc, lingEd), "", false)
    if err.len > 0: return EsitoReg(errore: err)
    rinvioScrittoFatto = true
    if g.dopoRinvio != nil: g.dopoRinvio()
    # V18: il ricalcolo con G2 deve dare il file scelto
    let (p2, u2, t2) = passoDi(fin, file, parole, sis, principale)
    if not t2: return doppio(tx(kNonTrovoNelFile, file))
    passo = p2
    usati = u2
    let pi2 = pianoScrittura(p2.ris)
    var chiaveScelta = scelto
    try: chiaveScelta = expandFilename(scelto)
    except OSError: discard
    if pi2.stato != "ok" or p2.ris.reg == nil or p2.ris.reg.chiave != chiaveScelta:
      return doppio(tx(kRegRinvioNonRisulta, if pi2.stato == "ok": pi2.mostra else: "-"))
  else:
    # V10: il registro finale è ancora quello che la pagina mostrava?
    if atteso.len > 0 and piano0.dove != atteso: return EsitoReg(errore: tx(kRegCambiato))
  let piano = pianoScrittura(passo.ris)
  if piano.stato == "rifiuto": return doppio(testoMotivoPiano(piano.motivo))
  # W5: l'ID non si riusa (K3: per valore), né come riga né come RATIFIED BY dei file che usano lo stesso registro
  let valore = parseInt(campi.id[2 .. ^1])
  if valore in usati:
    return EsitoReg(errore: tx(kRegIdUsato, campi.id, "D-" & $primoLibero(usati)), libero: primoLibero(usati))
  var lingua = lingEd
  var testoVecchio = ""
  var esiste = false
  if piano.stato == "ok":
    let reg = passo.ris.reg
    if not reg.leggibile: return doppio(tx(kRegNonLeggo, reg.percorso))
    lingua = reg.lingua                                   # Q3: la lingua del registro, non quella dell'editor
    testoVecchio = reg.testo
    esiste = true
  let riga = rigaDecisioneNuova(campi, lingua)
  var nuovoTesto = ""
  if piano.stato == "ok":
    nuovoTesto = conRigaAggiunta(testoVecchio, passo.ris.reg.ultimaRiga, riga, campi.stato)
  else:
    nuovoTesto = testoRegistroNuovo(lingua, oggi, riga)
  if g.dopoRilettura != nil: g.dopoRilettura(piano.dove)
  if g.falliscaRiga: return doppio(tx(kRegNonScrivo, piano.dove, "prova"))
  if esiste:
    let e = copiaDiSicurezza(piano.dove, testoVecchio)
    if e.len > 0: return doppio(e)
  let e = scriviSicuro(piano.dove, nuovoTesto, testoVecchio, esiste)
  if e.len > 0: return doppio(e)
  azzeraRif()                                              # W12: il registro si rilegge
  EsitoReg(ok: true, registro: piano.dove, mostra: piano.mostra, rinvioScritto: percorsoRinvio, rinvioFatto: rinvioScrittoFatto, creato: piano.stato == "crea")

proc altreSenzaRegistro*(fin: seq[FileIn], file: string, parole: openArray[string], sis = sistemaCorrente(), principale = ""): bool =
  ## U6, S18: dopo la creazione di un registro, vero se fra le cartelle aperte ce n'è almeno una che ancora non trova alcun registro (G3): per loro «unico»
  ## vale per file `.csc`, e va detto. (0.8) Le cartelle sotto la cartella del progetto lo trovano salendo (U6) e non contano.
  azzeraRif()
  var mia = ""
  for f in fin:
    if f.nome == file: mia = f.dir
  for f in fin:
    if f.dir == mia: continue
    let p = passoFile(f, parole, sis, principale)
    if p.ris.reg == nil and p.ris.errore == nil and p.ris.g1Crea.len == 0 and p.ris.g1Dir.len == 0: return true

proc cartellaDelRegistro*(fin: seq[FileIn], file: string, sis = sistemaCorrente(), principale = ""): string =
  ## U7 (0.8): CARTELLA, la cartella del progetto di `file` relativa alla cartella del `.csc`; `.` se coincide.
  for f in fin:
    if f.nome == file:
      let d = cartellaProgetto(principale, f.dir, sis)
      let r = relativePath(d, f.dir).replace('\\', '/')
      return if r.len == 0: "." else: r
  "."

# ---- (CP14, CP15): il registro che la copia per una nuova progettazione usa e la sua prossima decisione

type
  RegistroCopia* = object
    ## Il registro finale di un file `.csc` come lo userebbe «Approva»: `stato` è `ok` (c'è un registro con le sue decisioni), `senza` (non c'è: G3, o si
    ## creerebbe soltanto) o `rifiuto` (c'è, ma non si può usare: `errore`).
    stato*: string
    dove*: string                      ## il file del registro (assoluto), se `ok`
    mostra*: string                    ## lo stesso come lo vede la persona
    chiave*: string                    ## identifica «lo stesso registro» (edrif)
    libero*: int                       ## il primo numero di decisione libero (P2), se `ok`
    errore*: string

proc registroDiFile*(fin: seq[FileIn], file: string, parole: openArray[string], sis = sistemaCorrente(), principale = ""): RegistroCopia =
  ## Il registro finale di `file` (G1, G2, rinvio) sul disco com'è adesso, e il primo numero libero (numeri delle righe e `RATIFIED BY` dei file che lo usano).
  let (passo, usati, trovato) = passoDi(fin, file, parole, sis, principale)
  if not trovato: return RegistroCopia(stato: "senza")
  let piano = pianoScrittura(passo.ris)
  case piano.stato
  of "ok":
    RegistroCopia(stato: "ok", dove: piano.dove, mostra: piano.mostra, chiave: passo.ris.reg.chiave, libero: primoLibero(usati))
  of "rifiuto":
    RegistroCopia(stato: "rifiuto", errore: testoMotivoPiano(piano.motivo))
  else:
    RegistroCopia(stato: "senza")
