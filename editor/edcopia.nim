# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Noli Paolo
# 012:1:1 edcopia: «Copia per una nuova progettazione» (CP1-CP19). Funzioni senza GTK: il testo di ogni `.csc` copiato (CP9-CP12), la
# 012:1:2 struttura della destinazione (CP8), i controlli sul nome e sul posto (CP4) e la scrittura tutto o niente (CP16, CP17). La scrittura di ogni `.csc` la
# 012:1:3 fa `bcdd save --expect nuovo`, che chiama chi usa questo modulo (`SalvaCopia`): l'editor non scrive mai un `.csc`.
import std/[json, strutils, os, sets, tables]
import edmodello, edrif, edtesti, edreg
import edazioni

const
  nomeMarcaCopia* = ".bcdd-copia"        ## CP16: il file, nella cartella di lavoro, che dice che l'ha fatta l'editor

type
  SalvaCopia* = proc (dir, file, testo: string): string {.closure.}   ## `bcdd save FILE --expect nuovo` nella cartella `dir`; "" se riuscito, altrimenti il rifiuto

  FileCopia* = object
    cartella*: int                     ## l'indice della cartella aperta da cui viene
    nome*: string
    testo*: string                     ## il testo da scrivere (CP9, CP10)
    righe*: int                        ## quante righe approvate tornano da approvare
    haNote*: bool
    note*: string                      ## il file di note, byte per byte (CP6)
    haDomande*: bool
    domande*: string                   ## il file delle domande tenute per dopo, byte per byte

  PianoCopia* = object
    destinazione*: string              ## `Dove/Nome` con i collegamenti simbolici di `Dove` seguiti
    lavoro*: string                    ## `Dove/.Nome.bcdd-copia`
    rel*: seq[string]                  ## per ogni cartella aperta, dove va dentro la destinazione ("" = la destinazione stessa)
    file*: seq[FileCopia]
    rinvii*: seq[(string, string)]     ## (cartella copiata relativa alla destinazione, il registro d'origine assoluto): CP14

# ---- CP9-CP12: il testo di un file copiato

proc testoCopia*(raw: string, j: JsonNode, percorsoOrigine, decisione, data, frase: string, l: Lingua): tuple[testo: string, righe: int] =
  ## CP9: ogni `STATUS RATIFIED BY D-n` (n valido) di una riga riconosciuta di un blocco, fuori da stringhe e commenti, diventa `STATUS HYPOTHESIS`; il resto è
  ## byte per byte, fine riga compresi. CP10: sopra l'intestazione di ogni blocco toccato, una riga per la copia e una per decisione (nella lingua `l`, con
  ## il fine riga dell'intestazione). CP11: nei commenti nessuna parola di stato. `decisione` è "D-c", o "" se la copia non ha un registro (la parentesi ha la sola data).
  var linee = raw.split('\n')
  var testi: seq[string]
  for x in linee: testi.add (if x.endsWith("\r"): x[0 ..< x.len - 1] else: x)
  let segs = coloraRigheSu(testi)
  var riconosciute = initHashSet[int]()
  for r in j["righe"]:
    if r{"tipo"}.getStr == "riconosciuta": riconosciute.incl r{"n"}.getInt
  var perBlocco: seq[(int, seq[(string, string)])]            # (riga dell'intestazione, [(decisione come scritta, voce)] nell'ordine in cui compaiono)
  for i, riga in testi:
    let n = i + 1
    if n notin riconosciute: continue
    var blocco: JsonNode = nil
    for b in j["blocchi"]:
      if n >= b{"da"}.getInt(0) and n <= b{"a"}.getInt(0):
        blocco = b
        break
    if blocco == nil: continue
    var regioni: seq[(int, int)]
    var pos = 0
    for s in segs[i]:
      let da = pos
      pos += s.testo.len
      if s.classe == "stringa" or s.classe == "commento": regioni.add (da, pos)
    let (a, b, _) = numeroStatus(riga, regioni)
    if a < 0 or b - a - 2 > 6: continue                       # D-n valido: da 1 a 6 cifre (K1)
    var m = riga
    for (da, fine) in regioni:
      for k in da ..< fine: m[k] = ' '
    let p = m.find("RATIFIED")
    if p < 0 or not m[0 ..< p].strip(leading = false).endsWith("STATUS"): continue
    let dec = riga[a ..< b]
    var voce = "intestazione"
    if blocco.hasKey("garanzie"):
      for g in blocco["garanzie"]:
        if n >= g{"da"}.getInt(0) and n <= g{"a"}.getInt(0): voce = g{"id"}.getStr("")
    linee[i] = linee[i][0 ..< p] & "HYPOTHESIS" & linee[i][b .. ^1]
    inc result.righe
    let da = blocco{"da"}.getInt(0)
    var trovato = false
    for k in 0 ..< perBlocco.len:
      if perBlocco[k][0] == da:
        perBlocco[k][1].add (dec, voce)
        trovato = true
    if not trovato: perBlocco.add (da, @[(dec, voce)])
  var daInserire = initTable[int, seq[string]]()
  for (da, voci) in perBlocco:
    var versione = ""
    for b in j["blocchi"]:
      if b{"da"}.getInt(0) == da: versione = b{"versione"}.getStr("")
    let eol = if da >= 1 and da <= linee.len and linee[da - 1].endsWith("\r"): "\r" else: ""
    var righe = @[testoIn(l, kComCopia, percorsoOrigine, versione, (if decisione.len > 0: decisione & ", " & data else: data), frase.strip) & eol]
    var ordine: seq[string]
    var perDec = initTable[string, seq[string]]()
    for (dec, voce) in voci:
      if dec notin perDec:
        ordine.add dec
        perDec[dec] = @[]
      perDec[dec].add voce
    for dec in ordine: righe.add testoIn(l, kComApprovate, dec, perDec[dec].join(", ")) & eol
    daInserire[da] = righe
  var fuori: seq[string]
  for i, x in linee:
    if (i + 1) in daInserire: fuori.add daInserire[i + 1]
    fuori.add x
  result.testo = fuori.join("\n")

