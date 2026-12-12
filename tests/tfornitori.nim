# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Noli Paolo
# 180:1:1 Suite del fornitore `locale` di bcdd: AC-F1..AC-F16, AC-F18, AC-F19, AC-F21..AC-F28.
# 180:1:2 Modalità Unattended. Un server HTTP finto (questo stesso eseguibile con `--server CARTELLA`, std/asynchttpserver) risponde
# 180:1:3 con ciò che sta in CARTELLA/scenario.json e registra ogni richiesta in CARTELLA/req_N.json. Mai l'istanza vera (:8092).
# 180:1:4 Per `refine` si usa solo tests/bcdd_prova (mai il binario di release); `bcdd llm` si prova col binario di rilascio.
# 180:1:5 Non coperti qui: AC-F17 («Ferma» libera il posto sull'istanza vera), AC-F20 (Windows), la parte reale di AC-F19 (-d:ssl).
import std/[os, osproc, streams, strutils, tables, times, posix, algorithm, strtabs, json, asynchttpserver, asyncdispatch, net, sets]
import checksums/sha2

# ---------------------------------------------------------------- il server finto

proc serverMain(dir: string) =
  ## 181:1:1 scenario.json: {"steps": [{"status": N, "body": "...", "delay_ms": N}], "models_status": N, "models_body": "..."}.
  ## La richiesta n-esima di inferenza usa steps[min(n, len) - 1]; `GET /v1/models` usa models_*.
  var server = newAsyncHttpServer()
  var nPost = 0
  var nReq = 0
  var epoch = -1
  proc cb(req: Request) {.async, gcsafe.} =
    {.cast(gcsafe).}:
      var sc: JsonNode
      try: sc = parseJson(readFile(dir / "scenario.json"))
      except CatchableError: sc = %*{"epoch": 0, "steps": [{"status": 500, "body": "no scenario"}]}
      if sc{"epoch"}.getInt(0) != epoch:      # scenario nuovo: i contatori ripartono
        epoch = sc{"epoch"}.getInt(0)
        nPost = 0
        nReq = 0
      inc nReq
      var hs = newJObject()
      for k, v in req.headers.table: hs[k.toLowerAscii] = %(v.join(","))
      writeFile(dir / ("req_" & $nReq & ".json"), $(%*{"method": $req.reqMethod, "path": req.url.path, "headers": hs, "body": req.body}))
      var status = 200
      var body = ""
      var delay = 0
      if req.reqMethod == HttpGet:
        status = sc{"models_status"}.getInt(200)
        body = sc{"models_body"}.getStr("")
      else:
        inc nPost
        let st = sc{"steps"}
        let k = min(nPost, st.len) - 1
        status = st[k]{"status"}.getInt(200)
        body = st[k]{"body"}.getStr("")
        delay = st[k]{"delay_ms"}.getInt(0)
      if delay > 0: await sleepAsync(delay)
      try:
        await req.respond(HttpCode(status), body, newHttpHeaders({"Content-Type": "application/json"}))
      except CatchableError: discard
  let parent = getppid()
  proc watchParent() {.async.} =
    # 181:1:2 se la suite muore, il server non resta orfano
    while true:
      await sleepAsync(500)
      if getppid() != parent: quit(0)
  asyncCheck watchParent()
  server.listen(Port(0), "127.0.0.1")
  writeFile(dir / "port", $server.getPort().int)
  proc acceptLoop() {.async.} =
    while true:
      if server.shouldAcceptRequest(): await server.acceptRequest(cb)
      else: await sleepAsync(50)
  asyncCheck acceptLoop()
  runForever()

if paramCount() >= 2 and paramStr(1) == "--server":
  serverMain(paramStr(2))
  quit(0)

# ---------------------------------------------------------------- l'ossatura delle prove

putEnv("BCDD_LANG", "it")

type Res = tuple[output, errout: string, code: int]

let
  root = currentSourcePath().parentDir.parentDir
  bcddRel = getEnv("BCDD", root / "bcdd")
  bcddProva = getEnv("BCDD_PROVA", root / "tests" / "bcdd_prova")
  proveDir = root / "prove"
  rf = proveDir / "f2" / "refine"
  fdb = proveDir / "f3b" / "refine"
  finto = proveDir / "f2" / "ULlmFinto.sh"
  luceOra = "2026-10-16T18:00:00+02:00"
  t0 = epochTime()

var
  acOrder: seq[string]
  acPass, acTotal: Table[string, int]
  details: Table[string, seq[string]]

proc rec(ac, label: string, ok: bool, why: string = "") =
  if ac notin acTotal:
    acOrder.add ac
    acTotal[ac] = 0
    acPass[ac] = 0
    details[ac] = @[]
  inc acTotal[ac]
  if ok: inc acPass[ac]
  else: details[ac].add label & ": " & why

if not fileExists(bcddProva) or not fileExists(bcddRel):
  echo "FAIL: eseguibili non trovati: " & bcddRel & " e " & bcddProva
  quit(1)

let tmpBase = getTempDir() / ("tfornitori_" & $getCurrentProcessId())
removeDir(tmpBase)
createDir(tmpBase)
var wdCount = 0
proc newWd(): string =
  inc wdCount
  result = tmpBase / ("w" & $wdCount)
  createDir(result)

proc mkEnv(extra: seq[(string, string)], drop: seq[string] = @[]): StringTableRef =
  result = newStringTable(modeCaseSensitive)
  for k, v in envPairs():
    if k notin drop and not k.startsWith("BCDD_"): result[k] = v
  result["BCDD_LANG"] = "it"
  for (k, v) in extra: result[k] = v

proc runX(exe: string, args: seq[string], cwd: string, env: StringTableRef, input: string = "", sigAfterMs: int = -1): Res =
  let p = startProcess(exe, workingDir = cwd, args = args, env = env, options = {})
  if input.len > 0:
    p.inputStream.write input
    p.inputStream.flush()
  p.inputStream.close()
  if sigAfterMs >= 0:
    sleep sigAfterMs
    discard kill(Pid(p.processID), SIGINT)
  result.output = p.outputStream.readAll()
  result.errout = p.errorStream.readAll()
  result.code = p.waitForExit()
  p.close()

# il server finto, avviato una volta
let srvDir = tmpBase / "srv"
createDir(srvDir)
let srvProc = startProcess(getAppFilename(), args = @["--server", srvDir], options = {poParentStreams})
block:
  var tries = 0
  while not fileExists(srvDir / "port") and tries < 100:
    sleep 50
    inc tries
if not fileExists(srvDir / "port"):
  echo "FAIL: il server finto non è partito"
  srvProc.terminate()
  quit(1)
sleep 50
let port = readFile(srvDir / "port").strip()
let addr0 = "http://127.0.0.1:" & port

var gEpoch = 0
proc scenario(steps: seq[(int, string, int)], modelsStatus: int = 200, modelsBody: string = "") =
  ## 182:1:1 Azzera le richieste registrate e fissa le risposte (stato, corpo, ritardo in ms) alle richieste successive.
  for f in walkFiles(srvDir / "req_*.json"): removeFile(f)
  var st = newJArray()
  for (s, b, d) in steps: st.add %*{"status": s, "body": b, "delay_ms": d}
  inc gEpoch
  writeFile(srvDir / "scenario.json", $(%*{"epoch": gEpoch, "steps": st, "models_status": modelsStatus, "models_body": modelsBody}))

proc nReqs(): int =
  var n = 0
  for f in walkFiles(srvDir / "req_*.json"): inc n
  n

proc req(i: int): JsonNode = parseJson(readFile(srvDir / ("req_" & $i & ".json")))

proc envelope(content: string, finish: string = "stop", reasoning: string = "", model: string = "Qwen4-Finto.gguf"): string =
  var msg = %*{"role": "assistant", "content": content}
  if reasoning.len > 0: msg["reasoning_content"] = %reasoning
  $(%*{"model": model, "choices": [{"finish_reason": finish, "message": msg}], "usage": {"completion_tokens": 1}})

proc conf(w: string, text: string, name: string = "llm.conf"): string =
  result = w / name
  writeFile(result, text)

proc goodConf(w: string, extra: string = ""): string =
  conf(w, "fornitore = locale\nindirizzo = " & addr0 & "\n" & extra)

proc refEnv(w: string, confPath: string, extra: seq[(string, string)] = @[], sec: int = 30): StringTableRef =
  mkEnv(@[("BCDD_CONF_LLM", confPath), ("BCDD_ATTESA_LLM", $sec), ("BCDD_ORA", luceOra), ("BCDD_REGISTRO", w / "chiamate.tsv")] & extra)

proc refine(w, confPath: string, args: seq[string], input: string = "", extra: seq[(string, string)] = @[], sec: int = 30, sig: int = -1): Res =
  runX(bcddProva, @["refine"] & args, w, refEnv(w, confPath, extra, sec), input, sig)

proc llm(args: seq[string], confPath: string, input: string = "", extra: seq[(string, string)] = @[]): Res =
  runX(bcddRel, @["llm"] & args, tmpBase, mkEnv(@[("BCDD_CONF_LLM", confPath)] & extra), input)

proc freePort(): int =
  ## una porta su cui nessuno ascolta
  let sk = newSocket()
  sk.bindAddr(Port(0), "127.0.0.1")
  result = int(sk.getLocalAddr()[1])
  sk.close()

let closed2 = freePort()

proc fingerprintOf(path: string): string = "sha256:" & $secureHash(Sha_256, readFile(path))

