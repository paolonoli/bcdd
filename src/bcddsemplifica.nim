# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Noli Paolo
# 210:1:1 `bcdd simplify`: unire e dividere le righe VERBAL di un blocco, con l'LLM.
# 210:1:2 L'LLM propone, `bcdd` controlla: ogni parte (pezzo) di ogni riga di partenza deve avere una destinazione dichiarata; la persona
# 210:1:3 accetta o scarta; si scrive un solo file, con la scrittura sicura, e `FILE.prima` come `save`. Uscita solo JSON.
# 210:1:4 ✓ verificato: la verifica della coerenza (`semplificaStato`, bcddcoerenza), la chiamata (`callGeneric`), le regole del contratto
# 210:1:5 (`saveRulesViolation`), le regole del testo (`textReason`), l'insieme dei file e le occorrenze nei testi (`loadSet`, `scanTexts`
# 210:1:6 di bcddrenfind), `norm1` di bcddnote, la scrittura sicura (`safeReplace`): tutto riusato, nessun equivalente nuovo.
import std/[os, strutils, tables, sets, algorithm, unicode, sequtils, tempfiles]
import bcddlex, bcddcheck, bcddsafe, bcddtesti, bcddprog, bcddjson, bcddllm, bcddrefine, bcddrenfind, bcddratify, bcddsave, bcddnote, bcddsys
from bcddcoerenza import W, wNull, wB, wI, wS, wSN, wA, wO, render, MaxByteRichiesta, AttesaCoe, semplificaStato

const
  P = "bcdd simplify"
  FormaProp = "bcdd-semplifica"
  FormaEsito = "bcdd-semplifica-esito"
  FormaStato = "bcdd-semplifica-stato"
  FormaRisp = "bcdd-semplifica-1"
  MaxProposte = 6
  MaxParole = 80
  MaxByteStato = 4 * 1024 * 1024
  MaxTestoCitazione = 300
  TemplateIt = staticRead("../modelli/richiesta_semplifica.txt")
  TemplateEn = staticRead("../modelli/richiesta_semplifica.en.txt")

# ---------------------------------------------------------------- la risposta dell'LLM (3.4)

type
  Ris = object
    testo, verifica, verificaTesto: string
    pezzi: seq[string]

  Rip = object
    pezzo, ripete: string

  PropIn = object
    tipo, motivo: string
    righe: seq[string]
    risultati: seq[Ris]
    ripetuti: seq[Rip]

  Risposta = object
    proposte: seq[PropIn]

proc jget(n: JNode, k: string): JNode =
  if n == nil or n.kind != jObj: return nil
  for i, kk in n.keys:
    if kk == k: return n.vals[i]

proc isPieceId(s: string): bool =
  ## 210:2:1 `^[A-Za-z0-9_-]+[.]v?[0-9]+$` (3.4).
  let d = s.rfind('.')
  if d < 1 or d >= s.high: return false
  for c in s[0 ..< d]:
    if c notin {'A' .. 'Z', 'a' .. 'z', '0' .. '9', '_', '-'}: return false
  var t = s[d + 1 .. ^1]
  if t[0] == 'v': t = t[1 .. ^1]
  t.len > 0 and t.allCharsInSet({'0' .. '9'})

proc leggiRisposta(root: JNode, r: var Risposta): string =
  ## 210:2:2 La forma di una risposta (o del campo `risposta` del file di stato): "" se è buona, altrimenti il motivo. Le regole su che cosa
  ## una proposta può fare (numero di righe e di risultati, pezzi) non stanno qui: una proposta sbagliata non butta la risposta intera.
  if root == nil or root.kind != jObj: return testo(kNonEUnOggettoJSON)
  for k in root.keys:
    if k notin ["formato", "proposte"]: return testo(kChiaveSconosciuta, k)
  let fm = jget(root, "formato")
  if fm == nil: return testo(kMancaLaChiave, "formato")
  if fm.kind != jStr or fm.s != FormaRisp: return testo(kSemMotFormato)
  let ps = jget(root, "proposte")
  if ps == nil: return testo(kMancaLaChiave, "proposte")
  if ps.kind != jArr: return testo(kCoeMotTipo, "proposte")
  if ps.items.len > MaxProposte: return testo(kSemMotTroppe)
  var res: Risposta
  for q in ps.items:
    if q == nil or q.kind != jObj: return testo(kCoeMotTipo, "proposte")
    for k in q.keys:
      if k notin ["tipo", "righe", "motivo", "risultato", "ripetuti"]: return testo(kChiaveSconosciuta, k)
    for k in ["tipo", "righe", "motivo", "risultato", "ripetuti"]:
      if jget(q, k) == nil: return testo(kMancaLaChiave, k)
    var p: PropIn
    let tp = jget(q, "tipo")
    if tp.kind != jStr: return testo(kCoeMotTipo, "tipo")
    if tp.s notin ["unione", "divisione"]: return testo(kSemMotValore, "tipo")
    p.tipo = tp.s
    let mo = jget(q, "motivo")
    if mo.kind != jStr: return testo(kCoeMotTipo, "motivo")
    p.motivo = mo.s
    let rg = jget(q, "righe")
    if rg.kind != jArr: return testo(kCoeMotTipo, "righe")
    if rg.items.len < 1 or rg.items.len > 20: return testo(kSemMotValore, "righe")
    for x in rg.items:
      if x == nil or x.kind != jStr: return testo(kCoeMotTipo, "righe")
      p.righe.add x.s
    let rs = jget(q, "risultato")
    if rs.kind != jArr: return testo(kCoeMotTipo, "risultato")
    if rs.items.len < 1 or rs.items.len > 9: return testo(kSemMotValore, "risultato")
    for x in rs.items:
      if x == nil or x.kind != jObj: return testo(kCoeMotTipo, "risultato")
      for k in x.keys:
        if k notin ["testo", "verifica", "verifica_testo", "pezzi"]: return testo(kChiaveSconosciuta, k)
      var b: Ris
      for k in ["testo", "verifica", "verifica_testo", "pezzi"]:
        let v = jget(x, k)
        if v == nil: return testo(kMancaLaChiave, k)
        if k == "pezzi":
          if v.kind != jArr: return testo(kCoeMotTipo, k)
          if v.items.len < 1 or v.items.len > 500: return testo(kSemMotValore, k)
          for y in v.items:
            if y == nil or y.kind != jStr: return testo(kCoeMotTipo, k)
            if not isPieceId(y.s): return testo(kSemMotValore, k)
            b.pezzi.add y.s
        else:
          if v.kind != jStr: return testo(kCoeMotTipo, k)
          case k
          of "testo": b.testo = v.s
          of "verifica":
            if v.s notin ["JUDGEMENT", "INSPECTION"]: return testo(kSemMotValore, k)
            b.verifica = v.s
          else: b.verificaTesto = v.s
      p.risultati.add b
    let rp = jget(q, "ripetuti")
    if rp.kind != jArr: return testo(kCoeMotTipo, "ripetuti")
    if rp.items.len > 1000: return testo(kSemMotValore, "ripetuti")
    for x in rp.items:
      if x == nil or x.kind != jObj: return testo(kCoeMotTipo, "ripetuti")
      for k in x.keys:
        if k notin ["pezzo", "ripete"]: return testo(kChiaveSconosciuta, k)
      let a = jget(x, "pezzo")
      let b = jget(x, "ripete")
      if a == nil: return testo(kMancaLaChiave, "pezzo")
      if b == nil: return testo(kMancaLaChiave, "ripete")
      if a.kind != jStr or b.kind != jStr: return testo(kCoeMotTipo, "ripetuti")
      if not isPieceId(a.s) or not isPieceId(b.s): return testo(kSemMotValore, "ripetuti")
      p.ripetuti.add Rip(pezzo: a.s, ripete: b.s)
    res.proposte.add p
  r = res
  ""

