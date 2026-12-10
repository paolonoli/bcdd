# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Noli Paolo
# 010:1:1 edrif: i riferimenti a documenti esterni e le decisioni nei testi delle CSC.
# 010:1:2: la cartella del progetto (U3a), gli usi di una decisione (K5, K6, M10), il registro candidato (V19-V22).
# Funzioni senza GTK: dai JSON di `check --json` (le righe del file) e dai file `.md` citati al modello `ext`, che la pagina disegna.
# Niente rete: un URL si riporta com'è. I file `.md` e il registro si leggono una volta per caricamento (`azzeraRif` li dimentica: apertura,
# Ricarica, cambio di cartelle) e solo in lettura. Nessun riconoscimento dal testo dei documenti: si risolve soltanto ciò che il testo della CSC dichiara.
import std/[json, strutils, tables, os, sequtils, unicode, sets, algorithm]
import edmodello

const
  maxByteMd = 4 * 1024 * 1024          # E5: oltre, RF-6
  maxRigheT5 = 40                      # T5
  maxCarT5 = 4000                      # T5
  etichettaRegistro = "Registro delle decisioni"      # G1
  maxCartaReg = 300                    # i testi delle righe del registro per il campo di Approva (P4): più corti, il modello ne porta molte

type
  Doc = ref object
    ok: bool
    cod, arg: string                   # se non ok: RF-1 / RF-6 e il motivo
    righe: seq[string]
    fence: seq[int]                    # 0 fuori, 1 dentro un blocco di codice, 2 delimitatore
    ancore: seq[(string, int)]         # (id, riga 0-based) in ordine di riga
    grassetti: Table[string, seq[int]] # id -> righe (0-based) dove comincia un blocco **ID**
  VoceReg* = object
    ## Una riga di decisione del registro (§6.4), nell'ordine del file.
    numero*: int
    idScritto*: string                 # com'è nella cella dell'id (` `)
    celle*: seq[string]                # le celle dopo l'id, spazi ai bordi tolti, `\|` diventato `|`
    stato*, oggetto*: string           # dalla colonna `stato`/`status` e `oggetto`/`subject` dell'intestazione; "" senza
    haStato*: bool
    riga*: int                         # 0-based nel file
  Registro* = ref object
    percorso*: string                  # come ci si è arrivati (componenti con le maiuscole del disco)
    chiave*: string                    # lo stesso file dopo i collegamenti simbolici (V11): l'identità
    nome*: string                      # la cartella che lo contiene (K2)
    righe*: Table[int, seq[string]]    # numero -> una voce per riga con quel numero (le celle dopo l'id, unite da « · »)
    massimo*: int
    voci*: seq[VoceReg]
    testo*: string                     # il file com'è stato letto (vuoto se non valido)
    leggibile*: bool                   # esiste, entro 4 MB, UTF-8
    motivoNo*: string                  # se non leggibile ma esiste: grande | utf8
    lingua*: string                    # it | en (Q2), dall'intestazione dell'ultima riga di decisione
    ultimaRiga*: int                   # indice (0-based) dell'ultima riga di decisione, -1 senza
    rinvii*: seq[string]               # le destinazioni delle righe di rinvio (V1), nell'ordine del file
  RifVoce = object
    riga: int                          # 1-based
    col, lung: int                     # in unità UTF-16 (come le stringhe di JavaScript)
    chiave: string

var
  cacheDoc = initTable[string, Doc]()
  cacheReg = initTable[string, Registro]()
  apribili* = initTable[string, string]()      ## (file + NUL + chiave) -> cosa si apre: un percorso `.md` letto, o un URL http(s)

proc azzeraRif*() =
  ## E4: i file `.md` e i registri si rileggono al prossimo modello (apertura, Ricarica, cambio di cartelle).
  cacheDoc.clear()
  cacheReg.clear()

# ---- caratteri e testo

proc spazio(c: char): bool = c in {' ', '\t'}
proc vuota(s: string): bool = s.strip(chars = {' ', '\t', '\r'}).len == 0
proc alfanum(c: char): bool = c in {'A'..'Z', 'a'..'z', '0'..'9'}

proc u16(s: string, fine: int): int =
  ## Unità UTF-16 dei primi `fine` byte di `s` (come `String.length` di JavaScript).
  var i = 0
  while i < fine and i < s.len:
    let r = s.runeAt(i)
    result += (if int(r) >= 0x10000: 2 else: 1)
    i += r.size

proc ultimoCarattere(s: string, fine: int): Rune =
  ## Il carattere che finisce a `fine` (esclusa); `Rune(0)` se non c'è.
  if fine <= 0: return Rune(0)
  var i = fine - 1
  while i > 0 and (ord(s[i]) and 0xC0) == 0x80: dec i
  s.runeAt(i)

proc lettera(r: Rune): bool = r.isAlpha
proc cifraOLettera(r: Rune): bool = r.isAlpha or (int(r) >= ord('0') and int(r) <= ord('9'))

# ---- R1: l'etichetta

proc etichettaValida*(s: string): bool =
  ## R1: da 2 a 60 caratteri; primo e ultimo né spazio né tabulatore; solo lettere (anche accentate), cifre, spazi, `-`, `_`, `.`, `/`, `§`;
  ## almeno una lettera.
  let n = s.runeLen
  if n < 2 or n > 60: return false
  if spazio(s[0]) or spazio(s[^1]): return false
  var haLettera = false
  for r in s.runes:
    if r.isAlpha: haLettera = true
    elif int(r) >= ord('0') and int(r) <= ord('9'): discard
    elif r == Rune(ord(' ')) or r == Rune(ord('-')) or r == Rune(ord('_')) or r == Rune(ord('.')) or r == Rune(ord('/')) or r == Rune(0xA7): discard
    else: return false
  haLettera

proc normaEtichetta*(s: string): string =
  ## Il confronto fra etichette: sensibile alle maiuscole, le sequenze di spazi ridotte a uno.
  var prima = false
  for c in s:
    if c == ' ':
      if not prima: result.add c
      prima = true
    else:
      result.add c
      prima = false

proc idValido*(s: string): bool =
  ## A2: `[A-Za-z0-9][A-Za-z0-9._-]*`, al più 64 caratteri.
  if s.len == 0 or s.len > 64 or not alfanum(s[0]): return false
  for c in s:
    if not (alfanum(c) or c in {'.', '_', '-'}): return false
  true

# ---- D5, D6: la destinazione

type
  Dest = object
    ok: bool
    url: bool
    motivo: string                     # se non ok (RF-6): assoluto, barra, schema, non_md, id, percorso
    percorso, id: string

proc analizzaDest*(d0: string): Dest =
  let d = d0.strip
  if d.toLowerAscii.startsWith("http://") or d.toLowerAscii.startsWith("https://"):
    for c in d:
      if c in {' ', '\t'}: return Dest(motivo: "schema")
    return Dest(ok: true, url: true, percorso: d)
  if d.len == 0: return Dest(motivo: "non_md")
  if '\\' in d: return Dest(motivo: "barra")
  if d[0] == '/' : return Dest(motivo: "assoluto")
  if d.len >= 2 and d[1] == ':' and d[0] in {'A'..'Z', 'a'..'z'}: return Dest(motivo: "assoluto")
  let h = d.rfind('#')
  let p = if h >= 0: d[0 ..< h] else: d
  let id = if h >= 0: d[h + 1 .. ^1] else: ""
  if ':' in p: return Dest(motivo: "schema")
  if h >= 0 and not idValido(id): return Dest(motivo: "id")
  if not p.endsWith(".md") or p.len <= 3: return Dest(motivo: "non_md")
  for c in p.split('/'):
    if c.len == 0: return Dest(motivo: "percorso")
  Dest(ok: true, percorso: p, id: id)

proc senzaBarre(p: string): string = p.replace('\\', '/')

proc risolviPercorso*(dir, rel: string, dirFinale = false): (string, string, string) =
  ## D6: dal `dir` del file `.csc` seguendo i componenti; ognuno deve coincidere sul disco anche nelle maiuscole.
  ## (percorso assoluto, "" | "RF-1" | "RF-6", motivo/dato)
  var cur = dir
  let comp = rel.split('/')
  for k, c in comp:
    if c == ".": continue
    if c == "..":
      let p = parentDir(cur)
      cur = if p.len == 0: cur else: p
      continue
    var esatto = false
    var diverso = ""
    try:
      for _, nome in walkDir(cur, relative = true):
        if nome == c:
          esatto = true
          break
        elif cmpIgnoreCase(nome, c) == 0 and diverso.len == 0: diverso = nome
    except OSError:
      return ("", "RF-1", "")
    if esatto: cur = cur / c
    elif diverso.len > 0: return ("", "RF-6", "maiuscole\x01" & diverso)
    else: return ("", "RF-1", "")
  if dirFinale:
    if not dirExists(cur): return ("", "RF-1", "")
  elif not fileExists(cur): return ("", "RF-1", "")
  (cur, "", "")