proc fileEq(a, b: string): bool =
  fileExists(a) and fileExists(b) and readFile(a) == readFile(b)

proc newLuce(): string =
  result = newWd()
  copyFile(rf / "Luce.csc", result / "Luce.csc")

proc registry(w: string): seq[seq[string]] =
  if not fileExists(w / "chiamate.tsv"): return @[]
  for l in readFile(w / "chiamate.tsv").strip().splitLines(): result.add l.split('\t')

proc listDir(d: string): seq[string] =
  for k, p in walkDir(d, relative = true): result.add p
  result.sort()

let buonaText = readFile(rf / "risposte" / "buona.json")
let secondaText = readFile(rf / "risposte" / "buona_seconda.json")

proc modelsBody(names: seq[string]): string =
  var d = newJArray()
  for n in names: d.add %*{"id": n}
  $(%*{"object": "list", "data": d})

# ---------------------------------------------------------------- AC-F1: senza configurazione, e il finto prevale

block:
  # BCDD_LLM (prova) prevale su tutto: anche con una configurazione non valida, l'uscita e il registro sono quelli di oggi
  let w = newLuce()
  let bad = conf(w, "fornitore = locale\n")
  scenario(@[(200, envelope(buonaText), 0)])
  let r = runX(bcddProva, @["refine", "--json", "Luce.csc"], w, mkEnv(@[("BCDD_LLM", finto), ("BCDD_CONF_LLM", bad), ("BCDD_ATTESA_LLM", "30"),
    ("BCDD_ORA", luceOra), ("BCDD_REGISTRO", w / "chiamate.tsv"), ("BCDD_FINTO_RISPOSTA", rf / "risposte" / "buona.json")]))
  rec("AC-F1", "BCDD_LLM prevale su una configurazione non valida", r.code == 0 and "\"fornitore\"" notin r.output and nReqs() == 0, r.output & r.errout)
  let reg = registry(w)
  rec("AC-F1", "registro come oggi: ULlmFinto.sh", reg.len == 2 and reg[1][1] == "ULlmFinto.sh", $reg)
  # nessun file: `bcdd llm --json` dice claude; il giro del tempo 1 non porta `fornitore`
  let w2 = newWd()
  let r2 = llm(@["--json"], w2 / "non_c_e_ma_non_nominato", "", @[("BCDD_CONF_LLM", ""), ("XDG_CONFIG_HOME", w2)])
  let j2 = if r2.code == 0: parseJson(r2.output) else: newJNull()
  rec("AC-F1", "nessun file: fornitore claude, esiste false, limite 120 ATTESA_MAX_LLM", r2.code == 0 and j2["fornitore"].getStr == "claude" and
    j2["esiste"].getBool == false and j2["limite_s"].getInt == 120 and j2["limite_fonte"].getStr == "ATTESA_MAX_LLM" and j2["accurato"].getBool == true,
    r2.output & r2.errout)

# ---------------------------------------------------------------- AC-F2: configurazioni non valide

block:
  let w = newLuce()
  scenario(@[(200, envelope(buonaText), 0)])
  proc bad(label, text, want: string) =
    let c = conf(w, text)
    let r = refine(w, c, @["--json", "Luce.csc"])
    rec("AC-F2", label & ": codice 2, messaggio, nessuna richiesta", r.code == 2 and r.errout.startsWith("bcdd: configurazione dell'LLM non valida (") and
      want in r.errout and r.output.len == 0 and nReqs() == 0 and not fileExists(w / "Luce.csc.giro"), $r.code & " [" & r.errout & "] reqs " & $nReqs())
  let a = "indirizzo = " & addr0 & "\n"
  bad("chiave sconosciuta", "fornitore = locale\n" & a & "colore = blu\n", "riga 3): chiave sconosciuta: colore")
  bad("chiave ripetuta", "fornitore = locale\n" & a & "modello = x\nmodello = y\n", "riga 4): chiave ripetuta: modello")
  bad("senza =", "fornitore = locale\n" & a & "modello x\n", "riga 3): manca il segno =")
  bad("https", "fornitore = locale\nindirizzo = https://10.0.0.10:8092\n", "riga 2): indirizzo con https non supportato in questa versione")
  bad("indirizzo con claude", "fornitore = claude\n" & a, "riga 2): indirizzo non ammesso con il fornitore claude")
  bad("locale senza indirizzo", "fornitore = locale\n", "): con il fornitore locale serve l'indirizzo")
  bad("senza fornitore", a, "manca la chiave fornitore")
  bad("fornitore sconosciuto", "fornitore = nuvola\n", "riga 1): fornitore deve essere claude oppure locale")
  bad("indirizzo con / finale", "fornitore = locale\nindirizzo = http://10.0.0.10:8092/\n", "riga 2): indirizzo non valido")
  bad("indirizzo con porta 0", "fornitore = locale\nindirizzo = http://10.0.0.10:0\n", "riga 2): indirizzo non valido")
  bad("attesa 0", "fornitore = locale\n" & a & "attesa = 0\n", "riga 3): attesa: serve un numero intero")
  bad("attesa 3601", "fornitore = locale\n" & a & "attesa = 3601\n", "riga 3): attesa: serve un numero intero")
  bad("attesa abc", "fornitore = locale\n" & a & "attesa = abc\n", "riga 3): attesa")
  bad("modello con spazio", "fornitore = locale\n" & a & "modello = due parole\n", "riga 3): modello: serve")
  bad("chiave che comincia con <", "fornitore = locale\n" & a & "chiave = <segreto>\n", "riga 3): chiave: serve")
  bad("<invariata> in un file", "fornitore = locale\n" & a & "chiave = <invariata>\n", "riga 3): chiave = <invariata> non è ammessa")
  # BCDD_CONF_LLM verso un file assente
  let r = refine(w, w / "assente.conf", @["--json", "Luce.csc"])
  rec("AC-F2", "BCDD_CONF_LLM verso un file assente: codice 2, nessuna richiesta", r.code == 2 and r.errout.startsWith("bcdd: BCDD_CONF_LLM nomina un file che non c'è: ") and nReqs() == 0, r.errout)
  # le righe vuote, i commenti, gli spazi e il CRLF sono tollerati
  let c = conf(w, "# commento\r\n\r\n  fornitore   =   locale \r\n" & "indirizzo=" & addr0 & "\r\n")
  scenario(@[(200, envelope(buonaText), 0)])
  let ok = refine(w, c, @["--json", "Luce.csc"])
  rec("AC-F2", "commenti, spazi e CRLF tollerati", ok.code == 0 and nReqs() == 1, ok.errout)

# ---------------------------------------------------------------- AC-F3, AC-F4, AC-F18: risposta buona, richiesta, registro

