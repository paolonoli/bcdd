# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Noli Paolo
# 170:1:1 Configurazione del fornitore dell'LLM (`llm.conf`) e comando `bcdd llm`.
# 170:1:2 Il file si legge a ogni avvio di `bcdd` (sezione 2.5): nessuno stato fra due comandi. Lo stesso lettore serve a
# 170:1:3 `refine`, a `bcdd llm`, a `--check` e a `--write`: ciò che passa `--check` è ciò che `refine` accetta.
# 170:1:4 Chiavi chiuse; nessuna tolleranza (un indirizzo sbagliato non deve diventare una chiamata a `claude`).
# 170:1:5 La `chiave` (segreto) non compare mai in uscita, nel registro né nei messaggi.
import std/[os, strutils, unicode]
import bcddtesti, bcddsafe, bcddsys, bcddprog, bcddllm, bcddlocale

const
  CanonFirstLine* = "# bcdd llm.conf, scritto da bcdd"
  Invariata* = "<invariata>"
  AccuratoLocaleAbilitato* = false     # 170:2:1 spento finché le prove sulla scheda non lo abilitano (domanda 12)
  DefaultLimitSec* = 120               # ATTESA_MAX_LLM
  ProvaSec = 10

type
  Fornitore* = enum
    fnClaude = "claude", fnLocale = "locale"

  LlmConf* = object
    fornitore*: Fornitore
    indirizzo*, modello*, chiave*: string
    attesa*: int                       # 0: non scritta
    invariata*: bool                   # `chiave = <invariata>` (solo --check e --write)

  ConfErr* = object
    riga*: int                         # 0: l'errore non sta in una riga (chiave mancante)
    chiave*: string                    # "" = nessuna
    ragione*: string                   # codice stabile, per programmi
    messaggio*: string                 # il motivo, nella lingua corrente

  ConfFile* = object
    path*: string
    exists*: bool
    raw*: string
    impronta*: string
    explicit*: bool                    # il percorso viene da BCDD_CONF_LLM

const Keys = ["fornitore", "indirizzo", "modello", "chiave", "attesa"]

proc isHttpAddress(v: string): bool =
  ## 171:1:1 `http://HOST[:PORTA][/PREFISSO]`, senza `/` finale; HOST non vuoto (anche `[v6]`), PORTA 1-65535.
  if not v.startsWith("http://"): return false
  let rest = v["http://".len .. ^1]
  if rest.len == 0 or rest[^1] == '/': return false
  for c in rest:
    if c <= ' ' or c == '\127': return false
  let sl = rest.find('/')
  let hostport = if sl >= 0: rest[0 ..< sl] else: rest
  var host = hostport
  var port = ""
  var hasPort = false
  if hostport.startsWith("["):
    let e = hostport.find(']')
    if e < 0: return false
    host = hostport[1 ..< e]
    let after = hostport[e + 1 .. ^1]
    if after.len > 0:
      if after[0] != ':': return false
      port = after[1 .. ^1]
      hasPort = true
    if host.len == 0 or not host.allCharsInSet({'0' .. '9', 'a' .. 'f', 'A' .. 'F', ':', '.'}): return false
  else:
    let c = hostport.rfind(':')
    if c >= 0:
      host = hostport[0 ..< c]
      port = hostport[c + 1 .. ^1]
      hasPort = true
    if host.len == 0 or host.contains({'@', '[', ']', '?', '#', ':'}): return false
  if hasPort:
    if port.len == 0 or port.len > 5 or not port.allCharsInSet({'0' .. '9'}): return false
    let n = parseInt(port)
    if n < 1 or n > 65535: return false
  true

proc noSpace(v: string): bool =
  if v.len == 0: return false
  for c in v:
    if c <= ' ' or c == '\127': return false
  true