# ---- il documento `.md`

proc ritoDelimitatore(r: string): char =
  let t = r.strip(trailing = false, chars = {' ', '\t'})
  if t.startsWith("```"): '`'
  elif t.startsWith("~~~"): '~'
  else: '\0'

proc titolo(r: string): int =
  ## Il livello del titolo `#` (1-6) o 0.
  var i = 0
  while i < r.len and r[i] == ' ' and i < 3: inc i
  var n = 0
  while i + n < r.len and r[i + n] == '#': inc n
  if n < 1 or n > 6: return 0
  if i + n >= r.len or r[i + n] in {' ', '\t'}: n else: 0

proc rientro(r: string): int =
  for c in r:
    if c == ' ': inc result
    elif c == '\t': result += 4
    else: break

proc segnoElenco(r: string): int =
  ## L'indice (byte) del primo carattere dopo il segno d'elenco e gli spazi, o -1 se `r` non comincia un elemento di elenco.
  var i = 0
  while i < r.len and r[i] in {' ', '\t'}: inc i
  if i >= r.len: return -1
  if r[i] in {'-', '*', '+'}:
    if i + 1 < r.len and r[i + 1] in {' ', '\t'}:
      i += 1
      while i < r.len and r[i] in {' ', '\t'}: inc i
      return i
    return -1
  if r[i] in {'0'..'9'}:
    var k = i
    while k < r.len and r[k] in {'0'..'9'}: inc k
    if k < r.len and r[k] in {'.', ')'} and k + 1 < r.len and r[k + 1] in {' ', '\t'}:
      k += 1
      while k < r.len and r[k] in {' ', '\t'}: inc k
      return k
  -1

proc inCodice(r: string, pos: int): bool =
  ## A4: `pos` sta dentro un tratto di codice in linea (un numero dispari di apici prima).
  var n = 0
  for i in 0 ..< min(pos, r.len):
    if r[i] == '`': inc n
  n mod 2 == 1

proc ancoreInRiga(r: string): seq[(string, int, int)] =
  ## A1: (id, byte d'inizio, byte di fine esclusa) delle ancore `<a id="ID"></a>` valide fuori dal codice in linea.
  var i = 0
  const testa = "<a id=\""
  while true:
    let p = r.find(testa, i)
    if p < 0: break
    var k = p + testa.len
    var id = ""
    while k < r.len and r[k] != '"' and id.len <= 65:
      id.add r[k]
      inc k
    if k < r.len and r[k] == '"' and r.continuesWith("></a>", k + 1) and idValido(id) and not inCodice(r, p):
      result.add (id, p, k + 6)
      i = k + 6
    else: i = p + 1

proc senzaAncore*(r: string): string =
  var da = 0
  for (_, a, b) in ancoreInRiga(r):
    result.add r[da ..< a]
    da = b
  result.add r[da .. ^1]

proc inizioGrassetto(t: string, da: int): string =
  ## Se `t` da `da` comincia con `**ID**` (A2, senza spazi, il carattere dopo non è `*`) l'id, altrimenti "".
  if not t.continuesWith("**", da): return ""
  var k = da + 2
  var id = ""
  while k < t.len and (alfanum(t[k]) or t[k] in {'.', '_', '-'}):
    id.add t[k]
    inc k
  if not t.continuesWith("**", k): return ""
  if k + 2 < t.len and t[k + 2] == '*': return ""
  if idValido(id): id else: ""

proc leggiDoc(percorso: string): Doc =
  ## E5: oltre 4 MB o non UTF-8, RF-6. Una lettura per caricamento.
  if percorso in cacheDoc: return cacheDoc[percorso]
  var d = Doc()
  cacheDoc[percorso] = d
  var testo: string
  try:
    if getFileSize(percorso) > maxByteMd:
      d.cod = "RF-6"; d.arg = "grande"
      return d
    testo = readFile(percorso)
  except CatchableError:
    d.cod = "RF-1"
    return d
  if testo.validateUtf8 != -1:
    d.cod = "RF-6"; d.arg = "utf8"
    return d
  d.ok = true
  d.righe = testo.split('\n').mapIt(it.strip(leading = false, chars = {'\r'}))
  d.fence = newSeq[int](d.righe.len)
  var aperto = '\0'
  for i, r in d.righe:
    let m = ritoDelimitatore(r)
    if aperto == '\0':
      if m != '\0':
        aperto = m
        d.fence[i] = 2
    else:
      if m == aperto:
        aperto = '\0'
        d.fence[i] = 2
      else: d.fence[i] = 1
  for i, r in d.righe:
    if d.fence[i] != 0: continue
    for (id, _, _) in ancoreInRiga(r): d.ancore.add (id, i)
    # B1-B4: l'inizio di un blocco `**ID**`
    var id = ""
    let lv = titolo(r)
    if lv > 0:
      var k = 0
      while k < r.len and r[k] == ' ': inc k
      k += lv
      while k < r.len and r[k] in {' ', '\t'}: inc k
      id = inizioGrassetto(r, k)                                  # B4
    else:
      var k = 0
      while k < r.len and r[k] in {' ', '\t'}: inc k
      if k < r.len and r[k] == '|':
        inc k
        while k < r.len and r[k] in {' ', '\t'}: inc k
        id = inizioGrassetto(r, k)                                # B3, solo la prima cella
      else:
        let e = segnoElenco(r)
        if e >= 0: id = inizioGrassetto(r, e)                     # B2
        elif k < r.len and r[k] == '*':
          let prima = i == 0 or vuota(d.righe[i - 1]) or titolo(d.righe[i - 1]) > 0 or d.fence[i - 1] == 2
          if prima: id = inizioGrassetto(r, k)                    # B1
    if id.len > 0: d.grassetti.mgetOrPut(id, @[]).add i
  d

# ---- T1-T4: il blocco mostrato

proc bloccoDi(d: Doc, L: int): seq[int] =
  ## Le righe (0-based) del blocco che contiene la riga L (T1-T4).
  let n = d.righe.len
  let r = d.righe[L]
  let lv = titolo(r)
  if lv > 0:
    result.add L
    var i = L + 1
    while i < n:
      if d.fence[i] == 0 and titolo(d.righe[i]) in 1 .. lv: break
      result.add i
      inc i
    return
  let t = r.strip(trailing = false, chars = {' ', '\t'})
  proc daTabella(x: string): bool = x.strip(trailing = false, chars = {' ', '\t'}).startsWith("|")
  proc separatore(x: string): bool =
    let c = x.strip(chars = {' ', '\t', '|', '-', ':'})
    daTabella(x) and c.len == 0
  if t.startsWith("|"):
    var a = L
    while a > 0 and d.fence[a - 1] == 0 and daTabella(d.righe[a - 1]): dec a
    var b = L
    while b + 1 < n and d.fence[b + 1] == 0 and daTabella(d.righe[b + 1]): inc b
    if L == a:
      for i in a .. b:
        if not separatore(d.righe[i]): result.add i
    else:
      result = @[a, L]
    return
  let e = segnoElenco(r)
  if e >= 0:
    let ri = rientro(r)
    result.add L
    var i = L + 1
    while i < n:
      if d.fence[i] == 1: result.add i; inc i; continue
      if vuota(d.righe[i]) or titolo(d.righe[i]) > 0: break
      if segnoElenco(d.righe[i]) >= 0 and rientro(d.righe[i]) <= ri: break
      result.add i
      inc i
    return
  var a = L
  while a > 0 and d.fence[a - 1] == 0 and not vuota(d.righe[a - 1]) and titolo(d.righe[a - 1]) == 0: dec a
  var b = L
  while b + 1 < n and d.fence[b + 1] == 0 and not vuota(d.righe[b + 1]) and titolo(d.righe[b + 1]) == 0: inc b
  for i in a .. b: result.add i

proc limita(d: Doc, righe: seq[int]): (string, int) =
  ## T5: al più 40 righe e 4000 caratteri; (testo, prima riga non mostrata 1-based o 0). Le ancore sono già tolte dal testo.
  var tot = 0
  var mostrate: seq[string]
  for k, i in righe:
    let r = senzaAncore(d.righe[i])
    let nuovo = tot + r.runeLen + (if mostrate.len > 0: 1 else: 0)
    if mostrate.len >= maxRigheT5 or nuovo > maxCarT5:
      if mostrate.len == 0:
        return (r.runes.toSeq[0 ..< maxCarT5].mapIt($it).join, i + 1)    # una sola riga lunghissima: si taglia a metà
      return (mostrate.join("\n"), i + 1)
    mostrate.add r
    tot = nuovo
  (mostrate.join("\n"), 0)

proc testoVuoto(d: Doc, righe: seq[int]): bool =
  for i in righe:
    if not vuota(senzaAncore(d.righe[i])): return false
  true

# ---- una destinazione risolta

proc elencoRighe(l: seq[int]): string = l.mapIt($(it + 1)).join(", ")