proc controllaRisposta(raw: string, out1: var Risposta): string =
  ## 210:2:3 Il testo di una risposta dell'LLM: JSON stretto, poi la forma. "" se è buona.
  var a = 0
  var b = raw.len
  while a < b and raw[a] in {' ', '\t', '\r', '\n'}: inc a
  while b > a and raw[b - 1] in {' ', '\t', '\r', '\n'}: dec b
  let text = raw[a ..< b]
  if firstInvalidUtf8(text) >= 0: return testo(kNonEUTF8Valido)
  let jr = parseStrict(text)
  if not jr.ok or jr.root == nil or jr.root.kind != jObj: return testo(kNonEUnOggettoJSON)
  if jr.dupPath.len > 0: return testo(kChiaveRipetuta, jr.dupPath)
  leggiRisposta(jr.root, out1)

proc rispostaW(r: Risposta): W =
  var ps: seq[W]
  for p in r.proposte:
    var rg, rs, rp: seq[W]
    for x in p.righe: rg.add wS(x)
    for b in p.risultati:
      var pz: seq[W]
      for y in b.pezzi: pz.add wS(y)
      rs.add wO({"testo": wS(b.testo), "verifica": wS(b.verifica), "verifica_testo": wS(b.verificaTesto), "pezzi": wA(pz)})
    for x in p.ripetuti: rp.add wO({"pezzo": wS(x.pezzo), "ripete": wS(x.ripete)})
    ps.add wO({"tipo": wS(p.tipo), "righe": wA(rg), "motivo": wS(p.motivo), "risultato": wA(rs), "ripetuti": wA(rp)})
  wO({"formato": wS(FormaRisp), "proposte": wA(ps)})

# ---------------------------------------------------------------- i pezzi (3.4)

proc splitPezzi(s: string): seq[string] =
  ## 210:3:1 Il taglio dopo `;` `:` `,` `.` seguiti da uno spazio (o dalla fine), fuori da «» e da parentesi; un pezzo sotto i 25 caratteri si
  ## unisce al seguente, l'ultimo al precedente.
  let rs = s.toRunes
  var cut: seq[string]
  var cur = ""
  var d = 0
  for i, r in rs:
    cur.add $r
    if r == Rune(0xAB) or r == Rune('('): inc d
    elif r == Rune(0xBB) or r == Rune(')'): d = max(0, d - 1)
    elif d == 0 and r in [Rune(';'), Rune(':'), Rune(','), Rune('.')] and (i + 1 == rs.len or rs[i + 1] == Rune(' ')):
      cut.add cur.strip()
      cur = ""
  if cur.strip().len > 0: cut.add cur.strip()
  for p in cut:
    if result.len > 0 and result[^1].runeLen < 25: result[^1] = result[^1] & " " & p
    else: result.add p
  if result.len > 1 and result[^1].runeLen < 25:
    let last = result.pop()
    result[^1] = result[^1] & " " & last

# ---------------------------------------------------------------- le righe del blocco

type
  SRow = object
    id, kw, detailsOf, decision, why: string       ## why: "" se la riga si può unire o dividere, altrimenti il codice
    own: StatusKind
    approvata, ok: bool
    line, lastLine, piece: int
    testo, verTipo, verTesto, indent: string
    pezzi, vpezzi: seq[string]

  Ctx = object
    file: string
    dirs: seq[string]
    raw: string
    rep: Report
    bi: int
    rl: RawLines
    lx: Lexed
    tokAt: seq[int]
    rows: seq[SRow]
    byId: Table[string, int]
    baseUnrec: int
    words: HashSet[string]

proc isWordCh(r: Rune): bool =
  let v = int(r)
  (v >= ord('0') and v <= ord('9')) or v == ord('_') or isAlpha(r) or isCombining(r)

proc wordSpans(s: string): seq[(int, int)] =
  ## 210:4:1 Le parole come (inizio, fine) in byte: lettere, cifre, `_` e un `-` fra due di questi caratteri (come il lessico, L3).
  var i = 0
  while i < s.len:
    var r: Rune
    fastRuneAt(s, i, r, false)
    let rl = runeLenAt(s, i)
    if not isWordCh(r):
      i += rl
      continue
    var j = i + rl
    while j < s.len:
      var r2: Rune
      fastRuneAt(s, j, r2, false)
      let l2 = runeLenAt(s, j)
      if isWordCh(r2): j += l2
      elif s[j] == '-' and j + 1 < s.len:
        var r3: Rune
        fastRuneAt(s, j + 1, r3, false)
        if isWordCh(r3): inc j else: break
      else: break
    result.add (i, j)
    i = j

proc toksOfLine(cx: Ctx, n: int): seq[Tok] =
  if n < 1 or n + 1 >= cx.tokAt.len: return
  for i in cx.tokAt[n] ..< cx.tokAt[n + 1]: result.add cx.lx.toks[i]

proc stripQ(t: Tok): string = t.text[1 ..< t.text.high]

proc parseRow(cx: Ctx, ri: RowInfo): SRow =
  ## 210:4:2 Una riga GUARANTEE o ASSUME del blocco. Si può unire o dividere solo se è VERBAL e ha la forma semplice
  ## `KW id [DETAILS x] [STATUS HYPOTHESIS | STATUS RATIFIED BY D-n]: VERBAL "t" VERIFY BY JUDGEMENT|INSPECTION "v"` senza commenti dentro:
  ## altrimenti rifarla le farebbe perdere ciò che non si vede.
  result = SRow(id: ri.id, kw: ri.kw, detailsOf: ri.detailsOf, own: ri.own, decision: ri.decision, approvata: ri.contract,
    line: ri.line, lastLine: ri.lastLine, piece: ri.piece)
  let l0 = cx.rep.srcLines[ri.line - 1]
  result.indent = l0[0 ..< (l0.len - l0.strip(trailing = false).len)]
  if ri.grade != grVerbal:
    result.why = "riga_non_verbale"
    return
  result.why = "riga_forma_insolita"
  if not isPieceId(ri.id & ".1"): return
  let a = cx.tokAt[ri.line]
  let b = cx.tokAt[ri.lastLine + 1]
  let ts = cx.lx.toks
  var k = a
  proc w(t: string, off = 0): bool = k + off < b and ts[k + off].kind == tkWord and ts[k + off].text == t
  if not (w(ri.kw) and w(ri.id, 1)): return
  k += 2
  if w("DETAILS"):
    if k + 1 >= b or ts[k + 1].kind != tkWord or ts[k + 1].text != ri.detailsOf: return
    k += 2
  if w("STATUS"):
    if w("HYPOTHESIS", 1): k += 2
    elif w("RATIFIED", 1) and w("BY", 2) and k + 3 < b and ts[k + 3].kind == tkWord: k += 4
    else: return
  if not (k < b and ts[k].kind == tkSym and ts[k].text == ":"): return
  inc k
  if not w("VERBAL"): return
  inc k
  if not (k < b and ts[k].kind == tkStr and ts[k].closed and ts[k].line == ts[k].endLine): return
  result.testo = stripQ(ts[k])
  inc k
  if not (w("VERIFY") and w("BY", 1) and (w("JUDGEMENT", 2) or w("INSPECTION", 2))): return
  result.verTipo = ts[k + 2].text
  k += 3
  if not (k < b and ts[k].kind == tkStr and ts[k].closed and ts[k].line == ts[k].endLine): return
  result.verTesto = stripQ(ts[k])
  inc k
  if k != b: return
  # nessun commento dentro la riga: né righe di solo commento, né un commento dopo l'ultimo elemento di una riga
  for n in ri.line .. ri.lastLine:
    if cx.rep.lineClass[n - 1] == 'c': return
    var maxEnd = 0
    for t in toksOfLine(cx, n): maxEnd = max(maxEnd, t.col + t.text.len)
    let line = cx.rep.srcLines[n - 1]
    if maxEnd < line.len and line[maxEnd .. ^1].strip().len > 0: return
  result.why = ""
  result.ok = true
  result.pezzi = splitPezzi(result.testo)
  result.vpezzi = splitPezzi(result.verTesto)