block:
  # il giro intero 1 -> 2 -> 3 con il finto e con il server: stesso risultato
  let wa = newLuce()
  let wb = newLuce()
  let cb = goodConf(wb, "modello = Qwen4-Prova\nchiave = segretissima\n")
  scenario(@[(200, envelope(buonaText), 0), (200, envelope(secondaText), 0)])
  proc viaFinto(args: seq[string], input: string = ""): Res =
    discard existsOrCreateDir(wa & "_aux")
    runX(bcddProva, @["refine", "--json"] & args, wa, mkEnv(@[("BCDD_LLM", finto), ("BCDD_ATTESA_LLM", "30"), ("BCDD_ORA", luceOra),
      ("BCDD_REGISTRO", wa / "chiamate.tsv"), ("BCDD_FINTO_CONTA", wa & "_aux" / "conta"),
      ("BCDD_FINTO_RISPOSTA", rf / "risposte" / "buona.json"), ("BCDD_FINTO_RISPOSTA_2", rf / "risposte" / "buona_seconda.json")]), input)
  proc viaServer(args: seq[string], input: string = ""): Res =
    refine(wb, cb, @["--json"] & args, input)
  const risp1 = """{"risposte": [{"n": 1, "testo": "fra tre minuti circa"}]}"""
  let a1 = viaFinto(@["Luce.csc"])
  let b1 = viaServer(@["Luce.csc"])
  let inj = "\"modello\": \"veloce\", \"chiamate\""
  rec("AC-F3", "tempo 1: stessa uscita, più \"fornitore\": \"locale\"", a1.code == 0 and b1.code == 0 and
    b1.output == a1.output.replace(inj, "\"modello\": \"veloce\", \"fornitore\": \"locale\", \"chiamate\""), a1.output & "|" & b1.output & b1.errout)
  rec("AC-F3", "il giro porta \"fornitore\": \"locale\"; quello del finto no",
    "\"fornitore\": \"locale\"" in readFile(wb / "Luce.csc.giro") and "fornitore" notin readFile(wa / "Luce.csc.giro"), "")
  let a2 = viaFinto(@["--answers", "Luce.csc"], risp1)
  let b2 = viaServer(@["--answers", "Luce.csc"], risp1)
  rec("AC-F3", "tempo 2: seconda chiamata, stessa uscita", a2.code == 0 and b2.code == 0 and nReqs() == 2 and
    b2.output == a2.output.replace(inj, "\"modello\": \"veloce\", \"fornitore\": \"locale\", \"chiamate\""), a2.output & "|" & b2.output & b2.errout)
  let a3 = viaFinto(@["--accept", "Luce.csc"], """{"accettate": ["p1"]}""")
  let b3 = viaServer(@["--accept", "Luce.csc"], """{"accettate": ["p1"]}""")
  rec("AC-F3", "tempo 3: stesso CSC e stesso dialogo, \"fornitore\": \"locale\" nell'uscita", a3.code == 0 and b3.code == 0 and
    fileEq(wa / "Luce.csc", wb / "Luce.csc") and fileEq(wa / "Luce.csc.dialogo", wb / "Luce.csc.dialogo") and
    fileEq(wb / "Luce.csc", rf / "T01_buona.dopo.csc") and "\"fornitore\": \"locale\"" in b3.output, b3.output & b3.errout)
  # AC-F4: le richieste ricevute
  let q1 = req(1)
  let body = parseJson(q1["body"].getStr)
  let schema5 = parseJson(readFile(root / "modelli" / "risposta_refine_5.schema.json"))
  rec("AC-F4", "POST /v1/chat/completions con Content-Type JSON", q1["method"].getStr.toLowerAscii.endsWith("post") and q1["path"].getStr == "/v1/chat/completions" and
    q1["headers"]["content-type"].getStr.startsWith("application/json"), $q1["headers"])
  rec("AC-F4", "un solo messaggio user uguale a T01_buona.richiesta", body["messages"].len == 1 and body["messages"][0]["role"].getStr == "user" and
    body["messages"][0]["content"].getStr == readFile(rf / "T01_buona.richiesta"), "")
  rec("AC-F4", "stream false, max_tokens 8192, model solo perché configurato", body["stream"].getBool == false and body["max_tokens"].getInt == 8192 and
    body["model"].getStr == "Qwen4-Prova", $body{"model"})
  rec("AC-F4", "response_format: schema di bcdd_refine_5, strict", body["response_format"]["type"].getStr == "json_schema" and
    body["response_format"]["json_schema"]["name"].getStr == "bcdd_refine_5" and body["response_format"]["json_schema"]["strict"].getBool and
    body["response_format"]["json_schema"]["schema"] == schema5, "")
  rec("AC-F4", "chat_template_kwargs: solo enable_thinking false (variante A)", body["chat_template_kwargs"] == %*{"enable_thinking": false}, $body["chat_template_kwargs"])
  rec("AC-F4", "nessun parametro di campionamento, nessun messaggio system", not body.hasKey("temperature") and not body.hasKey("top_p") and not body.hasKey("top_k"), "")
  rec("AC-F4", "Authorization: Bearer solo con la chiave", q1["headers"]["authorization"].getStr == "Bearer segretissima", $q1["headers"])
  let q2 = parseJson(req(2)["body"].getStr)
  rec("AC-F4", "seconda chiamata: un solo messaggio user uguale a T01_buona.richiesta2", q2["messages"].len == 1 and
    q2["messages"][0]["content"].getStr == readFile(rf / "T01_buona.richiesta2"), "")
  # senza modello e senza chiave: né `model` né Authorization
  let wc = newLuce()
  scenario(@[(200, envelope(buonaText), 0)])
  discard refine(wc, goodConf(wc), @["--json", "Luce.csc"])
  let qc = req(1)
  rec("AC-F4", "senza `modello` il campo model non si manda; senza `chiave` niente Authorization", not parseJson(qc["body"].getStr).hasKey("model") and
    not qc["headers"].hasKey("authorization"), $qc["headers"])
  # AC-F18: registro e segreto
  let reg = registry(wb)
  rec("AC-F18", "registro: locale:veloce:NOME della busta, esito risposta, byte_risposta = lunghezza di content", reg.len == 3 and reg[1][1] == "locale:veloce:Qwen4-Finto.gguf" and
    reg[2][1] == "locale:veloce:Qwen4-Finto.gguf" and reg[1][4] == "risposta" and reg[1][6] == $buonaText.len, $reg)
  var leak = false
  for f in [wb / "chiamate.tsv", wb / "Luce.csc", wb / "Luce.csc.dialogo"]:
    if "segretissima" in readFile(f): leak = true
  for r in [b1, b2, b3]:
    if "segretissima" in r.output or "segretissima" in r.errout: leak = true
  rec("AC-F18", "la chiave non compare in uscita, registro, file, dialogo", not leak, "")

# riga 3 del giro nel terminale
block:
  let w = newLuce()
  scenario(@[(200, envelope(buonaText), 0)])
  let c = goodConf(w, "attesa = 600\n")
  let r = runX(bcddProva, @["refine", "Luce.csc"], w, mkEnv(@[("BCDD_CONF_LLM", c), ("BCDD_ORA", luceOra), ("BCDD_REGISTRO", w / "chiamate.tsv")]), "x\nn\nn\nn\n")
  rec("AC-F3", "riga 3 nel terminale: locale (indirizzo), limite 600 s (da llm.conf)",
    ("chiedo all'LLM: locale (" & addr0 & "), limite 600 s (da llm.conf)\n") in r.output, r.output & r.errout)
  let r2 = runX(bcddProva, @["refine", "Luce.csc"], w, mkEnv(@[("BCDD_CONF_LLM", c), ("BCDD_ATTESA_LLM", "77"), ("BCDD_ORA", luceOra), ("BCDD_REGISTRO", w / "chiamate.tsv")]), "x\nn\nn\nn\n")
  rec("AC-F3", "BCDD_ATTESA_LLM prevale su `attesa`: da BCDD_ATTESA_LLM", ("limite 77 s (da BCDD_ATTESA_LLM)\n") in r2.output, r2.output)

# ---------------------------------------------------------------- AC-F5: entità

block:
  let w = newWd()
  for n in ["Scale.csc", "Pressione.csc", "Luce.csc"]: copyFile(fdb / n, w / n)
  scenario(@[(200, envelope(readFile(fdb / "risposte" / "vuota_entita.json")), 0)])
  let r = refine(w, goodConf(w), @["--json", "Scale.csc"])
  let b = if nReqs() == 1: parseJson(req(1)["body"].getStr) else: newJNull()
  rec("AC-F5", "entità: schema bcdd_refine_4 e richiesta di Scale.richiesta", r.code == 0 and nReqs() == 1 and
    b["response_format"]["json_schema"]["name"].getStr == "bcdd_refine_4" and
    b["response_format"]["json_schema"]["schema"] == parseJson(readFile(root / "modelli" / "risposta_refine_4.schema.json")) and
    b["messages"][0]["content"].getStr == readFile(fdb / "Scale.richiesta"), r.output & r.errout)

# ---------------------------------------------------------------- AC-F6..F11: errori e buste

block:
  proc failing(ac, label: string, steps: seq[(int, string, int)], wantCode: int, wantErr: seq[string], wantEsito: string, confExtra: string = ""): string =
    let w = newLuce()
    scenario(steps)
    let r = refine(w, goodConf(w, confExtra), @["--json", "Luce.csc"])
    var okErr = true
    for e in wantErr:
      if e notin r.errout: okErr = false
    let reg = registry(w)
    rec(ac, label & ": codice " & $wantCode & ", messaggio, esito " & wantEsito & ", file intatto",
      r.code == wantCode and okErr and reg.len == 2 and reg[1][4] == wantEsito and fileEq(w / "Luce.csc", rf / "Luce.csc") and
      not fileExists(w / "Luce.csc.giro") and r.output.len == 0, $r.code & " [" & r.errout & "] " & $reg)
    w
  discard failing("AC-F6", "stato 500", @[(500, $(%*{"error": {"message": "slot\nsaturo"}}), 0)], 4,
    @["bcdd refine: l'LLM ha risposto con l'errore HTTP 500: niente scritto, il file è com'era\n", "  messaggio dell'LLM: slot\n"], "http_500")
  discard failing("AC-F6", "stato 503 senza busta", @[(503, "<html>giù</html>", 0)], 4, @["errore HTTP 503: niente scritto"], "http_503")
  discard failing("AC-F8", "busta non JSON", @[(200, "non sono json", 0)], 4,
    @["bcdd refine: risposta del server non leggibile (la risposta non è JSON): niente scritto, il file è com'era\n"], "malformata")
  discard failing("AC-F8", "busta senza choices", @[(200, "{\"model\": \"x\"}", 0)], 4, @["risposta del server non leggibile (manca choices[0].message)"], "malformata")
  discard failing("AC-F8", "choices vuoto", @[(200, "{\"choices\": []}", 0)], 4, @["risposta del server non leggibile (manca choices[0].message)"], "malformata")
  # AC-F9: busta di P0.4 accorciata
  discard failing("AC-F9", "content vuoto, reasoning pieno, length", @[(200, envelope("", "length", "Let me think about it ..."), 0)], 4,
    @["bcdd refine: l'LLM non ha dato nessuna risposta: niente scritto, il file è com'era\n", "  messaggio dell'LLM: solo ragionamento, nessuna risposta\n"], "vuota")
  discard failing("AC-F9", "content null, reasoning pieno, stop", @[(200, $(%*{"choices": [{"finish_reason": "stop", "message": {"content": nil, "reasoning_content": "x"}}]}), 0)], 4,
    @["solo ragionamento, nessuna risposta (finish_reason stop)"], "vuota")
  discard failing("AC-F9", "content vuoto senza ragionamento: solo il messaggio di oggi", @[(200, envelope("   ", "stop"), 0)], 4,
    @["bcdd refine: l'LLM non ha dato nessuna risposta: niente scritto, il file è com'era\n"], "vuota")
  # AC-F10: length
  block:
    let w = newLuce()
    scenario(@[(200, envelope(buonaText, "length"), 0)])
    let r = refine(w, goodConf(w), @["--json", "Luce.csc"])
    rec("AC-F10", "length con content valido: si usa", r.code == 0 and registry(w)[1][4] == "risposta", r.errout)
  discard failing("AC-F10", "length con content tagliato", @[(200, envelope(buonaText[0 ..< 300], "length"), 0)], 4,
    @["risposta dell'LLM non leggibile (non è un oggetto JSON): niente scritto", "  messaggio dell'LLM: risposta interrotta dal limite di lunghezza"], "malformata")
  let p06 = "{\"formato\":\"bcdd-refine-5\",\"domande\":[],\"proposte\":[{\"tipo\":\"GUARANTEE\",\"id\":\"g4\",\"det\":\"\",\"testo\":\"x\",\"verifica\":\"JUDGEMENT\",\"verifica_testo\":\"y\"}],\"nuove_csc\":[],\"sostituzioni\":[],\"interfaccia\":[]}"
  discard failing("AC-F10", "il content di P0.6 (chiave det)", @[(200, envelope(p06, "length", "Let me ..."), 0)], 4,
    @["chiave sconosciuta: proposte[1].det", "risposta interrotta dal limite di lunghezza"], "malformata")
  # AC-F11
  let dup = buonaText.replace("\"domande\":", "\"domande\": [],\n  \"domande\":")
  discard failing("AC-F11", "chiave ripetuta in content", @[(200, envelope(dup), 0)], 4, @["chiave ripetuta: domande"], "malformata")
  discard failing("AC-F11", "<think> davanti a content", @[(200, envelope("<think>ragiono</think>\n" & buonaText), 0)], 4, @["non è un oggetto JSON"], "malformata")
  # AC-F7: porta chiusa
  block:
    let w = newLuce()
    let closed = closed2
    let c = conf(w, "fornitore = locale\nindirizzo = http://127.0.0.1:" & $closed & "\n")
    let r = refine(w, c, @["--json", "Luce.csc"])
    let reg = registry(w)
    rec("AC-F7", "porta chiusa: codice 4, non riesco a raggiungere, avvio_fallito", r.code == 4 and
      ("bcdd refine: non riesco a raggiungere l'LLM (locale http://127.0.0.1:" & $closed & "): ") in r.errout and
      reg.len == 2 and reg[1][4] == "avvio_fallito" and reg[1][1] == "locale:veloce:?" and fileEq(w / "Luce.csc", rf / "Luce.csc"), r.errout & $reg)
  # AC-F13: il server non risponde
  block:
    let w = newLuce()
    scenario(@[(200, envelope(buonaText), 20000)])
    let t = epochTime()
    let r = refine(w, goodConf(w), @["--json", "Luce.csc"], "", @[], 2)
    let el = epochTime() - t
    let reg = registry(w)
    rec("AC-F13", "server che non risponde: codice 4, tempo_scaduto entro limite + 1 s", r.code == 4 and el < 3.0 and el >= 1.9 and
      "bcdd refine: l'LLM non ha risposto entro 2 s: niente scritto, il file è com'era" in r.errout and reg.len == 2 and reg[1][4] == "tempo_scaduto",
      $r.code & " " & $el & " " & r.errout & $reg)

