# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Noli Paolo
# 110:1:1 Note di riscontro col codice (parte A).
# 110:1:2 Il modulo legge il file `NOME.csc.notes.json` accanto al `.csc`, lo valida, lega ogni nota alla sua riga della CSC
# 110:1:3 per blocco e id, controlla in modo deterministico che le prove citate esistano nei sorgenti e dà a ogni nota uno stato.
# 110:1:4 Lo usano il comando `bcdd notes` (src/bcddprog.nim, src/bcdd.nim) e, importato, bcdd-editor. Nessuna stampa, nessun processo,
# 110:1:5 nessuna scrittura: legge solo il file di note e i sorgenti citati. Sola lettura, sempre.
# 110:1:6
# 110:1:7 API (tutto il resto è interno):
# 110:1:8   type StatoNota, DichNota, ProvaEsito, NotaEsito, NoteEsito, CacheSorgenti
# 110:1:9   proc controllaNote(percorsoCsc: string; righeCsc: seq[string]; dich: seq[DichNota];
# 110:1:10                     cache: var CacheSorgenti; lingua: string): NoteEsito
# 110:1:11     `percorsoCsc` è il percorso del `.csc` come dato (il file di note è `percorsoCsc & ".notes.json"`); `righeCsc` le righe del
# 110:1:12     `.csc` senza LF (indice 0 = riga 1); `dich` le voci che una nota può indicare (vedi sotto); `lingua` è "it" o "en"
# 110:1:13     (ogni altro valore: inglese). I testi dei motivi escono già nella lingua; i codici (stati, esiti) mai.
# 110:1:14   proc azzera(cache: var CacheSorgenti)       i sorgenti si leggono una volta per cache: l'editor la azzera a ogni Ricarica
# 110:1:15   proc dichDaCheckJson(j: JsonNode): seq[DichNota]       `dich` da `bcdd check --json` (blocchi[], garanzie[], dichiarazioni[])
# 110:1:16   proc righeDaCheckJson(j: JsonNode): seq[string]        `righeCsc` da `bcdd check --json` (righe[].testo)
# 110:1:17   proc daRivedere(s: StatoNota): bool; proc codiceUscita(e: NoteEsito, strict: bool): int; proc conteggiaDaRivedere(e): int
# 110:1:18   proc nomeFileNote(percorsoCsc: string): string
# 110:1:19 `dich` ha una voce per ogni blocco CSC o ENTITY con intestazione valida (intestazione = true, da = a = riga dell'intestazione),
# 110:1:20 una per ogni garanzia o presupposto (chiave = id, tipo = GUARANTEE o ASSUME) e una per ogni dichiarazione (chiave = nome,
# 110:1:21 tipo = EVENT, STATE, ...), con da e a = righe nel `.csc` (da 1, comprese). Chi costruisce `dich` dal parser (bcddprog) e chi lo
# 110:1:22 costruisce da check --json (qui) devono dare lo stesso elenco (AC-668).
import std/[json, strutils, tables, os, unicode]
import bcddlex, bcddsys, bcddtesti

const
  MaxFileBytes* = 4 * 1024 * 1024   # 110:2:1 NF3 e PV3: il limite dei file letti, di note e di sorgenti
  MaxNote* = 1000
  MaxProve = 10
  Finestra = 10                     # 110:2:2 PV5: righe sopra e sotto
  MaxProfondita = 64                # 110:2:3 annidamento JSON oltre il quale il file non si legge (difesa dalla ricorsione)
  FormaNote* = "bcdd-note"
  VersioneNote* = 1
  TipiDichiarazione = ["GUARANTEE", "ASSUME", "CAPABILITY", "EVENT", "STATE", "DEFINE", "TYPE", "SCENARIO"]
  Esiti = ["smentita", "incompleta", "non_verificabile", "confermata"]