proc parseConf*(text: string, allowInvariata: bool): (LlmConf, seq[ConfErr]) =
  ## 171:2:1 Sezione 2.2: una voce per riga `chiave = valore`; righe vuote e `#` ignorate. Raccoglie tutti gli errori
  ## (la riga di ciascuno), nell'ordine delle righe.
  var c: LlmConf
  var errs: seq[ConfErr]
  var seen: seq[string]
  var lineNo = 0
  var haveForn = false
  var fornLine = 0
  var addrLine = 0
  proc err(riga: int, chiave, ragione: string, k: Chiave, a: varargs[string, `$`]) =
    errs.add ConfErr(riga: riga, chiave: chiave, ragione: ragione, messaggio: testo(k, a))
  var text = text
  if text.startsWith("\xEF\xBB\xBF"): text = text[3 .. ^1]     # BOM tollerato in lettura; non si scrive mai
  for rawLine in text.split('\n'):
    inc lineNo
    let line = rawLine.strip()
    if line.len == 0 or line[0] == '#': continue
    let eq = line.find('=')
    if eq < 0:
      err(lineNo, "", "senza_uguale", kLlmMotSenzaUguale)
      continue
    let key = line[0 ..< eq].strip()
    let val = line[eq + 1 .. ^1].strip()
    if key notin Keys:
      err(lineNo, "", "sconosciuta", kLlmMotChiaveSconosciuta, key)
      continue
    if key in seen:
      err(lineNo, key, "ripetuta", kLlmMotChiaveRipetuta, key)
      continue
    seen.add key
    case key
    of "fornitore":
      if val == "claude": c.fornitore = fnClaude
      elif val == "locale": c.fornitore = fnLocale
      else:
        err(lineNo, key, "valore_non_valido", kLlmMotFornitoreValore)
        continue
      haveForn = true
      fornLine = lineNo
    of "indirizzo":
      addrLine = lineNo
      if val.startsWith("https://"):
        err(lineNo, key, "https_non_supportato", kLlmMotIndirizzoHttps)
      elif not isHttpAddress(val):
        err(lineNo, key, "valore_non_valido", kLlmMotIndirizzoForma)
      else: c.indirizzo = val
    of "modello":
      if not noSpace(val) or val.len > 200: err(lineNo, key, "valore_non_valido", kLlmMotModelloValore)
      else: c.modello = val
    of "chiave":
      if val == Invariata:
        if allowInvariata: c.invariata = true
        else: err(lineNo, key, "invariata_non_ammessa", kLlmMotInvariata)
      elif not noSpace(val) or val[0] == '<': err(lineNo, key, "valore_non_valido", kLlmMotChiaveValore)
      else: c.chiave = val
    of "attesa":
      if val.len in 1 .. 4 and val.allCharsInSet({'0' .. '9'}) and parseInt(val) in 1 .. 3600: c.attesa = parseInt(val)
      else: err(lineNo, key, "valore_non_valido", kLlmMotAttesaValore)
    else: discard
  if not haveForn and "fornitore" notin seen:
    err(0, "fornitore", "mancante", kLlmMotFornitoreMancante)
  elif haveForn:
    if c.fornitore == fnClaude and "indirizzo" in seen:
      err(addrLine, "indirizzo", "vietata_con_claude", kLlmMotIndirizzoConClaude)
    elif c.fornitore == fnLocale and "indirizzo" notin seen:
      err(0, "indirizzo", "mancante", kLlmMotIndirizzoMancante)
  discard fornLine
  (c, errs)

proc defaultConfPath(): string =
  when defined(windows):
    let a = getEnv("APPDATA")
    if a.len > 0: return a / "bcdd" / "llm.conf"
    ""
  else:
    let x = getEnv("XDG_CONFIG_HOME")
    if x.len > 0: return x / "bcdd" / "llm.conf"
    let h = getEnv("HOME")
    if h.len > 0: return h / ".config" / "bcdd" / "llm.conf"
    ""