# ---------------------------------------------------------------- AC-F14: SIGINT

block:
  let w = newLuce()
  scenario(@[(200, envelope(buonaText), 20000)])
  let t = epochTime()
  let r = refine(w, goodConf(w), @["--json", "Luce.csc"], "", @[], 30, 700)
  let el = epochTime() - t
  let reg = registry(w)
  rec("AC-F14", "SIGINT in attesa (tempo 1): codice 130 entro 1 s dal segnale, interrotta, niente scritto", r.code == 130 and el < 1.7 and
    reg.len == 2 and reg[1][4] == "interrotta" and not fileExists(w / "Luce.csc.giro") and fileEq(w / "Luce.csc", rf / "Luce.csc"), $r.code & " " & $el & " " & r.errout & $reg)
  # durante il tempo 2: il giro resta intatto
  let w2 = newLuce()
  let c2 = goodConf(w2)
  scenario(@[(200, envelope(buonaText), 0), (200, envelope(secondaText), 20000)])
  discard refine(w2, c2, @["--json", "Luce.csc"])
  let giro0 = readFile(w2 / "Luce.csc.giro")
  let t2 = epochTime()
  let r2 = refine(w2, c2, @["--json", "--answers", "Luce.csc"], """{"risposte": [{"n": 1, "testo": "fra tre minuti circa"}]}""", @[], 30, 700)
  let el2 = epochTime() - t2
  rec("AC-F14", "SIGINT nel tempo 2: codice 130, giro intatto", r2.code == 130 and el2 < 1.7 and readFile(w2 / "Luce.csc.giro") == giro0 and
    registry(w2)[^1][4] == "interrotta", $r2.code & " " & $el2 & r2.errout)

# ---------------------------------------------------------------- AC-F15: il fornitore del giro

block:
  let w = newLuce()
  let c = goodConf(w)
  scenario(@[(200, envelope(buonaText), 0), (200, envelope(secondaText), 0)])
  let r0 = refine(w, c, @["--json", "Luce.csc"])
  rec("AC-F15", "tempo 1 locale: giro aperto", r0.code == 0 and fileExists(w / "Luce.csc.giro"), r0.output & r0.errout)
  let giro0 = if fileExists(w / "Luce.csc.giro"): readFile(w / "Luce.csc.giro") else: ""
  let cl = conf(w, "fornitore = claude\n")
  scenario(@[(200, envelope(secondaText), 0)])
  let r = refine(w, cl, @["--json", "--answers", "Luce.csc"], """{"risposte": [{"n": 1, "testo": "fra tre minuti circa"}]}""")
  rec("AC-F15", "giro locale, configurazione cambiata a claude: codice 2, nessuna chiamata, giro intatto", r.code == 2 and nReqs() == 0 and
    r.errout == "bcdd refine: il giro di Luce.csc è stato aperto con l'LLM locale, ma la configurazione di adesso non lo prevede: nessuna chiamata, il giro resta com'era\n" and
    readFile(w / "Luce.csc.giro") == giro0, r.errout)
  let nc = w / "nessuna.conf"
  let r2 = runX(bcddProva, @["refine", "--json", "--answers", "Luce.csc"], w, mkEnv(@[("BCDD_CONF_LLM", ""), ("XDG_CONFIG_HOME", w / "vuota"), ("BCDD_ATTESA_LLM", "30"),
    ("BCDD_ORA", luceOra), ("BCDD_REGISTRO", w / "chiamate.tsv")]), """{"risposte": [{"n": 1, "testo": "fra tre minuti circa"}]}""")
  rec("AC-F15", "senza alcuna configurazione: lo stesso codice 2", r2.code == 2 and nReqs() == 0 and readFile(w / "Luce.csc.giro") == giro0, r2.errout)
  discard nc
  # --show e tempo 3 non chiamano: valgono col fornitore del giro; un giro senza la chiave vale claude
  scenario(@[(200, envelope(secondaText), 0)])
  let sh = refine(w, cl, @["--json", "Luce.csc", "--show"])
  rec("AC-F15", "--show con configurazione claude: nessuna chiamata, \"fornitore\": \"locale\" dal giro", sh.code == 0 and nReqs() == 0 and "\"fornitore\": \"locale\"" in sh.output, sh.output & sh.errout)
  writeFile(w / "Luce.csc.giro", giro0.replace(", \"fornitore\": \"locale\"", ""))
  let sh2 = refine(w, cl, @["--json", "Luce.csc", "--show"])
  rec("AC-F15", "giro senza la chiave `fornitore` vale claude", sh2.code == 0 and "fornitore" notin sh2.output, sh2.output & sh2.errout)
  writeFile(w / "Luce.csc.giro", giro0.replace("\"fornitore\": \"locale\"", "\"fornitore\": \"nuvola\""))
  let sh3 = refine(w, cl, @["--json", "Luce.csc", "--show"])
  rec("AC-F15", "giro con un fornitore sconosciuto: non è un giro valido, codice 2", sh3.code == 2, sh3.output & sh3.errout)

# ---------------------------------------------------------------- AC-F28: accurato con locale

block:
  let w = newLuce()
  scenario(@[(200, envelope(buonaText), 0)])
  let c = goodConf(w)
  let r = refine(w, c, @["--json", "Luce.csc", "--modello", "accurato"])
  rec("AC-F28", "refine --modello accurato con locale: codice 2, nessuna richiesta, file e giro intatti", r.code == 2 and nReqs() == 0 and r.output.len == 0 and
    r.errout == "bcdd refine: con l'LLM locale il modello accurato non è disponibile: usa veloce\n" and not fileExists(w / "Luce.csc.giro"), r.errout)
  let r2 = runX(bcddProva, @["refine", "Luce.csc", "--modello", "accurato"], w, mkEnv(@[("BCDD_CONF_LLM", c)]), "")
  rec("AC-F28", "stessa regola nel terminale", r2.code == 2 and nReqs() == 0, r2.errout)
  let j = llm(@["--json"], c)
  rec("AC-F28", "bcdd llm --json: \"accurato\": false", j.code == 0 and parseJson(j.output)["accurato"].getBool == false, j.output)

# ---------------------------------------------------------------- AC-F16, AC-F21: bcdd llm