type
  StatoNota* = enum
    snNonValida = "non_valida", snOrfana = "orfana", snSuperata = "superata", snProvaNonTrovata = "prova_non_trovata",
    snSmentita = "smentita", snIncompleta = "incompleta", snNonVerificabile = "non_verificabile", snConfermata = "confermata"

  DichNota* = object
    blocco*, versione*: string
    tipoBlocco*: string        # "CSC" | "ENTITY"
    intestazione*: bool
    chiave*, tipo*: string
    da*, a*: int

  RigaContesto* = object
    n*: int
    testo*: string             # la riga del sorgente com'è, senza CR finale (la pagina la taglia)

  ProvaEsito* = object
    file*: string              # come scritto nella nota
    riga*: int
    testo*: string
    trovata*: bool
    rigaTrovata*: int          # 0 se non trovata
    altrove*: int              # 0 se il testo non compare altrove (solo per una prova non trovata)
    motivo*: string            # "" se trovata; altrimenti il motivo, già nella lingua
    percorsoRisolto*: string   # "" se il percorso non è valido
    apribile*: bool            # PV1 e PV2 superati: il file c'è ed è un file
    contesto*: seq[RigaContesto]   # righe M-2..M+2 del sorgente, se trovata

  NotaEsito* = object
    indice*: int               # posizione nel file, da 1
    blocco*, versione*, id*, tipo*, esito*: string   # esito: "" se la nota non ne ha uno valido
    stato*: StatoNota
    motivoStato*: string       # "" per uno stato che è un esito dichiarato; il motivo, nella lingua, per gli altri
    da*, a*: int               # righe nel .csc; 0 se la nota non ha riga (non_valida, orfana)
    prove*: seq[ProvaEsito]    # controllate solo se la nota arriva al passo 4 (nota valida, legata, non superata)
    testoCsc*: string
    haTestoCsc*: bool
    motivo*, proposta*, fonte*, data*: string

  NoteEsito* = object
    nomeFile*: string          # il file di note, com'è derivato dal percorso del .csc
    presente*: bool
    avvisoFile*: string        # "" se il file è usabile; altrimenti il motivo (kNoteFile, kNoteVersione), già nella lingua
    avvisoTroppe*: string      # "" oppure kNoteTroppe: oltre 1000 note si usano le prime 1000
    note*: seq[NotaEsito]
    conteggi*: array[StatoNota, int]

  SorgStato = enum
    ssOk, ssNonEsiste, ssNonFile, ssGrande, ssNonUtf8, ssNonLegge

  FileSorg = object
    stato: SorgStato
    righe, norm: seq[string]

  CacheSorgenti* = object
    files: Table[string, FileSorg]
    dirs: Table[string, seq[string]]

proc azzera*(cache: var CacheSorgenti) =
  ## 110:3:1 Dimentica ogni sorgente e ogni elenco di cartella letti.
  cache.files.clear()
  cache.dirs.clear()

proc daRivedere*(s: StatoNota): bool = s in {snNonValida, snOrfana, snSuperata, snProvaNonTrovata}

proc conteggiaDaRivedere*(e: NoteEsito): int =
  for s in StatoNota:
    if daRivedere(s): result += e.conteggi[s]

proc codiceUscita*(e: NoteEsito, strict: bool): int =
  ## 110:3:2 2 file di note non usabile; 1 almeno una nota da rivedere; 3 con --strict una smentita o incompleta; 0.
  if e.avvisoFile.len > 0: return 2
  if conteggiaDaRivedere(e) > 0: return 1
  if strict and e.conteggi[snSmentita] + e.conteggi[snIncompleta] > 0: return 3
  0

proc nomeFileNote*(percorsoCsc: string): string = percorsoCsc & ".notes.json"

proc lg(lingua: string): Lingua = (if lingua == "it": lgIt else: lgEn)

proc t(l: Lingua, k: Chiave, a: varargs[string, `$`]): string = compone(modello(k, l), a)

# ---------------------------------------------------------------- normalizzazione (NZ1-NZ3)