proc readConfFile*(allowAbsent: bool = false): ConfFile =
  ## 172:1:1 Sezione 2.2: `BCDD_CONF_LLM` (un file assente è un errore d'uso, codice 2), altrimenti il percorso standard
  ## (un file assente vale: fornitore `claude`).
  let ev = getEnv("BCDD_CONF_LLM")
  if ev.len > 0:
    result.path = ev
    result.explicit = true
  else:
    result.path = defaultConfPath()
  if result.path.len == 0: return
  let st = pathInfo(result.path)
  if not st.ok:
    if result.explicit and st.absent and not allowAbsent: die(testo(kLlmConfAssente, result.path), 2)
    if st.absent: return
    die(testo(kLlmConfNonLeggibile, result.path, "?"), 2)
  if st.isDir: die(testo(kLlmConfNonLeggibile, result.path, "not a file"), 2)
  try: result.raw = readFile(result.path)
  except IOError, OSError: die(testo(kLlmConfNonLeggibile, result.path, getCurrentExceptionMsg()), 2)
  result.exists = true
  result.impronta = fingerprint(result.raw)

proc where(file: ConfFile, e: ConfErr): string =
  if e.riga > 0: testo(kLlmConfDoveFileRiga, file.path, e.riga) else: file.path

proc firstErrorMessage*(file: ConfFile, errs: seq[ConfErr]): string =
  testo(kLlmConfNonValida, where(file, errs[0]), errs[0].messaggio)

proc parseFile*(file: ConfFile): (LlmConf, seq[ConfErr]) =
  if not file.exists: return (LlmConf(fornitore: fnClaude), @[])
  if validateUtf8(file.raw) >= 0:
    return (LlmConf(), @[ConfErr(riga: 0, chiave: "", ragione: "non_utf8", messaggio: testo(kLlmMotNonUtf8))])
  parseConf(file.raw, false)

proc loadConf*(): LlmConf =
  ## 172:2:1 La configurazione di adesso, per `refine`: non valida = codice 2 prima di qualunque chiamata.
  let f = readConfFile()
  let (c, errs) = parseFile(f)
  if errs.len > 0: die(firstErrorMessage(f, errs), 2)
  c

proc hasComments(raw: string): bool =
  ## 172:3:1 Righe `#` diverse dalla prima canonica.
  var n = 0
  for l in raw.split('\n'):
    inc n
    let t = l.strip()
    if t.len > 0 and t[0] == '#' and not (n == 1 and t == CanonFirstLine): return true
  false

proc canonical*(c: LlmConf): string =
  ## 173:1:1 Sezione 2.6.5: prima riga, poi le chiavi presenti nell'ordine fisso, LF, UTF-8 senza BOM.
  result = CanonFirstLine & "\n"
  result.add "fornitore = " & $c.fornitore & "\n"
  if c.indirizzo.len > 0: result.add "indirizzo = " & c.indirizzo & "\n"
  if c.modello.len > 0: result.add "modello = " & c.modello & "\n"
  if c.chiave.len > 0: result.add "chiave = " & c.chiave & "\n"
  if c.attesa > 0: result.add "attesa = " & $c.attesa & "\n"

proc envAttesa(prefix: string): int =
  ## 173:2:1 BCDD_ATTESA_LLM, come in `refine`: 0 se non c'è.
  if not existsEnv("BCDD_ATTESA_LLM"): return 0
  let v = getEnv("BCDD_ATTESA_LLM")
  if v.len in 1 .. 4 and v.allCharsInSet({'0' .. '9'}) and parseInt(v) in 1 .. 3600: return parseInt(v)
  die(testo(kBCDDATTESALLMNonValida, prefix, v), 2)

proc limitOf*(c: LlmConf, prefix: string, defaultSec: int = DefaultLimitSec): (int, string) =
  ## 173:2:2 Sezione 7.2: `BCDD_ATTESA_LLM`, poi `attesa` del file, poi ATTESA_MAX_LLM. Il secondo valore è un codice:
  ## "env", "conf", "default".
  let e = envAttesa(prefix)
  if e > 0: return (e, "env")
  if c.attesa > 0: return (c.attesa, "conf")
  (defaultSec, "default")    # 173:2:3 `bcdd consistency` passa 300 s; gli altri comandi il valore di sempre

proc accuratoAvailable*(c: LlmConf): bool =
  c.fornitore != fnLocale or AccuratoLocaleAbilitato

