# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Noli Paolo
# 200:1:1 `bcdd consistency`: la verifica della coerenza fra le righe di un blocco e quelle
# 200:1:2 dei blocchi collegati. Una chiamata all'LLM, l'esito in `FILE.coerenza.json`, uscita solo JSON. Nessun `.csc` si scrive mai.
# 200:1:3 ✓ verificato: l'insieme dei file (`buildFolders`, `loadSet`: bcddrenfind), la ricerca delle citazioni (`resolveCitations`, `Found`),
# 200:1:4 la scrittura sicura (`safeReplace`), la chiamata all'LLM (`callGeneric` di bcddrefine, già comune a claude e locale): tutto riusato.
# 200:1:5 Il blocco scelto, le sue citazioni e i blocchi che lo citano si ricavano ogni volta dai file: il file della coerenza tiene solo
# 200:1:6 l'esito, con le impronte del testo letto, e gli stati (attuale, superata, cambiato) si ricalcolano a ogni lettura.
import std/[os, strutils, tables, algorithm, sets, unicode]
import checksums/sha2
import bcddlex, bcddcheck, bcddsafe, bcddtesti, bcddprog, bcddjson, bcddllm, bcddrefine, bcddrenfind

const
  P = "bcdd consistency"
  FormaCoe = "bcdd-coerenza"
  FormaEsito = "bcdd-coerenza-esito"
  VersCoe = 1
  MaxByteRichiesta* = 180_000        # sezione 2.3: l'intera richiesta, uguale per i due fornitori
  MaxContrasti = 30
  MaxByteFile = 4 * 1024 * 1024
  AttesaCoe* = 300                   # sezione 2.2: la richiesta più lunga che bcdd fa
  TemplateIt = staticRead("../modelli/richiesta_coerenza.txt")
  TemplateEn = staticRead("../modelli/richiesta_coerenza.en.txt")
  Generi = ["GUARANTEE", "ASSUME", "DEFINE", "SCENARIO"]
  Ragioni = ["etichetta_inesistente", "righe_uguali", "coppia_ripetuta", "stessa_variante", "testo_non_valido"]

# ---------------------------------------------------------------- un piccolo albero JSON per scrivere

type
  WK = enum wNull, wBool, wInt, wStr, wArr, wObj
  W* = ref object
    k: WK
    b: bool
    i: int
    s: string
    items: seq[W]
    keys: seq[string]

proc wNull*(): W = W(k: wNull)
proc wB*(b: bool): W = W(k: wBool, b: b)
proc wI*(i: int): W = W(k: wInt, i: i)
proc wS*(s: string): W = W(k: wStr, s: s)
proc wSN*(s: string): W = (if s.len == 0: wNull() else: wS(s))
proc wA*(items: seq[W]): W = W(k: wArr, items: items)
proc wO*(fields: openArray[(string, W)]): W =
  result = W(k: wObj)
  for (k, v) in fields:
    result.keys.add k
    result.items.add v

proc render*(w: W, pretty: bool, ind: int = 0): string =
  ## 200:2:1 Compatto: `{"a": 1, "b": [2, 3]}`; esteso: due spazi per livello, un elemento per riga, LF finale a cura del chiamante.
  case w.k
  of wNull: "null"
  of wBool: (if w.b: "true" else: "false")
  of wInt: $w.i
  of wStr: jstr(w.s)
  of wArr:
    if w.items.len == 0: return "[]"
    var parts: seq[string]
    for x in w.items: parts.add render(x, pretty, ind + 1)
    if pretty:
      let pad = repeat("  ", ind + 1)
      "[\n" & pad & parts.join(",\n" & pad) & "\n" & repeat("  ", ind) & "]"
    else: "[" & parts.join(", ") & "]"
  of wObj:
    if w.items.len == 0: return "{}"
    var parts: seq[string]
    for k, x in w.items: parts.add jstr(w.keys[k]) & ": " & render(x, pretty, ind + 1)
    if pretty:
      let pad = repeat("  ", ind + 1)
      "{\n" & pad & parts.join(",\n" & pad) & "\n" & repeat("  ", ind) & "}"
    else: "{" & parts.join(", ") & "}"

# ---------------------------------------------------------------- i dati

type
  Riga = object
    genere, id, label: string
    first, last: int
    text: string              ## le righe della dichiarazione, senza commenti e senza rientri, unite da LF
    impronta: string
    approvata: bool
    piece: int                ## 0 = righe comuni, k = k-esimo segmento VARIANT
    dim, choice: string       ## il gruppo e la scelta del segmento, se valido

  Blocco = object
    ruolo, tipo, nome, versione: string      ## ruolo: scelto, confine, parte, cita; tipo: CSC o ENTITY
    fi, bi: int
    impronta: string
    righe: seq[Riga]
    sezione: string                          ## il testo della richiesta per questo blocco

  Insieme = object
    blocchi: seq[Blocco]
    nonConf: seq[(string, string)]           ## nome, motivo (non_trovato | con_errori)

  RigaRef = object
    tipoBlocco, blocco, genere, id, testo, impronta: string

  Contrasto = object
    id, motivo, domanda, esito, decisoIl: string
    r1, r2: RigaRef

  BloccoV = object
    ruolo, tipo, nome, impronta: string

  Verifica = object
    tipoBlocco, blocco, data, modello, fornitore, lingua: string
    righeLette: int
    limite: bool
    scartati: seq[(string, int)]
    blocchi: seq[BloccoV]
    nonConf: seq[(string, string)]
    contrasti: seq[Contrasto]

  CoeFile = object
    esiste, valido: bool
    motivo: string
    raw: string
    verifiche: seq[Verifica]

proc ident(r: RigaRef): string = r.tipoBlocco & "\x1f" & r.blocco & "\x1f" & r.genere & "\x1f" & r.id

proc pairKey(a, b: RigaRef): string =
  ## 200:3:1 La coppia senza ordine, con le impronte: due contrasti con la stessa chiave sono lo stesso contrasto (sezione 2.6).
  var x = ident(a) & "\x1e" & a.impronta
  var y = ident(b) & "\x1e" & b.impronta
  if x > y: swap(x, y)
  x & "\x1d" & y

proc pairKey(c: Contrasto): string = pairKey(c.r1, c.r2)

# ---------------------------------------------------------------- i file dell'insieme

var
  gFiles: seq[SrcFile]
  gState: seq[int]                          ## 0 non analizzato, 1 analizzato
  gTokAt: seq[seq[int]]
  gDirs: seq[string]
  gReal: Table[string, string]
  gRows: Table[(int, int), seq[Riga]]

proc realOf(p: string): string =
  if p in gReal: return gReal[p]
  var r = ""
  try: r = expandFilename(p)
  except OSError: r = absolutePath(p)
  gReal[p] = r
  r