proc norm1*(s: string): string =
  ## 110:4:1 NZ1: un CR finale tolto; ogni sequenza di spazi e tabulatori diventa uno spazio; spazi ai bordi tolti. Maiuscole distinte (NZ2),
  ## nessun'altra trasformazione (NZ3).
  var n = s.len
  if n > 0 and s[n - 1] == '\r': dec n
  result = newStringOfCap(n)
  var pending = false
  for i in 0 ..< n:
    let c = s[i]
    if c == ' ' or c == '\t':
      pending = true
    else:
      if pending and result.len > 0: result.add ' '
      pending = false
      result.add c

proc normTesto*(righe: openArray[string]): string =
  ## 110:4:2 NR4: ogni riga con NZ1, le vuote tolte, unite con LF.
  var out2: seq[string]
  for r in righe:
    let x = norm1(r)
    if x.len > 0: out2.add x
  out2.join("\n")

# ---------------------------------------------------------------- dich da check --json

proc strOrEmpty(j: JsonNode, k: string): string =
  if j.kind == JObject and j.hasKey(k) and j[k].kind == JString: j[k].getStr() else: ""

proc intOrZero(j: JsonNode, k: string): int =
  if j.kind == JObject and j.hasKey(k) and j[k].kind == JInt: int(j[k].getInt()) else: 0

proc dichDaCheckJson*(j: JsonNode): seq[DichNota] =
  ## 110:5:1 `dich` da `bcdd check --json`: blocchi CSC ed ENTITY con intestazione_valida, le loro garanzie[] e dichiarazioni[].
  if j.kind != JObject or not j.hasKey("blocchi") or j["blocchi"].kind != JArray: return
  for b in j["blocchi"]:
    let tipoB = strOrEmpty(b, "tipo")
    if tipoB notin ["CSC", "ENTITY"]: continue
    if not (b.hasKey("intestazione_valida") and b["intestazione_valida"].kind == JBool and b["intestazione_valida"].getBool()): continue
    let nome = strOrEmpty(b, "nome")
    let ver = strOrEmpty(b, "versione")
    let h = intOrZero(b, "da")
    result.add DichNota(blocco: nome, versione: ver, tipoBlocco: tipoB, intestazione: true, da: h, a: h)
    if b.hasKey("garanzie") and b["garanzie"].kind == JArray:
      for g in b["garanzie"]:
        result.add DichNota(blocco: nome, versione: ver, tipoBlocco: tipoB, chiave: strOrEmpty(g, "id"), tipo: strOrEmpty(g, "tipo"),
          da: intOrZero(g, "da"), a: intOrZero(g, "a"))
    if b.hasKey("dichiarazioni") and b["dichiarazioni"].kind == JArray:
      for d in b["dichiarazioni"]:
        result.add DichNota(blocco: nome, versione: ver, tipoBlocco: tipoB, chiave: strOrEmpty(d, "nome"), tipo: strOrEmpty(d, "tipo"),
          da: intOrZero(d, "riga"), a: intOrZero(d, "fino"))

proc righeDaCheckJson*(j: JsonNode): seq[string] =
  ## 110:5:2 Le righe del .csc da `righe[].testo` di `bcdd check --json`.
  if j.kind == JObject and j.hasKey("righe") and j["righe"].kind == JArray:
    for r in j["righe"]: result.add strOrEmpty(r, "testo")

# ---------------------------------------------------------------- lettura dei sorgenti, percorsi (D6)

proc elencoDir(cache: var CacheSorgenti, d: string): seq[string] =
  ## 110:6:1 I nomi di una cartella (una sola lettura per cache); vuoto se non si apre.
  if d in cache.dirs: return cache.dirs[d]
  var nomi: seq[string]
  try:
    for _, p in walkDir(d, relative = true): nomi.add p
  except OSError:
    discard
  cache.dirs[d] = nomi
  nomi

