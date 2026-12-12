# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Noli Paolo
# 140:1:1 Domande dell'LLM tenute per dopo.
# 140:1:2 Il modulo legge e controlla il file `NOME.csc.domande.json` accanto al `.csc`, calcola l'impronta del testo di un blocco,
# 140:1:3 dà a ogni domanda il suo stato (orfana, cambiata, ignota, uguale) e compone, in forma canonica, il testo da scrivere
# 140:1:4 (aggiunta con doppioni, tolta, rinomina). Nessuna stampa, nessun processo, nessuna scrittura su disco: la scrittura sicura
# 140:1:5 sta in bcdd (src/bcddrefine.nim, src/bcddrename.nim). Lo usano `bcdd` e, importato, bcdd-editor, che lo legge soltanto.
# 140:1:6
# 140:1:7 API (tutto il resto è interno):
# 140:1:8   type Domanda, StatoDomanda, BloccoDom, DomandeFile
# 140:1:9   proc nomeFileDomande(percorsoCsc): string                      `percorsoCsc & ".domande.json"`
# 140:1:10  proc leggiDomandeTesto(testo, lingua): DomandeFile              controllo della forma (sezione 3.3, «file intero»)
# 140:1:11  proc leggiDomande(percorso, lingua): DomandeFile                 come sopra dal disco; file assente: esiste = false, valido = true
# 140:1:12  proc improntaBlocco(righe, da, a): string                       `sha256:` + SHA-256 del testo del blocco normalizzato (sezione 3.2)
# 140:1:13  proc trovaBlocco(d, blocchi): int                               indice del blocco della domanda, -1 se orfana (sezione 3.1)
# 140:1:14  proc statoDomanda(d, blocchi, righe): StatoDomanda              sezione 3.3
# 140:1:15  proc blocchiDaCheckJson(j: JsonNode): seq[BloccoDom]            blocchi[] di `bcdd check --json`; src/bcddprog.nim: blocchiDaReport
# 140:1:16  proc componiDomande(f): string                                  il testo canonico: lo stesso contenuto dà sempre gli stessi byte
# 140:1:17  proc aggiungiDomande(f, nuove, ids): bool                       con i doppioni di sezione 2.3; falso se oltre 100 (f non cambia)
# 140:1:18  proc togliDomande(f, ids): seq[string]                          gli id tolti
# 140:1:19  proc rinominaBlocco(f, tipo, vecchio, nuovo, righe e blocchi prima e dopo): bool    sezione 5.1
# 140:1:20 `righe` sono le righe del `.csc` senza LF (indice 0 = riga 1), come `righeDaCheckJson` di bcddnote le dà da `check --json`.
# 140:1:21 `blocchi` hanno solo i blocchi CSC ed ENTITY con intestazione valida; `da` e `a` sono quelli di `check --json` (blocchi[]).
import std/[json, strutils, tables, os]
import checksums/sha2
import bcddlex, bcddjson, bcddnote, bcddtesti

const
  FormaDomande* = "bcdd-domande"
  VersioneDomande* = 1
  MaxDomande* = 100
  MaxByteDomande* = 4 * 1024 * 1024

type
  StatoDomanda* = enum
    sdOrfana = "orfana", sdCambiata = "cambiata", sdIgnota = "ignota", sdUguale = "uguale"

  Domanda* = object
    id*: string
    tipoBlocco*, blocco*, versione*: string    ## `CSC` o `ENTITY`; il nome; la versione al momento della domanda
    testo*: string
    scelte*: seq[string]
    haBozza*: bool                             ## la risposta data e non usata
    bozza*: string
    data*, modello*, fornitore*, lingua*: string
    impronta*: string                          ## `impronta_blocco`; "" vale `null`

  BloccoDom* = object
    tipo*, nome*, versione*: string
    da*, a*: int

  DomandeFile* = object
    esiste*: bool
    valido*: bool                              ## falso: il file non si può usare; `motivo` dice perché (già nella lingua)
    motivo*: string
    nonFile*: bool                             ## 0.4: il percorso c'è ma non è un file regolare (cartella; collegamento rotto o verso una cartella): `bcdd` e la finestra dicono kDomNonFile
    domande*: seq[Domanda]

proc lg(lingua: string): Lingua = (if lingua == "it": lgIt else: lgEn)
proc t(l: Lingua, k: Chiave, a: varargs[string, `$`]): string = compone(modello(k, l), a)

proc nomeFileDomande*(percorsoCsc: string): string = percorsoCsc & ".domande.json"

# ---------------------------------------------------------------- impronta e stato (sezioni 3.1-3.3)