proc voceErrore(cod: string, eti: string, dest: string, a = "", b = "", num = 0): JsonNode =
  result = %*{"ok": false, "cod": cod, "eti": eti, "dest": dest, "a": a, "b": b}
  if num != 0: result["num"] = %num

proc primoTitolo(d: Doc): int =
  for i, r in d.righe:
    if d.fence[i] == 0 and titolo(r) > 0: return i
  -1

proc risolviDest(dirCsc, dest, eti, fileCsc: string): (JsonNode, string) =
  ## (voce, cosa si apre). La voce ha `ok`; se no `cod` e gli argomenti del motivo.
  let ds = analizzaDest(dest)
  if not ds.ok: return (voceErrore("RF-6", eti, dest, ds.motivo), "")
  if ds.url:
    return (%*{"ok": true, "t": "url", "eti": eti, "dest": dest}, ds.percorso)
  let (pa, cod, dato) = risolviPercorso(dirCsc, ds.percorso)
  if cod == "RF-1": return (voceErrore("RF-1", eti, dest, ds.percorso), "")
  if cod == "RF-6":
    let pz = dato.split('\x01')
    return (voceErrore("RF-6", eti, dest, pz[0], if pz.len > 1: pz[1] else: ""), "")
  let doc = leggiDoc(pa)
  if not doc.ok: return (voceErrore(doc.cod, eti, dest, if doc.cod == "RF-1": ds.percorso else: doc.arg, ds.percorso), "")
  let nomefile = lastPathPart(pa)
  var righe: seq[int]
  var L = -1
  if ds.id.len == 0:
    L = doc.primoTitolo
    righe = if L >= 0: @[L] else: @[]
  else:
    var tutteFold: seq[(string, int)]
    for (id, r) in doc.ancore:
      if id.toLowerAscii == ds.id.toLowerAscii: tutteFold.add (id, r)
    if tutteFold.len >= 2:
      return (voceErrore("RF-5", eti, dest, ds.id, tutteFold.mapIt(it[1]).elencoRighe), "")
    if tutteFold.len == 1 and tutteFold[0][0] == ds.id:
      L = tutteFold[0][1]
    else:
      let bl = doc.grassetti.getOrDefault(ds.id)
      if bl.len >= 2: return (voceErrore("RF-10", eti, dest, ds.id, bl.elencoRighe), "")
      if bl.len == 0: return (voceErrore("RF-2", eti, dest, ds.id), "")
      L = bl[0]
    righe = doc.bloccoDi(L)
    if doc.testoVuoto(righe): return (voceErrore("RF-9", eti, dest, ds.id), "")
  var testo = ""
  var oltre = 0
  if righe.len > 0: (testo, oltre) = doc.limita(righe)
  let v = %*{"ok": true, "t": "md", "eti": eti, "dest": dest, "riga": L + 1, "testo": testo, "oltre": oltre, "nomefile": nomefile}
  (v, pa)

# ---- il percorso di un rinvio (V2, V2a-V2e)

type
  SistemaRif* = enum
    srLinux, srWindows
  TipoPerc* = enum
    tpRelativo, tpPosix, tpDisco, tpRete
  PercRinvio* = object
    ## Il risultato di `classificaPercorsoRinvio`: o `motivo` (un codice per `rf11_MOTIVO` della pagina) o la forma riconosciuta.
    ok*: bool
    motivo*: string
    tipo*: TipoPerc
    radice*: string                    # tpPosix: "/"; tpDisco: "D:" (maiuscola); tpRete: "\\\\server\\share" (come scritto)
    comps*: seq[string]                # i componenti dopo la radice (tpRelativo: tutti, con gli eventuali `..`)

proc sistemaCorrente*(): SistemaRif =
  when defined(windows): srWindows else: srLinux

proc cartellaProgetto*(principale, dirCsc: string, sis = sistemaCorrente()): string =
  ## 010:2:1 U3a: la cartella del progetto per un file `.csc` in `dirCsc`. Se la cartella principale (la prima dell'elenco con cui si è aperta la
  ## finestra, anche se poi tolta) esiste e `dirCsc` è lei o sta sotto di lei, è la principale; altrimenti `dirCsc`. «Sta sotto» sui percorsi assoluti
  ## dopo i collegamenti simbolici, componente per componente, senza maiuscole su Windows. Mai un antenato comune. Si ricalcola a ogni uso.
  if principale.len == 0 or not dirExists(principale): return dirCsc
  proc vera(p: string): string =
    try: expandFilename(p)
    except OSError: p
  proc comps(p: string): seq[string] =
    var cur = ""
    for c in p:
      if c in {'/', '\\'}:
        if cur.len > 0: result.add (if sis == srWindows: cur.toLowerAscii else: cur)
        cur = ""
      else: cur.add c
    if cur.len > 0: result.add (if sis == srWindows: cur.toLowerAscii else: cur)
  let vp = vera(principale)
  let ca = comps(vp)
  let cb = comps(vera(dirCsc))
  if cb.len < ca.len or cb[0 ..< ca.len] != ca: return dirCsc
  result = dirCsc
  for _ in 0 ..< cb.len - ca.len: result = parentDir(result)
  # il risalire sul nome dato può non arrivare alla principale (l'ultimo componente di `dirCsc` era un collegamento): allora è la principale stessa
  if cb.len > ca.len and comps(vera(result)) != ca: result = principale

proc classificaPercorsoRinvio*(d0: string, sis: SistemaRif): PercRinvio =
  ## V2: la destinazione di una riga di rinvio, riconosciuta nella forma del sistema `sis` (S36, S41). Funzione pura: nessun accesso al disco.
  ## Il motivo è il codice del testo `rf11_MOTIVO` della pagina.
  let d = d0.strip
  proc no(m: string): PercRinvio = PercRinvio(motivo: m)
  proc separa(r: string): seq[string] =
    var cur = ""
    for c in r:
      if c in {'/', '\\'}:
        result.add cur
        cur = ""
      else: cur.add c
    result.add cur
  proc compsOk(cs: seq[string], m: var string): bool =
    ## un componente vuoto, `.` o `..` in un percorso assoluto o di rete: si scrive intero (V2c)
    if cs.len == 0: (m = "non_md"; return false)
    for c in cs:
      if c == "." or c == "..": (m = "punti"; return false)
      if c.len == 0: (m = "percorso"; return false)
    if not cs[^1].endsWith(".md") or cs[^1].len <= 3: (m = "non_md"; return false)
    true
  if d.len == 0: return no("vuoto")
  if '#' in d: return no("id")
  if d.toLowerAscii.startsWith("http://") or d.toLowerAscii.startsWith("https://"): return no("schema")
  if d[0] == '~' and (d.len == 1 or d[1] in {'/', '\\'}): return no("tilde")
  # percorso di rete, o i prefissi di Windows (V2c, V2e): due separatori all'inizio
  if d.len >= 2 and d[0] in {'/', '\\'} and d[1] in {'/', '\\'}:
    let resto = d[2 .. ^1]
    let cs = separa(resto)
    if cs.len >= 1 and (cs[0] == "?" or cs[0] == "."): return no("prefisso")
    if sis == srLinux: return no("rete_su_linux")
    if cs.len < 3 or cs[0].len == 0 or cs[1].len == 0: return no("rete_forma")
    for k in 0 .. 1:
      for c in cs[k]:
        if c in {'?', '*', ':'}: return no("rete_forma")
    var m = ""
    if not compsOk(cs[2 .. ^1], m): return no(if m == "non_md": "rete_forma" else: m)
    return PercRinvio(ok: true, tipo: tpRete, radice: "\\\\" & cs[0] & "\\" & cs[1], comps: cs[2 .. ^1])
  # una lettera di disco (V2b)
  if d.len >= 2 and d[1] == ':' and d[0] in {'A'..'Z', 'a'..'z'}:
    if d.len < 3 or d[2] notin {'/', '\\'}: return no("senza_barra")
    if sis == srLinux: return no("windows_su_linux")
    var m = ""
    let cs = separa(d[3 .. ^1])
    if not compsOk(cs, m): return no(m)
    return PercRinvio(ok: true, tipo: tpDisco, radice: $toUpperAscii(d[0]) & ":", comps: cs)
  if d[0] == '\\': return no("senza_lettera")
  # assoluto POSIX (V2a): un solo `/` iniziale
  if d[0] == '/':
    if sis == srWindows: return no("posix_su_windows")
    if '\\' in d: return no("barra")
    var m = ""
    let cs = separa(d[1 .. ^1])
    if not compsOk(cs, m): return no(m)
    return PercRinvio(ok: true, tipo: tpPosix, radice: "/", comps: cs)
  # relativo (D6)
  if '\\' in d: return no("barra")
  if ':' in d: return no("schema")
  if not d.endsWith(".md") or d.len <= 3: return no("non_md")
  let cs = d.split('/')
  for c in cs:
    if c.len == 0: return no("percorso")
  PercRinvio(ok: true, tipo: tpRelativo, comps: cs)