proc trovaBlocco(rep: Report, nome: string): int =
  result = -1
  for k, b in rep.blocks:
    if b.headerOk and b.bk in ["CSC", "ENTITY"] and b.name == nome and not b.isView: result = k

proc buildCtx(file: string, dirs: seq[string], raw, nome: string): Ctx =
  ## 210:4:3 Il file com'è: l'analisi con le citazioni (per il confronto del «prima»), il lessico e le righe del blocco scelto.
  result.file = file
  result.dirs = dirs
  result.raw = raw
  result.rep = analyze(raw)
  resolveCitations(result.rep, file, dirs)
  result.baseUnrec = result.rep.unrecLines
  result.bi = trovaBlocco(result.rep, nome)
  result.rl = rawLines(raw)
  result.lx = lex(normalizeSource(raw))
  let total = result.lx.lines.len
  result.tokAt = newSeq[int](total + 2)
  var ti = 0
  for ln in 1 .. total + 1:
    result.tokAt[ln] = ti
    while ti < result.lx.toks.len and result.lx.toks[ti].line == ln: inc ti
  result.tokAt[total + 1] = result.lx.toks.len
  for l in result.rep.srcLines:
    for (a, b) in wordSpans(l):
      let w = l[a ..< b]
      result.words.incl w
      if '-' in w:
        for part in w.split('-'):
          if part.len > 0: result.words.incl part
  if result.bi < 0: return
  for ri in result.rep.rows:
    if ri.blockIdx != result.bi or ri.kw notin ["GUARANTEE", "ASSUME"]: continue
    result.rows.add parseRow(result, ri)
  for k, r in result.rows:
    if r.id notin result.byId: result.byId[r.id] = k

# ---------------------------------------------------------------- le proposte, controllate (3.4 e 3.5)

type
  NewRow = object
    id, kw, details, testo, verTipo, verTesto, indent: string
    hyp: bool

  PezzoOut = object
    pezzo, testo, ripete, ripeteTesto: string
    finisce: seq[string]
    uguale: int                 ## -1 non ripetuto, 0 testo diverso, 1 uguale

  Citaz = object
    id, file, percorso, testo, dove: string
    riga: int

  PropOut = object
    n, tipo, motivo, codice, ragione: string
    valida: bool
    partenza: seq[int]          ## le righe di partenza, nell'ordine del file
    survivor: int
    nuove: seq[NewRow]
    tolte: seq[int]
    pezzi: seq[PezzoOut]
    spostati: seq[string]
    citazioni: seq[Citaz]

proc nz(s: string): string =
  ## 210:5:1 NZ1 di (`norm1`), senza la punteggiatura finale e senza una «e» o «and» iniziale.
  result = norm1(s)
  while result.len > 0 and result[^1] in {'.', ',', ';', ':', ' '}: result.setLen(result.len - 1)
  if result.startsWith("e "): result = result[2 .. ^1]
  elif result.startsWith("and "): result = result[4 .. ^1]

proc compostaRiga(n: NewRow): (string, string) =
  ## 210:5:2 Le due righe di una riga nuova: la prima con lo STATUS se serve, la seconda sotto VERBAL (come `substLines` di refine).
  var pre = n.indent & n.kw & " " & n.id
  if n.details.len > 0: pre.add " DETAILS " & n.details
  if n.hyp: pre.add " STATUS HYPOTHESIS"
  pre.add ":"
  (pre & " VERBAL \"" & n.testo & "\"",
   n.indent & ' '.repeat(pre.runeLen - n.indent.runeLen + 1) & "VERIFY BY " & n.verTipo & " \"" & n.verTesto & "\"")

proc allocIds(base: string, n: int, used: HashSet[string], res: var seq[string]): bool =
  ## 210:5:3 3.5: id della riga divisa più `a`, `b`… se finisce con una cifra; più `1`, `2`… se finisce con una lettera. Salta gli id usati.
  let digitEnd = base.len > 0 and base[^1] in {'0' .. '9'}
  var cand = 0
  while res.len < n:
    var c: string
    if digitEnd:
      if cand >= 26: return false
      c = base & $char(ord('a') + cand)
    else:
      if cand >= 99: return false
      c = base & $(cand + 1)
    inc cand
    if c in used or not validId(c): continue
    res.add c
  true

proc ragioneDi(codice: string, args: openArray[string] = []): string =
  let a0 = (if args.len > 0: args[0] else: "")
  let a1 = (if args.len > 1: args[1] else: "")
  case codice
  of "riga_inesistente": testo(kSemRgRigaInesistente, a0, a1)
  of "riga_non_verbale": testo(kSemRgNonVerbale, a0, a1)
  of "riga_forma_insolita": testo(kSemRgFormaInsolita, a0, a1)
  of "generi_diversi": testo(kSemRgGeneri)
  of "segmenti_diversi": testo(kSemRgSegmenti)
  of "riga_ripetuta": testo(kSemRgRigaRipetuta, a0, a1)
  of "riga_in_altra_proposta": testo(kSemRgAltraProposta, a0, a1)
  of "numero_righe": testo(kSemRgNumeroRighe)
  of "numero_risultati": testo(kSemRgNumeroRisultati)
  of "pezzo_senza_destinazione": testo(kSemRgPezzoSenzaDestinazione, a0, a1)
  of "pezzo_inventato": testo(kSemRgPezzoInventato, a0, a1)
  of "pezzo_doppio": testo(kSemRgPezzoDoppio, a0, a1)
  of "ripete_non_valido": testo(kSemRgRipeteNonValido, a0, a1)
  of "risultato_senza_pezzi": testo(kSemRgRisultatoSenzaPezzi, a0, a1)
  of "divisione_non_breve": testo(kSemRgDivisioneNonBreve, a0, a1)
  of "id_finiti": testo(kSemRgIdFiniti, a0, a1)
  of "testo_risultato": testo(kSemRgTestoRisultato, a0, a1)
  of "non_passa_check": testo(kSemRgNonPassaCheck, a0, a1)
  of "righe_non_riconosciute": testo(kSemRgRigheNonRiconosciute)
  of "regole_di_save": testo(kSemRgRegoleSave, a0, a1)
  of "dettaglio_non_modificabile": testo(kSemRgDettaglioNonModificabile, a0, a1)
  else: codice

proc nextVersion(v: string): string =
  var g = v.split('.')
  if g.len == 0 or g[^1].len == 0 or not g[^1].allCharsInSet({'0' .. '9'}) or g[^1].len > 6: return v & ".1"
  g[^1] = $(parseInt(g[^1]) + 1)
  g.join(".")

proc versioneValida(s: string): bool =
  ## 210:5:4 Un numero puntato (GRAMMATICA_F1 L10), come `versioneValida` dell'editor: gruppi di cifre separati da un punto.
  if s.len == 0 or s.len > 24: return false
  for g in s.split('.'):
    if g.len notin 1 .. 6 or not g.allCharsInSet({'0' .. '9'}): return false
  true

proc fraseValida(s: string): bool =
  if s.strip().len == 0 or s.runeLen > 200: return false
  for c in s:
    if ord(c) < 0x20 or ord(c) == 0x7f: return false
  true