# ---------------------------------------------------------------- JSON e uscita di `bcdd llm`

proc jb(b: bool): string = (if b: "true" else: "false")
proc jstrOrNull(s: string): string = (if s.len == 0: "null" else: jstr(s))

proc errorsJson(errs: seq[ConfErr]): string =
  var xs: seq[string]
  for e in errs:
    xs.add "{\"riga\": " & (if e.riga > 0: $e.riga else: "null") & ", \"chiave\": " & jstrOrNull(e.chiave) &
      ", \"chiave_ragione\": " & jstr(e.ragione) & ", \"messaggio\": " & jstr(e.messaggio) & "}"
  "[" & xs.join(", ") & "]"

proc invalidJson(errs: seq[ConfErr]): string =
  "{\"versione\": 1, \"valido\": false, \"errori\": " & errorsJson(errs) & "}\n"

proc outLine(s: string) =
  stdout.write s
  stdout.flushFile()

type Prova = object
  fatta, ok: bool
  models: seq[string]
  error: string
  claude: string        # solo con `claude`: dove si trova

proc doProva(c: LlmConf, key: string): Prova =
  result.fatta = true
  installSigint()
  case c.fornitore
  of fnLocale:
    let p = probeModels(c.indirizzo, key, ProvaSec)
    result.ok = p.ok
    result.models = p.models
    result.error = p.error
  of fnClaude:
    result.claude = findClaude()
    result.ok = result.claude.len > 0
    if not result.ok: result.error = claudeSearched()

proc provaJson(p: Prova, c: LlmConf): string =
  if c.fornitore == fnLocale:
    var xs: seq[string]
    for m in p.models: xs.add jstr(m)
    "{\"raggiunto\": " & jb(p.ok) & ", \"modelli\": [" & xs.join(", ") & "], \"errore\": " & jstrOrNull(p.error) & "}"
  else:
    "{\"raggiunto\": " & jb(p.ok) & ", \"claude\": " & jstrOrNull(p.claude) & ", \"errore\": " & jstrOrNull(p.error) & "}"

proc limitSrcText(src: string): string =
  case src
  of "env": testo(kDaBcddAttesa)
  of "conf": testo(kDaLlmConf)
  else: "ATTESA_MAX_LLM"

proc limitSrcName(src: string): string =
  ## 174:0:1 Il nome stabile della fonte del limite, per programmi (sezione 2.4)
  case src
  of "env": "BCDD_ATTESA_LLM"
  of "conf": "llm.conf"
  else: "ATTESA_MAX_LLM"

proc runLlmShow(json, prova: bool) =
  let f = readConfFile()
  let (c, errs) = parseFile(f)
  if errs.len > 0:
    if json:
      outLine invalidJson(errs)
      quit(2)
    die(firstErrorMessage(f, errs), 2)
  let (limit, src) = limitOf(c, "bcdd llm")
  var pr = Prova()
  if prova: pr = doProva(c, c.chiave)
  let code = if prova and not pr.ok: 4 else: 0
  if json:
    outLine "{\"versione\": 1, \"valido\": true, \"fornitore\": " & jstr($c.fornitore) & ", \"indirizzo\": " & jstrOrNull(c.indirizzo) &
      ", \"modello\": " & jstrOrNull(c.modello) & ", \"chiave\": " & jb(c.chiave.len > 0) &
      ", \"limite_s\": " & $limit & ", \"limite_fonte\": " & jstr(limitSrcName(src)) & ", \"file\": " & jstrOrNull(f.path) &
      ", \"esiste\": " & jb(f.exists) & ", \"impronta\": " & jstrOrNull(f.impronta) &
      ", \"commenti\": " & jb(f.exists and hasComments(f.raw)) & ", \"accurato\": " & jb(accuratoAvailable(c)) &
      (if prova: ", \"prova\": " & provaJson(pr, c) else: "") & "}\n"
  else:
    let yn = proc (b: bool): string = (if b: testo(kLlmSi) else: testo(kLlmNo))
    var o = testo(kLlmTxtFornitore, $c.fornitore) & "\n"
    if c.indirizzo.len > 0: o.add testo(kLlmTxtIndirizzo, c.indirizzo) & "\n"
    if c.modello.len > 0: o.add testo(kLlmTxtModello, c.modello) & "\n"
    o.add testo(kLlmTxtChiave, yn(c.chiave.len > 0)) & "\n"
    o.add testo(kLlmTxtLimite, limit, limitSrcText(src)) & "\n"
    o.add testo(kLlmTxtFile, (if f.path.len > 0: f.path else: "-"), (if f.exists: testo(kLlmFileEsiste) else: testo(kLlmFileAssente))) & "\n"
    if f.exists:
      o.add testo(kLlmTxtImpronta, f.impronta) & "\n"
      o.add testo(kLlmTxtCommenti, yn(hasComments(f.raw))) & "\n"
    o.add testo(kLlmTxtAccurato, yn(accuratoAvailable(c))) & "\n"
    if prova:
      if pr.ok:
        if c.fornitore == fnLocale: o.add testo(kLlmTxtProvaRaggiunto, pr.models.join(", ")) & "\n"
        else: o.add testo(kLlmTxtProvaClaude, pr.claude) & "\n"
      else: o.add testo(kLlmTxtProvaFallita, pr.error) & "\n"
    outLine o
  quit(code)