proc caricaTutto(file: string, dirs: seq[string], raw: string): int =
  ## 200:4:1 L'insieme dei file di bcddrenfind (cartella di FILE e --dir, senza sottocartelle), riletto da zero. Restituisce l'indice di FILE.
  let folders = buildFolders(file, dirs)
  gDirs = @[]
  for f in folders: gDirs.add f.disk       # 200:4:3 ogni file dell'insieme cerca le citazioni in tutte le cartelle dell'insieme
  gReal = initTable[string, string]()
  gRows = initTable[(int, int), seq[Riga]]()
  gFiles = loadSet(folders, P)
  let want = realOf(file)
  result = -1
  for i, f in gFiles:
    if realOf(f.path) == want: result = i
  if result < 0:
    gFiles.add SrcFile(dir: 0, name: extractFilename(file), path: file, shown: file, raw: raw)
    result = gFiles.high
  gState = newSeq[int](gFiles.len)
  gTokAt = newSeq[seq[int]](gFiles.len)

proc ensure(fi: int) =
  ## 200:4:2 L'analisi di un file, subito seguita dalla ricerca delle citazioni (`analyze` tiene uno stato globale: un file alla volta).
  if gState[fi] != 0: return
  gState[fi] = 1
  if gFiles[fi].unreadable.len > 0: return
  gFiles[fi].rep = analyze(gFiles[fi].raw)
  resolveCitations(gFiles[fi].rep, gFiles[fi].path, gDirs)
  let lx = lex(normalizeSource(gFiles[fi].raw))
  gFiles[fi].toks = lx.toks
  let total = lx.lines.len
  var at = newSeq[int](total + 2)
  var ti = 0
  for ln in 1 .. total + 1:
    at[ln] = ti
    while ti < lx.toks.len and lx.toks[ti].line == ln: inc ti
  at[total + 1] = lx.toks.len
  gTokAt[fi] = at

proc hasErr(fi: int): bool =
  ensure(fi)
  gFiles[fi].unreadable.len > 0 or gFiles[fi].rep.errs.len > 0

proc baseName(fi: int): string = extractFilename(gFiles[fi].path)

# ---------------------------------------------------------------- impronte e righe

proc sha(s: string): string = "sha256:" & ($secureHash(Sha_256, s)).toLowerAscii

proc improntaToks(toks: seq[Tok], a, b: int): string =
  ## 200:5:1 SHA-256 degli elementi lessicali uniti da uno spazio, senza commenti (il lessico non li dà), `STATUS ...` e `VERSION v` (sezione 2.6).
  var parts: seq[string]
  var i = a
  while i < b:
    let t = toks[i]
    if t.kind == tkWord and t.text == "STATUS" and i + 1 < b and toks[i + 1].kind == tkWord:
      let n = toks[i + 1].text
      if n == "HYPOTHESIS":
        i += 2
        continue
      if n == "RATIFIED":
        i += (if i + 3 < b and toks[i + 2].text == "BY": 4 else: 2)
        continue
    if t.kind == tkWord and t.text == "VERSION" and i + 1 < b:
      i += 2
      continue
    parts.add t.text
    inc i
  sha(parts.join(" "))

proc blockLast(fi, bi: int): int = min(gFiles[fi].rep.blocks[bi].endLine, gFiles[fi].rep.total)

proc extractRows(fi, bi: int): seq[Riga] =
  ## 200:5:2 Le righe confrontabili di un blocco (sezione 2.3): GUARANTEE, ASSUME, DEFINE e SCENARIO riconosciute, dettagli compresi.
  if (fi, bi) in gRows: return gRows[(fi, bi)]
  ensure(fi)
  let f = gFiles[fi]
  let rep = f.rep
  let b = rep.blocks[bi]
  var firsts: seq[int]
  if b.headerOk and b.bk in ["CSC", "ENTITY"]:
    let last = blockLast(fi, bi)
    for k in rep.spans.keys:
      if k > b.line and k <= last: firsts.add k
    firsts.sort()
  var lateU = initHashSet[int]()
  for (l, _) in rep.lateUnrec: lateU.incl l
  for first in firsts:
    if first > rep.lineClass.len or rep.lineClass[first - 1] != 'r' or first in lateU: continue
    let at = gTokAt[fi]
    if first >= at.len - 1: continue
    let t0 = at[first]
    if t0 >= f.toks.len or f.toks[t0].line != first or f.toks[t0].kind != tkWord or f.toks[t0].text notin Generi: continue
    if t0 + 1 >= f.toks.len or f.toks[t0 + 1].kind != tkWord: continue
    let lastL = min(rep.spans[first], rep.total)
    let t1 = at[lastL + 1]
    var r = Riga(genere: f.toks[t0].text, id: f.toks[t0 + 1].text, first: first, last: lastL)
    r.impronta = improntaToks(f.toks, t0, t1)
    var ls: seq[string]
    for n in first .. lastL:
      if rep.lineClass[n - 1] == 'c': continue
      ls.add rep.srcLines[n - 1].strip(chars = {' ', '\t'})
    r.text = ls.join("\n")
    # lo stato effettivo: lo dice l'analisi per le garanzie, le ipotesi e i dettagli; per DEFINE e SCENARIO, dai loro elementi
    var known = false
    for ri in rep.rows:
      if ri.blockIdx == bi and ri.line == first:
        r.approvata = ri.contract
        known = true
    if not known:
      for ri in rep.detRows:
        if ri.blockIdx == bi and ri.line == first:
          r.approvata = ri.contract
          known = true
    if not known:
      var j = t0 + 2
      var det = false
      if j + 1 < t1 and f.toks[j].kind == tkWord and f.toks[j].text == "DETAILS":
        det = true
        j += 2
      var own = ""
      if j + 1 < t1 and f.toks[j].kind == tkWord and f.toks[j].text == "STATUS": own = f.toks[j + 1].text
      if own == "RATIFIED": r.approvata = b.headerOk
      elif own == "": r.approvata = (not det) and b.bk == "CSC" and b.status == skRat and b.headerOk
    var pc = 0
    for k, p in b.pieces:
      if p.line <= first: pc = k + 1
    r.piece = pc
    if pc > 0 and b.pieces[pc - 1].valid:
      r.dim = b.pieces[pc - 1].dim
      r.choice = b.pieces[pc - 1].choice
    result.add r
  gRows[(fi, bi)] = result

proc impBlocco(fi, bi: int): string =
  ensure(fi)
  let b = gFiles[fi].rep.blocks[bi]
  let at = gTokAt[fi]
  let last = blockLast(fi, bi)
  if b.line < 1 or b.line >= at.len or last + 1 >= at.len: return sha("")
  improntaToks(gFiles[fi].toks, at[b.line], at[last + 1])

proc tipoDi(b: BlockInfo): string = (if b.bk == "ENTITY": "ENTITY" else: "CSC")

# ---------------------------------------------------------------- l'insieme dei blocchi (sezione 2.3)