proc caricaSorgente(cache: var CacheSorgenti, percorso: string): FileSorg =
  ## 110:6:2 PV2, PV3: legge una volta il file regolare; i casi d'errore sono nello stato.
  if percorso in cache.files: return cache.files[percorso]
  var f: FileSorg
  let st = pathInfo(percorso)
  if not st.ok: f.stato = ssNonEsiste
  elif not st.isFile: f.stato = ssNonFile
  else:
    var big = false
    try:
      big = getFileSize(percorso) > MaxFileBytes
    except OSError:
      f.stato = ssNonLegge
    if f.stato == ssOk:
      if big: f.stato = ssGrande
      else:
        var raw = ""
        var okRead = true
        try:
          raw = readFile(percorso)
        except IOError, OSError:
          okRead = false
        if not okRead: f.stato = ssNonLegge
        elif raw.len > MaxFileBytes: f.stato = ssGrande
        elif firstInvalidUtf8(raw) >= 0: f.stato = ssNonUtf8
        else:
          if raw.len > 0:
            f.righe = raw.split('\n')
            if raw[^1] == '\n': f.righe.setLen(f.righe.len - 1)
          for r in f.righe: f.norm.add norm1(r)
  cache.files[percorso] = f
  f

type PercorsoEsito = enum
  peOk, peNonValido, peMaiuscole, peNonEsiste

proc componenti(p: string, vuotoOk: bool, motivo: var string): seq[string] =
  ## 110:6:3 D6 sulla sintassi: solo `/`, niente assoluti, niente `\`, niente schemi o unità, niente componenti vuoti.
  if p.len == 0:
    if not vuotoOk: motivo = "vuoto"
    return
  if '\\' in p: motivo = "barra"
  elif '\0' in p: motivo = "nul"
  elif p[0] == '/': motivo = "assoluto"
  elif ':' in p: motivo = "schema"
  if motivo.len > 0: return
  for c in p.split('/'):
    if c.len == 0:
      motivo = "vuoto"
      return
    result.add c

proc motivoPercorso(l: Lingua, dato, codice: string): string =
  let m = case codice
    of "assoluto": t(l, kPrAssoluto)
    of "barra": t(l, kPrBarra)
    of "schema": t(l, kPrSchema)
    of "maiuscole": t(l, kPrMaiuscole)
    else: t(l, kPrVuoto)
  t(l, kProvaPercorso, dato & " (" & m & ")")

proc unisci(a, b: string): string =
  if a.len == 0 or a == ".": b
  elif b.len == 0 or b == ".": a
  else: a & "/" & b

proc risolviPercorso(cache: var CacheSorgenti, dirNote, sorgenti, file: string, percorso: var string, motivo: var string): PercorsoEsito =
  ## 110:6:4 PV1 e il confronto componente per componente col disco (anche nelle maiuscole, su ogni sistema); il percorso completo
  ## è cartella delle note + sorgenti + file. `motivo` è un codice per i percorsi non validi.
  var mot = ""
  let cs = componenti(sorgenti, true, mot)
  if mot.len > 0:
    motivo = mot
    return peNonValido
  let cf = componenti(file, false, mot)
  if mot.len > 0:
    motivo = mot
    return peNonValido
  var cur = if dirNote.len == 0: "." else: dirNote
  percorso = unisci(unisci(dirNote, sorgenti), file)
  for c in cs & cf:
    if c == ".": continue
    if c == "..":
      cur = cur & "/.."
      continue
    let nomi = elencoDir(cache, cur)
    if c in nomi:
      cur = cur & "/" & c
      continue
    let minuscolo = c.toLower
    for n in nomi:
      if n.toLower == minuscolo:
        motivo = "maiuscole"
        return peMaiuscole
    return peNonEsiste
  peOk

# ---------------------------------------------------------------- una prova (PV1-PV5)