proc valuta(cx: Ctx, p: PropIn, n: int, used: var HashSet[string]): PropOut =
  ## 210:5:5 I controlli 1-3 di 3.4 su una proposta, e la sua forma (righe nuove, righe tolte, destinazione di ogni pezzo).
  result = PropOut(n: "p" & $n, tipo: p.tipo, motivo: p.motivo, survivor: -1)
  template no(cod: string, a: openArray[string] = []) =
    result.codice = cod
    result.ragione = ragioneDi(cod, a)
    return
  # 1. le righe
  if (p.tipo == "unione" and (p.righe.len < 2 or p.righe.len > 20)) or (p.tipo == "divisione" and p.righe.len != 1):
    no("numero_righe")
  var seen = initHashSet[string]()
  for id in p.righe:
    if id notin cx.byId: no("riga_inesistente", [id])
    if id in seen: no("riga_ripetuta", [id])
    seen.incl id
    let r = cx.rows[cx.byId[id]]
    if not r.ok: no(r.why, [id])
    result.partenza.add cx.byId[id]
  for k in result.partenza:
    if cx.rows[k].kw != cx.rows[result.partenza[0]].kw: no("generi_diversi")
    if cx.rows[k].piece != cx.rows[result.partenza[0]].piece: no("segmenti_diversi")
  result.partenza.sort()
  result.survivor = result.partenza[0]
  # 2. i risultati
  if (p.tipo == "unione" and p.risultati.len != 1) or (p.tipo == "divisione" and (p.risultati.len < 3 or p.risultati.len > 9)):
    no("numero_risultati")
  # 3. i pezzi: ognuno ha una destinazione dichiarata
  var universe = initTable[string, (string, bool)]()      # pezzo -> (testo, è della verifica)
  var order: seq[string]
  for k in result.partenza:
    let r = cx.rows[k]
    for i, t in r.pezzi:
      universe[r.id & "." & $(i + 1)] = (t, false)
      order.add r.id & "." & $(i + 1)
    for i, t in r.vpezzi:
      universe[r.id & ".v" & $(i + 1)] = (t, true)
      order.add r.id & ".v" & $(i + 1)
  var kept = initHashSet[string]()
  for i, b in p.risultati:
    for z in b.pezzi:
      if z notin universe: no("pezzo_inventato", [z])
      kept.incl z
  for i, b in p.risultati:
    if b.pezzi.len == 0: no("risultato_senza_pezzi", [$(i + 1)])
  var rep = initTable[string, string]()
  for x in p.ripetuti:
    if x.pezzo notin universe: no("pezzo_inventato", [x.pezzo])
    if x.ripete notin universe or x.ripete == x.pezzo: no("ripete_non_valido", [x.pezzo, x.ripete])
    if x.pezzo in kept or x.pezzo in rep: no("pezzo_doppio", [x.pezzo])
    if x.ripete notin kept or universe[x.ripete][1] != universe[x.pezzo][1]: no("ripete_non_valido", [x.pezzo, x.ripete])
    rep[x.pezzo] = x.ripete
  for z in order:
    if z notin kept and z notin rep: no("pezzo_senza_destinazione", [z])
  # 4. i testi
  for i, b in p.risultati:
    let why = textReasonText(b.testo, b.verifica, b.verificaTesto)
    if why.len > 0: no("testo_risultato", [$(i + 1), why])
  if p.tipo == "divisione" and p.risultati[0].testo.runeLen >= cx.rows[result.survivor].testo.runeLen:
    no("divisione_non_breve", [cx.rows[result.survivor].id])
  # la forma del risultato
  let sv = cx.rows[result.survivor]
  var resIds: seq[string]
  if p.tipo == "unione":
    var tg = initHashSet[string]()
    var base = false
    var unitedIds = initHashSet[string]()
    for k in result.partenza: unitedIds.incl cx.rows[k].id
    for k in result.partenza:
      let d = cx.rows[k].detailsOf
      if d.len == 0: base = true
      elif d notin unitedIds: tg.incl d
    var det = ""
    if not base and tg.len == 1:
      for d in tg: det = d
    let b = p.risultati[0]
    result.nuove.add NewRow(id: sv.id, kw: sv.kw, details: det, testo: b.testo, verTipo: b.verifica, verTesto: b.verificaTesto,
      indent: sv.indent, hyp: sv.own != skNone)
    for k in result.partenza:
      if k != result.survivor: result.tolte.add k
    resIds = @[sv.id]
  else:
    var ids: seq[string]
    if not allocIds(sv.id, p.risultati.len - 1, cx.words + used, ids): no("id_finiti", [sv.id])
    for i in ids: used.incl i
    for i, b in p.risultati:
      let first = i == 0
      result.nuove.add NewRow(id: (if first: sv.id else: ids[i - 1]), kw: sv.kw, details: (if first: sv.detailsOf else: sv.id),
        testo: b.testo, verTipo: b.verifica, verTesto: b.verificaTesto, indent: sv.indent, hyp: (if first: sv.own != skNone else: true))
      resIds.add result.nuove[^1].id
  # i dettagli delle righe tolte passano alla riga che resta
  var tolteIds = initHashSet[string]()
  for k in result.tolte: tolteIds.incl cx.rows[k].id
  for r in cx.rows:
    if r.detailsOf in tolteIds and r.id notin seen: result.spostati.add r.id
  # dove finisce ogni pezzo
  for z in order:
    var o = PezzoOut(pezzo: z, testo: universe[z][0], uguale: -1)
    if z in rep:
      o.ripete = rep[z]
      o.ripeteTesto = universe[rep[z]][0]
      o.uguale = (if nz(o.testo) == nz(o.ripeteTesto): 1 else: 0)
    let target = (if z in rep: rep[z] else: z)
    for i, b in p.risultati:
      if target in b.pezzi: o.finisce.add resIds[i]
    result.pezzi.add o
  result.valida = true

# ---------------------------------------------------------------- comporre il testo (3.5)

type LineRec = object
  t, eol: string

type Ed = tuple[a, b: int, s: string]

proc applyEdits(line: string, eds: seq[Ed]): string =
  ## 210:6:1 Sostituzioni di intervalli di byte in una riga, da destra a sinistra: le colonne di sinistra restano giuste.
  var es = eds
  es.sort(proc (x, y: Ed): int = cmp(y.a, x.a))
  result = line
  for e in es: result = result[0 ..< e.a] & e.s & result[e.b .. ^1]

proc revertSpan(ts: seq[Tok]): (int, int) =
  ## 210:6:2 L'intervallo `RATIFIED BY D-n` dopo uno STATUS (da riscrivere `HYPOTHESIS`, come «Nuova versione»); (-1, -1) se non c'è.
  for k in 0 ..< max(0, ts.len - 3):
    if ts[k].kind == tkWord and ts[k].text == "STATUS" and ts[k + 1].text == "RATIFIED" and ts[k + 2].text == "BY" and ts[k + 3].kind == tkWord:
      return (ts[k + 1].col, ts[k + 3].col + ts[k + 3].text.len)
  (-1, -1)

proc editRow(cx: Ctx, r: SRow, revert: bool, newDetails: string, ok: var bool): string =
  ## 210:6:3 La prima riga di una riga che resta: lo STATUS proprio da approvare e, se serve, un altro `DETAILS`.
  let line = cx.rep.srcLines[r.line - 1]
  let ts = cx.toksOfLine(r.line)
  var eds: seq[Ed]
  ok = true
  if revert and r.own == skRat:
    let (a, b) = revertSpan(ts)
    if a < 0:
      ok = false
      return line
    eds.add (a, b, "HYPOTHESIS")
  if newDetails.len > 0 and newDetails != r.detailsOf:
    if ts.len < 4 or ts[2].text != "DETAILS" or ts[3].text != r.detailsOf:
      ok = false
      return line
    eds.add (ts[3].col, ts[3].col + ts[3].text.len, newDetails)
  applyEdits(line, eds)