proc percorsoRinvioScritto*(dirCsc, scelto: string, sis: SistemaRif): (bool, string, string) =
  ## V15: il percorso che l'editor scrive nel rinvio per il file `scelto` (già assoluto e con i collegamenti simbolici seguiti), visto
  ## dalla cartella `dirCsc` del `.csc`. (ok, percorso, motivo se non ok). Funzione pura sul sistema `sis`.
  ## Linux: sempre relativo (AC-535). Windows: relativo sullo stesso disco o sulla stessa condivisione (senza maiuscole), altrimenti
  ## `D:/…` o `//server/share/…`, con una sola barra sola (S38).
  proc separa(r: string): seq[string] =
    var cur = ""
    for c in r:
      if c in {'/', '\\'}:
        if cur.len > 0: result.add cur
        cur = ""
      else: cur.add c
    if cur.len > 0: result.add cur
  if sis == srLinux:
    if scelto.len == 0 or scelto[0] != '/': return (false, "", "percorso")
    return (true, senzaBarre(relativePath(scelto, dirCsc)), "")
  # Windows
  proc radiceDi(p: string): (string, seq[string], bool) =
    ## (radice normalizzata per il confronto, componenti, ok)
    if p.len >= 2 and p[1] == ':' and p[0] in {'A'..'Z', 'a'..'z'}:
      return ($toUpperAscii(p[0]) & ":", separa(p[2 .. ^1]), true)
    if p.len >= 2 and p[0] in {'/', '\\'} and p[1] in {'/', '\\'}:
      let cs = separa(p[2 .. ^1])
      if cs.len >= 2: return ("//" & cs[0] & "/" & cs[1], cs[2 .. ^1], true)
    ("", @[], false)
  let (rs, cs, oks) = radiceDi(scelto)
  if not oks: return (false, "", "percorso")
  let (rc, cc, okc) = radiceDi(dirCsc)
  if okc and rc.toLowerAscii == rs.toLowerAscii:
    var k = 0
    while k < cc.len and k < cs.len - 1 and cc[k].toLowerAscii == cs[k].toLowerAscii: inc k
    var parti: seq[string]
    for _ in k ..< cc.len: parti.add ".."
    for i in k ..< cs.len: parti.add cs[i]
    return (true, parti.join("/"), "")
  (true, rs & "/" & cs.join("/"), "")

# ---- il registro delle decisioni

proc celleRiga(r: string): seq[string] =
  var cur = ""
  var i = 0
  while i < r.len:
    if r[i] == '\\' and i + 1 < r.len and r[i + 1] == '|':
      cur.add "|"
      i += 2
      continue
    if r[i] == '|':
      result.add cur.strip
      cur = ""
    else: cur.add r[i]
    inc i
  result.add cur.strip

proc rigaDecisione(riga: string): (bool, int, string) =
  ## §6.4: la riga (già senza CR) comincia con `|`, `D-` e cifre, `|`. (sì/no, numero, l'id come scritto)
  let r = riga.strip(trailing = false, chars = {' ', '\t'})
  if not r.startsWith("|"): return (false, 0, "")
  var k = 1
  while k < r.len and r[k] in {' ', '\t'}: inc k
  if not r.continuesWith("D-", k): return (false, 0, "")
  let da = k
  k += 2
  let a = k
  while k < r.len and r[k] in {'0'..'9'}: inc k
  if k == a or k - a > 9: return (false, 0, "")
  let numero = parseInt(r[a ..< k])
  let fineId = k
  while k < r.len and r[k] in {' ', '\t'}: inc k
  if k >= r.len or r[k] != '|': return (false, 0, "")
  (true, numero, r[da ..< fineId])

proc rigaRinvio(riga: string): (bool, string) =
  ## V1: dopo al più tre spazi, `[Registro delle decisioni]:` o `[Decision register]:`, almeno uno spazio, la destinazione.
  var i = 0
  while i < riga.len and riga[i] == ' ' and i < 3: inc i
  for eti in ["[Registro delle decisioni]:", "[Decision register]:"]:
    if riga.continuesWith(eti, i):
      let r = riga[i + eti.len .. ^1]
      if r.len == 0 or not spazio(r[0]): return (false, "")
      let d = r.strip
      if d.len == 0: return (false, "")
      return (true, d)
  (false, "")

proc statoCanonico*(s: string): string =
  ## Q4: `aperto`, `incorso`, `chiuso`, `superato` (le due lingue, senza maiuscole e senza spazi ai bordi); "" per qualunque altro.
  case s.strip.toLowerAscii
  of "aperto", "open": "aperto"
  of "in corso", "in progress": "incorso"
  of "chiuso", "closed": "chiuso"
  of "superato", "superseded": "superato"
  else: ""

proc leggiRegistro*(percorso: string): Registro =
  ## G2/G1, §6.4: le righe `| D-nnn | … |` e le righe di rinvio (§6.7). Il nome del progetto è la cartella che contiene il registro.
  if percorso in cacheReg: return cacheReg[percorso]
  let reg = Registro(percorso: percorso, chiave: percorso, nome: lastPathPart(parentDir(percorso)), ultimaRiga: -1, lingua: "it")
  cacheReg[percorso] = reg
  var testo = ""
  try:
    if not fileExists(percorso): return reg
    try: reg.chiave = expandFilename(percorso)
    except OSError: discard
    if getFileSize(percorso) > maxByteMd:
      reg.motivoNo = "grande"
      return reg
    testo = readFile(percorso)
  except CatchableError:
    reg.motivoNo = "lettura"                  # il file c'è ma non si legge
    return reg
  if testo.validateUtf8 != -1:
    reg.motivoNo = "utf8"
    return reg
  reg.leggibile = true
  reg.testo = testo
  let righe = testo.split('\n').mapIt(it.strip(leading = false, chars = {'\r'}))
  var fence = newSeq[int](righe.len)
  var aperto = '\0'
  for i, r in righe:
    let m = ritoDelimitatore(r)
    if aperto == '\0':
      if m != '\0':
        aperto = m
        fence[i] = 2
    else:
      if m == aperto:
        aperto = '\0'
        fence[i] = 2
      else: fence[i] = 1
  proc intestazioneDi(i: int): seq[string] =
    ## §6.4: la prima riga del gruppo contiguo di righe con `|` che contiene la riga i, se non è essa stessa una riga di decisione
    var a = i
    while a > 0 and righe[a - 1].strip(trailing = false, chars = {' ', '\t'}).startsWith("|"): dec a
    if a == i or rigaDecisione(righe[a])[0]: return @[]
    celleRiga(righe[a]).mapIt(it.toLowerAscii)
  for i, riga in righe:
    let (eRiga, numero, idScritto) = rigaDecisione(riga)
    if eRiga:
      let celle = celleRiga(riga.strip(trailing = false, chars = {' ', '\t'}))
      # celle[0] è vuota (prima del primo `|`), celle[1] l'id; l'ultima è vuota se la riga finisce con `|`
      var dopo = if celle.len > 2: celle[2 .. ^1] else: @[]
      if dopo.len > 0 and dopo[^1].len == 0: dopo.setLen(dopo.len - 1)
      reg.righe.mgetOrPut(numero, @[]).add dopo.join(" · ")
      if numero > reg.massimo: reg.massimo = numero
      var v = VoceReg(numero: numero, idScritto: idScritto, celle: dopo, riga: i)
      let h = intestazioneDi(i)
      for k, nome in h:
        if k < 2 or k >= celle.len: continue
        let nm = nome.strip
        if nm in ["stato", "status"]:
          v.stato = celle[k]
          v.haStato = true
        elif nm in ["oggetto", "subject"] and v.oggetto.len == 0: v.oggetto = celle[k]
      reg.voci.add v
      reg.ultimaRiga = i
      reg.lingua = if h.len >= 4 and h[3].strip == "subject": "en" else: "it"      # Q2: la terza colonna dopo l'id... (h[1] è l'id)
    elif fence[i] == 0:
      let (rin, dest) = rigaRinvio(riga)
      if rin: reg.rinvii.add dest
  reg

proc haDecisioni(r: Registro): bool = r.voci.len > 0

proc relativo(a, daDir: string): string =
  senzaBarre(relativePath(a, daDir))

# ---- le righe del file `.csc`

type
  Def* = tuple[eti, dest: string, riga: int]
  Trovato* = tuple[col, lung: int, tipo: char, a, b: string, num: int, riga: int]

proc parseDefinizione(commento: string): (bool, string, string) =
  ## D1: il testo del commento (da `--`) è `[Etichetta]:` seguito da almeno uno spazio e dalla destinazione.
  var t = commento
  if not t.startsWith("--"): return (false, "", "")
  t = t[2 .. ^1].strip(trailing = false, chars = {' ', '\t'})
  if not t.startsWith("["): return (false, "", "")
  let c = t.find(']')
  if c < 0: return (false, "", "")
  let eti = t[1 ..< c]
  if not etichettaValida(eti): return (false, "", "")
  if not t.continuesWith(":", c + 1): return (false, "", "")
  let resto = t[c + 2 .. ^1]
  if c + 2 > t.len or resto.len == 0 or not spazio(resto[0]): return (false, "", "")
  let dest = resto.strip
  if dest.len == 0: return (false, "", "")
  (true, normaEtichetta(eti), dest)