proc locate(f: Found, curFi: int, expectBk: string): (int, int) =
  ## 200:6:1 Il file e il blocco a cui porta una citazione trovata; (-1, -1) se non sta nell'insieme dei file.
  if not f.ok: return (-1, -1)
  var fj = -1
  if f.where.len == 0: fj = curFi
  else:
    let want = realOf(f.path)
    for i in 0 ..< gFiles.len:
      if realOf(gFiles[i].path) == want:
        fj = i
        break
  if fj < 0: return (-1, -1)
  ensure(fj)
  if gFiles[fj].unreadable.len > 0: return (-1, -1)
  for bj, b in gFiles[fj].rep.blocks:
    if b.headerOk and b.bk == expectBk and b.name == f.blk.name and b.line == f.line: return (fj, bj)
  (-1, -1)

proc nuovoBlocco(fi, bi: int, ruolo: string): Blocco =
  let b = gFiles[fi].rep.blocks[bi]
  Blocco(ruolo: ruolo, tipo: tipoDi(b), nome: b.name, versione: b.version, fi: fi, bi: bi,
    impronta: impBlocco(fi, bi), righe: extractRows(fi, bi))

proc addNonConf(ins: var Insieme, nome, motivo: string) =
  if (nome, motivo) notin ins.nonConf: ins.nonConf.add (nome, motivo)

proc costruisci(cfi, cbi: int): Insieme =
  ## 200:6:2 Lo scelto, i blocchi che cita (confini e parti, un solo livello) e quelli che citano lui, ciascuno una volta.
  var seen = initHashSet[(int, int)]()
  seen.incl (cfi, cbi)
  result.blocchi.add nuovoBlocco(cfi, cbi, "scelto")
  let blk = gFiles[cfi].rep.blocks[cbi]
  for k, c in blk.cites:
    if c.dup or c.kind notin {ckOffers, ckUses, ckPart}: continue
    let f = if k < blk.found.len: blk.found[k] else: Found()
    let (fj, bj) = locate(f, cfi, (if c.kind == ckPart: "ENTITY" else: "CSC"))
    if fj < 0:
      result.addNonConf c.name, "non_trovato"
      continue
    if (fj, bj) in seen: continue
    if hasErr(fj):
      result.addNonConf c.name, "con_errori"
      continue
    seen.incl (fj, bj)
    result.blocchi.add nuovoBlocco(fj, bj, (if c.kind == ckPart: "parte" else: "confine"))
  let nome = blk.name
  for fj in 0 ..< gFiles.len:
    if gFiles[fj].unreadable.len > 0 or nome notin gFiles[fj].raw: continue
    ensure(fj)
    for bj, b in gFiles[fj].rep.blocks:
      if not b.isEntity or not b.headerOk or (fj, bj) in seen: continue
      var cita = false
      for k, c in b.cites:
        if c.dup or c.name != nome or k >= b.found.len: continue
        if locate(b.found[k], fj, (if c.kind == ckPart: "ENTITY" else: "CSC")) == (cfi, cbi): cita = true
      if not cita: continue
      if hasErr(fj):
        result.addNonConf b.name, "con_errori"
        continue
      seen.incl (fj, bj)
      result.blocchi.add nuovoBlocco(fj, bj, "cita")

# ---------------------------------------------------------------- la richiesta (sezione 2.4)

proc ruoloTesto(r: string): string =
  if lingua == lgIt:
    case r
    of "scelto": "scelto"
    of "confine": "confine del blocco scelto"
    of "parte": "parte del blocco scelto"
    else: "cita il blocco scelto"
  else:
    case r
    of "scelto": "chosen"
    of "confine": "boundary of the chosen block"
    of "parte": "part of the chosen block"
    else: "cites the chosen block"

proc assegnaEtichette(ins: var Insieme): int =
  ## 200:7:1 Le etichette R1, R2, ... sono uniche nella richiesta, nell'ordine dei blocchi e delle righe. Restituisce il numero di righe.
  var n = 0
  for b in ins.blocchi.mitems:
    for r in b.righe.mitems:
      inc n
      r.label = "R" & $n
  n

proc sezioneBlocco(b: Blocco): string =
  ## 200:7:2 Una riga di testa, il testo del file senza le righe di solo commento, con l'etichetta davanti a ogni riga confrontabile, e la chiusura.
  let rep = gFiles[b.fi].rep
  let bk = rep.blocks[b.bi]
  var labelAt = initTable[int, string]()
  for r in b.righe: labelAt[r.first] = r.label
  let fn = baseName(b.fi)
  let ver = if b.versione.len > 0: " VERSION " & b.versione else: ""
  let ruolo = ruoloTesto(b.ruolo)
  let head = if lingua == lgIt: "----- " & b.tipo & " " & b.nome & ver & " (file " & fn & ", ruolo: " & ruolo & ") -----"
             else: "----- " & b.tipo & " " & b.nome & ver & " (file " & fn & ", role: " & ruolo & ") -----"
  let tail = if lingua == lgIt: "----- fine " & b.nome & " -----" else: "----- end of " & b.nome & " -----"
  var ls: seq[string]
  for n in bk.line .. blockLast(b.fi, b.bi):
    if rep.lineClass[n - 1] == 'c': continue
    if n in labelAt: ls.add labelAt[n] & " | " & rep.srcLines[n - 1].strip(chars = {' ', '\t'}, trailing = false)
    else: ls.add rep.srcLines[n - 1]
  head & "\n" & ls.join("\n") & "\n" & tail

proc componiRichiesta(ins: Insieme): string =
  var secs: seq[string]
  for b in ins.blocchi: secs.add b.sezione
  let t = if lingua == lgIt: TemplateIt else: TemplateEn
  let i = t.find("{{BLOCCHI}}")
  t[0 ..< i] & secs.join("\n") & t[i + "{{BLOCCHI}}".len .. ^1]

# ---------------------------------------------------------------- il file della coerenza (sezione 2.6)

proc jget(n: JNode, k: string): JNode =
  if n == nil or n.kind != jObj: return nil
  for i, kk in n.keys:
    if kk == k: return n.vals[i]

proc improntaValida(s: string): bool =
  s.len == 71 and s.startsWith("sha256:") and s[7 .. ^1].allCharsInSet({'0' .. '9', 'a' .. 'f'})

proc intOf(n: JNode, v: var int): bool =
  if n == nil or n.kind != jNum or n.s.len == 0 or n.s.len > 9 or not n.s.allCharsInSet({'0' .. '9'}): return false
  v = parseInt(n.s)
  true