# ---- CP4, CP8: il nome, il posto e la struttura

proc nomeCopiaValido*(nome: string): bool =
  ## CP4: non vuoto, non comincia con `.`, senza `/`, `\`, caratteri di controllo né i caratteri vietati da Windows (`<>:"|?*`).
  if nome.len == 0 or nome[0] == '.' or nome.len > 200: return false
  for c in nome:
    if ord(c) < 0x20 or ord(c) == 0x7f or c in {'/', '\\', '<', '>', ':', '"', '|', '?', '*'}: return false
  true

proc fraseCopiaValida*(s: string): string =
  ## «Perché la copia»: le regole di `validaCommento` e, per CP11, nessuna parola di stato. "" se va bene.
  if s.strip.len == 0: return tx(kCopiaScriviFrase)
  result = validaCommento(s)
  if result.len > 0: return
  let m = s.toUpperAscii
  if "STATUS" in m or "RATIFIED" in m or "HYPOTHESIS" in m: return tx(kCopiaFraseStato)

proc veroPercorso*(p: string): string =
  ## Il percorso con i collegamenti simbolici seguiti, o com'è se non esiste.
  try: expandFilename(p)
  except OSError: p

proc sottoDi*(cartella, base: string): bool =
  ## `cartella` è `base` o sta sotto di `base`, sui percorsi veri (collegamenti simbolici seguiti), componente per componente.
  let a = veroPercorso(cartella).replace('\\', '/').strip(leading = false, chars = {'/'})
  let b = veroPercorso(base).replace('\\', '/').strip(leading = false, chars = {'/'})
  a == b or a.startsWith(b & "/")

proc strutturaCopia*(cartelle: seq[string], principale: int): tuple[rel: seq[string], errore: string] =
  ## CP8: la principale è la destinazione; una cartella sotto di lei va allo stesso percorso relativo; una fuori va in `<nome della cartella>`.
  ## Due cartelle nello stesso posto: `kCopiaNomiUguali`, con i due percorsi.
  var usati: Table[string, string]
  for i, c in cartelle:
    var r = ""
    if i != principale:
      if sottoDi(c, cartelle[principale]):
        r = relativePath(veroPercorso(c), veroPercorso(cartelle[principale])).replace('\\', '/')
      else:
        r = veroPercorso(c).replace('\\', '/').strip(leading = false, chars = {'/'}).rsplit('/', maxsplit = 1)[^1]
    if r in usati: return (@[], tx(kCopiaNomiUguali, usati[r], c))
    usati[r] = c
    result.rel.add r