proc improntaBlocco*(righe: openArray[string], da, a: int): string =
  ## 140:2:1 Le righe da `da` ad `a` (da 1, comprese), ciascuna con NZ1, le vuote tolte, unite con LF, in UTF-8: SHA-256 in esadecimale minuscolo.
  var rr: seq[string]
  for k in da .. a:
    if k >= 1 and k <= righe.len: rr.add righe[k - 1]
  "sha256:" & ($secureHash(Sha_256, normTesto(rr))).toLowerAscii

proc trovaBlocco*(d: Domanda, blocchi: openArray[BloccoDom]): int =
  ## 140:2:2 Sezione 3.1: per tipo e nome; più d'uno: quello con la stessa versione; nessuno: -1 (orfana). Il legame è per nome, non per riga.
  var cand: seq[int]
  for k, b in blocchi:
    if b.tipo == d.tipoBlocco and b.nome == d.blocco: cand.add k
  if cand.len == 0: return -1
  if cand.len == 1: return cand[0]
  for k in cand:
    if blocchi[k].versione == d.versione: return k
  -1

proc statoDomanda*(d: Domanda, blocchi: openArray[BloccoDom], righe: openArray[string]): StatoDomanda =
  ## 140:2:3 Il primo caso che si applica (sezione 3.3): orfana, cambiata, ignota, uguale.
  let k = trovaBlocco(d, blocchi)
  if k < 0: return sdOrfana
  if d.impronta.len == 0: return sdIgnota
  if improntaBlocco(righe, blocchi[k].da, blocchi[k].a) != d.impronta: sdCambiata else: sdUguale

proc blocchiDaCheckJson*(j: JsonNode): seq[BloccoDom] =
  ## 140:2:4 I blocchi CSC ed ENTITY con intestazione valida di `bcdd check --json`, con `da` e `a`.
  proc s(b: JsonNode, k: string): string = (if b.kind == JObject and b.hasKey(k) and b[k].kind == JString: b[k].getStr() else: "")
  proc n(b: JsonNode, k: string): int = (if b.kind == JObject and b.hasKey(k) and b[k].kind == JInt: b[k].getInt() else: 0)
  if j.kind != JObject or not j.hasKey("blocchi") or j["blocchi"].kind != JArray: return
  for b in j["blocchi"]:
    let tipo = s(b, "tipo")
    if tipo notin ["CSC", "ENTITY"]: continue
    if not (b.hasKey("intestazione_valida") and b["intestazione_valida"].kind == JBool and b["intestazione_valida"].getBool()): continue
    result.add BloccoDom(tipo: tipo, nome: s(b, "nome"), versione: s(b, "versione"), da: n(b, "da"), a: n(b, "a"))

# ---------------------------------------------------------------- lettura (sezione 2.3 e 3.3)

proc jget(n: JNode, k: string): JNode =
  if n == nil or n.kind != jObj: return nil
  for i, kk in n.keys:
    if kk == k: return n.vals[i]

proc intId(s: string): bool =
  ## `q` seguito da un intero >= 1, senza zeri iniziali, al più 9 cifre
  s.len >= 2 and s.len <= 10 and s[0] == 'q' and s[1] in {'1' .. '9'} and s[1 .. ^1].allCharsInSet({'0' .. '9'})

proc improntaValida(s: string): bool =
  s.len == 71 and s.startsWith("sha256:") and s[7 .. ^1].allCharsInSet({'0' .. '9', 'a' .. 'f'})