proc leggiCoe(raw: string): CoeFile =
  ## 200:8:1 Il controllo della forma di un file della coerenza: o è usabile per intero o non lo è (come il file delle domande, DF5).
  result.esiste = true
  result.raw = raw
  proc no(m: string): CoeFile = CoeFile(esiste: true, valido: false, motivo: m, raw: raw)
  if raw.len > MaxByteFile: return no(testo(kDomMotGrande))
  if firstInvalidUtf8(raw) >= 0: return no(testo(kDomMotNonUtf8))
  let jr = parseStrict(raw)
  if not jr.ok or jr.root == nil: return no(testo(kDomMotJson))
  if jr.dupPath.len > 0: return no(testo(kDomMotChiaveRipetuta, jr.dupPath))
  let r = jr.root
  if r.kind != jObj: return no(testo(kDomMotNonOggetto))
  let fm = jget(r, "forma")
  if fm == nil or fm.kind != jStr or fm.s != FormaCoe: return no(testo(kDomMotForma, FormaCoe))
  let vs = jget(r, "versione")
  if vs == nil or vs.kind != jNum or vs.s != $VersCoe: return no(testo(kDomMotVersione))
  let vv = jget(r, "verifiche")
  if vv == nil or vv.kind != jArr: return no(testo(kDomMotCampo, "verifiche"))
  var vers: seq[Verifica]
  for q in vv.items:
    proc bad(k: string): CoeFile = no(testo(kDomMotCampo, k))
    if q == nil or q.kind != jObj: return bad("verifiche")
    var v: Verifica
    proc str(o: JNode, key: string, dst: var string): bool =
      let x = jget(o, key)
      if x == nil or x.kind != jStr: return false
      dst = x.s
      true
    for key in ["tipo_blocco", "blocco", "data", "modello", "fornitore", "lingua"]:
      var s = ""
      if not str(q, key, s): return bad(key)
      case key
      of "tipo_blocco": v.tipoBlocco = s
      of "blocco": v.blocco = s
      of "data": v.data = s
      of "modello": v.modello = s
      of "fornitore": v.fornitore = s
      else: v.lingua = s
    if v.tipoBlocco notin ["CSC", "ENTITY"]: return no(testo(kDomMotValore, "tipo_blocco"))
    if v.blocco.len == 0: return no(testo(kDomMotValore, "blocco"))
    if v.modello notin ["veloce", "accurato"]: return no(testo(kDomMotValore, "modello"))
    if v.fornitore notin ["claude", "locale"]: return no(testo(kDomMotValore, "fornitore"))
    if v.lingua notin ["it", "en"]: return no(testo(kDomMotValore, "lingua"))
    if not intOf(jget(q, "righe_lette"), v.righeLette): return bad("righe_lette")
    let lim = jget(q, "limite_raggiunto")
    if lim == nil or lim.kind != jBool: return bad("limite_raggiunto")
    v.limite = lim.s == "true"
    let bl = jget(q, "blocchi")
    if bl == nil or bl.kind != jArr: return bad("blocchi")
    for b in bl.items:
      var x: BloccoV
      if b == nil or b.kind != jObj or not str(b, "ruolo", x.ruolo) or not str(b, "tipo", x.tipo) or not str(b, "nome", x.nome) or
          not str(b, "impronta", x.impronta): return bad("blocchi")
      if not improntaValida(x.impronta): return no(testo(kDomMotValore, "impronta"))
      v.blocchi.add x
    let nc = jget(q, "non_confrontati")
    if nc == nil or nc.kind != jArr: return bad("non_confrontati")
    for b in nc.items:
      var nome, mot: string
      if b == nil or b.kind != jObj or not str(b, "nome", nome) or not str(b, "motivo", mot): return bad("non_confrontati")
      v.nonConf.add (nome, mot)
    let sc = jget(q, "scartati")
    if sc != nil:
      if sc.kind != jArr: return bad("scartati")
      for b in sc.items:
        var rg: string
        var n: int
        if b == nil or b.kind != jObj or not str(b, "ragione", rg) or not intOf(jget(b, "n"), n): return bad("scartati")
        v.scartati.add (rg, n)
    let cs = jget(q, "contrasti")
    if cs == nil or cs.kind != jArr: return bad("contrasti")
    var ids: seq[string]
    for c in cs.items:
      var x: Contrasto
      if c == nil or c.kind != jObj or not str(c, "id", x.id) or not str(c, "motivo", x.motivo) or not str(c, "domanda", x.domanda) or
          not str(c, "esito", x.esito): return bad("contrasti")
      if x.id.len < 2 or x.id[0] != 'k' or not x.id[1 .. ^1].allCharsInSet({'0' .. '9'}): return no(testo(kDomMotValore, "id"))
      if x.id in ids: return no(testo(kDomMotIdDoppio, x.id))
      ids.add x.id
      if x.esito notin ["aperto", "vale1", "vale2", "no"]: return no(testo(kDomMotValore, "esito"))
      let di = jget(c, "deciso_il")
      if di == nil or (di.kind != jNull and di.kind != jStr): return bad("deciso_il")
      if di.kind == jStr: x.decisoIl = di.s
      for rk in ["riga1", "riga2"]:
        let ro = jget(c, rk)
        if ro == nil or ro.kind != jObj: return bad(rk)
        var rr: RigaRef
        if not str(ro, "tipo_blocco", rr.tipoBlocco) or not str(ro, "blocco", rr.blocco) or not str(ro, "genere", rr.genere) or
            not str(ro, "id", rr.id) or not str(ro, "testo", rr.testo) or not str(ro, "impronta", rr.impronta): return bad(rk)
        if not improntaValida(rr.impronta): return no(testo(kDomMotValore, "impronta"))
        if rk == "riga1": x.r1 = rr else: x.r2 = rr
      v.contrasti.add x
    for o in vers:
      if o.tipoBlocco == v.tipoBlocco and o.blocco == v.blocco: return no(testo(kDomMotIdDoppio, v.blocco))
    vers.add v
  CoeFile(esiste: true, valido: true, raw: raw, verifiche: vers)

proc rigaRefW(r: RigaRef): W =
  wO({"tipo_blocco": wS(r.tipoBlocco), "blocco": wS(r.blocco), "genere": wS(r.genere), "id": wS(r.id), "testo": wS(r.testo),
    "impronta": wS(r.impronta)})

proc verificaW(v: Verifica): W =
  var bl, nc, sc, cs: seq[W]
  for b in v.blocchi: bl.add wO({"ruolo": wS(b.ruolo), "tipo": wS(b.tipo), "nome": wS(b.nome), "impronta": wS(b.impronta)})
  for (n, m) in v.nonConf: nc.add wO({"nome": wS(n), "motivo": wS(m)})
  for (r, n) in v.scartati: sc.add wO({"ragione": wS(r), "n": wI(n)})
  for c in v.contrasti:
    cs.add wO({"id": wS(c.id), "motivo": wS(c.motivo), "domanda": wS(c.domanda), "esito": wS(c.esito), "deciso_il": wSN(c.decisoIl),
      "riga1": rigaRefW(c.r1), "riga2": rigaRefW(c.r2)})
  wO({"tipo_blocco": wS(v.tipoBlocco), "blocco": wS(v.blocco), "data": wS(v.data), "modello": wS(v.modello), "fornitore": wS(v.fornitore),
    "lingua": wS(v.lingua), "righe_lette": wI(v.righeLette), "limite_raggiunto": wB(v.limite), "scartati": wA(sc), "blocchi": wA(bl),
    "non_confrontati": wA(nc), "contrasti": wA(cs)})