block:
  let w = newWd()
  let c = goodConf(w, "modello = Qwen4-Prova\nchiave = segretissima\nattesa = 600\n# un commento\n")
  let r = llm(@["--json"], c)
  let j = if r.code == 0: parseJson(r.output) else: newJNull()
  rec("AC-F16", "con file locale: campi di sezione 2.4", r.code == 0 and j["versione"].getInt == 1 and j["valido"].getBool and j["fornitore"].getStr == "locale" and
    j["indirizzo"].getStr == addr0 and j["modello"].getStr == "Qwen4-Prova" and j["limite_s"].getInt == 600 and j["limite_fonte"].getStr == "llm.conf" and
    j["file"].getStr == c and j["esiste"].getBool and j["impronta"].getStr.startsWith("sha256:"), r.output & r.errout)
  rec("AC-F21", "nessun byte della chiave in uscita, \"chiave\": true, commenti true", "segretissima" notin r.output and "segretissima" notin r.errout and
    j["chiave"].getBool and j["commenti"].getBool, r.output)
  let rb = llm(@["--json"], c, "", @[("BCDD_ATTESA_LLM", "42")])
  rec("AC-F16", "BCDD_ATTESA_LLM prevale: 42, da BCDD_ATTESA_LLM", parseJson(rb.output)["limite_s"].getInt == 42 and parseJson(rb.output)["limite_fonte"].getStr == "BCDD_ATTESA_LLM", rb.output)
  let rt = llm(@[], c)
  rec("AC-F16", "forma di testo: nessuna chiave in chiaro", rt.code == 0 and "segretissima" notin rt.output and "chiave: sì" in rt.output and ("indirizzo: " & addr0) in rt.output, rt.output)
  # file non valido: codice 2 con gli errori
  let cbad = conf(w, "fornitore = locale\nmodello = x\nmodello = y\n", "cattivo.conf")
  let rbad = llm(@["--json"], cbad)
  let jbad = if rbad.output.len > 0: parseJson(rbad.output) else: newJNull()
  rec("AC-F16", "file non valido: codice 2, valido false, errori con riga, chiave, ragione, messaggio", rbad.code == 2 and not jbad["valido"].getBool and
    jbad["errori"].len == 2 and jbad["errori"][0]["riga"].getInt == 3 and jbad["errori"][0]["chiave"].getStr == "modello" and
    jbad["errori"][0]["chiave_ragione"].getStr == "ripetuta" and jbad["errori"][0]["messaggio"].getStr == "chiave ripetuta: modello" and
    jbad["errori"][1]["riga"].kind == JNull and jbad["errori"][1]["chiave"].getStr == "indirizzo", rbad.output & rbad.errout)
  let rbad2 = llm(@[], cbad)
  rec("AC-F16", "file non valido, forma di testo: codice 2 e primo errore", rbad2.code == 2 and rbad2.errout.startsWith("bcdd: configurazione dell'LLM non valida ("), rbad2.errout)
  # --prova
  scenario(@[(200, "", 0)], 200, modelsBody(@["Qwen4-Prova", "altro"]))
  let rp = llm(@["--json", "--prova"], c)
  let jp = if rp.output.len > 0: parseJson(rp.output) else: newJNull()
  rec("AC-F16", "--prova contro il server finto: codice 0, modelli, una sola GET /v1/models", rp.code == 0 and jp["prova"]["raggiunto"].getBool and
    jp["prova"]["modelli"].len == 2 and jp["prova"]["modelli"][0].getStr == "Qwen4-Prova" and nReqs() == 1 and req(1)["method"].getStr.toLowerAscii.endsWith("get") and
    req(1)["path"].getStr == "/v1/models" and req(1)["headers"]["authorization"].getStr == "Bearer segretissima" and "segretissima" notin rp.output, rp.output & rp.errout)
  scenario(@[(200, "", 0)], 500, "{}")
  let rp2 = llm(@["--json", "--prova"], c)
  rec("AC-F16", "--prova con la GET che dà 500: codice 4, raggiunto false", rp2.code == 4 and not parseJson(rp2.output)["prova"]["raggiunto"].getBool, rp2.output)
  let rpc = llm(@["--prova"], c)
  rec("AC-F16", "--prova in forma di testo: codice 4 e il motivo", rpc.code == 4 and "prova: non raggiunto: HTTP 500" in rpc.output, rpc.output)
  let w5 = newWd()
  let rp3 = llm(@["--json", "--prova"], conf(w5, "fornitore = locale\nindirizzo = http://127.0.0.1:" & $closed2 & "\n"))
  rec("AC-F16", "--prova con la porta chiusa: codice 4", rp3.code == 4 and not parseJson(rp3.output)["prova"]["raggiunto"].getBool and parseJson(rp3.output)["prova"]["errore"].getStr.len > 0, rp3.output)
  let rcl = llm(@["--json", "--prova"], conf(w5, "fornitore = claude\n"))
  rec("AC-F16", "--prova con claude: dice dove ha cercato claude, codice 0 o 4", rcl.code in [0, 4] and parseJson(rcl.output)["prova"].hasKey("claude"), rcl.output)
  rec("AC-F16", "uso: forme non ammesse danno codice 2", llm(@["--check"], c).code == 2 and llm(@["--write", "--json"], c).code == 2 and
    llm(@["--json", "--json"], c).code == 2 and llm(@["--expect", "nuovo"], c).code == 2 and llm(@["--ciao"], c).code == 2, "")

# ---------------------------------------------------------------- AC-F22: --check

block:
  let w = newWd()
  let absent = w / "assente.conf"
  proc check(text: string, extra: seq[string] = @[]): Res =
    llm(@["--check", "--json"] & extra, absent, text)
  let good = "fornitore = locale\nindirizzo = " & addr0 & "\nchiave = k\n"
  let r = check(good)
  let j = parseJson(r.output)
  rec("AC-F22", "testo valido: codice 0, valido true; il file (assente) non è letto", r.code == 0 and j["valido"].getBool and j["fornitore"].getStr == "locale" and not fileExists(absent), r.output & r.errout)
  let cases = [("chiave sconosciuta", "fornitore = locale\nindirizzo = " & addr0 & "\ncolore = blu\n", 3, "", "sconosciuta"),
    ("chiave ripetuta", "fornitore = claude\nfornitore = locale\n", 2, "fornitore", "ripetuta"),
    ("https", "fornitore = locale\nindirizzo = https://h:1\n", 2, "indirizzo", "https_non_supportato"),
    ("indirizzo con claude", "fornitore = claude\nindirizzo = http://h:1\n", 2, "indirizzo", "vietata_con_claude"),
    ("attesa fuori intervallo", "fornitore = claude\nattesa = 9999\n", 2, "attesa", "valore_non_valido"),
    ("senza =", "fornitore = claude\nfoo\n", 2, "", "senza_uguale"),
    ("manca fornitore", "modello = x\n", 0, "fornitore", "mancante")]
  for (label, text, riga, chiave, ragione) in cases:
    let rr = check(text)
    let jj = if rr.output.len > 0: parseJson(rr.output) else: newJNull()
    var ok = rr.code == 2 and jj{"valido"}.getBool(true) == false and jj["errori"].len >= 1
    if ok:
      let e = jj["errori"][0]
      ok = (if riga > 0: e["riga"].getInt == riga else: e["riga"].kind == JNull) and (if chiave.len > 0: e["chiave"].getStr == chiave else: e["chiave"].kind == JNull) and
        (if ragione.len > 0: e["chiave_ragione"].getStr == ragione else: true) and e["messaggio"].getStr.len > 0 and e.hasKey("chiave_ragione")
    rec("AC-F22", label & ": codice 2 con riga, chiave, chiave_ragione, messaggio", ok, rr.output & rr.errout)
  rec("AC-F22", "testo non UTF-8: codice 2", check("fornitore = claude\n\xFF\xFE\n").code == 2, "")
  rec("AC-F22", "<invariata> è valida in --check", check("fornitore = locale\nindirizzo = " & addr0 & "\nchiave = <invariata>\n").code == 0, "")
  # con un file reale: né scritto né toccato (impronta e data invariate)
  let real = goodConf(w, "chiave = quellavera\n")
  let before = (readFile(real), getLastModificationTime(real))
  sleep 20
  let rr = llm(@["--check", "--json"], real, "fornitore = claude\n")
  rec("AC-F22", "il file reale resta com'era (contenuto e data), nessun temporaneo accanto", rr.code == 0 and readFile(real) == before[0] and
    getLastModificationTime(real) == before[1] and listDir(w) == @["llm.conf"], $listDir(w))
  # --check --prova: contro il server finto, con la chiave del testo o con quella del file (<invariata>)
  scenario(@[(200, "", 0)], 200, modelsBody(@["Qwen4-Prova"]))
  let rc1 = llm(@["--check", "--prova", "--json"], real, "fornitore = locale\nindirizzo = " & addr0 & "\nchiave = daltesto\n")
  rec("AC-F22", "--check --prova: valido e raggiunto, chiave del testo", rc1.code == 0 and parseJson(rc1.output)["prova"]["raggiunto"].getBool and req(1)["headers"]["authorization"].getStr == "Bearer daltesto" and
    "daltesto" notin rc1.output, rc1.output & rc1.errout)
  scenario(@[(200, "", 0)], 200, modelsBody(@["Qwen4-Prova"]))
  let rc2 = llm(@["--check", "--prova", "--json"], real, "fornitore = locale\nindirizzo = " & addr0 & "\nchiave = <invariata>\n")
  rec("AC-F22", "--check --prova con <invariata>: usa la chiave del file", rc2.code == 0 and req(1)["headers"]["authorization"].getStr == "Bearer quellavera" and "quellavera" notin rc2.output, rc2.output & rc2.errout)
  scenario(@[(200, "", 0)], 200, modelsBody(@["Qwen4-Prova"]))
  let rc3 = llm(@["--check", "--prova", "--json"], real, "fornitore = locale\nindirizzo = http://127.0.0.1:" & $closed2 & "\n")
  rec("AC-F22", "--check --prova valido ma non raggiunto: codice 4", rc3.code == 4 and parseJson(rc3.output)["valido"].getBool, rc3.output)