proc leggiDomandeTesto*(testo, lingua: string): DomandeFile =
  ## 140:3:1 Il controllo della forma. Un file che non si può usare: valido = false e il motivo; nessuna domanda.
  let l = lg(lingua)
  result.esiste = true
  proc no(m: string): DomandeFile = DomandeFile(esiste: true, valido: false, motivo: m)
  if testo.len > MaxByteDomande: return no(t(l, kDomMotGrande))
  if firstInvalidUtf8(testo) >= 0: return no(t(l, kDomMotNonUtf8))
  let jr = parseStrict(testo)
  if not jr.ok or jr.root == nil: return no(t(l, kDomMotJson))
  if jr.dupPath.len > 0: return no(t(l, kDomMotChiaveRipetuta, jr.dupPath))
  let r = jr.root
  if r.kind != jObj: return no(t(l, kDomMotNonOggetto))
  let fm = jget(r, "forma")
  if fm == nil or fm.kind != jStr or fm.s != FormaDomande: return no(t(l, kDomMotForma, FormaDomande))
  let vs = jget(r, "versione")
  if vs == nil or vs.kind != jNum or vs.s != $VersioneDomande: return no(t(l, kDomMotVersione))
  let ds = jget(r, "domande")
  if ds == nil or ds.kind != jArr: return no(t(l, kDomMotElenco))
  if ds.items.len > MaxDomande: return no(t(l, kDomMotTroppeDomande))
  var ids: seq[string]
  var out1: seq[Domanda]
  for k, q in ds.items:
    proc bad(m: string): DomandeFile = no(t(l, kDomMotDomanda, $(k + 1), m))
    if q == nil or q.kind != jObj: return bad(t(l, kDomMotNonOggettoDomanda))
    var d: Domanda
    proc str(key: string, v: var string): bool =
      let x = jget(q, key)
      if x == nil or x.kind != jStr: return false
      v = x.s
      true
    for key in ["id", "tipo_blocco", "blocco", "versione", "testo", "data", "modello", "fornitore", "lingua"]:
      var v = ""
      if not str(key, v): return bad(t(l, kDomMotCampo, key))
      case key
      of "id": d.id = v
      of "tipo_blocco": d.tipoBlocco = v
      of "blocco": d.blocco = v
      of "versione": d.versione = v
      of "testo": d.testo = v
      of "data": d.data = v
      of "modello": d.modello = v
      of "fornitore": d.fornitore = v
      else: d.lingua = v
    if not intId(d.id): return bad(t(l, kDomMotValore, "id"))
    if d.tipoBlocco notin ["CSC", "ENTITY"]: return bad(t(l, kDomMotValore, "tipo_blocco"))
    if d.blocco.len == 0: return bad(t(l, kDomMotValore, "blocco"))
    if d.testo.len == 0: return bad(t(l, kDomMotValore, "testo"))
    if d.modello notin ["veloce", "accurato"]: return bad(t(l, kDomMotValore, "modello"))
    if d.fornitore notin ["claude", "locale"]: return bad(t(l, kDomMotValore, "fornitore"))
    if d.lingua notin ["it", "en"]: return bad(t(l, kDomMotValore, "lingua"))
    let sc = jget(q, "scelte")
    if sc == nil or sc.kind != jArr: return bad(t(l, kDomMotCampo, "scelte"))
    for c in sc.items:
      if c == nil or c.kind != jStr: return bad(t(l, kDomMotCampo, "scelte"))
      d.scelte.add c.s
    let bz = jget(q, "bozza")
    if bz != nil and bz.kind != jNull:
      if bz.kind != jStr: return bad(t(l, kDomMotCampo, "bozza"))
      d.haBozza = true
      d.bozza = bz.s
    let ip = jget(q, "impronta_blocco")
    if ip == nil or (ip.kind != jNull and ip.kind != jStr): return bad(t(l, kDomMotCampo, "impronta_blocco"))
    if ip.kind == jStr:
      if not improntaValida(ip.s): return bad(t(l, kDomMotValore, "impronta_blocco"))
      d.impronta = ip.s
    if d.id in ids: return no(t(l, kDomMotIdDoppio, d.id))
    ids.add d.id
    out1.add d
  DomandeFile(esiste: true, valido: true, domande: out1)

proc leggiDomande*(percorso, lingua: string): DomandeFile =
  ## 140:3:2 Dal disco. Il file che non c'è: esiste = false, valido = true, nessuna domanda. Non leggibile o oltre 4 MB: non valido; cartella o collegamento che non porta a un file regolare: anche `nonFile` (0.4).
  let l = lg(lingua)
  if not fileExists(percorso):
    if symlinkExists(percorso) or dirExists(percorso): return DomandeFile(esiste: true, valido: false, motivo: t(l, kDomMotNonLegge), nonFile: true)
    return DomandeFile(esiste: false, valido: true)
  try:
    if getFileSize(percorso) > MaxByteDomande: return DomandeFile(esiste: true, valido: false, motivo: t(l, kDomMotGrande))
    leggiDomandeTesto(readFile(percorso), lingua)
  except IOError, OSError:
    DomandeFile(esiste: true, valido: false, motivo: t(l, kDomMotNonLegge))

# ---------------------------------------------------------------- scrittura canonica (sezione 3.4)

proc js(s: string): string =
  ## una stringa JSON (RFC 8259): escape di virgolette, barra e controlli; il resto UTF-8 com'è
  result = "\""
  for c in s:
    case c
    of '"': result.add "\\\""
    of '\\': result.add "\\\\"
    of '\n': result.add "\\n"
    of '\r': result.add "\\r"
    of '\t': result.add "\\t"
    of '\b': result.add "\\b"
    of '\f': result.add "\\f"
    of '\0' .. '\7', '\v', '\14' .. '\31', '\127': result.add "\\u00" & toHex(ord(c), 2).toLowerAscii
    else: result.add c
  result.add '"'