proc controllaProva(cache: var CacheSorgenti, l: Lingua, dirNote, sorgenti: string, p: var ProvaEsito) =
  var percorso, cod: string
  case risolviPercorso(cache, dirNote, sorgenti, p.file, percorso, cod)
  of peNonValido, peMaiuscole:
    p.motivo = motivoPercorso(l, (if percorso.len > 0: percorso else: p.file), cod)
    return
  of peNonEsiste:
    p.percorsoRisolto = percorso
    p.motivo = t(l, kProvaNonEsiste, percorso)
    return
  of peOk:
    discard
  p.percorsoRisolto = percorso
  let f = caricaSorgente(cache, percorso)
  case f.stato
  of ssNonEsiste:
    p.motivo = t(l, kProvaNonEsiste, percorso)
    return
  of ssNonFile:
    p.motivo = t(l, kProvaNonFile, percorso)
    return
  of ssGrande:
    p.apribile = true
    p.motivo = t(l, kProvaGrande, percorso)
    return
  of ssNonUtf8:
    p.apribile = true
    p.motivo = t(l, kProvaNonUtf8, percorso)
    return
  of ssNonLegge:
    p.apribile = true
    p.motivo = t(l, kProvaNonLegge, percorso)
    return
  of ssOk:
    discard
  p.apribile = true
  if p.riga > f.righe.len:
    p.motivo = t(l, kProvaRighe, f.righe.len)
    return
  let cerca = norm1(p.testo)
  let lo = max(1, p.riga - Finestra)
  let hi = min(f.righe.len, p.riga + Finestra)
  for n in lo .. hi:
    if cerca in f.norm[n - 1]:
      p.trovata = true
      p.rigaTrovata = n
      break
  if p.trovata:
    for n in max(1, p.rigaTrovata - 2) .. min(f.righe.len, p.rigaTrovata + 2):
      var r = f.righe[n - 1]
      if r.len > 0 and r[^1] == '\r': r.setLen(r.len - 1)
      p.contesto.add RigaContesto(n: n, testo: r)
    return
  # 110:6:5 PV5: non trovata; l'occorrenza più vicina fuori finestra (a parità, la precedente) serve a correggere `riga`
  var best = 0
  var bestD = high(int)
  for n in 1 .. f.righe.len:
    if n >= lo and n <= hi: continue
    if cerca in f.norm[n - 1]:
      let d = abs(n - p.riga)
      if d < bestD:
        best = n
        bestD = d
  p.altrove = best
  p.motivo = t(l, kProvaNonTrovato, lo, hi)
  if best > 0: p.motivo.add t(l, kProvaAltrove, best)

# ---------------------------------------------------------------- validazione di una nota (§2.3, §2.4)

proc giorniDelMese(y, m: int): int =
  case m
  of 1, 3, 5, 7, 8, 10, 12: 31
  of 4, 6, 9, 11: 30
  else: (if (y mod 4 == 0 and y mod 100 != 0) or y mod 400 == 0: 29 else: 28)

proc dataValida(s: string): bool =
  if s.len != 10 or s[4] != '-' or s[7] != '-': return false
  for i in [0, 1, 2, 3, 5, 6, 8, 9]:
    if s[i] notin {'0' .. '9'}: return false
  let y = parseInt(s[0 .. 3])
  let m = parseInt(s[5 .. 6])
  let d = parseInt(s[8 .. 9])
  y >= 1 and m in 1 .. 12 and d in 1 .. giorniDelMese(y, m)

proc campoStringa(l: Lingua, o: JsonNode, k: string, obbl: bool, minL, maxL: int, v: var string, err: var string): bool =
  ## 110:7:1 Un campo di testo: assente o null vale vuoto se facoltativo; altrimenti stringa con da minL a maxL caratteri.
  if not o.hasKey(k) or o[k].kind == JNull:
    if obbl:
      err = t(l, kNvManca, k)
      return false
    return true
  if o[k].kind != JString:
    err = t(l, kNvTipo, k)
    return false
  v = o[k].getStr()
  let n = v.runeLen
  if n < minL or n > maxL:
    err = t(l, kNvLunghezza, k, minL, maxL)
    return false
  true