proc qualificatore(r: string, idx: int): string =
  ## K2: la parola con almeno due maiuscole, preceduta da un solo spazio, che qualifica il `D-nnn` a `idx`.
  if idx < 2 or r[idx - 1] != ' ' or r[idx - 2] == ' ': return ""
  var k = idx - 2
  while k >= 0:
    var i = k
    while i > 0 and (ord(r[i]) and 0xC0) == 0x80: dec i
    let ch = r.runeAt(i)
    if not cifraOLettera(ch): break
    k = i - 1
  let parola = r[k + 1 .. idx - 2]
  var maiuscole = 0
  for ch in parola.runes:
    if ch.isUpper: inc maiuscole
  if maiuscole >= 2: parola else: ""

proc scansionaRiga(riga: string, n: int, regioni: seq[(int, int)], parole: openArray[string]): seq[Trovato] =
  ## Riferimenti `[Etichetta]`, `[testo](dest)` e `D-nnn` nelle regioni di testo libero (stringhe e commenti) di una riga.
  for (da, a) in regioni:
    var i = da
    while i < a:
      let c = riga[i]
      if c == '`':
        var k = i + 1
        while k < a and riga[k] != '`': inc k
        if k < a: i = k + 1
        else: i = a
        continue
      if c == '[':
        if i > da and riga[i - 1] == '[':
          inc i
          continue
        var j = i + 1
        while j < a and riga[j] != ']': inc j
        if j >= a: break
        let inner = riga[i + 1 ..< j]
        if (j + 1 < a and riga[j + 1] == ']') or not etichettaValida(inner):
          inc i
          continue
        if j + 1 < a and riga[j + 1] == '(':
          var p = j + 2
          while p < a and riga[p] != ')': inc p
          let dest = if p < a: riga[j + 2 ..< p] else: ""
          var bianco = false
          for ch in dest:
            if ch in {' ', '\t'}: bianco = true
          if p < a and dest.len > 0 and not bianco:
            result.add (u16(riga, i), u16(riga[i .. p], p - i + 1), 'i', normaEtichetta(inner), dest, 0, n)
            i = p + 1
            continue
          inc i
          continue
        result.add (u16(riga, i), u16(riga[i .. j], j - i + 1), 'e', normaEtichetta(inner), "", 0, n)
        i = j + 1
        continue
      if c == 'D' and i + 1 < a and riga[i + 1] == '-':
        var k = i + 2
        while k < a and riga[k] in {'0'..'9'}: inc k
        if k > i + 2 and k - (i + 2) <= 9:
          let prima = ultimoCarattere(riga, i)
          let dopoOk = k >= riga.len or not (riga[k].alfanum or (ord(riga[k]) >= 0x80 and lettera(riga.runeAt(k))))
          let primaOk = i == 0 or not (cifraOLettera(prima) or prima == Rune(ord('-')) or prima == Rune(ord('/')))
          if primaOk and dopoOk:
            var q = qualificatore(riga, i)
            if q in parole: q = ""                                       # una parola del linguaggio (BY, IN, …) non qualifica (rilievo su K2)
            result.add (u16(riga, i), u16(riga[i ..< k], k - i), 'd', q, "", parseInt(riga[i + 2 ..< k]), n)
            i = k
            continue
      inc i

proc numeroStatus*(riga: string, regioni: seq[(int, int)]): (int, int, int) =
  ## `RATIFIED BY D-nnn` fuori da stringhe e commenti: (byte d'inizio di D-nnn, byte di fine, numero), o (-1, 0, 0).
  var m = riga
  for (da, a) in regioni:
    for k in da ..< a: m[k] = ' '
  let p = m.find("RATIFIED")
  if p < 0: return (-1, 0, 0)
  var k = p + 8
  if k >= m.len or not spazio(m[k]): return (-1, 0, 0)
  while k < m.len and spazio(m[k]): inc k
  if not m.continuesWith("BY", k): return (-1, 0, 0)
  k += 2
  if k >= m.len or not spazio(m[k]): return (-1, 0, 0)
  while k < m.len and spazio(m[k]): inc k
  if not m.continuesWith("D-", k): return (-1, 0, 0)
  let i = k
  k += 2
  let a = k
  while k < m.len and m[k] in {'0'..'9'}: inc k
  if k == a or k - a > 9: return (-1, 0, 0)
  (i, k, parseInt(m[a ..< k]))

type
  RegRis* = object
    ## Come si è arrivati al registro di un file `.csc` (G1, G2, rinvio §6.7) e che cosa se ne può fare scrivendo (U1-U4, V12).
    reg*: Registro                     # il registro finale; nil se non c'è o se c'è un errore
    errore*: JsonNode                  # RF-4, RF-6, RF-1 (G1) o RF-11, RF-12 (rinvio); nil se nessuno
    rinvioFile*: string                # il file di rinvio seguito (come ci si è arrivati), "" senza rinvio
    rinvioDest*: string                # la destinazione come scritta nel rinvio
    rinvioAssoluto*: bool              # la destinazione è un percorso assoluto o di rete (V7: si mostra intera)
    g1Crea*: string                    # G1 valida con il file assente e la cartella presente (U2): dove crearlo
    g1Dir*: string                     # G1 valida con la cartella che manca (U2): il percorso scritto
    g1Vuoto*: bool                     # G1 punta a un file che esiste ma non ha decisioni
    u4*: bool                          # G3 e nella cartella del `.csc` c'è un WORK_REGISTER.md senza decisioni né rinvio (U4)
    dirCsc*: string
    dirProgetto*: string               # U3a (0.8): dove si crea il registro nuovo e si scrive il rinvio; senza principale, `dirCsc`

  PianoScr* = object
    ## U1-U4, V12: dove e come si può registrare una decisione per un file `.csc`.
    stato*: string                     # ok | crea | rifiuto
    dove*: string                      # il file in cui si scrive (assoluto), "" se rifiuto
    mostra*: string                    # lo stesso come lo vede la persona (V7)
    motivo*: JsonNode                  # se rifiuto: {cod, a, err}
    offriRinvio*: bool                 # V12

proc tipoFileReg(r: Registro): string =
  if r.voci.len > 0 and r.rinvii.len > 0: "misto"
  elif r.voci.len > 0: "registro"
  elif r.rinvii.len > 0: "rinvio"
  else: "nulla"

proc segueRinvio(pf: Registro, dirCsc: string, sis: SistemaRif, dirProgetto = ""): RegRis =
  ## §6.7, V3, V4: il file di rinvio `pf` e la destinazione, con un solo salto. Ogni errore è visibile: RF-11 o RF-12, mai un ricadere (V6).
  result.dirCsc = dirCsc
  let relPf = relativo(pf.percorso, dirCsc)
  proc errore(cod, a, b: string): RegRis =
    RegRis(dirCsc: dirCsc, dirProgetto: dirProgetto, errore: voceErrore(cod, etichettaRegistro, "", a, b))
  if pf.voci.len > 0: return errore("RF-11", "misto", relPf)                  # V3a
  var dd: seq[string]
  for d in pf.rinvii:
    if d notin dd: dd.add d
  if dd.len >= 2: return errore("RF-11", "due_dest", relPf)                  # V3b
  let dest = dd[0]
  let pc = classificaPercorsoRinvio(dest, sis)
  if not pc.ok: return errore("RF-11", pc.motivo, relPf)                      # V2
  var pa, cod, dato: string
  case pc.tipo
  of tpRelativo: (pa, cod, dato) = risolviPercorso(parentDir(pf.percorso), pc.comps.join("/"))
  of tpPosix: (pa, cod, dato) = risolviPercorso("/", pc.comps.join("/"))
  of tpDisco: (pa, cod, dato) = risolviPercorso(pc.radice & "/", pc.comps.join("/"))
  of tpRete: (pa, cod, dato) = risolviPercorso(pc.radice, pc.comps.join("/"))
  if cod == "RF-1": return errore("RF-11", "assente", relPf)                  # V3c, V2d
  if cod == "RF-6": return errore("RF-11", "maiuscole", relPf)
  let dr = leggiRegistro(pa)
  if not dr.leggibile: return errore("RF-11", (if dr.motivoNo.len > 0: dr.motivoNo else: "assente"), relPf)
  if dr.rinvii.len > 0: return errore("RF-12", relPf, relativo(dr.percorso, dirCsc))      # V4 (prima di V3d: un rinvio a sé stesso)
  if dr.voci.len == 0: return errore("RF-11", "senza_decisioni", relPf)       # V3d
  RegRis(dirCsc: dirCsc, dirProgetto: dirProgetto, reg: dr, rinvioFile: pf.percorso, rinvioDest: dest, rinvioAssoluto: pc.tipo != tpRelativo)