proc readStdinAll(): string =
  try: stdin.readAll()
  except IOError: ""

proc runLlmCheck(prova: bool) =
  ## 174:1:1 Sezione 2.4: il testo dello standard input si controlla con lo stesso lettore; il file si legge solo per `<invariata>`.
  let text = readStdinAll()
  if validateUtf8(text) >= 0:
    outLine invalidJson(@[ConfErr(riga: 0, chiave: "", ragione: "non_utf8", messaggio: testo(kLlmMotNonUtf8))])
    quit(2)
  let (c0, errs) = parseConf(text, true)
  if errs.len > 0:
    outLine invalidJson(errs)
    quit(2)
  var c = c0
  var key = c.chiave
  if c.invariata:
    let f = readConfFile(true)
    if f.exists:
      let (cf, ferrs) = parseFile(f)
      if ferrs.len == 0: key = cf.chiave
  var pr = Prova()
  if prova: pr = doProva(c, key)
  let code = if prova and not pr.ok: 4 else: 0
  outLine "{\"versione\": 1, \"valido\": true, \"fornitore\": " & jstr($c.fornitore) & ", \"indirizzo\": " & jstrOrNull(c.indirizzo) &
    ", \"modello\": " & jstrOrNull(c.modello) & ", \"chiave\": " & jb(key.len > 0 or c.chiave.len > 0) &
    ", \"attesa\": " & (if c.attesa > 0: $c.attesa else: "null") & (if prova: ", \"prova\": " & provaJson(pr, c) else: "") & "}\n"
  quit(code)

proc writeJson(ok: bool, motivo, path, impronta: string): string =
  "{\"versione\": 1, \"scritto\": " & jb(ok) & ", \"motivo\": " & jstrOrNull(motivo) & ", \"file\": " & jstrOrNull(path) &
    ", \"impronta\": " & jstrOrNull(impronta) & "}\n"