proc componiCoe(vers: seq[Verifica]): string =
  var vs: seq[W]
  for v in vers: vs.add verificaW(v)
  render(wO({"forma": wS(FormaCoe), "versione": wI(VersCoe), "verifiche": wA(vs)}), true) & "\n"

proc coePath(file: string): string = file & ".coerenza.json"

proc leggiCoeDisco(path: string): CoeFile =
  ## 200:8:2 Dal disco. Il file che non c'è: esiste = false, valido = true, nessuna verifica. Cartella o collegamento rotto: non valido.
  if not fileExists(path):
    if symlinkExists(path) or dirExists(path): return CoeFile(esiste: true, valido: false, motivo: testo(kDomMotNonLegge))
    return CoeFile(esiste: false, valido: true)
  try:
    if getFileSize(path) > MaxByteFile: return CoeFile(esiste: true, valido: false, motivo: testo(kDomMotGrande))
    leggiCoe(readFile(path))
  except IOError, OSError:
    CoeFile(esiste: true, valido: false, motivo: testo(kDomMotNonLegge))

proc trovaVerifica(f: CoeFile, tipo, nome: string): int =
  for i, v in f.verifiche:
    if v.tipoBlocco == tipo and v.blocco == nome: return i
  -1

# ---------------------------------------------------------------- stati e uscita (sezioni 2.6 e 2.7)

type
  Corrente = object
    trovata: bool
    fi, bi: int
    riga: Riga

proc cercaRiga(ins: Insieme, tipo, nome, genere, id: string): Corrente =
  ## 200:9:1 La riga com'è adesso: prima nei blocchi dell'insieme, poi in qualunque file dell'insieme dei file.
  proc inBlocco(fi, bi: int): Corrente =
    for r in extractRows(fi, bi):
      if r.genere == genere and r.id == id: return Corrente(trovata: true, fi: fi, bi: bi, riga: r)
  for b in ins.blocchi:
    if b.tipo == tipo and b.nome == nome:
      let c = inBlocco(b.fi, b.bi)
      if c.trovata: return c
      return Corrente()
  for fj in 0 ..< gFiles.len:
    if gFiles[fj].unreadable.len > 0 or nome notin gFiles[fj].raw: continue
    ensure(fj)
    for bj, b in gFiles[fj].rep.blocks:
      if b.headerOk and b.bk == tipo and b.name == nome:
        let c = inBlocco(fj, bj)
        if c.trovata: return c
        return Corrente()
  Corrente()

proc rigaOut(c: Corrente, ref0: RigaRef): W =
  ## 200:9:2 La riga dell'uscita: file e numero di riga dal file, mai dall'LLM; la riga che non c'è più mantiene il testo salvato.
  if c.trovata:
    wO({"file": wS(baseName(c.fi)), "percorso": wS(gFiles[c.fi].shown), "riga": wI(c.riga.first), "tipo_blocco": wS(ref0.tipoBlocco),
      "blocco": wS(ref0.blocco), "genere": wS(ref0.genere), "id": wS(ref0.id), "testo": wS(c.riga.text), "approvata": wB(c.riga.approvata),
      "presente": wB(true)})
  else:
    wO({"file": wS(""), "percorso": wS(""), "riga": wI(0), "tipo_blocco": wS(ref0.tipoBlocco), "blocco": wS(ref0.blocco),
      "genere": wS(ref0.genere), "id": wS(ref0.id), "testo": wS(ref0.testo), "approvata": wB(false), "presente": wB(false)})

type Tutte = seq[(int, CoeFile)]      ## i file della coerenza dell'insieme dei file, per indice di file

proc leggiTutte(): Tutte =
  for fi in 0 ..< gFiles.len:
    let c = leggiCoeDisco(coePath(gFiles[fi].path))
    if c.esiste and c.valido: result.add (fi, c)

proc esitoEffettivo(c: Contrasto, tutte: Tutte): (string, string) =
  ## 200:9:3 Sezione 2.6, «la stessa coppia in due verifiche»: l'esito con `deciso_il` più recente fra i file della coerenza dell'insieme, a impronte
  ## uguali; a parità vale quello di questo contrasto. Se nessuno ha `deciso_il`, l'esito è `aperto`.
  var best = c.decisoIl
  var esito = c.esito
  let key = pairKey(c)
  for (_, f) in tutte:
    for v in f.verifiche:
      for x in v.contrasti:
        if x.decisoIl.len > 0 and x.decisoIl > best and pairKey(x) == key:
          best = x.decisoIl
          esito = x.esito
  (esito, best)

proc contrastoOut(ins: Insieme, c: Contrasto, tutte: Tutte, extra: seq[(string, W)] = @[]): (W, string) =
  ## 200:9:4 Un contrasto per l'uscita e il suo stato (cambiato, non_contrasto, deciso, aperto), il primo che vale.
  let a = cercaRiga(ins, c.r1.tipoBlocco, c.r1.blocco, c.r1.genere, c.r1.id)
  let b = cercaRiga(ins, c.r2.tipoBlocco, c.r2.blocco, c.r2.genere, c.r2.id)
  let (esito, quando) = esitoEffettivo(c, tutte)
  var stato = "aperto"
  if not a.trovata or not b.trovata or a.riga.impronta != c.r1.impronta or b.riga.impronta != c.r2.impronta: stato = "cambiato"
  elif esito == "no": stato = "non_contrasto"
  elif esito in ["vale1", "vale2"]: stato = "deciso"
  var fields = @[("id", wS(c.id)), ("stato", wS(stato)), ("esito", wS(esito)), ("deciso_il", wSN(quando)), ("motivo", wS(c.motivo)),
    ("domanda", wS(c.domanda)), ("riga1", rigaOut(a, c.r1)), ("riga2", rigaOut(b, c.r2))]
  fields.add extra
  (wO(fields), stato)

proc altriOut(ins: Insieme, tipo, nome: string, cfi: int, tutte: Tutte, keys: var HashSet[string]): (seq[W], bool) =
  ## 200:9:6 «altri»: contrasti di altre verifiche con una riga nel blocco scelto, non già in `keys`; vale anche senza verifica propria (§2.9 punto 1).
  var altri: seq[W]
  var aperti = false
  for (fi, f) in tutte:
    for ov in f.verifiche:
      if fi == cfi and ov.tipoBlocco == tipo and ov.blocco == nome: continue
      for c in ov.contrasti:
        if not ((c.r1.tipoBlocco == tipo and c.r1.blocco == nome) or (c.r2.tipoBlocco == tipo and c.r2.blocco == nome)): continue
        let key = pairKey(c)
        if key in keys: continue
        keys.incl key
        let (w, st) = contrastoOut(ins, c, tutte, @[("verifica_file", wS(baseName(fi))), ("verifica_blocco", wS(ov.blocco))])
        altri.add w
        if st in ["aperto", "deciso"]: aperti = true
  (altri, aperti)