# ---------------------------------------------------------------- AC-F23..F27: --write

block:
  let w = newWd()
  let path = w / "nuova" / "cartella" / "llm.conf"
  let text = "# scritto a mano\nattesa = 90\n  indirizzo = " & addr0 & "  \nfornitore = locale\nmodello = Qwen4-Prova\nchiave = unachiave\n"
  let r = llm(@["--write", "--expect", "nuovo", "--json"], path, text)
  let want = "# bcdd llm.conf, scritto da bcdd\nfornitore = locale\nindirizzo = " & addr0 & "\nmodello = Qwen4-Prova\nchiave = unachiave\nattesa = 90\n"
  rec("AC-F23", "--expect nuovo senza cartella: cartelle e file creati, contenuto canonico byte per byte", r.code == 0 and fileExists(path) and readFile(path) == want, r.output & r.errout & (if fileExists(path): readFile(path) else: ""))
  when not defined(windows):
    rec("AC-F23", "permessi 0600", getFilePermissions(path) == {fpUserRead, fpUserWrite}, $getFilePermissions(path))
  rec("AC-F23", "nessun temporaneo accanto al file", listDir(parentDir(path)) == @["llm.conf"], $listDir(parentDir(path)))
  let jw = parseJson(r.output)
  rec("AC-F23", "uscita JSON: scritto true e impronta del nuovo contenuto", jw["scritto"].getBool and jw["file"].getStr == path and jw["impronta"].getStr.startsWith("sha256:"), r.output)
  let rShow = llm(@["--json"], path)
  rec("AC-F23", "bcdd llm --json rilegge ciò che è stato scritto, impronta uguale; commenti false (la prima riga canonica)", rShow.code == 0 and parseJson(rShow.output)["impronta"].getStr == jw["impronta"].getStr and
    parseJson(rShow.output)["commenti"].getBool == false and parseJson(rShow.output)["limite_s"].getInt == 90, rShow.output)
  # AC-F25: modifica da fuori, poi --write con l'impronta di prima
  let imp1 = parseJson(rShow.output)["impronta"].getStr
  let rExp = llm(@["--write", "--expect", "nuovo"], path, "fornitore = claude\n")
  rec("AC-F25", "--expect nuovo con un file che c'è: codice 1, file intatto", rExp.code == 1 and readFile(path) == want and "è cambiato: niente scritto" in rExp.errout, rExp.errout)
  writeFile(path, want & "# aggiunta da fuori\n")
  let outside = readFile(path)
  let rCh = llm(@["--write", "--expect", imp1, "--json"], path, "fornitore = claude\n")
  rec("AC-F25", "--write --expect IMPRONTA dopo una modifica da fuori: codice 1, motivo cambiato, file intatto", rCh.code == 1 and parseJson(rCh.output)["motivo"].getStr == "cambiato" and
    parseJson(rCh.output)["scritto"].getBool == false and readFile(path) == outside, rCh.output & rCh.errout)
  rec("AC-F25", "nessun temporaneo rimasto", listDir(parentDir(path)) == @["llm.conf"], $listDir(parentDir(path)))
  # AC-F24: <invariata>, casella «Togli», chiave nuova
  let rShow2 = llm(@["--json"], path)
  let imp2 = parseJson(rShow2.output)["impronta"].getStr
  rec("AC-F21", "commenti true se ci sono righe # oltre la prima canonica", parseJson(rShow2.output)["commenti"].getBool == true, rShow2.output)
  let base = "fornitore = locale\nindirizzo = " & addr0 & "\n"
  let r1 = llm(@["--write", "--expect", imp2], path, base & "chiave = <invariata>\n")
  rec("AC-F24", "<invariata>: il file ha la chiave di prima, mai <invariata>", r1.code == 0 and readFile(path) == "# bcdd llm.conf, scritto da bcdd\nfornitore = locale\nindirizzo = " & addr0 & "\nchiave = unachiave\n" and
    "<invariata>" notin readFile(path), r1.errout & readFile(path))
  let imp3 = fingerprintOf(path)
  let r2 = llm(@["--write", "--expect", imp3], path, base)
  rec("AC-F24", "senza riga chiave («Togli»): il file senza chiave", r2.code == 0 and "chiave" notin readFile(path), readFile(path))
  let r3 = llm(@["--write", "--expect", fingerprintOf(path)], path, base & "chiave = nuovissima\n")
  rec("AC-F24", "chiave nuova: nel file la nuova", r3.code == 0 and "chiave = nuovissima\n" in readFile(path) and "unachiave" notin readFile(path), readFile(path))
  let r4 = llm(@["--write", "--expect", fingerprintOf(path)], path, "fornitore = claude\nchiave = <invariata>\n")
  rec("AC-F24", "<invariata> con una chiave già presente su un altro fornitore: tenuta", r4.code == 0 and "chiave = nuovissima\n" in readFile(path), readFile(path))
  # AC-F26: testo non valido: codice 2, file intatto
  let keep = readFile(path)
  let keepM = getLastModificationTime(path)
  for t in ["fornitore = locale\n", "fornitore = locale\nindirizzo = https://x\n", "uno due\n"]:
    let rb = llm(@["--write", "--expect", fingerprintOf(path), "--json"], path, t)
    rec("AC-F26", "testo non valido (" & t.splitLines()[0] & "...): codice 2, file intatto, nessun temporaneo", rb.code == 2 and not parseJson(rb.output)["valido"].getBool and
      readFile(path) == keep and getLastModificationTime(path) == keepM and listDir(parentDir(path)) == @["llm.conf"], rb.output & rb.errout)
  let rbt = llm(@["--write", "--expect", fingerprintOf(path)], path, "fornitore = locale\n")
  rec("AC-F26", "in forma di testo: codice 2 e messaggio con stdin", rbt.code == 2 and rbt.errout.startsWith("bcdd: configurazione dell'LLM non valida (stdin): "), rbt.errout)
  # AC-F27: il refine successivo usa il fornitore nuovo senza altro passo
  let wl = newLuce()
  let pc = w / "ciclo" / "llm.conf"
  let rd1 = refine(wl, pc, @["Luce.csc"], "", @[], 30)       # il file non c'è: BCDD_CONF_LLM lo nomina, errore d'uso
  rec("AC-F27", "BCDD_CONF_LLM verso un file che non c'è ancora: codice 2", rd1.code == 2, rd1.errout)
  let rw = llm(@["--write", "--expect", "nuovo"], pc, "fornitore = locale\nindirizzo = " & addr0 & "\nattesa = 77\n")
  scenario(@[(200, envelope(buonaText), 0)])
  let rn = runX(bcddProva, @["refine", "Luce.csc"], wl, mkEnv(@[("BCDD_CONF_LLM", pc), ("BCDD_ORA", luceOra), ("BCDD_REGISTRO", wl / "chiamate.tsv")]), "x\nn\nn\nn\n")
  rec("AC-F27", "dopo --write: riga 3 con locale e 77 s da llm.conf; registro con locale:veloce", rw.code == 0 and
    ("chiedo all'LLM: locale (" & addr0 & "), limite 77 s (da llm.conf)\n") in rn.output and registry(wl).len == 3 and registry(wl)[2][1].startsWith("locale:veloce:"), rn.output & rn.errout)
  let rw2 = llm(@["--write", "--expect", fingerprintOf(pc)], pc, "fornitore = claude\nattesa = 55\n")
  let rj = llm(@["--json"], pc)
  rec("AC-F27", "una seconda scrittura vale subito: bcdd llm --json dice claude, 55 s", rw2.code == 0 and parseJson(rj.output)["fornitore"].getStr == "claude" and parseJson(rj.output)["limite_s"].getInt == 55, rj.output)

# ---------------------------------------------------------------- AC-F12: gli schemi contro le risposte di prova

proc matchPat(pat, s: string): bool =
  case pat
  # 183:2:1 dalla 0.4 il ramo `^[^\n]*$` non c'è più: un pattern non previsto su un testo libero fa fallire la prova
  of "^[A-Za-z0-9_]+(-[A-Za-z0-9_]+)*$":
    for part in s.split('-'):
      if part.len == 0 or not part.allCharsInSet({'A' .. 'Z', 'a' .. 'z', '0' .. '9', '_'}): return false
    true
  of "^[A-Za-z][A-Za-z0-9_]*$": s.len > 0 and s[0] in {'A' .. 'Z', 'a' .. 'z'} and s.allCharsInSet({'A' .. 'Z', 'a' .. 'z', '0' .. '9', '_'})
  else: raise newException(ValueError, "pattern non previsto: " & pat)

proc runeCount(s: string): int =
  for c in s:
    if (ord(c) and 0xC0) != 0x80: inc result