proc runLlmWrite(expect: string, json: bool) =
  ## 175:1:1 Sezione 2.6.5: controllo, poi scrittura sicura (file temporaneo accanto, riscrittura per rinomina, 0600 fuori da
  ## Windows). `--expect IMPRONTA|nuovo`: se nel frattempo il file è cambiato, codice 1 e il file resta com'era.
  let text = readStdinAll()
  if validateUtf8(text) >= 0:
    let e = ConfErr(riga: 0, chiave: "", ragione: "non_utf8", messaggio: testo(kLlmMotNonUtf8))
    if json:
      outLine invalidJson(@[e])
      quit(2)
    die(testo(kLlmConfNonValida, "stdin", e.messaggio), 2)
  var (c, errs) = parseConf(text, true)
  if errs.len > 0:
    if json:
      outLine invalidJson(errs)
      quit(2)
    die(testo(kLlmConfNonValida, (if errs[0].riga > 0: testo(kLlmConfDoveFileRiga, "stdin", errs[0].riga) else: "stdin"), errs[0].messaggio), 2)
  let f = readConfFile(true)
  if f.path.len == 0:
    die(testo(kLlmNonScritto, "llm.conf", "?"), 1)
  proc changed() =
    if json: outLine writeJson(false, "cambiato", f.path, "")
    stderr.write testo(kLlmCambiato, f.path) & "\n"
    stderr.flushFile()
    quit(1)
  if expect == "nuovo":
    if f.exists: changed()
  elif not f.exists or f.impronta != expect: changed()
  if c.invariata:
    c.invariata = false
    c.chiave = ""
    if f.exists:
      let (cf, ferrs) = parseFile(f)
      if ferrs.len == 0: c.chiave = cf.chiave
  let content = canonical(c)
  let (dir, base, ext) = splitFile(f.path)
  var why = ""
  var guard = deferInterrupt()
  if dir.len > 0:
    try: createDir(dir)
    except OSError, IOError:
      restoreInterrupt(guard)
      if json: outLine writeJson(false, "scrittura", f.path, "")
      die(testo(kLlmNonScritto, f.path, getCurrentExceptionMsg()), 1)
  let prefix = (if dir.len > 0: dir / "" else: "") & "." & base & ext & ".tmp"
  var tmp = ""
  if writeTempFile(prefix, content, 0o600, tmp, why) != trOk:
    restoreInterrupt(guard)
    if json: outLine writeJson(false, "scrittura", f.path, "")
    die(testo(kLlmNonScritto, f.path, why), 1)
  # subito prima di sostituire: il file è ancora quello letto?
  var now = ""
  var unchanged = true
  if f.exists:
    try: now = readFile(f.path)
    except IOError, OSError: unchanged = false
    if unchanged and now != f.raw: unchanged = false
  else:
    unchanged = not pathExistsNoFollow(f.path)
  if not unchanged:
    removeTemp(tmp)
    restoreInterrupt(guard)
    changed()
  if not replaceFile(tmp, f.path, why):
    removeTemp(tmp)
    restoreInterrupt(guard)
    if json: outLine writeJson(false, "scrittura", f.path, "")
    die(testo(kLlmNonScritto, f.path, why), 1)
  syncDirectory(dir)
  restoreInterrupt(guard)
  if json: outLine writeJson(true, "", f.path, fingerprint(content))
  else: outLine testo(kLlmScritto, f.path) & "\n"
  quit(0)

proc runLlm*(args: seq[string]) =
  ## 176:1:1 `bcdd llm`: quattro forme, nessuna chiamata di inferenza (sezione 2.4).
  var json, prova, check, write = false
  var expect = ""
  var haveExpect = false
  var i = 0
  while i < args.len:
    let a = args[i]
    case a
    of "--json":
      if json: die(testo(kLlmUso), 2)
      json = true
    of "--prova":
      if prova: die(testo(kLlmUso), 2)
      prova = true
    of "--check":
      if check: die(testo(kLlmUso), 2)
      check = true
    of "--write":
      if write: die(testo(kLlmUso), 2)
      write = true
    of "--expect":
      if haveExpect or i + 1 >= args.len: die(testo(kLlmUso), 2)
      haveExpect = true
      expect = args[i + 1]
      inc i
    else: die(testo(kLlmUso), 2)
    inc i
  if check and write: die(testo(kLlmUso), 2)
  if check:
    if not json or haveExpect: die(testo(kLlmUso), 2)
    runLlmCheck(prova)
  elif write:
    if prova or not haveExpect: die(testo(kLlmUso), 2)
    if expect != "nuovo" and not (expect.startsWith("sha256:") and expect.len == 71): die(testo(kLlmUso), 2)
    runLlmWrite(expect, json)
  else:
    if haveExpect: die(testo(kLlmUso), 2)
    runLlmShow(json, prova)