proc esitoJson(file: string, cfi: int, tipo, nome: string, ins: Insieme, coe: CoeFile, tutte: Tutte): string =
  ## 200:9:5 L'uscita di sezione 2.7, ricalcolata ogni volta dai file di adesso.
  let vi = trovaVerifica(coe, tipo, nome)
  var fields: seq[(string, W)] = @[("forma", wS(FormaEsito)), ("versione", wI(1)), ("file", wS(extractFilename(file))),
    ("tipo_blocco", wS(tipo)), ("blocco", wS(nome))]
  if vi < 0:
    var k0 = initHashSet[string]()
    let (altri0, _) = altriOut(ins, tipo, nome, cfi, tutte, k0)
    fields.add [("stato", wS("assente")), ("data", wNull()), ("modello", wNull()), ("righe_lette", wI(0)), ("limite_raggiunto", wB(false)),
      ("scartati", wA(@[])), ("blocchi", wA(@[])), ("cambiamenti", wA(@[])), ("non_confrontati", wA(@[])), ("contrasti", wA(@[])),
      ("altri", wA(altri0)), ("semplifica", wO({"si_puo": wB(false), "motivo": wS("verifica_assente")}))]
    return render(wO(fields), false)
  let v = coe.verifiche[vi]
  # i blocchi: gli stessi di quando si è verificato, con il segno di quelli cambiati o tolti; poi i nuovi
  var bl, camb: seq[W]
  var cambiati = 0
  for b in v.blocchi:
    var cur = -1
    for k, x in ins.blocchi:
      if x.tipo == b.tipo and x.nome == b.nome: cur = k
    let cambiato = cur < 0 or ins.blocchi[cur].impronta != b.impronta
    if cambiato:
      inc cambiati
      camb.add wO({"nome": wS(b.nome), "come": wS(if cur < 0: "tolto" else: "cambiato")})
    bl.add wO({"ruolo": wS(b.ruolo), "tipo": wS(b.tipo), "nome": wS(b.nome),
      "file": wS(if cur >= 0: baseName(ins.blocchi[cur].fi) else: ""), "percorso": wS(if cur >= 0: gFiles[ins.blocchi[cur].fi].shown else: ""),
      "cambiato": wB(cambiato)})
  for x in ins.blocchi:
    var had = false
    for b in v.blocchi:
      if x.tipo == b.tipo and x.nome == b.nome: had = true
    if not had:
      inc cambiati
      camb.add wO({"nome": wS(x.nome), "come": wS("aggiunto")})
  let attuale = cambiati == 0
  var nc, sc, cs: seq[W]
  for (n, m) in v.nonConf: nc.add wO({"nome": wS(n), "motivo": wS(m)})
  for (r, n) in v.scartati: sc.add wO({"ragione": wS(r), "n": wI(n)})
  var aperti = false
  var keys = initHashSet[string]()
  for c in v.contrasti:
    let (w, st) = contrastoOut(ins, c, tutte)
    cs.add w
    keys.incl pairKey(c)
    if st in ["aperto", "deciso"]: aperti = true
  let (altri, apAltri) = altriOut(ins, tipo, nome, cfi, tutte, keys)
  if apAltri: aperti = true
  var conErrori = false
  for (_, m) in v.nonConf:
    if m == "con_errori": conErrori = true
  var motivo = ""
  if not attuale: motivo = "verifica_superata"
  elif aperti: motivo = "contrasti_aperti"
  elif conErrori: motivo = "collegato_con_errori"
  fields.add [("stato", wS(if attuale: "attuale" else: "superata")), ("data", wS(v.data)), ("modello", wS(v.modello)),
    ("righe_lette", wI(v.righeLette)), ("limite_raggiunto", wB(v.limite)), ("scartati", wA(sc)), ("blocchi", wA(bl)),
    ("cambiamenti", wA(camb)), ("non_confrontati", wA(nc)), ("contrasti", wA(cs)), ("altri", wA(altri)),
    ("semplifica", wO({"si_puo": wB(motivo.len == 0), "motivo": wSN(motivo)}))]
  render(wO(fields), false)

# ---------------------------------------------------------------- la risposta dell'LLM (sezione 2.5)

type Voce = object
  r1, r2, motivo, domanda: string

proc controllaRisposta(raw: string, voci: var seq[Voce]): string =
  ## 200:10:1 La forma: JSON stretto, le sole chiavi `formato` e `contrasti`, voci di quattro stringhe, al più 30. "" se è buona, altrimenti il motivo.
  var a = 0
  var b = raw.len
  while a < b and raw[a] in {' ', '\t', '\r', '\n'}: inc a
  while b > a and raw[b - 1] in {' ', '\t', '\r', '\n'}: dec b
  let text = raw[a ..< b]
  if firstInvalidUtf8(text) >= 0: return testo(kNonEUTF8Valido)
  let jr = parseStrict(text)
  if not jr.ok or jr.root == nil or jr.root.kind != jObj: return testo(kNonEUnOggettoJSON)
  if jr.dupPath.len > 0: return testo(kChiaveRipetuta, jr.dupPath)
  let root = jr.root
  for k in root.keys:
    if k notin ["formato", "contrasti"]: return testo(kChiaveSconosciuta, k)
  let fm = jget(root, "formato")
  if fm == nil: return testo(kMancaLaChiave, "formato")
  if fm.kind != jStr or fm.s != "bcdd-coerenza-1": return testo(kCoeMotFormato)
  let cs = jget(root, "contrasti")
  if cs == nil: return testo(kMancaLaChiave, "contrasti")
  if cs.kind != jArr: return testo(kCoeMotTipo, "contrasti")
  if cs.items.len > MaxContrasti: return testo(kCoeMotTroppi)
  var out1: seq[Voce]
  for c in cs.items:
    if c == nil or c.kind != jObj: return testo(kCoeMotTipo, "contrasti")
    for k in c.keys:
      if k notin ["riga1", "riga2", "motivo", "domanda"]: return testo(kChiaveSconosciuta, k)
    var v: Voce
    for k in ["riga1", "riga2", "motivo", "domanda"]:
      let x = jget(c, k)
      if x == nil: return testo(kMancaLaChiave, k)
      if x.kind != jStr: return testo(kCoeMotTipo, k)
      case k
      of "riga1": v.r1 = x.s
      of "riga2": v.r2 = x.s
      of "motivo": v.motivo = x.s
      else: v.domanda = x.s
    out1.add v
  voci = out1
  ""

proc testoValido(s: string): bool =
  ## 200:10:2 Non vuoto, su una riga, al più 600 caratteri, senza caratteri di controllo.
  if s.strip().len == 0 or s.runeLen > 600: return false
  for c in s:
    if c < ' ' or c == '\127': return false
  true

# ---------------------------------------------------------------- il comando