proc risolviRegistro*(dirCsc: string, defs: Table[string, seq[Def]], sis = sistemaCorrente(), dirProgetto = ""): RegRis =
  ## G1 poi G2 (V5): la definizione esplicita nel file, altrimenti il primo `WORK_REGISTER.md` salendo che ha decisioni o un rinvio.
  ## `dirProgetto` (U3a, 0.8): la cartella dove il registro nuovo si crea (vuota: la cartella del `.csc`, come nella 0.7).
  result.dirCsc = dirCsc
  let dirProg = if dirProgetto.len > 0: dirProgetto else: dirCsc
  result.dirProgetto = dirProg
  let k = normaEtichetta(etichettaRegistro)
  let k2 = normaEtichetta("Decision register")
  var l: seq[Def]
  for kk in [k, k2]:
    if kk in defs: l.add defs[kk]
  if l.len > 0:
    var dd: seq[string]
    for d in l:
      if d.dest notin dd: dd.add d.dest
    if dd.len >= 2:
      result.errore = voceErrore("RF-4", etichettaRegistro, "", $l[0].riga, $l[1].riga)
      return
    let ds = analizzaDest(dd[0])
    if not ds.ok or ds.url or ds.id.len > 0:
      result.errore = voceErrore("RF-6", etichettaRegistro, dd[0], if ds.ok and ds.url: "schema" elif ds.ok: "id" else: ds.motivo)
      return
    let (pa, cod, dato) = risolviPercorso(dirCsc, ds.percorso)
    if cod.len > 0:
      result.errore = voceErrore(cod, etichettaRegistro, dd[0], if cod == "RF-1": ds.percorso else: "maiuscole", dato.split('\x01')[^1])
      if cod == "RF-1":
        # U2: il file manca; la cartella c'è (si crea) oppure no (rifiuto)
        let comp = ds.percorso.split('/')
        let nomeFile = comp[^1]
        if comp.len == 1: result.g1Crea = dirCsc / nomeFile
        else:
          let (pd, cd, _) = risolviPercorso(dirCsc, comp[0 ..< comp.len - 1].join("/"), dirFinale = true)
          if cd.len == 0: result.g1Crea = pd / nomeFile
          else: result.g1Dir = ds.percorso
      return
    let r = leggiRegistro(pa)
    case tipoFileReg(r)
    of "misto":
      result = segueRinvio(r, dirCsc, sis, dirProg)       # V3a: errore
    of "rinvio":
      result = segueRinvio(r, dirCsc, sis, dirProg)       # V5: G1 -> rinvio -> registro, l'unico salto
    of "registro": result.reg = r
    else:
      result.reg = r
      result.g1Vuoto = true
    return
  var d = dirCsc
  # : la ricerca sale fino alla cartella del progetto di U3a COMPRESA, mai oltre: è lo spazio dove U3 creerebbe il registro
  let limite = if dirProgetto.len > 0: dirProgetto else: dirCsc
  proc stessa(a, b: string): bool =
    if a == b: return true
    try: expandFilename(a) == expandFilename(b)
    except OSError: false
  while true:
    let c = d / "WORK_REGISTER.md"
    if fileExists(c):
      let r = leggiRegistro(c)
      if not r.leggibile:
        # G6: un `WORK_REGISTER.md` che G2 incontra e non riesce a leggere (oltre 4 MB, non UTF-8, errore di lettura) ferma la ricerca: RF-13, mai un salto in silenzio verso l'alto
        result.errore = voceErrore("RF-13", "", "", relativo(c, dirCsc), if r.motivoNo.len > 0: r.motivoNo else: "lettura")
        return
      case tipoFileReg(r)
      of "registro":
        result.reg = r
        return
      of "rinvio", "misto":
        return segueRinvio(r, dirCsc, sis, dirProg)
      else:
        if d == dirProg: result.u4 = true                                  # U4: il file di altro tipo è nella cartella del progetto
    if stessa(d, limite): break                                            # G5
    let p = parentDir(d)
    if p.len == 0 or p == d: break
    d = p

proc mostraRegistro(r: RegRis): string =
  ## V7: il percorso del registro come lo vede la persona: relativo alla cartella del `.csc`, per intero se il rinvio è assoluto.
  if r.reg == nil: return ""
  if r.rinvioFile.len > 0 and r.rinvioAssoluto: r.rinvioDest else: relativo(r.reg.percorso, r.dirCsc)

proc pianoScrittura*(r: RegRis): PianoScr =
  ## U1-U4 e V12: da un `RegRis` a dove si scrive. Il file di rinvio non si scrive mai (V8): si scrive il registro finale.
  if r.g1Crea.len > 0:
    return PianoScr(stato: "crea", dove: r.g1Crea, mostra: relativo(r.g1Crea, r.dirCsc))                       # U2
  if r.g1Dir.len > 0:
    return PianoScr(stato: "rifiuto", motivo: %*{"cod": "u2_dir", "a": r.g1Dir})
  if r.errore != nil:
    return PianoScr(stato: "rifiuto", motivo: %*{"cod": "rf", "err": r.errore})
  if r.reg != nil:
    if r.g1Vuoto: return PianoScr(stato: "rifiuto", motivo: %*{"cod": "g1_vuoto", "a": relativo(r.reg.percorso, r.dirCsc)})
    return PianoScr(stato: "ok", dove: r.reg.percorso, mostra: mostraRegistro(r))
  let nuovo = (if r.dirProgetto.len > 0: r.dirProgetto else: r.dirCsc) / "WORK_REGISTER.md"
  if r.u4: return PianoScr(stato: "rifiuto", motivo: %*{"cod": "u4", "a": nuovo}, offriRinvio: true)             # U4, V12
  PianoScr(stato: "crea", dove: nuovo, mostra: relativo(nuovo, r.dirCsc), offriRinvio: true)                    # U3, U5 (0.8: relativo alla cartella del `.csc`), V12

# ---- il menu delle decisioni (§6.6.2)

proc resaPiana(s: string): string =
  ## M5 (2): la resa di T6 tolta: `**`, `` ` ``, `[t](u)` → `t`.
  var i = 0
  while i < s.len:
    if s[i] == '[':
      let j = s.find(']', i + 1)
      if j > 0 and j + 1 < s.len and s[j + 1] == '(':
        let k = s.find(')', j + 2)
        if k > 0:
          result.add s[i + 1 ..< j]
          i = k + 1
          continue
    if s[i] == '`':
      inc i
      continue
    if s[i] == '*' and i + 1 < s.len and s[i + 1] == '*':
      i += 2
      continue
    result.add s[i]
    inc i

proc titoloBreve*(celle: seq[string], oggetto: string): string =
  ## M5: il titolo breve di una riga di decisione: la colonna `oggetto`/`subject`, altrimenti la prima cella dopo l'id (la seconda se la prima è
  ## `decisione`/`decision`); senza resa, senza data iniziale né ` («…»)`, spazi ripetuti ridotti, al più 90 caratteri.
  var t = oggetto
  if t.len == 0 and celle.len > 0:
    t = celle[0]
    if t.toLowerAscii in ["decisione", "decision"] and celle.len > 1: t = celle[1]
  t = resaPiana(t)
  # la data iniziale con la virgola e gli spazi che la seguono
  if t.len >= 11 and t[4] == '-' and t[7] == '-' and t[10] == ',' and t[0 ..< 4].allCharsInSet({'0'..'9'}) and t[5 ..< 7].allCharsInSet({'0'..'9'}) and t[8 ..< 10].allCharsInSet({'0'..'9'}):
    t = t[11 .. ^1].strip(trailing = false, chars = {' '})
  # ogni tratto ` («…»)`
  while true:
    let a = t.find(" («")
    if a < 0: break
    let b = t.find("»)", a)
    if b < 0: break
    t = t[0 ..< a] & t[b + 3 .. ^1]
  var prima = false
  var r = ""
  for c in t:
    if c == ' ':
      if not prima: r.add c
      prima = true
    else:
      r.add c
      prima = false
  r = r.strip
  let rs = r.toRunes
  if rs.len > 90:
    var fine = 90
    var k = 89
    while k > 0:
      if rs[k] == Rune(ord(' ')):
        fine = k
        break
      dec k
    r = $rs[0 ..< fine] & "…"
  r