proc comporre(cx: Ctx, props: seq[PropOut], versione, frase: string, t1, t2: var string): string =
  ## 210:6:3 Sezione 3.5: due testi. `t1` è la nuova versione con le sole righe toccate rimesse da approvare; `t2` ha anche le unioni e le
  ## divisioni. Restituisce "" se va bene, altrimenti `codice\x1fdettaglio` della ragione per cui non si può comporre.
  let b = cx.rep.blocks[cx.bi]
  var bom = ""
  if cx.raw.len >= 3 and cx.raw[0] == '\xEF' and cx.raw[1] == '\xBB' and cx.raw[2] == '\xBF': bom = cx.raw[0 .. 2]
  var lines: seq[LineRec]
  var dflt = "\n"
  for i in 0 ..< cx.rl.starts.len:
    lines.add LineRec(t: cx.raw[cx.rl.starts[i] ..< cx.rl.ends[i]], eol: cx.rl.eol[i])
  for l in lines:
    if l.eol.len > 0:
      dflt = l.eol
      break
  proc eolOr(i: int): string = (if lines[i].eol.len > 0: lines[i].eol else: dflt)
  # l'intestazione: il numero e, se il blocco è approvato, lo STATUS da approvare (sulla riga dell'intestazione o su una sua)
  var hdrEds: seq[Ed]
  let hts = cx.toksOfLine(b.line)
  var vOk = false
  for k in 0 ..< max(0, hts.len - 1):
    if hts[k].kind == tkWord and hts[k].text == "VERSION":
      hdrEds.add (hts[k + 1].col, hts[k + 1].col + hts[k + 1].text.len, versione)
      vOk = true
      break
  if not vOk: return "non_passa_check\x1fVERSION"
  var stLine = -1
  var stEds: seq[Ed]
  if b.status == skRat:
    stLine = b.statusLine
    let (a, e) = revertSpan(cx.toksOfLine(stLine))
    if a < 0: return "non_passa_check\x1fSTATUS"
    if stLine == b.line: hdrEds.add (a, e, "HYPOTHESIS")
    else: stEds.add (a, e, "HYPOTHESIS")
  let hdr = applyEdits(cx.rep.srcLines[b.line - 1], hdrEds)
  let stText = (if stLine > 0 and stLine != b.line: applyEdits(cx.rep.srcLines[stLine - 1], stEds) else: "")
  # le righe: chi sparisce, chi cambia, chi cambia solo il DETAILS
  var removedTo = initTable[string, string]()
  var starting = initHashSet[int]()
  for p in props:
    for k in p.partenza: starting.incl k
    for k in p.tolte: removedTo[cx.rows[k].id] = cx.rows[p.survivor].id
  var retarget: seq[int]
  for k, r in cx.rows:
    if k notin starting and r.detailsOf.len > 0 and r.detailsOf in removedTo: retarget.add k
  proc marker(r: SRow, into: string): string =
    let stato = if r.own == skRat and r.decision.len > 0: testo(kSemApprovataCon, r.decision)
                elif r.approvata and cx.rep.blocks[cx.bi].decision.len > 0 and r.own == skNone: testo(kSemApprovataCon, cx.rep.blocks[cx.bi].decision)
                elif r.approvata: testo(kSemApprovataCon, r.decision)
                else: testo(kSemDaApprovare)
    r.indent & "-- " & testo(kSemSegnoUnita, r.id, stato, into, versione)
  for mode in 1 .. 2:
    var edited = initTable[int, string]()
    var replaced = initTable[int, seq[string]]()
    var skip = initHashSet[int]()
    edited[b.line - 1] = hdr
    if stLine > 0 and stLine != b.line: edited[stLine - 1] = stText
    var ok = true
    template toccata(k: int, nd: string) =
      let r = cx.rows[k]
      let s = editRow(cx, r, true, nd, ok)
      if not ok: return "dettaglio_non_modificabile\x1f" & r.id
      if mode == 1 or nd.len > 0 or s != cx.rep.srcLines[r.line - 1]: edited[r.line - 1] = s
    if mode == 1:
      for k in starting: toccata(k, "")
      for k in retarget: toccata(k, "")
    else:
      for k in retarget: toccata(k, removedTo[cx.rows[k].detailsOf])
      for p in props:
        let sv = cx.rows[p.survivor]
        var outL: seq[string]
        for nr in p.nuove:
          var x = nr
          if x.details in removedTo: x.details = removedTo[x.details]
          let (l1, l2) = compostaRiga(x)
          outL.add l1
          outL.add l2
        replaced[sv.line - 1] = outL
        for i in sv.line .. sv.lastLine - 1: skip.incl i        # le righe dopo la prima della regione; l'ultima si salta qui sotto
        for k in p.tolte:
          let r = cx.rows[k]
          replaced[r.line - 1] = @[marker(r, sv.id)]
          for i in r.line .. r.lastLine - 1: skip.incl i
    # l'uscita
    var res = bom
    var regionEnd = initTable[int, int]()
    for p in props:
      if mode == 2:
        regionEnd[cx.rows[p.survivor].line - 1] = cx.rows[p.survivor].lastLine - 1
        for k in p.tolte: regionEnd[cx.rows[k].line - 1] = cx.rows[k].lastLine - 1
    for i in 0 ..< lines.len:
      if i == b.line - 1: res.add "-- VERSION " & versione & ": " & frase.strip & eolOr(i)
      if i in skip: continue
      if i in replaced:
        let ls = replaced[i]
        let last = regionEnd[i]
        var mid = lines[i].eol
        if mid.len == 0: mid = dflt
        for j, t in ls:
          res.add t
          res.add (if j == ls.high: lines[last].eol else: mid)
        continue
      if i in edited: res.add edited[i] & lines[i].eol
      else: res.add lines[i].t & lines[i].eol
    if mode == 1: t1 = res else: t2 = res
  ""

proc controllaTesto(cx: Ctx, t2: string): (string, string) =
  ## 210:6:4 Il controllo di un testo composto, sul solo FILE: nessun errore e nessuna riga non riconosciuta in più. (codice, dettaglio)
  var rep = analyze(t2)
  resolveCitations(rep, cx.file, cx.dirs)
  if rep.errs.len > 0:
    let e = rep.errs[0]
    return ("non_passa_check", e.code & " " & e.msg & " (" & $e.line & ")")
  if rep.unrecLines > cx.baseUnrec: return ("righe_non_riconosciute", "")
  ("", "")

proc verificaComposta(cx: Ctx, props: seq[PropOut], versione, frase: string, t1, t2: var string): (string, string) =
  ## 210:6:5 Compone, poi applica i due passaggi alle regole di `save` e il controllo di check. (codice, dettaglio), ("", "") se va bene.
  let c = comporre(cx, props, versione, frase, t1, t2)
  if c.len > 0:
    let p = c.split('\x1f')
    return (p[0], p[1])
  let v1 = saveRulesViolation(cx.raw, t1)
  if v1.len > 0: return ("regole_di_save", v1)
  let v2 = saveRulesViolation(t1, t2)
  if v2.len > 0: return ("regole_di_save", v2)
  controllaTesto(cx, t2)

# ---------------------------------------------------------------- le citazioni degli id tolti (3.5)

proc sameFile(a, b: string): bool =
  proc rl(p: string): string =
    try: expandFilename(p) except OSError: absolutePath(p)
  rl(a) == rl(b)

proc cut(s: string): string =
  if s.runeLen <= MaxTestoCitazione: return s
  var n = 0
  var i = 0
  while i < s.len and n < MaxTestoCitazione:
    i += runeLenAt(s, i)
    inc n
  s[0 ..< i] & "…"