proc validate(schema, v: JsonNode, path: string): string =
  ## 183:1:1 Il sottoinsieme di JSON Schema che usano i due schemi: type, const, enum, required, properties, additionalProperties false,
  ## items, minItems, maxItems, uniqueItems, minLength, maxLength, pattern. "" se v lo rispetta, altrimenti il primo motivo.
  if schema.hasKey("const") and v != schema["const"]: return path & ": const"
  if schema.hasKey("enum"):
    var found = false
    for e in schema["enum"]:
      if e == v: found = true
    if not found: return path & ": enum"
  if schema.hasKey("type"):
    let t = schema["type"].getStr
    let ok = case t
      of "object": v.kind == JObject
      of "array": v.kind == JArray
      of "string": v.kind == JString
      else: false
    if not ok: return path & ": type " & t
  if v.kind == JObject:
    if schema.hasKey("required"):
      for k in schema["required"]:
        if not v.hasKey(k.getStr): return path & ": required " & k.getStr
    if schema{"additionalProperties"} != nil and schema["additionalProperties"].kind == JBool and not schema["additionalProperties"].getBool:
      for k, _ in v:
        if not schema["properties"].hasKey(k): return path & ": additionalProperties " & k
    if schema.hasKey("properties"):
      for k, sub in schema["properties"]:
        if v.hasKey(k):
          let m = validate(sub, v[k], path & "." & k)
          if m.len > 0: return m
  if v.kind == JArray:
    if schema.hasKey("minItems") and v.len < schema["minItems"].getInt: return path & ": minItems"
    if schema.hasKey("maxItems") and v.len > schema["maxItems"].getInt: return path & ": maxItems"
    if schema{"uniqueItems"}.getBool(false):
      var seen: seq[JsonNode]
      for e in v:
        if e in seen: return path & ": uniqueItems"
        seen.add e
    if schema.hasKey("items"):
      for i in 0 ..< v.len:
        let m = validate(schema["items"], v[i], path & "[" & $(i + 1) & "]")
        if m.len > 0: return m
  if v.kind == JString:
    if schema.hasKey("minLength") and runeCount(v.str) < schema["minLength"].getInt: return path & ": minLength"
    if schema.hasKey("maxLength") and runeCount(v.str) > schema["maxLength"].getInt: return path & ": maxLength"
    if schema.hasKey("pattern") and not matchPat(schema["pattern"].getStr, v.str): return path & ": pattern"
  ""

block:
  let s5 = parseJson(readFile(root / "modelli" / "risposta_refine_5.schema.json"))
  let s4 = parseJson(readFile(root / "modelli" / "risposta_refine_4.schema.json"))
  rec("AC-F12", "gli schemi stanno su una riga e sono JSON", readFile(root / "modelli" / "risposta_refine_5.schema.json").strip().count('\n') == 0 and
    readFile(root / "modelli" / "risposta_refine_4.schema.json").strip().count('\n') == 0, "")
  # le risposte che il controllo di bcdd rifiuta, dalla tabella dei motivi; fra queste, quelle che JSON Schema non sa dire
  var malformed: HashSet[string]
  for l in readFile(rf / "risposte" / "MOTIVI_ATTESI.md").splitLines():
    if l.startsWith("| `"):
      malformed.incl l.split('`')[1]
  # fuori dalla portata dello schema (restano solo al controllo di bcdd): chiavi ripetute, caratteri di controllo, nomi ripetuti,
  # testi vuoti dopo il taglio degli spazi, scelte ripetute dopo il taglio
  const beyond = ["chiave_doppia.json", "controllo.json", "bidi.json", "csc_ripetuta.json", "ifc_controllo.json", "sost_controllo.json",
    "csc_motivo_vuoto.json", "ifc_motivo_vuoto.json", "scelta_vuota.json", "scelte_ripetute.json",
    "scelta_a_capo.json", "csc_motivo_a_capo.json", "ifc_motivo_a_capo.json"]       # a capo: resta al controllo di `bcdd` (0.4, AC-F31)
  # il lettore le accetta, lo schema è più stretto (ammesso, sezione 5): chiavi-lista assenti (tolleranza della beta.4) e voci che i
  # filtri scartano (tipo, id, riga fuori forma): con lo schema attivo il modello non le produce
  const tolerated = ["chiave_mancante.json", "senza_nuove_csc.json", "senza_sostituzioni.json", "chiavi_rare.json", "interfaccia_scartate.json",
    "scartate.json", "sostituzioni.json", "ragioni_entita.json"]
  var nGood, nBad, nBeyond = 0
  for (dir, schema) in [(rf / "risposte", s5), (fdb / "risposte", s4)]:
    for f in walkFiles(dir / "*.json"):
      let name = extractFilename(f)
      var node: JsonNode
      try: node = parseJson(readFile(f))
      except CatchableError: continue
      if name.endsWith("_a_capo_entita.json"):       # malformate per bcdd (AC-F30), fuori dalla portata dello schema: non sono buone
        continue
      let m = validate(schema, node, "$")
      let isBad = name in malformed and dir == rf / "risposte"
      if not isBad:
        if name in tolerated: continue
        inc nGood
        rec("AC-F12", "buona " & name & " passa lo schema", m.len == 0, m)
      elif name in beyond:
        inc nBeyond          # fuori dalla portata dello schema: resta al controllo di bcdd
      else:
        inc nBad
        rec("AC-F12", "malformata " & name & " non passa lo schema", m.len > 0, "accettata")
  rec("AC-F12", "almeno 8 risposte buone e 30 malformate esaminate", nGood >= 8 and nBad >= 30, $nGood & " " & $nBad & " " & $nBeyond)

# ---------------------------------------------------------------- AC-F29..F31 (0.4): i pattern solo sugli id e sui nomi

block:
  # 184:1:1 visita ogni sotto-schema: i soli `pattern` sono id di proposte, id di sostituzioni, nome di nuove_csc; mai con una lunghezza
  var found: seq[string]
  var mixed: seq[string]
  proc visit(n: JsonNode, path: string) =
    if n.kind == JObject:
      if n.hasKey("pattern"):
        found.add path & "=" & n["pattern"].getStr
        if n.hasKey("minLength") or n.hasKey("maxLength"): mixed.add path
      for k, v in n: visit(v, path & "/" & k)
    elif n.kind == JArray:
      for i in 0 ..< n.len: visit(n[i], path & "/" & $i)
  const idPat = "^[A-Za-z0-9_]+(-[A-Za-z0-9_]+)*$"
  const namePat = "^[A-Za-z][A-Za-z0-9_]*$"
  for (file, fmt, want) in [("risposta_refine_5.schema.json", "bcdd-refine-5",
      @["/properties/proposte/items/properties/id=" & idPat, "/properties/sostituzioni/items/properties/id=" & idPat,
        "/properties/nuove_csc/items/properties/nome=" & namePat]),
      ("risposta_refine_4.schema.json", "bcdd-refine-4",
      @["/properties/proposte/items/properties/id=" & idPat, "/properties/sostituzioni/items/properties/id=" & idPat,
        "/properties/nuove_csc/items/properties/nome=" & namePat])]:
    found = @[]
    mixed = @[]
    let raw = readFile(root / "modelli" / file)
    let sc = parseJson(raw)
    visit(sc, "")
    found.sort()
    var w2 = want
    w2.sort()
    rec("AC-F29", file & ": tre pattern, solo su id, id e nome", found == w2, $found)
    rec("AC-F29", file & ": nessun pattern insieme a minLength o maxLength", mixed.len == 0, $mixed)
    rec("AC-F29", file & ": nessun pattern contiene virgolette o barra rovesciata nella classe", block:
      var okc = true
      for f in found:
        if "\"" in f or "\\" in f: okc = false
      okc, $found)
    rec("AC-F29", file & ": formato " & fmt & " invariato, una riga", sc["properties"]["formato"]["const"].getStr == fmt and raw.strip().count('\n') == 0, "")
    # i testi liberi (e le scelte) restano stringhe senza pattern, con i limiti della 0.3
    proc free(path: seq[string]): JsonNode =
      result = sc
      for k in path: result = (if k.len > 0 and k[0] in {'0' .. '9'}: result[parseInt(k)] else: result[k])
    rec("AC-F29", file & ": scelte[] minLength 1 senza pattern", block:
      let it = sc["properties"]["domande"]["items"]["properties"]["scelte"]["items"]
      it.hasKey("minLength") and it["minLength"].getInt == 1 and not it.hasKey("pattern"), "")
    rec("AC-F29", file & ": nuove_csc[].motivo minLength 1, maxLength 300, senza pattern", block:
      let it = sc["properties"]["nuove_csc"]["items"]["properties"]["motivo"]
      it["minLength"].getInt == 1 and it["maxLength"].getInt == 300 and not it.hasKey("pattern"), "")
  block:
    let s5 = parseJson(readFile(root / "modelli" / "risposta_refine_5.schema.json"))
    let it = s5["properties"]["interfaccia"]["items"]["properties"]
    rec("AC-F29", "schema 5: interfaccia[].riga e .motivo senza pattern, con i limiti della 0.3", not it["riga"].hasKey("pattern") and not it["motivo"].hasKey("pattern") and
      it["riga"]["minLength"].getInt == 1 and it["motivo"]["maxLength"].getInt == 300, $it)