proc menuDi*(reg: Registro): JsonNode =
  ## M1-M6: le voci del menu, per numero decrescente; niente `Superato`/`Superseded`; un numero ripetuto è una sola voce (la prima riga).
  var visti = initTable[int, int]()           # numero -> quante righe valide
  var primo = initTable[int, VoceReg]()
  for v in reg.voci:
    if v.haStato and statoCanonico(v.stato) == "superato": continue
    visti[v.numero] = visti.getOrDefault(v.numero, 0) + 1
    if v.numero notin primo: primo[v.numero] = v
  var ns: seq[int]
  for n in visti.keys: ns.add n
  ns.sort(proc (a, b: int): int = cmp(b, a))
  result = newJArray()
  for n in ns:
    let v = primo[n]
    let st = if v.haStato and v.stato.len > 0 and statoCanonico(v.stato) != "chiuso": v.stato else: ""
    result.add %*{"n": n, "num": v.idScritto, "titolo": titoloBreve(v.celle, v.oggetto), "stato": st, "volte": visti[n],
      "riga": v.celle.join(" · ")}

type
  FileIn* = tuple[nome, dir: string, j: JsonNode]

proc righeDi(j: JsonNode): seq[string] =
  var testi: seq[string]
  for r in j["righe"]:
    let n = if r.hasKey("n") and r["n"].kind == JInt: r["n"].getInt else: 0
    if n < 1: continue
    while testi.len < n: testi.add ""
    testi[n - 1] = if r.hasKey("testo") and r["testo"].kind == JString: r["testo"].getStr else: ""
  testi

type
  Passo* = object
    ## La prima passata su un file `.csc`: le definizioni, i candidati a riferimento, i `RATIFIED BY`, e il suo registro.
    nome*, dir*: string
    defs*: Table[string, seq[Def]]
    trovati*: seq[Trovato]
    ratificati*: seq[int]
    usi*: seq[tuple[num, riga: int, blocco, voce: string]]    ## K5: ogni `RATIFIED BY D-n` scritto, col blocco e la riga (`voce` "" = intestazione)
    dirProgetto*: string               ## U3a
    ris*: RegRis

proc voceDiRiga(j: JsonNode, riga: int): (string, string) =
  ## K5: il blocco (nome proprio per una forma concreta, altrimenti il nome; il tipo senza nome) e la riga contrattuale o il dettaglio che contiene la riga
  ## `riga` (1-based) del file; l'ID è "" per l'intestazione del blocco. Senza blocco: ("", "").
  if j == nil or j.kind != JObject or not j.hasKey("blocchi") or j["blocchi"].kind != JArray: return ("", "")
  for b in j["blocchi"]:
    if b.kind != JObject: continue
    let da = b{"da"}.getInt(0)
    let a = b{"a"}.getInt(0)
    if riga < da or riga > a: continue
    var nome = b{"nome_proprio"}.getStr("")
    if nome.len == 0: nome = b{"nome"}.getStr("")
    if nome.len == 0: nome = b{"tipo"}.getStr("")
    if b.hasKey("garanzie") and b["garanzie"].kind == JArray:
      for g in b["garanzie"]:
        if g.kind == JObject and riga >= g{"da"}.getInt(0) and riga <= g{"a"}.getInt(0): return (nome, g{"id"}.getStr(""))
    return (nome, "")
  ("", "")

proc passoFile*(f: FileIn, parole: openArray[string], sis = sistemaCorrente(), principale = ""): Passo =
  ## `principale`: la cartella principale (U3a) assoluta, o "" (la cartella del progetto è quella del `.csc`, come nella 0.7).
  result = Passo(nome: f.nome, dir: f.dir, defs: initTable[string, seq[Def]]())
  result.dirProgetto = cartellaProgetto(principale, f.dir, sis)
  let testi = righeDi(f.j)
  let segs = coloraRigheSu(testi)
  for i, riga in testi:
    let n = i + 1
    var regioni: seq[(int, int)]
    var pos = 0
    var soloCommento = false
    var inizioCommento = 0
    for s in segs[i]:
      let da = pos
      pos += s.testo.len
      if s.classe == "stringa" or s.classe == "commento":
        regioni.add (da, pos)
        if s.classe == "commento" and riga[0 ..< da].vuota:
          soloCommento = true
          inizioCommento = da
    if soloCommento:
      let (ok, eti, dest) = parseDefinizione(riga[inizioCommento .. ^1])
      if ok:
        result.defs.mgetOrPut(eti, @[]).add (eti, dest, n)
        continue
    for t in scansionaRiga(riga, n, regioni, parole): result.trovati.add t
    let (a, b, num) = numeroStatus(riga, regioni)
    if a >= 0:
      result.ratificati.add num
      result.trovati.add (u16(riga, a), u16(riga[a ..< b], b - a), 's', "", "", num, n)
      let (blocco, voce) = voceDiRiga(f.j, n)
      result.usi.add (num, n, blocco, voce)
  result.ris = risolviRegistro(f.dir, result.defs, sis, result.dirProgetto)

proc chiaveScrittura*(p: Passo): string =
  ## Il file in cui finirebbe una decisione nuova: identifica «lo stesso registro» (V11, P2). Con un errore, una chiave che è solo di questo file.
  let pi = pianoScrittura(p.ris)
  if p.ris.reg != nil and pi.stato == "ok": return p.ris.reg.chiave
  if pi.dove.len > 0: return pi.dove
  "senza:" & p.dir & "/" & p.nome

proc usatiPerChiave*(passi: seq[Passo]): Table[string, HashSet[int]] =
  ## P2: per ogni registro, i numeri delle sue righe e i `RATIFIED BY` dei file che lo usano.
  for p in passi:
    let k = chiaveScrittura(p)
    if k notin result: result[k] = initHashSet[int]()
    if p.ris.reg != nil:
      for v in p.ris.reg.voci: result[k].incl v.numero
    for x in p.ratificati: result[k].incl x

proc primoLibero*(usati: HashSet[int]): int =
  var m = 0
  for x in usati:
    if x > m: m = x
  m + 1

type
  UsoBlocco = tuple[file, blocco: string, voci: seq[string]]   ## K5: un blocco di un file che cita la decisione; `voci` nell'ordine del file ("" = intestazione)

proc usiPerRegistro(passi: seq[Passo]): Table[string, Table[int, seq[UsoBlocco]]] =
  ## 010:3:1 K5: per ogni registro finale (V11: stesso file) e per numero (K3), i blocchi dei file che lo citano con `STATUS RATIFIED BY D-n`, nell'ordine
  ## dei file (cartelle dell'elenco, poi nomi) e, nel file, dei blocchi come compaiono. Solo i file letti: quelli fuori dalle cartelle aperte non si conoscono.
  for p in passi:
    if p.ris.reg == nil or p.ris.errore != nil: continue
    let k = p.ris.reg.chiave
    if k notin result: result[k] = initTable[int, seq[UsoBlocco]]()
    for u in p.usi:
      var lista = result[k].getOrDefault(u.num)
      var trovato = false
      for e in lista.mitems:
        if e.file == p.nome and e.blocco == u.blocco:
          e.voci.add u.voce
          trovato = true
          break
      if not trovato: lista.add (p.nome, u.blocco, @[u.voce])
      result[k][u.num] = lista

proc contaUsi(l: seq[UsoBlocco]): (int, int) =
  ## K5: (righe, file): ogni occorrenza è una riga; i file sono contati una volta.
  var fs = initHashSet[string]()
  var n = 0
  for e in l:
    n += e.voci.len
    fs.incl e.file
  (n, fs.len)

proc registroValidoPerRinvio(r: Registro): bool =
  ## V14 (senza le prove sul disco di `controllaRinvioScelto`): esiste, entro 4 MB e UTF-8, almeno una riga di decisione, nessuna riga di rinvio.
  r != nil and r.leggibile and r.voci.len > 0 and r.rinvii.len == 0

proc candidatoRinvio*(passi: seq[Passo], mio: int): int =
  ## 010:3:2 V19, V20: l'indice del passo il cui registro è il candidato per la creazione del file `mio` (la creazione di U3, non U2 né U4): il primo, nell'ordine
  ## dei file (cartelle dell'elenco e nomi), con un registro valido per V14. -1 se nessuno. Il registro è il finale (V4), mai il file di rinvio che vi porta.
  let pi = pianoScrittura(passi[mio].ris)
  if pi.stato != "crea" or not pi.offriRinvio: return -1
  let nuovo = pi.dove
  for i, q in passi:
    if i == mio: continue
    if q.ris.errore != nil or q.ris.g1Crea.len > 0 or q.ris.g1Dir.len > 0 or q.ris.g1Vuoto: continue
    if not registroValidoPerRinvio(q.ris.reg): continue
    if q.ris.reg.percorso == nuovo: continue                      # V14: non il `WORK_REGISTER.md` della cartella del progetto
    return i
  -1

proc usatiConRinvio*(passi: seq[Passo], mio: int, reg: Registro): HashSet[int] =
  ## 010:3:3 P2 sull'insieme del registro `reg` scelto per un rinvio: le sue righe, i `RATIFIED BY` dei file che già lo usano e quelli dei file con la stessa
  ## cartella del progetto del file `mio` (lo userebbero col rinvio nuovo, U6).
  result = initHashSet[int]()
  for v in reg.voci: result.incl v.numero
  let kmio = chiaveScrittura(passi[mio])
  for q in passi:
    if (q.ris.reg != nil and q.ris.errore == nil and q.ris.reg.chiave == reg.chiave) or chiaveScrittura(q) == kmio:
      for x in q.ratificati: result.incl x