proc leggiNota(l: Lingua, j: JsonNode, n: var NotaEsito, err: var string): bool =
  ## 110:7:2 Riempie `n` dai campi della nota; falso con il motivo in `err` se la nota non è valida (stato 1). I campi validi letti
  ## prima dell'errore restano in `n`, per poter dire di quale nota si tratta.
  if j.kind != JObject:
    err = t(l, kNvNonOggetto)
    return false
  # blocco, versione, id, tipo
  if not campoStringa(l, j, "blocco", true, 1, 1000, n.blocco, err): return false
  if not campoStringa(l, j, "versione", false, 0, 1000, n.versione, err): return false
  if not campoStringa(l, j, "id", false, 0, 1000, n.id, err): return false
  if j.hasKey("id") and j["id"].kind == JString and n.id.len == 0:
    err = t(l, kNvLunghezza, "id", 1, 1000)
    return false
  if not campoStringa(l, j, "tipo", false, 0, 100, n.tipo, err): return false
  if n.tipo.len > 0 and n.tipo notin TipiDichiarazione:
    err = t(l, kNvTipoDich, n.tipo)
    return false
  # esito
  if not j.hasKey("esito") or j["esito"].kind == JNull:
    err = t(l, kNvManca, "esito")
    return false
  if j["esito"].kind != JString:
    err = t(l, kNvTipo, "esito")
    return false
  let es = j["esito"].getStr()
  if es notin Esiti:
    err = t(l, kNvEsito, es)
    return false
  n.esito = es
  # testo_csc
  if j.hasKey("testo_csc") and j["testo_csc"].kind != JNull:
    if j["testo_csc"].kind != JString:
      err = t(l, kNvTipo, "testo_csc")
      return false
    n.testoCsc = j["testo_csc"].getStr()
    n.haTestoCsc = true
  # prove
  var nProve = 0
  if j.hasKey("prove") and j["prove"].kind != JNull:
    if j["prove"].kind != JArray:
      err = t(l, kNvTipo, "prove")
      return false
    nProve = j["prove"].len
    if nProve > MaxProve:
      err = t(l, kNvProve)
      return false
    for k, pj in j["prove"].elems:
      if pj.kind != JObject:
        err = t(l, kNvProvaNonOggetto, k + 1)
        return false
      var p = ProvaEsito()
      if not pj.hasKey("file") or pj["file"].kind == JNull:
        err = t(l, kNvProvaCampo, k + 1, t(l, kNvManca, "file"))
        return false
      if pj["file"].kind != JString or pj["file"].getStr().len == 0:
        err = t(l, kNvProvaCampo, k + 1, t(l, kNvTipo, "file"))
        return false
      p.file = pj["file"].getStr()
      if not pj.hasKey("riga") or pj["riga"].kind == JNull:
        err = t(l, kNvProvaCampo, k + 1, t(l, kNvManca, "riga"))
        return false
      if pj["riga"].kind != JInt or pj["riga"].getInt() < 1 or pj["riga"].getInt() > int(high(int32)):
        err = t(l, kNvProvaCampo, k + 1, t(l, kNvRiga))
        return false
      p.riga = int(pj["riga"].getInt())
      if not pj.hasKey("testo") or pj["testo"].kind == JNull:
        err = t(l, kNvProvaCampo, k + 1, t(l, kNvManca, "testo"))
        return false
      if pj["testo"].kind != JString:
        err = t(l, kNvProvaCampo, k + 1, t(l, kNvTipo, "testo"))
        return false
      p.testo = pj["testo"].getStr()
      let nt = norm1(p.testo)
      if '\n' in p.testo or '\r' in p.testo or nt.runeLen < 8 or nt.runeLen > 300:
        err = t(l, kNvProvaCampo, k + 1, t(l, kNvTesto))
        return false
      n.prove.add p
  if es != "non_verificabile" and nProve < 1:
    err = t(l, kNvProve)
    return false
  # motivo, proposta, fonte, data
  if not campoStringa(l, j, "motivo", true, 1, 2000, n.motivo, err): return false
  if not campoStringa(l, j, "proposta", false, 0, 2000, n.proposta, err): return false
  if not campoStringa(l, j, "fonte", true, 1, 200, n.fonte, err): return false
  if not j.hasKey("data") or j["data"].kind == JNull:
    err = t(l, kNvManca, "data")
    return false
  if j["data"].kind != JString:
    err = t(l, kNvTipo, "data")
    return false
  n.data = j["data"].getStr()
  if not dataValida(n.data):
    err = t(l, kNvData, n.data)
    return false
  true