proc componiDomande*(f: DomandeFile): string =
  ## 140:4:1 Chiavi nell'ordine di sezione 2.3, due spazi di rientro, LF finale: lo stesso contenuto dà sempre gli stessi byte.
  result = "{\n  \"forma\": " & js(FormaDomande) & ",\n  \"versione\": " & $VersioneDomande & ",\n  \"domande\": ["
  if f.domande.len == 0:
    result.add "]\n}\n"
    return
  result.add "\n"
  for k, d in f.domande:
    var sc: seq[string]
    for c in d.scelte: sc.add js(c)
    result.add "    {\n"
    result.add "      \"id\": " & js(d.id) & ",\n"
    result.add "      \"tipo_blocco\": " & js(d.tipoBlocco) & ",\n"
    result.add "      \"blocco\": " & js(d.blocco) & ",\n"
    result.add "      \"versione\": " & js(d.versione) & ",\n"
    result.add "      \"testo\": " & js(d.testo) & ",\n"
    result.add "      \"scelte\": [" & sc.join(", ") & "],\n"
    result.add "      \"bozza\": " & (if d.haBozza: js(d.bozza) else: "null") & ",\n"
    result.add "      \"data\": " & js(d.data) & ",\n"
    result.add "      \"modello\": " & js(d.modello) & ",\n"
    result.add "      \"fornitore\": " & js(d.fornitore) & ",\n"
    result.add "      \"lingua\": " & js(d.lingua) & ",\n"
    result.add "      \"impronta_blocco\": " & (if d.impronta.len == 0: "null" else: js(d.impronta)) & "\n"
    result.add "    }" & (if k < f.domande.high: ",\n" else: "\n")
  result.add "  ]\n}\n"

proc normDomanda(s: string): string = normTesto(s.split('\n'))

proc aggiungiDomande*(f: var DomandeFile, nuove: seq[Domanda], ids: var seq[string]): bool =
  ## 140:4:2 Sezione 2.3: una domanda il cui testo (NZ1) è uguale a quello di una già tenuta dello stesso blocco prende il posto della vecchia
  ## e ne tiene l'id; le altre prendono `q` e il più alto id del file + 1. Oltre 100 domande: falso, `f` e `ids` non cambiano.
  var copia = f
  var mine: seq[string]
  var alto = 0
  for d in copia.domande:
    if intId(d.id): alto = max(alto, parseInt(d.id[1 .. ^1]))
  for n in nuove:
    var d = n
    var posto = -1
    let nt = normDomanda(d.testo)
    for k, v in copia.domande:
      if v.tipoBlocco == d.tipoBlocco and v.blocco == d.blocco and normDomanda(v.testo) == nt:
        posto = k
        break
    if posto >= 0:
      d.id = copia.domande[posto].id
      copia.domande[posto] = d
    else:
      inc alto
      d.id = "q" & $alto
      copia.domande.add d
    mine.add d.id
  if copia.domande.len > MaxDomande: return false
  f = copia
  ids = mine
  true

proc togliDomande*(f: var DomandeFile, ids: seq[string]): seq[string] =
  ## 140:4:3 Toglie le domande con questi id; restituisce quelli che c'erano.
  var resto: seq[Domanda]
  for d in f.domande:
    if d.id in ids: result.add d.id
    else: resto.add d
  f.domande = resto

proc rinominaBlocco*(f: var DomandeFile, tipo, vecchio, nuovo: string,
    righePrima: openArray[string], blocchiPrima: openArray[BloccoDom],
    righeDopo: openArray[string], blocchiDopo: openArray[BloccoDom]): bool =
  ## 140:4:4 Sezione 5.1: le domande del genere e del nome rinominati prendono il nome nuovo. Se la loro impronta era uguale a quella del blocco
  ## prima della rinomina prende quella del blocco dopo (la rinomina da sola non accende il segnale); altrimenti resta com'era.
  for d in f.domande.mitems:
    if d.tipoBlocco != tipo or d.blocco != vecchio: continue
    let ugualePrima = statoDomanda(d, blocchiPrima, righePrima) == sdUguale
    d.blocco = nuovo
    result = true
    if ugualePrima:
      let k = trovaBlocco(d, blocchiDopo)
      if k >= 0: d.impronta = improntaBlocco(righeDopo, blocchiDopo[k].da, blocchiDopo[k].a)