proc trovaCitazioni(cx: Ctx, fileRaw: string, ids: seq[string], skipLines: HashSet[int]): seq[Citaz] =
  ## 210:7:1 Gli id tolti come parole intere nelle stringhe, nei commenti e (in `codice`) fuori da essi, in tutti i file dell'insieme; per FILE si
  ## prende `fileRaw` (il testo di adesso o quello scritto). Si escludono le righe di `skipLines` di FILE e il commento lasciato al posto della riga.
  if ids.len == 0: return
  var files = loadSet(buildFolders(cx.file, cx.dirs), P)
  var self = -1
  for i, f in files:
    if sameFile(f.path, cx.file): self = i
  if self >= 0: files[self].raw = fileRaw
  analyzeFiles(files)
  let sel = newSeqWith(files.len, true)
  var autoPos = initHashSet[(int, int, int)]()
  var seen = initHashSet[string]()
  for id0 in ids:
    let id = id0
    template add(fi0, ln0: int, dove0: string) =
      block addCit:
        let fi = fi0
        let ln = ln0
        let dove = dove0
        let f = files[fi]
        if fi == self and ln in skipLines: break addCit
        let line = f.rep.srcLines[ln - 1].strip(chars = {' ', '\t'})
        if line.startsWith("-- " & id & " ("): break addCit
        let key = $fi & ":" & $ln & ":" & id & ":" & dove
        if key in seen: break addCit
        seen.incl key
        result.add Citaz(id: id, file: f.name, percorso: f.shown, riga: ln, testo: cut(line), dove: dove)
    for o in scanTexts(files, sel, rkId, id, autoPos): add(o.file, o.line, o.cat)
    for fi, f in files:
      if f.unreadable.len > 0: continue
      for k, t in f.toks:
        if t.kind != tkWord or t.text != id: continue
        if t.line < 1 or t.line > f.rep.lineClass.len or f.rep.lineClass[t.line - 1] == 'n': continue
        if k > 0 and f.toks[k - 1].kind == tkWord and f.toks[k - 1].text == "DETAILS" and fi == self: continue
        add(fi, t.line, "codice")

# ---------------------------------------------------------------- tutte le proposte

proc preparaProposte(cx: Ctx, risp: Risposta, conCitazioni: bool): seq[PropOut] =
  ## 210:8:1 I controlli 1-4 di 3.4 su ogni proposta: forma, una riga in una sola proposta, il testo composto da solo.
  var used = initHashSet[string]()
  for i, p in risp.proposte: result.add valuta(cx, p, i + 1, used)
  var inProp = initTable[string, seq[int]]()
  for i, o in result:
    for k in o.partenza: inProp.mgetOrPut(cx.rows[k].id, @[]).add i
  for id, l in inProp:
    if l.len < 2: continue
    for i in l:
      if result[i].valida:
        result[i].valida = false
        result[i].codice = "riga_in_altra_proposta"
        result[i].ragione = ragioneDi("riga_in_altra_proposta", [id])
  let ver = nextVersion(cx.rep.blocks[cx.bi].version)
  for i in 0 ..< result.len:
    if not result[i].valida: continue
    var t1, t2: string
    let (cod, det) = verificaComposta(cx, @[result[i]], ver, "x", t1, t2)
    if cod.len > 0:
      result[i].valida = false
      result[i].codice = cod
      result[i].ragione = ragioneDi(cod, [det])
  if not conCitazioni: return
  for i in 0 ..< result.len:
    if not result[i].valida or result[i].tolte.len == 0: continue
    var ids: seq[string]
    var skip = initHashSet[int]()
    for k in result[i].tolte:
      ids.add cx.rows[k].id
      for n in cx.rows[k].line .. cx.rows[k].lastLine: skip.incl n
    result[i].citazioni = trovaCitazioni(cx, cx.raw, ids, skip)

# ---------------------------------------------------------------- la richiesta

proc parole(s: string): int = strutils.splitWhitespace(s).len

proc componiRichiesta(cx: Ctx): string =
  let b = cx.rep.blocks[cx.bi]
  let it = lingua == lgIt
  let fn = extractFilename(cx.file)
  let ver = if b.version.len > 0: " VERSION " & b.version else: ""
  var ls: seq[string]
  ls.add "----- " & (if b.bk == "ENTITY": "ENTITY" else: "CSC") & " " & b.name & ver & (if it: " (file " else: " (file ") & fn & ") -----"
  for n in b.line .. min(b.endLine, cx.rep.total):
    if cx.rep.lineClass[n - 1] == 'c': continue
    ls.add cx.rep.srcLines[n - 1]
  ls.add (if it: "----- fine " & b.name & " -----" else: "----- end of " & b.name & " -----")
  var pz, lunghe: seq[string]
  for r in cx.rows:
    if not r.ok: continue
    pz.add r.id & " (" & r.kw & ", " & $parole(r.testo) & (if it: " parole)" else: " words)")
    for i, t in r.pezzi: pz.add "  " & r.id & "." & $(i + 1) & " | " & t
    for i, t in r.vpezzi: pz.add "  " & r.id & ".v" & $(i + 1) & " | " & t
    if parole(r.testo) > MaxParole: lunghe.add r.id & " (" & $parole(r.testo) & (if it: " parole)" else: " words)")
  var t = if it: TemplateIt else: TemplateEn
  let ru = lunghe.join(", ")
  t = t.replace("{{BLOCCO}}", ls.join("\n")).replace("{{PEZZI}}", (if pz.len > 0: pz.join("\n") else: testo(kSemNessunaRiga)))
  t.replace("{{LUNGHE}}", (if ru.len > 0: ru else: testo(kSemNessunaLunga)))

# ---------------------------------------------------------------- uscite

proc emit(s: string) =
  stdout.write s & "\n"
  stdout.flushFile()

proc erroreJson(file, blocco, errore: string, extra: seq[(string, W)] = @[]): string =
  var f = @[("forma", wS(FormaProp)), ("versione", wI(1)), ("file", wS(extractFilename(file))), ("blocco", wSN(blocco)), ("errore", wS(errore))]
  f.add extra
  render(wO(f), false)

proc citW(c: Citaz): W =
  wO({"id": wS(c.id), "file": wS(c.file), "percorso": wS(c.percorso), "riga": wI(c.riga), "testo": wS(c.testo), "dove": wS(c.dove)})

proc proposteJson(cx: Ctx, props: seq[PropOut], nome, data, modello: string): string =
  let b = cx.rep.blocks[cx.bi]
  var ps: seq[W]
  for p in props:
    var part, ris, pz, sp, ci: seq[W]
    for k in p.partenza:
      let r = cx.rows[k]
      part.add wO({"id": wS(r.id), "riga": wI(r.line), "approvata": wB(r.approvata), "testo": wS(r.testo), "verifica_testo": wS(r.verTesto)})
    if p.valida:
      for nr in p.nuove:
        let (l1, l2) = compostaRiga(nr)
        ris.add wO({"id": wS(nr.id), "dettaglia": wSN(nr.details), "righe": wA(@[wS(l1), wS(l2)])})
      for z in p.pezzi:
        var fi: seq[W]
        for x in z.finisce: fi.add wS(x)
        pz.add wO({"pezzo": wS(z.pezzo), "testo": wS(z.testo), "finisce_in": wA(fi), "ripete": wSN(z.ripete),
          "ripete_testo": wSN(z.ripeteTesto), "uguale": (if z.uguale < 0: wNull() else: wB(z.uguale == 1))})
      for s in p.spostati: sp.add wS(s)
      for c in p.citazioni: ci.add citW(c)
    ps.add wO({"n": wS(p.n), "tipo": wS(p.tipo), "valida": wB(p.valida), "codice": wSN(p.codice), "ragione": wSN(p.ragione),
      "motivo": wS(p.motivo), "partenza": wA(part), "risultato": wA(ris), "pezzi": wA(pz), "dettagli_spostati": wA(sp), "citazioni": wA(ci)})
  render(wO({"forma": wS(FormaProp), "versione": wI(1), "file": wS(extractFilename(cx.file)), "tipo_blocco": wS(b.bk), "blocco": wS(nome),
    "versione_attuale": wS(b.version), "data": wS(data), "modello": wS(modello), "proposte": wA(ps)}), false)