proc validaDestinazione*(dove, nome: string, cartelle: seq[string], principale: int): tuple[destinazione, lavoro, errore: string] =
  ## CP4: «Dove» esiste ed è una cartella; il nome va bene; `Dove/Nome` non esiste (né file né cartella); non sta dentro una cartella aperta né dentro la
  ## principale (percorsi veri). Anche la cartella di lavoro `Dove/.Nome.bcdd-copia`: se c'è e non la marca `.bcdd-copia` si rifiuta (CP17).
  if not nomeCopiaValido(nome): return ("", "", tx(kCopiaNomeNonValido))
  if dove.len == 0 or not isAbsolute(dove) or not dirExists(dove): return ("", "", tx(kCopiaDoveNonCartella, dove))
  let d = veroPercorso(dove)
  let dest = d / nome
  let lav = d / ("." & nome & ".bcdd-copia")
  var esiste = fileExists(dest) or dirExists(dest)
  if not esiste:
    try:
      discard getFileInfo(dest, followSymlink = false)
      esiste = true
    except OSError: discard
  if esiste: return ("", "", tx(kCopiaEsiste, dest))
  for c in cartelle:
    if sottoDi(dest, c): return ("", "", tx(kCopiaDentro, c))
  if principale >= 0 and principale < cartelle.len and sottoDi(dest, cartelle[principale]): return ("", "", tx(kCopiaDentro, cartelle[principale]))
  if (fileExists(lav) or dirExists(lav)) and not fileExists(lav / nomeMarcaCopia): return ("", "", tx(kCopiaLavoroEsiste, lav))
  (dest, lav, "")

proc nomeProposto*(principale, oggi: string): string =
  ## CP2: il nome della cartella principale seguito da `-` e dalla data.
  principale.strip(leading = false, chars = {'/', '\\'}).rsplit({'/', '\\'}, maxsplit = 1)[^1] & "-" & oggi

proc doveProposto*(principale: string): string =
  ## CP2: la cartella che contiene la cartella principale.
  let p = principale.strip(leading = false, chars = {'/', '\\'})
  parentDir(p)

# ---- CP16, CP17: la scrittura tutto o niente

proc scriviCopia*(p: PianoCopia, lingEd: string, salva: SalvaCopia, ostacolo = 0): string =
  ## Crea `Dove/.Nome.bcdd-copia` con dentro `.bcdd-copia`, le cartelle, i `.csc` (con `salva`), le note e i rinvii; finito tutto la rinomina in
  ## `Dove/Nome` e toglie `.bcdd-copia`. Se qualcosa non riesce toglie la cartella di lavoro con tutto il suo contenuto e dà il motivo. `ostacolo` N > 0
  ## (solo le prove): prima della N-esima `save` mette nella cartella di lavoro un file con quel nome, così che `bcdd` la rifiuti davvero.
  ## Una cartella di lavoro lasciata da un'interruzione (con `.bcdd-copia`) si toglie prima. "" se la copia è completa.
  if dirExists(p.lavoro) or fileExists(p.lavoro):
    if dirExists(p.lavoro) and fileExists(p.lavoro / nomeMarcaCopia):
      try: removeDir(p.lavoro)
      except OSError as e: return tx(kRegNonScrivo, p.lavoro, e.msg)
    else: return tx(kCopiaLavoroEsiste, p.lavoro)
  proc annulla(motivo: string): string =
    try: setCurrentDir(parentDir(p.lavoro))                  # la cartella corrente non sta dentro quella che si toglie
    except OSError: discard
    try: removeDir(p.lavoro)
    except OSError: discard
    motivo
  try:
    createDir(p.lavoro)
    writeFile(p.lavoro / nomeMarcaCopia, p.destinazione & "\n")
    for r in p.rel:
      if r.len > 0: createDir(p.lavoro / r)
  except OSError as e: return annulla(e.msg)
  except IOError as e: return annulla(e.msg)
  var k = 0
  for f in p.file:
    inc k
    let dir = if p.rel[f.cartella].len > 0: p.lavoro / p.rel[f.cartella] else: p.lavoro
    try:
      if ostacolo == k: writeFile(dir / f.nome, "")
    except IOError: discard
    let e = salva(dir, f.nome, f.testo)
    if e.len > 0: return annulla(e)
    if f.haNote:
      try: writeFile(dir / (f.nome & ".notes.json"), f.note)
      except IOError as e2: return annulla(e2.msg)
    if f.haDomande:
      try: writeFile(dir / (f.nome & ".domande.json"), f.domande)
      except IOError as e2: return annulla(e2.msg)
  for (rel, verso) in p.rinvii:
    let dirFinale = if rel.len > 0: p.destinazione / rel else: p.destinazione
    let (ok, perc, _) = percorsoRinvioScritto(dirFinale, verso, sistemaCorrente())
    if not ok: return annulla(tx(kRinvioPercorso))
    try: writeFile((if rel.len > 0: p.lavoro / rel else: p.lavoro) / "WORK_REGISTER.md", testoRinvio(perc, lingEd))
    except IOError as e2: return annulla(e2.msg)
  try:
    setCurrentDir(parentDir(p.lavoro))
    moveDir(p.lavoro, p.destinazione)
  except OSError as e: return annulla(e.msg)
  discard tryRemoveFile(p.destinazione / nomeMarcaCopia)
  ""