proc usatiPerRinvio*(files: seq[FileIn], nome, scelto: string, parole: openArray[string], sis = sistemaCorrente(), principale = ""): (bool, HashSet[int]) =
  ## Per `scegliRinvio` della finestra: (trovato, i numeri usati dal registro `scelto` e dai file che lo userebbero col rinvio nuovo).
  var passi: seq[Passo]
  var mio = -1
  for f in files:
    passi.add passoFile(f, parole, sis, principale)
    if f.nome == nome: mio = passi.len - 1
  if mio < 0: return (false, initHashSet[int]())
  (true, usatiConRinvio(passi, mio, leggiRegistro(scelto)))

proc candidatoPerFile*(files: seq[FileIn], nome: string, parole: openArray[string], sis = sistemaCorrente(), principale = ""): string =
  ## Per la finestra: il percorso assoluto del registro candidato (V19) per `nome`, o "".
  var passi: seq[Passo]
  var mio = -1
  for f in files:
    passi.add passoFile(f, parole, sis, principale)
    if f.nome == nome: mio = passi.len - 1
  if mio < 0: return ""
  let c = candidatoRinvio(passi, mio)
  if c < 0: "" else: passi[c].ris.reg.percorso

proc analisiRiferimenti*(files: seq[FileIn], parole: openArray[string], sis = sistemaCorrente(), principale = ""): (JsonNode, JsonNode) =
  ## (ext, registri). `ext[file]` = {voci, linee, rotti, libero, usati, reg, rinvio, chiaveReg, scrive}; `registri[chiaveReg]` = {nome, righe, menu, lingua}.
  ## Le righe del file vengono da `check --json` (`righe[].testo`): la colorazione di edmodello dice dov'è il testo libero.
  var ext = newJObject()
  var registri = newJObject()
  apribili.clear()
  var passi: seq[Passo]
  for f in files: passi.add passoFile(f, parole, sis, principale)
  let usati = usatiPerChiave(passi)
  let usiReg = usiPerRegistro(passi)
  var citatiPer = initTable[string, JsonNode]()                  # per insieme di P2, i numeri `RATIFIED BY` e il primo file che li cita
  for q in passi:
    let kq = chiaveScrittura(q)
    if kq notin citatiPer: citatiPer[kq] = newJObject()
    for x in q.ratificati:
      if $x notin citatiPer[kq].fields: citatiPer[kq][$x] = %q.nome
  for ip, p in passi:
    var voci = newJObject()
    var linee = newJObject()
    var rotti: seq[int]
    var cacheDest = initTable[string, (JsonNode, string)]()
    var avvisoRegistro = false
    let reg = p.ris.reg
    let errReg = p.ris.errore
    let rinvioRel = if p.ris.rinvioFile.len > 0: relativo(p.ris.rinvioFile, p.dir) else: ""
    for t in p.trovati:
      var chiave = ""
      var voce: JsonNode
      var apri = ""
      case t.tipo
      of 'e', 'i':
        let dest = if t.tipo == 'i': t.b else: ""
        chiave = (if t.tipo == 'i': "i:" & t.a & "=" & dest else: "e:" & t.a)
        if chiave notin voci.fields:
          if t.tipo == 'e':
            let ds = p.defs.getOrDefault(t.a)
            if ds.len == 0:
              voce = voceErrore("RF-3", t.a, "", t.a)
            else:
              var dd: seq[string]
              for d in ds:
                if d.dest notin dd: dd.add d.dest
              if dd.len >= 2:
                voce = voceErrore("RF-4", t.a, "", $ds[0].riga, $ds[1].riga)
              else:
                let k = p.dir & "\x01" & dd[0]
                if k notin cacheDest: cacheDest[k] = risolviDest(p.dir, dd[0], t.a, p.nome)
                (voce, apri) = cacheDest[k]
          else:
            (voce, apri) = risolviDest(p.dir, dest, t.a, p.nome)
          voci[chiave] = voce
          if apri.len > 0: apribili[p.nome & "\0" & chiave] = apri
      of 'd', 's':
        # K2: con un qualificatore diverso dal nome del progetto del registro, `D-nnn` è testo, senza errore
        if t.tipo == 'd' and t.a.len > 0 and (reg == nil or t.a != reg.nome): continue
        chiave = "d:" & $t.num
        if chiave notin voci.fields:
          if errReg != nil:
            var e = errReg.copy
            e["num"] = %t.num
            voci[chiave] = e
          elif reg == nil:
            # il file e fino a dove si è cercato (relativo alla cartella del file, `.` se coincide)
            var fino = relativo(p.ris.dirProgetto, p.dir)
            if fino.len == 0: fino = "."
            voci[chiave] = voceErrore("RF-8", "", "", p.nome, fino, t.num)
          else:
            let rr = reg.righe.getOrDefault(t.num)
            let rel = mostraRegistro(p.ris)
            if rr.len == 0:
              voci[chiave] = voceErrore("RF-7", "", "", rel, "", t.num)
            else:
              var testo = rr[0]
              var oltre = 0
              if testo.runeLen > maxCarT5:
                testo = testo.runes.toSeq[0 ..< maxCarT5].mapIt($it).join
                oltre = 1
              voci[chiave] = %*{"ok": true, "t": "dec", "num": t.num, "reg": rel, "rinvio": rinvioRel, "testo": testo, "volte": rr.len, "oltre": oltre}
      else: discard
      if chiave.len == 0: continue
      let v = voci[chiave]
      if not v["ok"].getBool:
        # G3: un solo avviso per file per le decisioni senza registro
        if v["cod"].getStr == "RF-8":
          if not avvisoRegistro:
            avvisoRegistro = true
            rotti.add t.riga
        else: rotti.add t.riga
      if $t.riga notin linee.fields: linee[$t.riga] = newJArray()
      linee[$t.riga].add %*[t.col, t.lung, chiave]
    let kw = chiaveScrittura(p)
    let pi = pianoScrittura(p.ris)
    var us: seq[int]
    for x in usati.getOrDefault(kw): us.add x
    us.sort()
    var scrive = %*{"stato": pi.stato, "mostra": pi.mostra, "dove": pi.dove, "offriRinvio": pi.offriRinvio, "esiste": p.ris.u4}
    if pi.motivo != nil: scrive["motivo"] = pi.motivo
    # V19-V22: il registro candidato di un'altra cartella aperta, se la creazione di U3 sta per cominciare un secondo registro
    let ci = candidatoRinvio(passi, ip)
    if ci >= 0:
      let cr = passi[ci].ris.reg
      let (okP, mostra, _) = percorsoRinvioScritto(p.dir, cr.chiave, sis)       # V21: relativo alla cartella del `.csc`, per intero se V15 lo scrive assoluto
      var uc: seq[int]
      for x in usatiConRinvio(passi, ip, cr): uc.add x
      uc.sort()
      scrive["candidato"] = %*{"percorso": cr.percorso, "mostra": (if okP: mostra else: cr.percorso), "usati": uc, "libero": primoLibero(usatiConRinvio(passi, ip, cr))}
    # i numeri scritti come `RATIFIED BY D-n` nei file dell'insieme di P2, col primo file (nell'ordine dei file) che li cita
    let citati = citatiPer.getOrDefault(kw, newJObject())
    var fx = %*{"voci": voci, "linee": linee, "rotti": rotti, "libero": primoLibero(usati.getOrDefault(kw)), "usati": us, "citati": citati,
      "reg": mostraRegistro(p.ris), "rinvio": rinvioRel, "chiaveReg": (if reg != nil: reg.chiave else: ""), "scrive": scrive}
    if errReg != nil: fx["regErrore"] = errReg
    ext[p.nome] = fx
    if reg != nil and reg.chiave notin registri.fields:
      var rr = newJObject()
      for n, l in reg.righe:
        var s = l[0]
        if s.runeLen > maxCartaReg: s = s.runes.toSeq[0 ..< maxCartaReg].mapIt($it).join & "…"
        rr[$n] = %s
      var menu = menuDi(reg)
      var usi = newJObject()
      let uReg = usiReg.getOrDefault(reg.chiave)
      for n, l in uReg:
        let (nr, nf) = contaUsi(l)
        var el = newJArray()
        for e in l: el.add %*[e.file, e.blocco, e.voci]
        usi[$n] = %*{"righe": nr, "file": nf, "elenco": el}
      for m in menu:                                                 # M10: il conteggio nella voce
        let u = uReg.getOrDefault(m["n"].getInt)
        let (nr, nf) = contaUsi(u)
        m["righe"] = %nr
        m["file"] = %nf
      registri[reg.chiave] = %*{"nome": reg.nome, "righe": rr, "menu": menu, "lingua": reg.lingua, "usi": usi}
  (ext, registri)