# ---------------------------------------------------------------- il file del giro: FILE.semplifica

type Stato = object
  data, modello, fornitore, lingua, tipoBlocco, blocco, versioneBlocco, impronta: string
  risposta: Risposta

proc statoPath(file: string): string = file & ".semplifica"

proc statoText(s: Stato): string =
  render(wO({"forma": wS(FormaStato), "versione": wI(1), "data": wS(s.data), "modello": wS(s.modello), "fornitore": wS(s.fornitore),
    "lingua": wS(s.lingua), "tipo_blocco": wS(s.tipoBlocco), "blocco": wS(s.blocco), "versione_blocco": wS(s.versioneBlocco),
    "impronta": wS(s.impronta), "risposta": rispostaW(s.risposta)}), false) & "\n"

proc leggiStato(file: string): Stato =
  ## 210:9:1 Legge FILE.semplifica; un file che non c'è o non è quello scritto da bcdd è un uso sbagliato (codice 2).
  let path = statoPath(file)
  let nm = extractFilename(path)
  if not pathInfo(path).ok: die(testo(kSemNessunaAperta, P, nm), 2)
  var text = ""
  try:
    if getFileSize(path) > MaxByteStato: die(testo(kSemNonEUnaSem, P, nm), 2)
    text = readFile(path)
  except IOError, OSError: die(testo(kFileNonLeggibile, P, path), 2)
  let bad = testo(kSemNonEUnaSem, P, nm)
  if firstInvalidUtf8(text) >= 0: die(bad, 2)
  let jr = parseStrict(text)
  if not jr.ok or jr.root == nil or jr.root.kind != jObj or jr.dupPath.len > 0: die(bad, 2)
  let r = jr.root
  proc str(k: string): string =
    let v = jget(r, k)
    if v == nil or v.kind != jStr: die(bad, 2)
    v.s
  if str("forma") != FormaStato: die(bad, 2)
  let vs = jget(r, "versione")
  if vs == nil or vs.kind != jNum or vs.s != "1": die(bad, 2)
  result.data = str("data")
  result.modello = str("modello")
  result.fornitore = str("fornitore")
  result.lingua = str("lingua")
  result.tipoBlocco = str("tipo_blocco")
  result.blocco = str("blocco")
  result.versioneBlocco = str("versione_blocco")
  result.impronta = str("impronta")
  if result.modello notin ["veloce", "accurato"] or result.fornitore notin ["claude", "locale"] or result.lingua notin ["it", "en"] or
      result.tipoBlocco notin ["CSC", "ENTITY"] or result.blocco.len == 0 or not result.impronta.startsWith("sha256:"): die(bad, 2)
  if leggiRisposta(jget(r, "risposta"), result.risposta).len > 0: die(bad, 2)

proc togliStato(file: string) =
  try: removeFile(statoPath(file))
  except OSError: discard

# ---------------------------------------------------------------- il comando

proc uso(): string = testo(kUsoSimplify)

proc scritturaStato(file: string, s: Stato) =
  var why = ""
  let wr = safeReplace(statoPath(file), statoText(s), "", false, why)
  if wr != wrOk: die(writeErrorMessage(P, statoPath(file), wr, why), 1)

proc conErrori(file, nome: string, n: int) =
  emit erroreJson(file, nome, "con_errori")
  die(testo(kSemConErrori, P, $n), 1)

proc ricostruisci(file: string, dirs: seq[string], raw: string, s: Stato): (Ctx, seq[PropOut]) =
  ## 210:10:1 Le proposte salvate, ricalcolate sul file di adesso (stessa impronta): lo stesso insieme di id, di pezzi e di ragioni di quando sono nate.
  let cx = buildCtx(file, dirs, raw, s.blocco)
  if cx.bi < 0: die(testo(kSemNonEUnaSem, P, extractFilename(statoPath(file))), 2)
  (cx, preparaProposte(cx, s.risposta, true))

proc fileCambiato(file, nome: string) =
  togliStato(file)
  emit erroreJson(file, nome, "file_cambiato")
  die(testo(kSemFileCambiato, P, extractFilename(file)), 1)

proc contaSet(cx: Ctx, fileRaw: string): Table[string, (int, int)] =
  ## 210:11:1 Gli errori e le righe non riconosciute di FILE e dei file dell'insieme che nominano il blocco, con FILE al posto del testo dato: tutto in
  ## copie in una cartella temporanea, perché `check` legge i vicini dal disco.
  let folders = buildFolders(cx.file, cx.dirs)
  let nome = cx.rep.blocks[cx.bi].name
  let tmp = createTempDir("bcddsem_", "")
  try:
    var tdirs: seq[string]
    for i in 0 ..< folders.len:
      let d = tmp / $i
      createDir(d)
      tdirs.add d
    let files = loadSet(folders, P)
    for f in files:
      if f.unreadable.len > 0: continue
      writeFile(tdirs[f.dir] / f.name, (if sameFile(f.path, cx.file): fileRaw else: f.raw))
    for f in files:
      if f.unreadable.len > 0: continue
      let me = sameFile(f.path, cx.file)
      if not me and nome notin f.raw: continue
      let tp = tdirs[f.dir] / f.name
      var rep = analyze(readFile(tp))
      resolveCitations(rep, tp, tdirs)
      result[$f.dir & "/" & f.name] = (rep.errs.len, rep.unrecLines)
  finally:
    try: removeDir(tmp)
    except OSError: discard