proc uso(): string = testo(kUsoConsistency)

proc trovaScelto(fi: int, nome: string): int =
  ## 200:11:0 L'indice del blocco CSC o ENTITY `nome` nel file; -1 se non c'è.
  ensure(fi)
  if gFiles[fi].unreadable.len > 0: return -1
  result = -1
  for k, b in gFiles[fi].rep.blocks:
    if b.headerOk and b.bk in ["CSC", "ENTITY"] and b.name == nome and not b.isView: result = k

proc emit(s: string) =
  stdout.write s & "\n"
  stdout.flushFile()

proc erroreJson(file, tipo, nome, errore: string, extra: seq[(string, W)] = @[]): string =
  var f = @[("forma", wS(FormaEsito)), ("versione", wI(1)), ("file", wS(extractFilename(file))), ("tipo_blocco", wS(tipo)),
    ("blocco", wS(nome)), ("errore", wS(errore))]
  f.add extra
  render(wO(f), false)

proc coeIllegibile(file, tipo, nome: string, c: CoeFile) =
  emit erroreJson(file, tipo, nome, "coerenza_illeggibile")
  die(testo(kCoeFile, P, coePath(extractFilename(file)), c.motivo), 1)

proc scrivi(file, tipo, nome: string, coe: CoeFile, vers: seq[Verifica]) =
  ## 200:11:1 DF2: scrittura sicura con la rilettura prima di sostituire. Cambiato nel frattempo: `coerenza_cambiata`.
  let path = coePath(file)
  let content = componiCoe(vers)
  var why = ""
  var wr = wrFailed
  if content.len > MaxByteFile: why = testo(kDomMotGrande)
  else: wr = safeReplace(path, content, coe.raw, coe.esiste, why)
  if wr == wrChanged:
    emit erroreJson(file, tipo, nome, "coerenza_cambiata")
    die(testo(kDomCambiate, P, coePath(extractFilename(file))), 1)
  if wr != wrOk:
    emit erroreJson(file, tipo, nome, "coerenza_non_scritta")
    die(writeErrorMessage(P, coePath(extractFilename(file)), wr, why), 1)

proc rigaRefDi(b: Blocco, r: Riga): RigaRef =
  RigaRef(tipoBlocco: b.tipo, blocco: b.nome, genere: r.genere, id: r.id, testo: r.text, impronta: r.impronta)

proc costruisciDi(fi: int, nome: string): Insieme =
  ## 200:11:2 L'insieme riletto dopo una scrittura: il blocco scelto si ritrova per nome (il file può essere cambiato nel frattempo).
  let bi = trovaScelto(fi, nome)
  if bi < 0: return Insieme()
  costruisci(fi, bi)

proc semplificaStato*(file: string, dirs: seq[string], raw0, nome: string): string =
  ## 200:12:1: "" se Semplifica può partire sul blocco `nome`, altrimenti il motivo: i quattro di 3.2
  ## (`verifica_assente`, `verifica_superata`, `contrasti_aperti`, `collegato_con_errori`), più `coerenza_illeggibile` e `blocco_sconosciuto`.
  ## Legge la stessa uscita di `--show`: l'esito è ricalcolato dai file di adesso, nessuna regola in più qui.
  let cfi = caricaTutto(file, dirs, raw0)
  ensure(cfi)
  if gFiles[cfi].unreadable.len > 0: return "blocco_sconosciuto"
  let cbi = trovaScelto(cfi, nome)
  if cbi < 0: return "blocco_sconosciuto"
  let coe = leggiCoeDisco(coePath(file))
  if not coe.valido: return "coerenza_illeggibile"
  let tipo = tipoDi(gFiles[cfi].rep.blocks[cbi])
  let jr = parseStrict(esitoJson(file, cfi, tipo, nome, costruisci(cfi, cbi), coe, leggiTutte()))
  if not jr.ok or jr.root == nil: return "coerenza_illeggibile"
  let sm = jget(jr.root, "semplifica")
  let si = jget(sm, "si_puo")
  if si != nil and si.kind == jBool and si.s == "true": return ""
  let mo = jget(sm, "motivo")
  if mo != nil and mo.kind == jStr and mo.s.len > 0: return mo.s
  "verifica_assente"