block:
  # AC-F30: gli a capo restano al controllo di bcdd, con i motivi di oggi
  proc viaSrv(ac, label, csc, dirName, risp: string, wantCode: int, wantErr: string): string =
    let w = newWd()
    copyFile(dirName / csc, w / csc)
    scenario(@[(200, envelope(readFile(risp)), 0)])
    let r = refine(w, goodConf(w), @["--json", csc])
    rec(ac, label & ": codice " & $wantCode & " e «" & wantErr & "»", r.code == wantCode and wantErr in (r.errout & r.output), $r.code & " [" & r.errout & "] " & r.output)
    r.output
  for (name, why) in [("scelta_a_capo.json", "scelta su più righe: domande[1].scelte[2]"), ("csc_motivo_a_capo.json", "motivo su più righe: nuove_csc[1].motivo"),
      ("ifc_motivo_a_capo.json", "motivo su più righe: interfaccia[1].motivo")]:
    discard viaSrv("AC-F30", name, "Luce.csc", rf, rf / "risposte" / name, 4, why)
  discard viaSrv("AC-F30", "scelta_a_capo_entita.json", "Scale.csc", fdb, fdb / "risposte" / "scelta_a_capo_entita.json", 4, "scelta su più righe: domande[1].scelte[2]")
  discard viaSrv("AC-F30", "motivo_a_capo_entita.json", "Scale.csc", fdb, fdb / "risposte" / "motivo_a_capo_entita.json", 4, "motivo su più righe: nuove_csc[1].motivo")
  let wi = newWd()
  copyFile(rf / "Ordine.csc", wi / "Ordine.csc")
  scenario(@[(200, envelope(readFile(rf / "risposte" / "interfaccia_scartate.json")), 0)])
  let ri = refine(wi, goodConf(wi), @["--json", "Ordine.csc"])
  rec("AC-F30", "interfaccia_scartate.json: codice 0, la riga con \\n scartata (riga_su_piu_righe), il resto usato", ri.code == 0 and
    ("riga_su_piu_righe" in ri.output or "riga su più righe" in ri.output) and "tipo non dichiarato" in ri.output, $ri.code & " [" & ri.errout & "] " & ri.output)

block:
  # AC-F31: virgolette e barre rovesciate nei testi liberi passano lo schema e bcdd li usa per intero
  let node = parseJson(readFile(rf / "risposte" / "virgolette.json"))
  let m = validate(parseJson(readFile(root / "modelli" / "risposta_refine_5.schema.json")), node, "$")
  rec("AC-F31", "virgolette.json passa lo schema", m.len == 0, m)
  let w = newLuce()
  scenario(@[(200, envelope(readFile(rf / "risposte" / "virgolette.json")), 0)])
  let r = refine(w, goodConf(w), @["--json", "Luce.csc"])
  rec("AC-F31", "virgolette.json: codice 0, tempo 1, le virgolette nel dialogo",
    r.code == 0 and registry(w).len == 2 and registry(w)[1][4] == "risposta" and "usa il formato \\\"ISO\\\"" in r.output and "percorso C:\\\\dati\\\\luce" in r.output,
    $r.code & " [" & r.errout & "] " & r.output)
  rec("AC-F31", "virgolette.json: la ripresa mantiene la CSC a parte con le virgolette nel motivo", "parla di \\\"stati\\\"" in r.output or "parla di \\\"stati\\\"" in readFile(w / "Luce.csc.giro"),
    r.output)

# ---------------------------------------------------------------- AC-F19: il rilascio

block:
  let rel = readFile(bcddRel)
  rec("AC-F19", "grep -ac BCDD_LLM bcdd = 0", rel.count("BCDD_LLM") == 0, $rel.count("BCDD_LLM"))
  rec("AC-F19", "BCDD_CONF_LLM non contiene la sottostringa BCDD_LLM", "BCDD_CONF_LLM" notin "BCDD_LLM", "")
  let nimble = readFile(root / "BcddTool.nimble")
  rec("AC-F19", "nessun -d:ssl nel .nimble né in config.nims; nessuna dipendenza nuova",
    "-d:ssl" notin nimble and (not fileExists(root / "config.nims") or "ssl" notin readFile(root / "config.nims")) and nimble.count("requires ") == 2, "")
  var srcSsl = false
  for f in walkFiles(root / "src" / "*.nim"):
    if "newContext" in readFile(f) or "defined(ssl)" in readFile(f): srcSsl = true
  rec("AC-F19", "nessun SSL nei sorgenti", not srcSsl, "")

# ---------------------------------------------------------------- AC-Q15: il giro di risposta con `locale`

block:
  # 181:1:1 AC-Q15: le domande nascono con `claude` e `accurato` (il finto); il giro di risposta va al server finto con `--modello veloce`
  let dd = root / "prove" / "domande"
  proc prep(w: string, extra: seq[(string, string)] = @[]): Res =
    for n in ["Scale.csc", "Pressione.csc", "Luce.csc"]: copyFile(dd / n, w / n)
    discard existsOrCreateDir(w & "_aux")
    proc fin(args: seq[string], input: string = ""): Res =
      runX(bcddProva, @["refine", "--json"] & args, w, mkEnv(@[("BCDD_LLM", finto), ("BCDD_ATTESA_LLM", "30"), ("BCDD_ORA", luceOra),
        ("BCDD_REGISTRO", w / "chiamate.tsv"), ("BCDD_FINTO_CONTA", w & "_aux" / "conta"),
        ("BCDD_FINTO_RISPOSTA", dd / "risposte" / "tre_domande.json")]), input)
    discard fin(@["Scale.csc", "--modello", "accurato"])
    discard fin(@["--answers", "Scale.csc"], """{"risposte": [{"n": 2, "dopo": true}, {"n": 3, "dopo": true}]}""")
    fin(@["--accept", "Scale.csc"], """{"accettate": []}""")
  const risp = """{"risposte": [{"id": "q1", "testo": "Scale non estrae quella misura"}]}"""
  let wa = newWd()
  let wb = newWd()
  discard prep(wa)
  discard prep(wb)
  let domPrima = readFile(wb / "Scale.csc.domande.json")
  # il finto (claude) cattura la richiesta del giro di risposta fatto con `veloce`
  let reqf = wa & "_aux" / "richiesta.txt"
  let ra = runX(bcddProva, @["refine", "--json", "Scale.csc", "--kept-answers", "--modello", "veloce"], wa,
    mkEnv(@[("BCDD_LLM", finto), ("BCDD_ATTESA_LLM", "30"), ("BCDD_ORA", luceOra), ("BCDD_REGISTRO", wa / "chiamate.tsv"),
      ("BCDD_FINTO_RICHIESTA", reqf), ("BCDD_FINTO_RISPOSTA", dd / "risposte" / "ripresa.json")]), risp)
  scenario(@[(200, envelope(readFile(dd / "risposte" / "ripresa.json")), 0)])
  let rb = refine(wb, goodConf(wb), @["--json", "Scale.csc", "--kept-answers", "--modello", "veloce"], risp)
  let b = if nReqs() == 1: parseJson(req(1)["body"].getStr) else: newJNull()
  rec("AC-Q15", "giro di risposta con locale: codice 0, un solo messaggio user, uguale alla richiesta del finto (base + seguito)", ra.code == 0 and rb.code == 0 and nReqs() == 1 and
    b["messages"].len == 1 and b["messages"][0]["role"].getStr == "user" and fileExists(reqf) and b["messages"][0]["content"].getStr == readFile(reqf), ra.output & ra.errout & rb.output & rb.errout)
  rec("AC-Q15", "schema bcdd_refine_4 per l'entità", b.kind == JObject and b["response_format"]["json_schema"]["name"].getStr == "bcdd_refine_4", "")
  let giro = if fileExists(wb / "Scale.csc.giro"): parseJson(readFile(wb / "Scale.csc.giro")) else: newJNull()
  rec("AC-Q15", "giro con fornitore locale e modello veloce (la domanda era accurato), uscita con \"fornitore\": \"locale\"", giro.kind == JObject and giro["fornitore"].getStr == "locale" and
    giro["modello"].getStr == "veloce" and "\"fornitore\": \"locale\"" in rb.output and "\"modello\": \"veloce\"" in rb.output and "\"ripresa\": [\"q1\"]" in rb.output, rb.output)
  rec("AC-Q15", "la domanda tenuta resta com'era (modello accurato, fornitore claude)", domPrima.contains("\"modello\": \"accurato\"") and domPrima.contains("\"fornitore\": \"claude\"") and
    readFile(wb / "Scale.csc.domande.json") == domPrima, "")
  # con `locale` spento e `--modello accurato` il comando dà 2 come al tempo 1 (AC-F28), senza chiamata
  scenario(@[(200, envelope(readFile(dd / "risposte" / "ripresa.json")), 0)])
  let wc = newWd()
  discard prep(wc)
  let rc = refine(wc, goodConf(wc), @["--json", "Scale.csc", "--kept-answers", "--modello", "accurato"], risp)
  rec("AC-Q15", "--modello accurato con locale: codice 2, nessuna chiamata, nessun giro", rc.code == 2 and nReqs() == 0 and not fileExists(wc / "Scale.csc.giro"), $rc.code & rc.errout)

# ---------------------------------------------------------------- verdetto

srvProc.terminate()
discard srvProc.waitForExit(2000)
srvProc.close()
removeDir(tmpBase)
var totalPass, totalAll, acFail = 0
acOrder.sort(proc(a, b: string): int =
  proc key(x: string): int = (if x[4] == 'Q': 1000 + parseInt(x[5 .. ^1]) else: parseInt(x[4 .. ^1]))      # gli AC-Q dopo gli AC-F
  cmp(key(a), key(b)))
for ac in acOrder:
  let ok = acPass[ac] == acTotal[ac]
  totalPass += acPass[ac]
  totalAll += acTotal[ac]
  if not ok: inc acFail
  echo align(ac, 7) & "  " & (if ok: "PASS " else: "FAIL ") & $acPass[ac] & "/" & $acTotal[ac]
  if not ok:
    for d in details[ac]: echo "        - " & d
echo "controlli: " & $totalPass & "/" & $totalAll & " PASS; criteri non riusciti: " & $acFail &
  "; durata suite: " & formatFloat(epochTime() - t0, ffDecimal, 2) & " s"
quit(if totalPass == totalAll: 0 else: 1)