# ---------------------------------------------------------------- legame con la CSC (NR1-NR5)

proc leghiNota(l: Lingua, n: var NotaEsito, righeCsc: seq[string], dich: seq[DichNota]): bool =
  ## 110:8:1 NR1-NR3: trova blocco e dichiarazione; falso con n.motivoStato se la nota è orfana. Dà n.da e n.a.
  var teste: seq[DichNota]
  for d in dich:
    if d.intestazione and d.blocco == n.blocco and (n.versione.len == 0 or d.versione == n.versione): teste.add d
  if teste.len == 0:
    n.motivoStato = t(l, kOrfanaBlocco, n.blocco)
    return false
  if teste.len > 1:
    n.motivoStato = t(l, kOrfanaBlocchi, n.blocco)
    return false
  let h = teste[0]
  if n.id.len == 0:
    n.da = h.da
    n.a = h.da
    return true
  var cand: seq[DichNota]
  for d in dich:
    if d.intestazione or d.blocco != h.blocco or d.versione != h.versione or d.tipoBlocco != h.tipoBlocco: continue
    if d.chiave != n.id or d.tipo notin TipiDichiarazione: continue
    if n.tipo.len > 0 and d.tipo != n.tipo: continue
    cand.add d
  if cand.len == 0:
    n.motivoStato = t(l, kOrfanaId, n.id, n.blocco)
    return false
  if cand.len > 1:
    n.motivoStato = t(l, kOrfanaIdPiu, n.id, n.blocco)
    return false
  n.da = cand[0].da
  n.a = cand[0].a
  true

proc testoRighe(righeCsc: seq[string], da, a: int): string =
  var rr: seq[string]
  for k in da .. a:
    if k >= 1 and k <= righeCsc.len: rr.add righeCsc[k - 1]
  normTesto(rr)

# ---------------------------------------------------------------- il file di note

proc profondita(s: string): int =
  ## 110:9:1 L'annidamento massimo di parentesi quadre e graffe fuori dalle stringhe.
  var d = 0
  var inStr = false
  var i = 0
  while i < s.len:
    let c = s[i]
    if inStr:
      if c == '\\': inc i
      elif c == '"': inStr = false
    elif c == '"': inStr = true
    elif c == '[' or c == '{':
      inc d
      if d > result: result = d
    elif c == ']' or c == '}': dec d
    inc i

proc rigaErroreJson(s, msg: string): int =
  ## 110:9:2 La riga dell'errore di std/json: il messaggio comincia con `input(RIGA, COLONNA)`; altrimenti 1.
  let a = msg.find('(')
  let b = msg.find(',', a + 1)
  if a >= 0 and b > a:
    try:
      return parseInt(msg[a + 1 ..< b])
    except ValueError:
      discard
  1