proc runConsistency*(args: seq[string]) =
  var pos: seq[string]
  var cscName = ""
  var haveCsc = false
  var json = false
  var mode = ""            # "", "show", "decide"
  var decideId, decideVal = ""
  var modello = "veloce"
  var haveModello = false
  var dirs: seq[string]
  var i = 0
  while i < args.len:
    let a = args[i]
    if a == "--json":
      if json: die(uso(), 2)
      json = true
    elif a == "--show":
      if mode.len > 0: die(uso(), 2)
      mode = "show"
    elif a == "--decide":
      if mode.len > 0 or i + 2 >= args.len: die(uso(), 2)
      mode = "decide"
      decideId = args[i + 1]
      decideVal = args[i + 2]
      if decideVal notin ["vale1", "vale2", "no", "aperto"]: die(uso(), 2)
      i += 2
    elif a == "--csc":
      if haveCsc or i + 1 >= args.len: die(uso(), 2)
      haveCsc = true
      cscName = args[i + 1]
      inc i
    elif a == "--dir":
      if i + 1 >= args.len or args[i + 1] in dirs: die(uso(), 2)
      dirs.add args[i + 1]
      inc i
    elif a == "--modello":
      if haveModello or i + 1 >= args.len: die(uso(), 2)
      haveModello = true
      modello = checkModello(args[i + 1], uso(), P)
      inc i
    elif a.len > 0 and a[0] == '-': die(uso(), 2)
    else: pos.add a
    inc i
  if not json or not haveCsc or pos.len != 1 or (haveModello and mode.len > 0): die(uso(), 2)
  let file = pos[0]
  let raw0 = loadSource(P, file)
  for d in dirs: checkDirArg(P, d)
  if mode != "show": armGiornale("consistency", file)
  var limit = 0
  if mode == "":
    limit = envLimit(P, AttesaCoe)[0]
  # il blocco scelto: la CSC o l'entità NOME del file; sconosciuto = uso sbagliato (codice 2)
  let cfi = caricaTutto(file, dirs, raw0)
  ensure(cfi)
  if gFiles[cfi].unreadable.len > 0: die(testo(kFileNonLeggibile, P, file), 2)
  let cbi = trovaScelto(cfi, cscName)
  if cbi < 0: die(testo(kNessunaCSCNeENTITYNel, P, cscName), 2)
  let tipo = tipoDi(gFiles[cfi].rep.blocks[cbi])
  let nome = cscName
  let coe = leggiCoeDisco(coePath(file))

  if mode == "show":
    if not coe.valido: coeIllegibile(file, tipo, nome, coe)
    emit esitoJson(file, cfi, tipo, nome, costruisci(cfi, cbi), coe, leggiTutte())
    quit(0)

  if mode == "decide":
    if existsEnv("BCDD_ORA") and not validOra(getEnv("BCDD_ORA")): die(testo(kBCDDORANonValidaServe, P, getEnv("BCDD_ORA")), 2)
    if not coe.valido: coeIllegibile(file, tipo, nome, coe)
    let vi = trovaVerifica(coe, tipo, nome)
    if vi < 0: die(testo(kCoeNessunaVerifica, P, nome), 2)
    var vers = coe.verifiche
    var found = false
    for c in vers[vi].contrasti.mitems:
      if c.id == decideId:
        c.esito = decideVal
        c.decisoIl = isoNow()
        found = true
    if not found: die(testo(kCoeIdSconosciuto, P, nome, decideId), 2)
    scrivi(file, tipo, nome, coe, vers)
    # l'uscita si rifà dai file riletti
    let cfi2 = caricaTutto(file, dirs, loadSource(P, file))
    emit esitoJson(file, cfi2, tipo, nome, costruisciDi(cfi2, nome), leggiCoeDisco(coePath(file)), leggiTutte())
    quit(0)

  # la verifica: il file scelto senza errori, il file della coerenza utilizzabile, poi la richiesta
  let rep = gFiles[cfi].rep
  if rep.errs.len > 0:
    emit erroreJson(file, tipo, nome, "con_errori")
    die(testo(kCoeConErrori, P, $rep.errs.len), 1)
  if not coe.valido: coeIllegibile(file, tipo, nome, coe)
  gModello = modello
  let pv = pickProv(modello, false, P, true)
  var ins = costruisci(cfi, cbi)
  let nRighe = assegnaEtichette(ins)
  var sizes: seq[(string, int)]
  for b in ins.blocchi.mitems:
    b.sezione = sezioneBlocco(b)
    sizes.add (b.nome, b.sezione.len)
  let request = componiRichiesta(ins)
  if request.len > MaxByteRichiesta:
    var per: seq[W]
    for (n, s) in sizes: per.add wO({"nome": wS(n), "byte": wI(s)})
    emit erroreJson(file, tipo, nome, "troppo_grande", @[("byte", wA(per)), ("totale", wI(request.len)), ("limite", wI(MaxByteRichiesta))])
    die(testo(kCoeTroppoGrande, P, $request.len, $MaxByteRichiesta), 1)
  var voci: seq[Voce]
  var pending: seq[Voce]
  let rd = proc (o: string): string =
    result = controllaRisposta(o, pending)
  installSigint()
  let (msg, code) = callGeneric(request, pv, limit, extractFilename(file), P & ": ", testo(kNienteScrittoIlFileE), rd)
  if msg.len > 0: die(msg, code)
  voci = pending
  # le voci, una per una: il blocco, l'id, il file, la riga e il testo vengono dal file attraverso l'etichetta, mai dall'LLM
  var lab = initTable[string, (int, int)]()
  for bk, b in ins.blocchi:
    for rk, r in b.righe: lab[r.label] = (bk, rk)
  var scarti = initTable[string, int]()
  var nuovi: seq[Contrasto]
  var coppie = initHashSet[string]()
  for v in voci:
    var ragione = ""
    if v.r1 notin lab or v.r2 notin lab: ragione = "etichetta_inesistente"
    elif v.r1 == v.r2: ragione = "righe_uguali"
    elif (v.r1 & "|" & v.r2) in coppie or (v.r2 & "|" & v.r1) in coppie: ragione = "coppia_ripetuta"
    else:
      let (b1, k1) = lab[v.r1]
      let (b2, k2) = lab[v.r2]
      let ra = ins.blocchi[b1].righe[k1]
      let rb = ins.blocchi[b2].righe[k2]
      if b1 == b2 and ra.dim.len > 0 and ra.dim == rb.dim and ra.choice != rb.choice: ragione = "stessa_variante"
      elif not testoValido(v.motivo) or not testoValido(v.domanda): ragione = "testo_non_valido"
    if ragione.len > 0:
      scarti[ragione] = scarti.getOrDefault(ragione, 0) + 1
      continue
    coppie.incl v.r1 & "|" & v.r2
    let (b1, k1) = lab[v.r1]
    let (b2, k2) = lab[v.r2]
    nuovi.add Contrasto(motivo: v.motivo, domanda: v.domanda, esito: "aperto",
      r1: rigaRefDi(ins.blocchi[b1], ins.blocchi[b1].righe[k1]), r2: rigaRefDi(ins.blocchi[b2], ins.blocchi[b2].righe[k2]))
  # rifare la verifica: i contrasti noti a righe invariate restano con il loro esito, anche se l'LLM non li ripete
  let vi = trovaVerifica(coe, tipo, nome)
  var finali: seq[Contrasto]
  var alto = 0
  var vecchi: seq[Contrasto]
  if vi >= 0: vecchi = coe.verifiche[vi].contrasti
  for c in vecchi:
    alto = max(alto, parseInt(c.id[1 .. ^1]))
  var usati = initHashSet[string]()
  for nc in nuovi:
    var c = nc
    var trovato = false
    for oc in vecchi:
      if pairKey(oc) == pairKey(nc):
        c.id = oc.id
        c.esito = oc.esito
        c.decisoIl = oc.decisoIl
        usati.incl oc.id
        trovato = true
        break
    if not trovato:
      inc alto
      c.id = "k" & $alto
    finali.add c
  for oc in vecchi:
    if oc.id in usati: continue
    let a = cercaRiga(ins, oc.r1.tipoBlocco, oc.r1.blocco, oc.r1.genere, oc.r1.id)
    let b = cercaRiga(ins, oc.r2.tipoBlocco, oc.r2.blocco, oc.r2.genere, oc.r2.id)
    if a.trovata and b.trovata and a.riga.impronta == oc.r1.impronta and b.riga.impronta == oc.r2.impronta: finali.add oc
  var nv = Verifica(tipoBlocco: tipo, blocco: nome, data: isoNow(), modello: modello, fornitore: (if pv.locale: "locale" else: "claude"),
    lingua: $lingua, righeLette: nRighe, limite: voci.len >= MaxContrasti, nonConf: ins.nonConf, contrasti: finali)
  for r in Ragioni:
    if scarti.getOrDefault(r, 0) > 0: nv.scartati.add (r, scarti[r])
  for b in ins.blocchi: nv.blocchi.add BloccoV(ruolo: b.ruolo, tipo: b.tipo, nome: b.nome, impronta: b.impronta)
  var vers = coe.verifiche
  if vi >= 0: vers[vi] = nv else: vers.add nv
  scrivi(file, tipo, nome, coe, vers)
  # l'uscita si rifà dai file riletti: se un .csc è cambiato durante la chiamata, la verifica risulta superata
  let cfi2 = caricaTutto(file, dirs, loadSource(P, file))
  emit esitoJson(file, cfi2, tipo, nome, costruisciDi(cfi2, nome), leggiCoeDisco(coePath(file)), leggiTutte())
  quit(0)