proc runSimplify*(args: seq[string]) =
  var pos: seq[string]
  var cscName = ""
  var haveCsc = false
  var json = false
  var mode = ""            # "", "accept", "show", "cancel"
  var modello = "veloce"
  var haveModello = false
  var dirs: seq[string]
  var i = 0
  while i < args.len:
    let a = args[i]
    if a == "--json":
      if json: die(uso(), 2)
      json = true
    elif a in ["--accept", "--show", "--cancel"]:
      if mode.len > 0: die(uso(), 2)
      mode = a[2 .. ^1]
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
  if not json or pos.len != 1: die(uso(), 2)
  if mode == "" and not haveCsc: die(uso(), 2)
  if mode != "" and (haveCsc or haveModello): die(uso(), 2)
  if mode == "cancel" and dirs.len > 0: die(uso(), 2)
  let file = pos[0]

  if mode == "cancel":
    let had = pathInfo(statoPath(file)).ok
    if had:
      try: removeFile(statoPath(file))
      except OSError: die(testo(kNonRiescoATogliere, statoPath(file)), 1)
    emit render(wO({"forma": wS(FormaEsito), "versione": wI(1), "file": wS(extractFilename(file)), "chiusa": wB(had)}), false)
    quit(0)

  # standard input di --accept: letto prima di ogni lettura del file (un uso sbagliato non tocca niente)
  var accettate: seq[string]
  var versioneIn, fraseIn = ""
  if mode == "accept":
    var text = ""
    try: text = stdin.readAll()
    except IOError: die(testo(kSemStdin, P, "?"), 2)
    if firstInvalidUtf8(text) >= 0: die(testo(kSemStdin, P, testo(kNonEUTF8Valido)), 2)
    let jr = parseStrict(text)
    if not jr.ok or jr.root == nil or jr.root.kind != jObj: die(testo(kSemStdin, P, testo(kNonEUnOggettoJSON)), 2)
    if jr.dupPath.len > 0: die(testo(kSemStdin, P, testo(kChiaveRipetuta, jr.dupPath)), 2)
    for k in jr.root.keys:
      if k notin ["accettate", "versione", "frase"]: die(testo(kSemStdin, P, testo(kChiaveSconosciuta, k)), 2)
    let ac = jget(jr.root, "accettate")
    let vv = jget(jr.root, "versione")
    let fr = jget(jr.root, "frase")
    if ac == nil: die(testo(kSemStdin, P, testo(kMancaLaChiave, "accettate")), 2)
    if vv == nil: die(testo(kSemStdin, P, testo(kMancaLaChiave, "versione")), 2)
    if fr == nil: die(testo(kSemStdin, P, testo(kMancaLaChiave, "frase")), 2)
    if ac.kind != jArr or ac.items.len == 0: die(testo(kSemStdin, P, testo(kCoeMotTipo, "accettate")), 2)
    if vv.kind != jStr or fr.kind != jStr: die(testo(kSemStdin, P, testo(kCoeMotTipo, "versione")), 2)
    for x in ac.items:
      if x == nil or x.kind != jStr or x.s in accettate: die(testo(kSemStdin, P, testo(kCoeMotTipo, "accettate")), 2)
      accettate.add x.s
    versioneIn = vv.s
    fraseIn = fr.s

  let raw = loadSource(P, file)
  for d in dirs: checkDirArg(P, d)

  if mode == "show" or mode == "accept":
    if mode == "accept": armGiornale("simplify", file)
    let st = leggiStato(file)
    if fingerprint(raw) != st.impronta: fileCambiato(file, st.blocco)
    let (cx, props) = ricostruisci(file, dirs, raw, st)
    if mode == "show":
      emit proposteJson(cx, props, st.blocco, st.data, st.modello)
      quit(0)
    # --accept: i numeri, la versione e la frase, poi il testo composto
    var scelte: seq[PropOut]
    for n in accettate:
      var found = -1
      for k, p in props:
        if p.n == n: found = k
      if found < 0: die(testo(kSemNumeroSconosciuto, P, n), 2)
      if not props[found].valida: die(testo(kSemNonValida, P, n, props[found].ragione), 2)
      scelte.add props[found]
    let vattuale = cx.rep.blocks[cx.bi].version
    if not versioneValida(versioneIn): die(testo(kSemVersioneNonValida, P, versioneIn), 2)
    if versioneIn == vattuale: die(testo(kSemVersioneUguale, P, versioneIn), 2)
    if not fraseValida(fraseIn): die(testo(kSemFraseNonValida, P), 2)
    var t1, t2: string
    let (cod, det) = verificaComposta(cx, scelte, versioneIn, fraseIn, t1, t2)
    proc nonValido(why: string) =
      emit erroreJson(file, st.blocco, "risultato_non_valido")
      die(testo(kSemRisultatoNonValido, P, why), 1)
    if cod.len > 0: nonValido(ragioneDi(cod, [det]))
    # il resto dell'insieme: nessun errore né riga non riconosciuta in più, con il blocco nuovo al posto del vecchio
    let prima = contaSet(cx, raw)
    let dopo = contaSet(cx, t2)
    for k, v in dopo:
      if k notin prima or v[0] > prima[k][0] or v[1] > prima[k][1]: nonValido(ragioneDi("non_passa_check", [k]))
    # la scrittura: FILE, poi FILE.prima, poi si toglie FILE.semplifica
    if giornaleRicontrolla(): die(journalRefusal("simplify", giornaleFolder), 1)
    var why = ""
    let wr = safeReplace(file, t2, raw, true, why)
    if wr != wrOk: die(writeErrorMessage(P, file, wr, why), 1)
    let pr = file & ".prima"
    var pw = ""
    var vecchio = ""
    let esiste = fileExists(pr)
    if esiste:
      try: vecchio = readFile(pr)
      except IOError, OSError: pw = "illeggibile"
    if not (pw.len == 0 and safeReplace(pr, fingerprint(t2) & "\n" & raw, vecchio, esiste, pw) == wrOk):
      try: removeFile(pr)
      except OSError: discard
    togliStato(file)
    var tolteIds: seq[string]
    var skip = initHashSet[int]()
    var daApp: seq[W]
    var vistiApp = initHashSet[string]()
    var removedTo = initTable[string, string]()
    for p in scelte:
      for k in p.tolte:
        tolteIds.add cx.rows[k].id
        removedTo[cx.rows[k].id] = cx.rows[p.survivor].id
      for nr in p.nuove:
        if nr.id notin vistiApp:
          vistiApp.incl nr.id
          daApp.add wS(nr.id)
    for k, r in cx.rows:
      var inProp = false
      for p in scelte:
        if k in p.partenza: inProp = true
      if not inProp and r.detailsOf in removedTo and r.id notin vistiApp:
        vistiApp.incl r.id
        daApp.add wS(r.id)
    var cit: seq[W]
    for c in trovaCitazioni(cx, t2, tolteIds, skip): cit.add citW(c)
    emit render(wO({"forma": wS(FormaEsito), "versione": wI(1), "file": wS(extractFilename(file)), "blocco": wS(st.blocco), "scritto": wB(true),
      "versione_nuova": wS(versioneIn), "impronta": wS(fingerprint(t2)), "righe_da_approvare": wA(daApp), "citazioni": wA(cit)}), false)
    quit(0)

  # le proposte: il blocco, le sue righe, la verifica della coerenza, poi una chiamata
  armGiornale("simplify", file)
  let limit = envLimit(P, AttesaCoe)[0]
  let cx = buildCtx(file, dirs, raw, cscName)
  if cx.bi < 0: die(testo(kNessunaCSCNeENTITYNel, P, cscName), 2)
  if pathInfo(statoPath(file)).ok:
    emit erroreJson(file, cscName, "semplifica_aperta")
    die(testo(kSemAperta, P, extractFilename(statoPath(file))), 1)
  if cx.rep.errs.len > 0: conErrori(file, cscName, cx.rep.errs.len)
  let motivo = semplificaStato(file, dirs, raw, cscName)
  if motivo.len > 0:
    emit erroreJson(file, cscName, motivo)
    let key = case motivo
      of "verifica_assente": kSemVerificaAssente
      of "verifica_superata": kSemVerificaSuperata
      of "contrasti_aperti": kSemContrastiAperti
      of "collegato_con_errori": kSemCollegatoConErrori
      else: kSemCoerenzaIllegibile
    die(testo(key, P, cscName), 1)
  gModello = modello
  let pv = pickProv(modello, false, P, false, true)
  let request = componiRichiesta(cx)
  if request.len > MaxByteRichiesta:
    emit erroreJson(file, cscName, "troppo_grande", @[("totale", wI(request.len)), ("limite", wI(MaxByteRichiesta))])
    die(testo(kCoeTroppoGrande, P, $request.len, $MaxByteRichiesta), 1)
  var pending: Risposta
  let rd = proc (o: string): string = controllaRisposta(o, pending)
  installSigint()
  let (msg, code) = callGeneric(request, pv, limit, extractFilename(file), P & ": ", testo(kNienteScrittoIlFileE), rd)
  if msg.len > 0: die(msg, code)
  let st = Stato(data: isoNow(), modello: modello, fornitore: (if pv.locale: "locale" else: "claude"), lingua: $lingua,
    tipoBlocco: cx.rep.blocks[cx.bi].bk, blocco: cscName, versioneBlocco: cx.rep.blocks[cx.bi].version, impronta: fingerprint(raw), risposta: pending)
  let props = preparaProposte(cx, pending, true)
  if pending.proposte.len > 0: scritturaStato(file, st)
  emit proposteJson(cx, props, cscName, st.data, modello)
  quit(0)