proc controllaNote*(percorsoCsc: string; righeCsc: seq[string]; dich: seq[DichNota];
                    cache: var CacheSorgenti; lingua: string): NoteEsito =
  let l = lg(lingua)
  let nomeFile = nomeFileNote(percorsoCsc)
  result.nomeFile = nomeFile
  let nomeBreve = extractFilename(nomeFile)
  template inutilizzabile(motivo: string) =
    result.presente = true
    result.avvisoFile = t(l, kNoteFile, nomeBreve, motivo)
    return
  let st = pathInfo(nomeFile)
  if not st.ok:
    if st.absent: return
    inutilizzabile(t(l, kNfNonLegge))
  if not st.isFile: inutilizzabile(t(l, kNfNonLegge))
  result.presente = true
  var raw = ""
  try:
    if getFileSize(nomeFile) > MaxFileBytes: inutilizzabile(t(l, kNfGrande))
    raw = readFile(nomeFile)
  except IOError, OSError:
    inutilizzabile(t(l, kNfNonLegge))
  if raw.len > MaxFileBytes: inutilizzabile(t(l, kNfGrande))
  if firstInvalidUtf8(raw) >= 0: inutilizzabile(t(l, kNfNonUtf8))
  if raw.startsWith("\xEF\xBB\xBF"): raw = raw[3 .. ^1]
  if profondita(raw) > MaxProfondita: inutilizzabile(t(l, kNfProfondo))
  var root: JsonNode
  try:
    root = parseJson(raw)
  except JsonParsingError as e:
    inutilizzabile(t(l, kNfJson, rigaErroreJson(raw, e.msg)))
  except CatchableError:
    inutilizzabile(t(l, kNfJson, 1))
  if root.kind != JObject: inutilizzabile(t(l, kNfNonOggetto))
  if not root.hasKey("forma") or root["forma"].kind != JString or root["forma"].getStr() != FormaNote:
    inutilizzabile(t(l, kNfForma, FormaNote))
  if not root.hasKey("versione") or root["versione"].kind != JInt or root["versione"].getInt() < 1:
    inutilizzabile(t(l, kNfVersione))
  if root["versione"].getInt() > VersioneNote:
    result.avvisoFile = t(l, kNoteVersione, root["versione"].getInt())
    return
  var sorgenti = ""
  if root.hasKey("sorgenti") and root["sorgenti"].kind != JNull:
    if root["sorgenti"].kind != JString: inutilizzabile(t(l, kNfSorgenti))
    sorgenti = root["sorgenti"].getStr()
  if not root.hasKey("note") or root["note"].kind != JArray: inutilizzabile(t(l, kNfNote))
  let dirNote = parentDir(nomeFile)
  var elenco = root["note"].elems
  if elenco.len > MaxNote:
    result.avvisoTroppe = t(l, kNoteTroppe, elenco.len)
    elenco.setLen(MaxNote)
  for k, j in elenco:
    var n = NotaEsito(indice: k + 1)
    var err = ""
    if not leggiNota(l, j, n, err):
      n.stato = snNonValida
      n.motivoStato = err
      n.esito = ""
      n.prove = @[]
    elif not leghiNota(l, n, righeCsc, dich):
      n.stato = snOrfana
      n.prove = @[]     # 110:10:1 le prove si controllano solo se la nota arriva al passo 4: qui non si sono lette
    elif n.haTestoCsc and normTesto(n.testoCsc.split('\n')) != testoRighe(righeCsc, n.da, n.a):
      n.stato = snSuperata
      n.motivoStato = t(l, kStatoSuperata)
      n.prove = @[]
    else:
      for p in n.prove.mitems: controllaProva(cache, l, dirNote, sorgenti, p)
      var mancante = ""
      for p in n.prove:
        if not p.trovata:
          mancante = p.motivo
          break
      if mancante.len > 0:
        n.stato = snProvaNonTrovata
        n.motivoStato = mancante
      else:
        n.stato = case n.esito
          of "smentita": snSmentita
          of "incompleta": snIncompleta
          of "non_verificabile": snNonVerificabile
          else: snConfermata
    inc result.conteggi[n.stato]
    result.note.add n
