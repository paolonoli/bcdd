# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Noli Paolo
# 080:1:1 Suite di accettazione di bcdd-editor, pezzi 1, 2, 3, 4 e 5. Metodo leggero: poche prove.
# 080:1:2 Il modello (AC-210) si prova senza GTK, importando editor/edmodello. Le prove con la finestra girano sotto Xvfb
# 080:1:3 (se manca, i criteri che lo chiedono FALLISCONO: un criterio non eseguito non è un criterio riuscito).
# 080:1:4 La prova di rete rilancia questo stesso eseguibile con `--rete-interna` dentro `unshare -rn`.
# 080:1:5 Verdetto compatto come tbcdd: una riga per criterio, i dettagli solo per i FAIL; codice 1 se qualcosa non riesce.
import std/[os, osproc, streams, strutils, tables, times, algorithm, strtabs, json, net, nativesockets, sequtils]
import ../editor/edmodello
import ../editor/edbcdd
import ../editor/edazioni
import ../editor/edtesti
import ../editor/edlinea
import ../editor/edrif
import ../editor/edreg
import ../editor/edcopia
import std/[math, sets]
from std/unicode import runeLen

proc toHashSetLocal(l: openArray[string]): HashSet[string] = l.toHashSet

# 080:1:6: le prove esistenti sono in italiano. La lingua dei testi in questo processo e, per i processi che si lanciano
# (bcdd, editor), la variabile BCDD_LANG sono fissate a `it`; le prove delle due lingue (L-E1..L-E11) la impostano a parte.
lingua = lgIt
putEnv("BCDD_LANG", "it")

type
  Res = tuple[output, errout: string, code: int]

let
  root = currentSourcePath().parentDir.parentDir
  bcdd = getEnv("BCDD", root / "bcdd")
  bcddProva = root / "tests" / "bcdd_prova"
  edRel = root / "bcdd-editor"
  edProva = root / "tests" / "bcdd-editor_prova"
  t0 = epochTime()

var edProvaCorrente = edProva    # la sonda di L-E1/L-E6 gira anche con l'editor di f8ebbdea (BCDD_EDITOR_PROVA_VECCHIO)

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

var nonEsercitati: seq[string]

proc nonEsercitato(ac, label, perche: string) =
  ## Un controllo che sotto Xvfb non si può esercitare: né PASS né FAIL, contato a parte (rinforzo di AC-194).
  nonEsercitati.add ac & ": " & label & " (" & perche & ")"

proc cut(s: string, n = 300): string = (if s.len > n: s[0 ..< n] & "..." else: s)

# 080:2:1 Processi
proc envPulito(extra: openArray[(string, string)] = [], senzaDisplay = true): StringTableRef =
  result = newStringTable(modeCaseSensitive)
  for k, v in envPairs():
    if k in ["DISPLAY", "WAYLAND_DISPLAY"] and senzaDisplay: continue
    result[k] = v
  result["BCDD_LANG"] = "it"
  # la suite non dipende dalla lingua della macchina (senza BCDD_LANG vale quella del sistema)
  result["LANG"] = "C"
  result.del("LC_ALL")
  result.del("LC_MESSAGES")
  for (k, v) in extra: result[k] = v

proc runExe(exe: string, args: seq[string], cwd: string, env: StringTableRef = nil): Res =
  let p = startProcess(exe, workingDir = cwd, args = args, env = env, options = {})
  result.output = p.outputStream.readAll()
  result.errout = p.errorStream.readAll()
  result.code = p.waitForExit()
  p.close()

proc runBcdd(args: seq[string], cwd: string = root): Res = runExe(bcdd, args, cwd)

proc leggiSe(f: string): string = (if fileExists(f): readFile(f) else: "")

proc attendi(f, needle: string, secondi: int): bool =
  let fine = epochTime() + float(secondi)
  while epochTime() < fine:
    if needle in leggiSe(f): return true
    sleep(50)
  false

proc righe(f: string): seq[string] = leggiSe(f).splitLines().filterIt(it.len > 0)

proc spegni(p: Process) =
  if p == nil: return
  try:
    if p.running:
      p.terminate()
      if p.waitForExit(1500) == -1: discard
      if p.running: p.kill()
  except CatchableError: discard
  try: p.close() except CatchableError: discard

# 080:2:2 Xvfb
var xvfb: Process
let numDisplay = 300 + (getCurrentProcessId() mod 200)
var xvfbOk = false

proc avviaXvfb(n: int): Process =
  let sock = "/tmp/.X11-unix/X" & $n
  if fileExists("/tmp/.X" & $n & "-lock"): discard tryRemoveFile("/tmp/.X" & $n & "-lock")
  if findExe("Xvfb").len == 0: return nil
  result = startProcess(findExe("Xvfb"), args = @[":" & $n, "-screen", "0", "1280x900x24", "-nolisten", "tcp"],
    options = {poStdErrToStdOut})
  let fine = epochTime() + 8.0
  while epochTime() < fine:
    var esiste = false
    try:
      discard getFileInfo(sock)
      esiste = true
    except OSError: discard
    if esiste:
      sleep(300)
      return
    sleep(50)
  result.spegni()
  result = nil

proc displayStr(n: int): string = ":" & $n

proc xdo(display: string, args: seq[string]): string =
  let (o, _) = execCmdEx("DISPLAY=" & quoteShell(display) & " xdotool " & args.map(quoteShell).join(" "))
  o.strip()

proc trovaFinestra(display, nome: string, secondi = 10): string =
  let fine = epochTime() + float(secondi)
  while epochTime() < fine:
    let o = xdo(display, @["search", "--onlyvisible", "--name", nome])
    if o.len > 0: return o.splitLines()[0]
    sleep(100)

# 080:2:3 Sessioni dell'editor di prova
type Sess = object
  dir, bin, trace, lanci, home: string
  p: Process

var tmpBase = getTempDir() / ("bcdd_editor_test_" & $getCurrentProcessId())
createDir(tmpBase)
var contaSess = 0

proc regProva(d: string, ns: openArray[int]) =
  ## : Approva accetta solo un numero che è una riga di decisione del registro del progetto; le prove di prima che approvano con un numero scritto a mano
  ## mettono nella cartella di lavoro un registro con le decisioni che usano.
  var t = "| id | tipo | oggetto | stato | fonte autoritativa | prova di chiusura | aperto | ultimo riscontro |\n|---|---|---|---|---|---|---|---|\n"
  for n in ns: t.add "| D-" & $n & " | decisione | decisione " & $n & " | Chiuso | f | p | 2026 | 2026 |\n"
  writeFile(d / "WORK_REGISTER.md", t)

proc radiceW(dir: string): string =
  ## la ricerca del registro sale solo fino alla cartella del progetto (la principale). Le prove di prima di W-35 chiamavano il modello senza principale: la loro principale
  ## è la cartella più in alto fra `dir` e la cartella di lavoro (`newWd0`, sotto `tmpBase`) che ha un `WORK_REGISTER.md` (dove G2 lo avrebbe trovato salendo), altrimenti `dir`
  ## (dove U3 lo avrebbe creato).
  result = dir
  if not dir.startsWith(tmpBase & "/"): return
  var c = dir
  var piuAlto = ""
  while true:
    if fileExists(c / "WORK_REGISTER.md"): piuAlto = c
    if c.parentDir == tmpBase or c.parentDir.len <= tmpBase.len: break
    c = c.parentDir
  if piuAlto.len > 0: result = piuAlto

proc nuovaSessione(): Sess =
  inc contaSess
  result.dir = tmpBase / ("s" & $contaSess)
  result.bin = result.dir / "bin"
  result.home = result.dir / "home"
  result.trace = result.dir / "traccia"
  result.lanci = result.dir / "lanci"
  createDir result.bin
  createDir result.home
  createDir result.dir / "xdg_cache"
  createDir result.dir / "xdg_data"
  createDir result.dir / "xdg_config"
  copyFile(edProvaCorrente, result.bin / "bcdd-editor_prova")
  setFilePermissions(result.bin / "bcdd-editor_prova", {fpUserExec, fpUserRead, fpUserWrite})
  # `lanci.completi` ha ogni lancio com'è, con il `--lang L` in testa; `lanci` lo stesso senza quelle due parole (le prove di prima restano valide)
  writeFile(result.bin / "bcdd_prova", "#!/bin/sh\nprintf '%s\\n' \"$*\" >> '" & result.lanci & ".completi'\nL=\"$1\"\nif [ \"$1\" = \"--lang\" ]; then A=\"$2\"; shift 2; fi\nprintf '%s\\n' \"$*\" >> '" & result.lanci & "'\nexec '" & bcddProva & "' ${A:+--lang \"$A\"} \"$@\"\n")
  setFilePermissions(result.bin / "bcdd_prova", {fpUserExec, fpUserRead, fpUserWrite})

proc avviaEditor(s: var Sess, args: seq[string], cwd: string, extra: seq[(string, string)] = @[], display = displayStr(numDisplay)) =
  var ex = @[("DISPLAY", display), ("HOME", s.home), ("XDG_CACHE_HOME", s.dir / "xdg_cache"),
    ("XDG_DATA_HOME", s.dir / "xdg_data"), ("XDG_CONFIG_HOME", s.dir / "xdg_config"), ("BCDD_EDITOR_TRACCIA", s.trace)]
  ex.add extra
  let env = envPulito(ex)
  s.p = startProcess("/bin/sh", workingDir = cwd,
    args = @["-c", "exec \"$0\" \"$@\" >/dev/null 2>'" & s.dir / "errori" & "'", s.bin / "bcdd-editor_prova"] & args,
    env = env, options = {})

proc finisci(s: var Sess) =
  s.p.spegni()
  s.p = nil

proc nLanci(s: Sess): int = righe(s.lanci).len
proc nDisegni(s: Sess): int = righe(s.trace).countIt(" disegno " in it)
proc paginaN(s: Sess, n: int): string = leggiSe(s.trace & ".pagina." & $n)
proc azioniLanci(s: Sess): seq[string] = righe(s.lanci).mapIt(it.splitWhitespace()[0])

proc focusAltrove(display, finestra: string) =
  ## Porta il fuoco su un'altra finestra (xmessage) e poi di nuovo sull'editor, come la sonda USondaAttiva.sh.
  let xm = startProcess(findExe("xmessage"), args = @["-display", display, "-name", "altra", "altra"], options = {poStdErrToStdOut})
  let altra = trovaFinestra(display, "altra", 5)
  if altra.len > 0:
    discard xdo(display, @["windowfocus", "--sync", altra])
    sleep(500)
  discard xdo(display, @["windowfocus", "--sync", finestra])
  sleep(500)
  xm.spegni()

proc codeRoot(s: string): string = s.replace(root & "/", "")


proc newWd0(): string =
  inc contaSess
  result = tmpBase / ("w" & $contaSess)
  createDir(result)

# 080:3:1 JSON di una cartella di prova
proc jsonDi(args: seq[string], cwd = root): JsonNode =
  let r = runBcdd(@["check", "--json"] & args, cwd)
  if not r.output.startsWith("{"): return nil
  try: result = parseJson(r.output)
  except CatchableError: result = nil

proc copiaCartella(da: string): string =
  ## Una cartella di lavoro nuova con i `.csc` di `da`: l'editor non deve mai toccare i file del deposito.
  result = newWd0()
  for f in walkFiles(da / "*.csc"): copyFile(f, result / f.extractFilename)

proc fotografia(d: string): Table[string, (string, Time)] =
  for f in walkFiles(d / "*"): result[f.extractFilename] = (readFile(f), getLastModificationTime(f))

var azioniViste: seq[string]      # i sottocomandi di bcdd lanciati dall'editor in tutte le sessioni

proc raccogli(s: Sess) =
  for a in azioniLanci(s):
    if a notin azioniViste: azioniViste.add a

# 080:4:1 Il programma
if paramCount() >= 1 and paramStr(1) == "--rete-interna":
  # 080:4:2 Dentro `unshare -rn`: lo spazio di rete ha solo `lo`. Xvfb, ascoltatore e editor stanno tutti qui dentro.
  let porta = 47831
  discard execCmd("ip link set lo up")
  let n = numDisplay + 1
  let xv = avviaXvfb(n)
  if xv == nil:
    echo "XVFB assente"
    quit(0)
  let srv = newSocket()
  srv.setSockOpt(OptReuseAddr, true)
  srv.bindAddr(Port(porta), "127.0.0.1")
  srv.listen()
  srv.getFd().setBlocking(false)
  var s = nuovaSessione()
  s.avviaEditor(@["--dir", "prove/f3/luce", "LuceScale"], root,
    @[("BCDD_EDITOR_SONDA_RETE", $porta)], displayStr(n))
  var conn = 0
  var stray: seq[string]
  let propria = "127.0.0.1:" & $porta
  let fine = epochTime() + 9.0
  var viva = true
  while epochTime() < fine:
    try:
      var c: Socket
      srv.accept(c)
      inc conn
      c.close()
    except OSError:
      sleep(100)
    let (o, _) = execCmdEx("ss -tuanH")
    for l in o.splitLines():
      let c = l.splitWhitespace()
      if c.len < 5: continue
      if not (c[1] == "LISTEN" and c[4] == propria) and l notin stray: stray.add l
    if not s.p.running: viva = false
  echo "PAGINA ", ("pagina 1" in leggiSe(s.trace))
  echo "VIVA ", viva
  echo "CONNESSIONI ", conn
  for l in stray: echo "STRAY ", l
  s.finisci()
  xv.spegni()
  removeDir(tmpBase)
  quit(0)

xvfb = avviaXvfb(numDisplay)
xvfbOk = xvfb != nil
let display = displayStr(numDisplay)
proc senzaXvfb(ac, label: string) = rec(ac, label, false, "Xvfb assente: non eseguito")

# ==== AC-750..AC-752, AC-755: «Verifica la coerenza» nella finestra ====
# Solo `tests/bcdd_prova`, `tests/bcdd-editor_prova` e l'LLM finto (`prove/f2/ULlmFinto.sh`) su una copia del caso ridotto `prove/coerenza/caso`: mai il `bcdd` di release.
# Con BCDD_TESTEDITOR_SOLO=coerenza (solo sviluppo) la suite si ferma dopo questi criteri.
if xvfbOk and not dirExists(root / "prove" / "coerenza" / "caso"):
  echo "coerenza e semplifica: criteri non esercitati, il caso di prova non fa parte del repository pubblico"
elif xvfbOk:
  block w52:
    let casoCo = root / "prove" / "coerenza" / "caso"
    let rispCo = root / "prove" / "coerenza" / "risposta_esempio.json"
    let fintoCo = root / "prove" / "f2" / "ULlmFinto.sh"
    const oraCo = "2026-12-12T10:00:00+01:00"
    const selCo = "#alb:GestioneConfigurazione|#c-CartellaConfigurazione"          # la CSC si sceglie dal suo connettore sul Banco di GestioneConfigurazione
    proc cartellaCo(): string =
      result = newWd0()
      for f in walkFiles(casoCo / "*.csc"): copyFile(f, result / f.extractFilename)
    proc envCo(resp: string, extra: seq[(string, string)] = @[]): seq[(string, string)] =
      @[("BCDD_LLM", fintoCo), ("BCDD_ATTESA_LLM", "60"), ("BCDD_ORA", oraCo), ("BCDD_FINTO_RISPOSTA", resp)] & extra
    proc verificaCo(d, blocco, resp: string) =
      ## la verifica fatta prima, a mano con `bcdd_prova` (come la farebbe il bottone), per le prove che partono da un file della coerenza già scritto
      let r = runExe(bcddProva, @["consistency", "--json", blocco & ".csc", "--csc", blocco, "--dir", "."], d, envPulito(envCo(resp)))
      if r.code != 0: echo "verificaCo: codice " & $r.code & " " & r.errout
    proc lanciaCo(d, clic: string, resp: string, dirs: seq[string] = @[], extra: seq[(string, string)] = @[], args: seq[string] = @[], aspetta = true): Sess =
      result = nuovaSessione()
      var a = args
      for x in (if dirs.len == 0: @[d] else: dirs): a.add @["--dir", x]
      result.avviaEditor(a, root, envCo(resp, @[("BCDD_EDITOR_PROVA_CLIC", clic)] & extra))
      if aspetta:
        discard attendi(result.trace, "sonda Q:FINE", 90)
        sleep(500)
        raccogli(result)
    proc sondeCo(s: Sess): seq[string] = leggiSe(s.trace).splitLines().filterIt("sonda Q:" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])
    proc tuttoCo(s: Sess): string =
      for f in walkFiles(s.trace & ".pagina.*"): result.add readFile(f) & "\n"
    let vuotaCo = tmpBase / "vuota_co.json"
    writeFile(vuotaCo, """{"formato": "bcdd-coerenza-1", "contrasti": []}""")
    let imgCo = tmpBase / "img_co.json"
    writeFile(imgCo, """{"formato": "bcdd-coerenza-1", "contrasti": [{"riga1": "R1", "riga2": "R7", "motivo": "Un <img src=x onerror=alert(1)> nel motivo.", "domanda": "Quale vale <img src=y> di queste?"}]}""")

    # ---- AC-750: la verifica passa tutte le cartelle aperte; il riquadro ha la carta di cc5/gf25, il contatore, righe e blocchi letti; la prova di assenza
    block:
      let d1 = cartellaCo()
      let d2 = newWd0()
      for n in ["GestioneConfigurazione", "GestioneFileAP"]: moveFile(d1 / (n & ".csc"), d2 / (n & ".csc"))
      var s = lanciaCo(d1, selCo & "|@b-coerenza|?scheda-coerenza|?co-k1-r1|?co-k1-r2|?scheda-coerenza-cont|?co-lette|?co-stato|?b-coerenza|~|?FINE", rispCo, @[d1, d2], aspetta = false)
      let fermo = attendi(s.trace, "attesa_fuoco", 60)
      rec("AC-750", "la verifica è finita e la prova aspetta il fuoco", fermo, cut(leggiSe(s.dir / "errori")) & cut(leggiSe(s.trace), 600))
      if fermo:
        let nCheck = azioniLanci(s).count("check")
        let w = trovaFinestra(display, "BCDD editor")
        focusAltrove(display, w)
        discard attendi(s.trace, "controllato", 15)
        discard attendi(s.trace, "sonda Q:FINE", 15)
        sleep(300)
        raccogli(s)
        let q = sondeCo(s)
        rec("AC-750", "una sola chiamata `consistency`, con la cartella corrente come `.` e l'altra cartella per intero (`--dir`)",
          righe(s.lanci).filterIt(it.startsWith("consistency --json CartellaConfigurazione.csc --dir . --dir " & d2 & " --csc CartellaConfigurazione --modello veloce")).len == 1 and
          azioniLanci(s).count("consistency") == 1, cut(leggiSe(s.lanci), 600))
        rec("AC-750", "il riquadro «Coerenza» è visibile con la carta di cc5 e gf25 e le loro due righe intere, con id, blocco, file e «approvata»",
          q.len >= 8 and "visibile" in q[0] and "Cancellato dal menu File" in q[0] and "cc5 di CartellaConfigurazione · CartellaConfigurazione.csc · approvata" in q[1] and
          "lo stato resta com'è" in q[1] and
          "gf25 di GestioneFileAP · GestioneFileAP.csc · approvata" in q[2] and "AP azzera la dichiarazione" in q[2], cut($q, 3000))
        rec("AC-750", "il contatore della Scheda dice «Contrasti: 1»", q.len >= 4 and "visibile" in q[3] and "Contrasti: 1" in q[3], cut($q, 400))
        rec("AC-750", "dice quante righe e quanti blocchi ha letto, e che la verifica è aggiornata", q.len >= 6 and "L'LLM ha letto 8 righe, da 3 CSC o entità." in q[4] and "Verifica aggiornata" in q[5], cut($q, 600))
        rec("AC-750", "il bottone «Verifica la coerenza» è acceso dopo la verifica", q.len >= 7 and "Verifica la coerenza (chiede all'LLM)" in q[6], cut($q, 600))
        # il file della coerenza non fa credere che un `.csc` sia cambiato da fuori: al ritorno del fuoco non si rilancia `check` e non c'è un disegno nuovo
        rec("AC-750", "al ritorno del fuoco la finestra non rilegge niente (nessun `check` nuovo, «controllato»)",
          azioniLanci(s).count("check") == nCheck and "controllato" in leggiSe(s.trace), $nCheck & " " & $azioniLanci(s).count("check"))
        rec("AC-750", "i `.csc` sono invariati e il file della coerenza è accanto a quello del blocco scelto",
          readFile(d1 / "CartellaConfigurazione.csc") == readFile(casoCo / "CartellaConfigurazione.csc") and fileExists(d1 / "CartellaConfigurazione.csc.coerenza.json"), "")
      s.finisci()
      # nessun contrasto: la frase «Non è una prova…» e nessun contatore
      let dz = cartellaCo()
      var sz = lanciaCo(dz, selCo & "|@b-coerenza|?co-nessuno|?scheda-coerenza-cont|?co-stato|?FINE", vuotaCo)
      let qz = sondeCo(sz)
      rec("AC-750", "con zero contrasti la frase «Nessun contrasto trovato. Non è una prova che non ce ne siano.» e nessun contatore",
        qz.len >= 3 and "visibile" in qz[0] and "Nessun contrasto trovato. Non è una prova che non ce ne siano." in qz[0] and "nascosto" in qz[1] and "Verifica aggiornata" in qz[2], cut($qz, 600))
      sz.finisci()

    # ---- AC-751: «Vale questa riga» su gf25, poi «Correggi cc5…»: cc5 approvata apre «Nuova versione», cc5 da approvare apre il suo modulo
    block:
      let d = cartellaCo()
      verificaCo(d, "CartellaConfigurazione", rispCo)
      var s = lanciaCo(d, selCo & "|?co-k1|@co-k1-vale-2|?co-k1-deciso|?co-k1-correggi|!co-k1-vale-2|@co-k1-correggi|?scheda-modulo|!f-frase|!v-sel-cc5|?f-ok|?FINE", rispCo)
      let q = sondeCo(s)
      rec("AC-751", "la carta c'è dopo la rilettura (`--show`) e dice a quale riga si rimanda", q.len >= 1 and "visibile" in q[0] and "gf25 di GestioneFileAP" in q[0], cut($q, 500))
      rec("AC-751", "dopo «Vale questa riga» su gf25: «Deciso: vale gf25. Ora correggi cc5», «Correggi cc5…» e gf25 non si sceglie due volte",
        q.len >= 4 and "Deciso: vale gf25. Ora correggi cc5" in q[1] and "Correggi cc5…" in q[2] and "spento" in q[3], cut($q, 700))
      rec("AC-751", "«Correggi cc5…» apre «Nuova versione» con CartellaConfigurazione inclusa, cc5 scelta e la frase «cc5 corretta: prevale gf25 di GestioneFileAP»",
        q.len >= 7 and "visibile" in q[4] and "valore=cc5 corretta: prevale gf25 di GestioneFileAP" in q[5] and "scelto=true" in q[6], cut($q, 900))
      rec("AC-751", "`--decide` è stato lanciato col file della verifica e senza toccare i `.csc`",
        righe(s.lanci).anyIt(it.startsWith("consistency --json CartellaConfigurazione.csc --dir . --csc CartellaConfigurazione --decide k1 vale2")) and
        readFile(d / "CartellaConfigurazione.csc") == readFile(casoCo / "CartellaConfigurazione.csc"), cut(leggiSe(s.lanci), 600))
      s.finisci()
      # con cc5 ancora da approvare si apre il modulo della riga
      let dp = cartellaCo()
      verificaCo(dp, "CartellaConfigurazione", rispCo)
      # l'impronta non comprende `STATUS …`: togliere l'approvazione di cc5 dopo la verifica la lascia attuale e fa risultare cc5 da approvare
      writeFile(dp / "CartellaConfigurazione.csc", readFile(dp / "CartellaConfigurazione.csc").replace("GUARANTEE cc5 STATUS RATIFIED BY D-16: VERBAL", "GUARANTEE cc5 STATUS HYPOTHESIS: VERBAL"))
      var sp = lanciaCo(dp, selCo & "|@co-k1-vale-2|@co-k1-correggi|?scheda-modulo|?f-ok|?co-mostra|?scheda-nome|?scheda-approva|?FINE", rispCo)
      let qp = sondeCo(sp)
      rec("AC-751", "con cc5 da approvare «Correggi cc5…» apre il modulo della riga (non «Nuova versione»)",
        qp.len >= 2 and "visibile" in qp[0] and "Salva" in qp[1] and "Nuova versione" notin qp[0] and "Riga che prevale: gf25 di GestioneFileAP" in qp[0], cut($qp, 900))
      sp.finisci()

    # ---- AC-752: «Non è un contrasto» e «Riapri»; chiusura e riapertura; un `.csc` cambiato da fuori
    block:
      let d = cartellaCo()
      verificaCo(d, "CartellaConfigurazione", rispCo)
      var s = lanciaCo(d, selCo & "|@co-k1-no|?co-k1|?co-esclusi|?scheda-coerenza-cont|@co-esclusi|?co-k1-riapri|@co-k1-riapri|?co-k1-no|?scheda-coerenza-cont|@co-k1-no|?FINE", rispCo)
      let q = sondeCo(s)
      rec("AC-752", "«Non è un contrasto»: la carta sparisce dall'elenco e compare «Esclusi (1)», senza contatore",
        q.len >= 4 and "assente" in q[0] and "visibile" in q[1] and "Esclusi (1)" in q[1] and "nascosto" in q[2], cut($q, 700))
      rec("AC-752", "«Esclusi (1)» si apre e «Riapri» rimette il contrasto fra gli aperti («Contrasti: 1»)",
        q.len >= 7 and "Riapri" in q[3] and "visibile" in q[4] and "Non è un contrasto" in q[4] and "visibile" in q[5] and "Contrasti: 1" in q[5], cut($q, 900))
      s.finisci()
      # chiusa e riaperta, lo stato è quello del file: l'esclusione resta
      var s2 = lanciaCo(d, selCo & "|?co-esclusi|?co-k1-no|?co-stato|?FINE", rispCo)
      let q2 = sondeCo(s2)
      rec("AC-752", "riaprendo la finestra il contrasto escluso è ancora escluso e la verifica è aggiornata",
        q2.len >= 3 and "Esclusi (1)" in q2[0] and "assente" in q2[1] and "Verifica aggiornata" in q2[2], cut($q2, 600))
      s2.finisci()
      # un `.csc` cambiato da fuori prima dell'apertura: «Da rifare…» e la carta dice che una riga è cambiata
      let dc = cartellaCo()
      verificaCo(dc, "CartellaConfigurazione", rispCo)
      writeFile(dc / "GestioneFileAP.csc", readFile(dc / "GestioneFileAP.csc").replace("AP azzera la dichiarazione", "AP azzera la scelta"))
      var s3 = lanciaCo(dc, selCo & "|?co-stato|?co-k1-cambiato|!co-k1-vale-1|?FINE", rispCo)
      let q3 = sondeCo(s3)
      rec("AC-752", "con un `.csc` cambiato da fuori: «Da rifare: dopo la verifica è cambiato il testo di GestioneFileAP» e «Una delle due righe è cambiata»",
        q3.len >= 3 and "Da rifare: dopo la verifica è cambiato il testo di GestioneFileAP" in q3[0] and "Una delle due righe è cambiata: rifai la verifica" in q3[1] and "spento" in q3[2], cut($q3, 800))
      s3.finisci()
      # lo stesso a finestra aperta: il file cambia, il fuoco torna, la finestra rilegge e `--show` dice «Da rifare»
      let dd = cartellaCo()
      verificaCo(dd, "CartellaConfigurazione", rispCo)
      var s4 = lanciaCo(dd, selCo & "|?co-stato|~|ATTESA|?co-stato|?FINE", rispCo, aspetta = false)
      if attendi(s4.trace, "attesa_fuoco", 60):
        let w = trovaFinestra(display, "BCDD editor")
        writeFile(dd / "GestioneFileAP.csc", readFile(dd / "GestioneFileAP.csc").replace("AP azzera la dichiarazione", "AP azzera la scelta"))
        focusAltrove(display, w)
        discard attendi(s4.trace, "sonda Q:FINE", 30)
        sleep(300)
        let q4 = sondeCo(s4)
        rec("AC-752", "a finestra aperta: prima «Verifica aggiornata», dopo il cambiamento da fuori «Da rifare…»",
          q4.len >= 2 and "Verifica aggiornata" in q4[0] and "Da rifare: dopo la verifica è cambiato il testo di GestioneFileAP" in q4[1], cut($q4, 700))
      else: rec("AC-752", "a finestra aperta: la prova arriva al ritorno del fuoco", false, cut(leggiSe(s4.trace), 500))
      s4.finisci()

    # ---- AC-755 (parte della verifica): Ferma, un solo riquadro al lavoro, inglese, testo come testo
    block:
      let d = cartellaCo()
      var s = lanciaCo(d, selCo & "|>b-coerenza|!b-coerenza|!b-completa|?co-ferma|>co-ferma|ATTESA|?co-errore|!b-coerenza|?scheda-coerenza-cont|?FINE", rispCo, extra = @[("BCDD_FINTO_ATTESA", "20")])
      let q = sondeCo(s)
      rec("AC-755", "durante la chiamata «Verifica la coerenza» e «Completa» sono spenti e c'è «Ferma»",
        q.len >= 3 and "spento" in q[0] and "spento" in q[1] and "visibile" in q[2] and "Ferma" in q[2], cut($q, 600))
      rec("AC-755", "«Ferma»: «Fermato. Non è stato scritto niente.», nessun file della coerenza, il bottone torna acceso",
        q.len >= 5 and "Fermato. Non è stato scritto niente." in q[3] and "acceso" in q[4] and not fileExists(d / "CartellaConfigurazione.csc.coerenza.json"), cut($q, 700))
      s.finisci()
      let de = cartellaCo()
      var se = lanciaCo(de, selCo & "|?b-coerenza|@b-coerenza|?co-lette|?co-stato|?scheda-coerenza-cont|?co-k1-vale-1|?FINE", rispCo, args = @["--lang", "en"])
      let qe = sondeCo(se)
      rec("AC-755", "con `--lang en`: bottone, righe lette, stato, contatore e azioni in inglese",
        qe.len >= 6 and "Check consistency (asks the language model)" in qe[0] and "The language model read 8 lines, from 3 CSCs or entities." in qe[1] and
        "Check up to date" in qe[2] and "Conflicts: 1" in qe[3] and "This line holds" in qe[4], cut($qe, 900))
      se.finisci()
      let di = cartellaCo()
      var si = lanciaCo(di, selCo & "|@b-coerenza|?co-k1|\"#scheda-coerenza img|?FINE", imgCo)
      let qi = sondeCo(si)
      rec("AC-755", "un testo con `<img …>` dell'LLM si mostra come testo: nessun elemento `img` nel riquadro",
        qi.len >= 2 and "<img src=x onerror=alert(1)>" in qi[0] and "<img src=y>" in qi[0] and "n=0" in qi[1], cut($qi, 700))
      si.finisci()

    # ==== AC-753, AC-754, AC-755: «Semplifica» nella finestra, su copie di `prove/semplifica/caso`, con l'LLM finto ====
    # Le proposte dell'LLM finto si compongono qui come in tests/tbcdd.nim (pezzi «gf2a.1», verifica «gf2a.v1»); `bcdd` le controlla da sé.
    block:
      let casoSm = root / "prove" / "semplifica" / "caso"
      proc cartellaSm(): string =
        result = newWd0()
        for f in walkFiles(casoSm / "*.csc"): copyFile(f, result / f.extractFilename)
      proc pzS(id: string, nt, nv: int): seq[string] =
        for k in 1 .. nt: result.add id & "." & $k
        for k in 1 .. nv: result.add id & ".v" & $k
      proc risS(testo: string, pezzi: seq[string]): JsonNode = %*{"testo": testo, "verifica": "JUDGEMENT", "verifica_testo": "il collaudatore prova la riga nuova", "pezzi": pezzi}
      const testoU = "Mentre una voce del menu File lavora sui file, tutte le altre voci sono grigie tranne Chiudi finestra ed Esci dal programma."
      proc proposteS(motivo1 = "Dicono la stessa cosa."): string =
        # p1: unione di gf2a e gf12b (valida); p2: divisione di gf13 in tre (valida); p3: unione di gf17b e gf25b senza le destinazioni dei pezzi (non valida)
        var kept = pzS("gf2a", 6, 3) & @["gf12b.1", "gf12b.v1"]
        var rip = newJArray()
        for (a, b) in [("gf12b.2", "gf2a.3"), ("gf12b.3", "gf2a.4"), ("gf12b.4", "gf2a.5"), ("gf12b.v2", "gf2a.v2"), ("gf12b.v3", "gf2a.v3")]: rip.add %*{"pezzo": a, "ripete": b}
        let p1 = %*{"tipo": "unione", "righe": ["gf2a", "gf12b"], "motivo": motivo1, "risultato": [risS(testoU, kept)], "ripetuti": rip}
        let tutti = pzS("gf13", 19, 8)
        var gr: array[3, seq[string]]
        for k, x in tutti: gr[min(2, k * 3 div tutti.len)].add x
        let p2 = %*{"tipo": "divisione", "righe": ["gf13"], "motivo": "Più promesse indipendenti.", "risultato": [risS("Il ripristino non cambia nulla se fallisce.", gr[0]),
          risS("Il ripristino controlla le tarature.", gr[1]), risS("Il ripristino si rimette a posto dopo un'interruzione.", gr[2])], "ripetuti": []}
        let p3 = %*{"tipo": "unione", "righe": ["gf17b", "gf25b"], "motivo": "Senza pezzi.", "risultato": [risS(testoU, @["gf17b.1"])], "ripetuti": []}
        $(%*{"formato": "bcdd-semplifica-1", "proposte": [p1, p2, p3]})
      let propSm = tmpBase / "prop_sm.json"
      writeFile(propSm, proposteS())
      let imgSm = tmpBase / "img_sm.json"
      writeFile(imgSm, proposteS("Un <img src=x onerror=alert(1)> nel motivo."))
      let vuotaSm = tmpBase / "vuota_sm.json"
      writeFile(vuotaSm, """{"formato": "bcdd-coerenza-1", "contrasti": []}""")
      let apertoSm = tmpBase / "aperto_sm.json"
      writeFile(apertoSm, """{"formato": "bcdd-coerenza-1", "contrasti": [{"riga1": "R1", "riga2": "R5", "motivo": "Il caso in cui divergono.", "domanda": "Quale riga vale?"}]}""")
      const selGF = "#alb:GestioneFileAP|#x-GestioneFileAP"

      # ---- AC-753: spenta con il motivo visibile sotto il bottone in ciascun caso di 3.2; accesa dopo una verifica senza contrasti aperti
      block:
        let d1 = cartellaSm()
        var s1 = lanciaCo(d1, selGF & "|!b-semplifica|?b-semplifica-motivo|?FINE", vuotaSm)
        let q1 = sondeCo(s1)
        rec("AC-753", "senza verifica: spenta, e sotto il bottone «Prima premi «Verifica la coerenza»»",
          q1.len >= 2 and "spento" in q1[0] and "Prima premi «Verifica la coerenza»" in q1[1], cut($q1, 500))
        s1.finisci()
        let d2 = cartellaSm()
        verificaCo(d2, "GestioneFileAP", apertoSm)
        var s2 = lanciaCo(d2, selGF & "|!b-semplifica|?b-semplifica-motivo|?FINE", vuotaSm)
        let q2 = sondeCo(s2)
        rec("AC-753", "con un contrasto aperto: spenta, «Prima correggi o escludi i contrasti: ne restano 1»",
          q2.len >= 2 and "spento" in q2[0] and "Prima correggi o escludi i contrasti: ne restano 1" in q2[1], cut($q2, 500))
        s2.finisci()
        let d3 = cartellaSm()
        verificaCo(d3, "GestioneFileAP", vuotaSm)
        writeFile(d3 / "GestioneFileAP.csc", readFile(d3 / "GestioneFileAP.csc").replace("Prima di scrivere", "Prima di scrivere ora"))
        var s3 = lanciaCo(d3, selGF & "|!b-semplifica|?b-semplifica-motivo|?FINE", vuotaSm)
        let q3 = sondeCo(s3)
        rec("AC-753", "con il testo cambiato dopo la verifica: spenta, «Rifai «Verifica la coerenza»…»",
          q3.len >= 2 and "spento" in q3[0] and "Rifai «Verifica la coerenza»: il testo è cambiato dopo l'ultima verifica" in q3[1], cut($q3, 500))
        s3.finisci()
        let d4 = cartellaSm()
        writeFile(d4 / "GestioneFileAP.csc", readFile(d4 / "GestioneFileAP.csc").replace("END\n", "  GUARANTEE gf12: VERBAL \"doppia\"\n    VERIFY BY JUDGEMENT \"x\"\nEND\n"))
        verificaCo(d4, "CartellaConfigurazione", vuotaSm)
        var s4 = lanciaCo(d4, selCo & "|!b-semplifica|?b-semplifica-motivo|?FINE", vuotaSm)
        let q4 = sondeCo(s4)
        rec("AC-753", "con un blocco collegato che ha errori: spenta, «GestioneFileAP ha errori: correggili…»",
          q4.len >= 2 and "spento" in q4[0] and "GestioneFileAP ha errori: correggili, poi rifai la verifica" in q4[1], cut($q4, 500))
        s4.finisci()
        let d5 = cartellaSm()
        verificaCo(d5, "GestioneFileAP", vuotaSm)
        var s5 = lanciaCo(d5, selGF & "|!b-semplifica|\"#b-semplifica-motivo|?FINE", vuotaSm)
        let q5 = sondeCo(s5)
        rec("AC-753", "dopo una verifica senza contrasti aperti: accesa, nessun motivo scritto",
          q5.len >= 2 and "acceso" in q5[0] and "n=0" in q5[1], cut($q5, 500))
        s5.finisci()

      # ---- AC-754: due proposte valide e una no; accetta una, scarta l'altra, scrivi; il file atteso; righe gialle; pezzo ripetuto con testo diverso; Torna indietro
      block:
        let d = cartellaSm()
        verificaCo(d, "GestioneFileAP", vuotaSm)
        let orig = readFile(d / "GestioneFileAP.csc")
        let clic = selGF & "|@b-semplifica|?sm-p1-titolo|?sm-p2-titolo|?sm-p3-ragione|\"[data-id=sm-p3] button|\"#sm-p1-dove tr.diverso|?sm-p1-p-gf2a|?sm-p1-r-1|!sm-scrivi|" &
          "@sm-p1-accetta|@sm-p2-scarta|?sm-p1-stato|?sm-p2-stato|!sm-scrivi|=sm-frase:voci grigie unite|=sm-versione:0.13|!sm-scrivi|@sm-scrivi|\"#scheda-righe .ipo|?FINE"
        var s = lanciaCo(d, clic, propSm)
        let q = sondeCo(s)
        rec("AC-754", "le tre carte: «Unisce 2 righe in una», «Divide gf13 in 3 righe», e la terza non valida con la sua ragione e senza bottoni",
          q.len >= 4 and "Unisce 2 righe in una" in q[0] and "Divide gf13 in 3 righe" in q[1] and "Proposta non valida:" in q[2] and "n=0" in q[3], cut($q, 900))
        rec("AC-754", "i pezzi ripetuti con testo diverso sono evidenziati e dicono «Il testo è diverso…»; partenza e risultato interi affiancati",
          q.len >= 7 and not ("n=0" in q[4]) and "Dalla conferma del nome fino alla comparsa" in q[5] and testoU in q[6], cut($q, 1200))
        rec("AC-754", "nessuna proposta è accettata da sé: «Scrivi la nuova versione» spento; dopo Accetta e Scarta e i due campi è acceso",
          q.len >= 12 and "spento" in q[7] and "Accettata" in q[8] and "Scartata" in q[9] and "spento" in q[10] and "acceso" in q[11], cut($q, 1500))
        let nuovo = readFile(d / "GestioneFileAP.csc")
        rec("AC-754", "il file scritto: versione 0.13, la frase, gf2a con il testo nuovo da approvare, il commento di gf12b; gf13 intatta; niente `.semplifica`",
          "ENTITY GestioneFileAP VERSION 0.13" in nuovo and "-- VERSION 0.13: voci grigie unite" in nuovo and ("GUARANTEE gf2a STATUS HYPOTHESIS: VERBAL \"" & testoU & "\"") in nuovo and
          "-- gf12b (approvata con D-22): unita in gf2a, VERSION 0.13" in nuovo and "GUARANTEE gf13 STATUS RATIFIED BY D-14:" in nuovo and not fileExists(d / "GestioneFileAP.csc.semplifica"), cut(nuovo, 600))
        rec("AC-754", "la Scheda mostra le righe cambiate in giallo (da approvare)", q.len >= 13 and not ("n=0" in q[12]), cut($q, 1800))
        s.finisci()
        let d2 = cartellaSm()
        verificaCo(d2, "GestioneFileAP", vuotaSm)
        var sa = lanciaCo(d2, selGF & "|@b-semplifica|@sm-p1-accetta|=sm-frase:voci unite|=sm-versione:0.13|@sm-scrivi|@b-annulla|@f-ok|?FINE", propSm)
        sa.finisci()
        rec("AC-754", "Torna indietro rimette il file com'era", readFile(d2 / "GestioneFileAP.csc") == orig, cut(readFile(d2 / "GestioneFileAP.csc"), 400))

      # ---- AC-755 (parte di Semplifica): Riprendi/Chiudi, Ferma, un solo riquadro, inglese, testo come testo
      block:
        let d = cartellaSm()
        verificaCo(d, "GestioneFileAP", vuotaSm)
        var s0 = lanciaCo(d, selGF & "|@b-semplifica|?sm-p1-titolo|?FINE", propSm)
        s0.finisci()
        rec("AC-755", "le proposte restano in `FILE.semplifica` finché non si scrive né si chiude", fileExists(d / "GestioneFileAP.csc.semplifica"), "")
        var s1 = lanciaCo(d, selGF & "|?sm-aperte|!b-semplifica|@sm-riprendi|?sm-p1-titolo|!sm-scrivi|?FINE", propSm)
        let q1 = sondeCo(s1)
        rec("AC-755", "riaperta la cartella: «Ci sono proposte… Riprendi · Chiudi»; Riprendi rimostra le carte; «Semplifica» è spenta",
          q1.len >= 5 and "Ci sono proposte di semplificazione non ancora scritte" in q1[0] and "spento" in q1[1] and "Unisce 2 righe in una" in q1[2] and "spento" in q1[3], cut($q1, 800))
        s1.finisci()
        var s2 = lanciaCo(d, selGF & "|@sm-chiudi-aperte|?FINE", propSm)
        s2.finisci()
        rec("AC-755", "Chiudi toglie `FILE.semplifica` senza scrivere", not fileExists(d / "GestioneFileAP.csc.semplifica") and readFile(d / "GestioneFileAP.csc").contains("VERSION 0.12"), "")
        verificaCo(d, "GestioneFileAP", vuotaSm)
        var s3 = lanciaCo(d, selGF & "|@b-semplifica|@sm-lascia|?FINE", propSm)
        s3.finisci()
        rec("AC-755", "Lascia stare toglie `FILE.semplifica` senza scrivere", not fileExists(d / "GestioneFileAP.csc.semplifica") and readFile(d / "GestioneFileAP.csc").contains("VERSION 0.12"), "")
        let df = cartellaSm()
        verificaCo(df, "GestioneFileAP", vuotaSm)
        var sf = lanciaCo(df, selGF & "|>b-semplifica|!b-semplifica|!b-completa|!b-coerenza|?sm-ferma|>sm-ferma|ATTESA|?sm-errore|!b-semplifica|?FINE", propSm, extra = @[("BCDD_FINTO_ATTESA", "20")])
        let qf = sondeCo(sf)
        rec("AC-755", "durante la chiamata Semplifica, Completa e Verifica sono spenti e c'è «Ferma»; «Ferma»: «Fermato…», niente file di stato",
          qf.len >= 6 and "spento" in qf[0] and "spento" in qf[1] and "spento" in qf[2] and "Ferma" in qf[3] and "Fermato. Non è stato scritto niente." in qf[4] and "acceso" in qf[5] and
          not fileExists(df / "GestioneFileAP.csc.semplifica"), cut($qf, 900))
        sf.finisci()
        let de = cartellaSm()
        var se0 = lanciaCo(de, selGF & "|?b-semplifica-motivo|?FINE", propSm, args = @["--lang", "en"])
        let qe0 = sondeCo(se0)
        se0.finisci()
        verificaCo(de, "GestioneFileAP", vuotaSm)
        var se = lanciaCo(de, selGF & "|?b-semplifica|@b-semplifica|?sm-p1-titolo|?sm-p2-titolo|?sm-p3-ragione|?sm-p1-dove|?FINE", propSm, args = @["--lang", "en"])
        let qe = sondeCo(se)
        rec("AC-755", "con `--lang en`: motivo, bottone, titoli delle carte, proposta non valida e tabella in inglese",
          qe0.len >= 1 and "Press “Check consistency” first" in qe0[0] and qe.len >= 5 and "Simplify (asks the language model)" in qe[0] and "Merges 2 lines into one" in qe[1] and
          "Splits gf13 into 3 lines" in qe[2] and "Invalid proposal:" in qe[3] and "Part of the text" in qe[4] and "Goes to" in qe[4], cut($qe0 & $qe, 1100))
        se.finisci()
        let di = cartellaSm()
        verificaCo(di, "GestioneFileAP", vuotaSm)
        var si = lanciaCo(di, selGF & "|@b-semplifica|?rq-semplifica|\"#scheda-semplifica img|?FINE", imgSm)
        let qi = sondeCo(si)
        rec("AC-755", "un testo con `<img …>` dell'LLM si mostra come testo: nessun elemento `img` nel riquadro",
          qi.len >= 2 and "<img src=x onerror=alert(1)>" in qi[0] and "n=0" in qi[1], cut($qi, 900))
        si.finisci()

      # ---- «Coerenza»: contrasti con una riga in comune insieme, sotto un titolo con quella riga; `--decide` su un contrasto trovato da un'altra verifica
      block:
        let d = cartellaSm()
        let gruppi = tmpBase / "gruppi_sm.json"
        writeFile(gruppi, """{"formato": "bcdd-coerenza-1", "contrasti": [
          {"riga1": "R1", "riga2": "R5", "motivo": "m1", "domanda": "d1"}, {"riga1": "R2", "riga2": "R6", "motivo": "m2", "domanda": "d2"}, {"riga1": "R1", "riga2": "R7", "motivo": "m3", "domanda": "d3"}]}""")
        verificaCo(d, "GestioneFileAP", gruppi)
        var s = lanciaCo(d, selGF & "|?co-lette|\"#rq-coerenza > .co-gruppo|?co-k1|?co-k3|?co-k2|\"#rq-coerenza .co-gruppo .cc-carta|?FINE", vuotaSm)
        let q = sondeCo(s)
        let t = tuttoCo(s)
        rec("AC-755", "i contrasti con una riga in comune stanno in un gruppo con titolo («· 2 contrasti»), l'altro resta fuori dai gruppi",
          q.len >= 6 and "n=1" in q[1] and "· 2 contrasti" in t and "n=2" in q[5], cut($q, 900) & cut(t, 300))
        s.finisci()
        let da = cartellaCo()
        verificaCo(da, "CartellaConfigurazione", rispCo)
        verificaCo(da, "GestioneFileAP", vuotaCo)
        var sd = lanciaCo(da, selGF & "|?co-altri|@co-a-k1-no|\"#co-a-k1|?co-esclusi|?FINE", vuotaCo)
        let qd = sondeCo(sd)
        let jsonCo = readFile(da / "CartellaConfigurazione.csc.coerenza.json")
        rec("AC-752", "`--decide` su un contrasto trovato da un'altra verifica: va al file di quella verifica e la carta passa fra gli esclusi",
          qd.len >= 3 and "Contrasti trovati verificando altre CSC o entità" in qd[0] and "n=0" in qd[1] and "Esclusi (1)" in qd[2] and "\"esito\": \"no\"" in jsonCo, cut($qd, 700) & cut(jsonCo, 300))
        sd.finisci()

    # ==== AC-757, AC-758, AC-759: correggere senza perdere i contrasti (prima prova dell'operatore) ====
    block:
      let casoSm = root / "prove" / "semplifica" / "caso"
      proc cartellaSm(): string =
        result = newWd0()
        for f in walkFiles(casoSm / "*.csc"): copyFile(f, result / f.extractFilename)
      const selGF = "#alb:GestioneFileAP|#x-GestioneFileAP"
      let vuotaSm = tmpBase / "vuota_sm.json"
      writeFile(vuotaSm, """{"formato": "bcdd-coerenza-1", "contrasti": []}""")
      proc conRegistro(d: string) =
        ## il registro delle decisioni, con chiusa: con il numero scritto l'approvazione si può confermare
        writeFile(d / "WORK_REGISTER.md", "| id | tipo | oggetto | stato | fonte autoritativa | prova di chiusura | aperto | ultimo riscontro |\n|---|---|---|---|---|---|---|---|\n| D-23 | decisione | ventitreesima | Chiuso | f | p | 2026 | 2026 |\n")
      # dodici contrasti nella verifica di GestioneFileAP (le carte spingono giù il modulo): gf12 (R5) perde se vale la riga di fronte, due volte; gli altri non c'entrano
      let duePerde = tmpBase / "due_perde.json"
      writeFile(duePerde, """{"formato": "bcdd-coerenza-1", "contrasti": [
        {"riga1": "R26", "riga2": "R5", "motivo": "m1", "domanda": "d1"}, {"riga1": "R27", "riga2": "R5", "motivo": "m2", "domanda": "d2"}, {"riga1": "R2", "riga2": "R6", "motivo": "m3", "domanda": "d3"},
        {"riga1": "R2", "riga2": "R7", "motivo": "m4", "domanda": "d4"}, {"riga1": "R2", "riga2": "R8", "motivo": "m5", "domanda": "d5"}, {"riga1": "R3", "riga2": "R6", "motivo": "m6", "domanda": "d6"},
        {"riga1": "R3", "riga2": "R7", "motivo": "m7", "domanda": "d7"}, {"riga1": "R3", "riga2": "R8", "motivo": "m8", "domanda": "d8"}, {"riga1": "R4", "riga2": "R6", "motivo": "m9", "domanda": "d9"},
        {"riga1": "R4", "riga2": "R7", "motivo": "m10", "domanda": "d10"}, {"riga1": "R4", "riga2": "R8", "motivo": "m11", "domanda": "d11"}, {"riga1": "R9", "riga2": "R10", "motivo": "m12", "domanda": "d12"}]}""")

      # ---- AC-757: senza verifica propria il riquadro mostra i contrasti che la riguardano; «Torna ai contrasti di X» riporta al riquadro di partenza
      block:
        let d = cartellaCo()
        verificaCo(d, "CartellaConfigurazione", rispCo)
        var s = lanciaCo(d, selCo & "|@co-k1-vale-1|@co-k1-correggi|?scheda-coerenza-cont|?co-torna-CartellaConfigurazione|?co-mostra|\"#rq-coerenza .cc-carta|@co-mostra|?co-altri|\"#co-stato|@co-torna-CartellaConfigurazione|?scheda-nome|?co-k1|?FINE", rispCo)
        let q = sondeCo(s)
        rec("AC-757", "«Correggi gf25…» porta su GestioneFileAP, che non ha verifica propria: contatore «Contrasti: 1», il riquadro (ridotto con il modulo aperto, poi per intero con «Mostra») con il contrasto di CartellaConfigurazione, niente stato né righe lette",
          q.len >= 7 and "Contrasti: 1" in q[0] and "Torna ai contrasti di CartellaConfigurazione" in q[1] and "Mostra" in q[2] and "n=0" in q[3] and
          "Contrasti trovati verificando altre CSC o entità" in q[4] and "n=0" in q[5], cut($q, 900))
        rec("AC-757", "«Torna ai contrasti di CartellaConfigurazione» apre la Scheda di partenza con la carta del contrasto",
          q.len >= 8 and "CartellaConfigurazione" in q[6] and "visibile" in q[7] and "Cancellato dal menu File" in q[7], cut($q, 1200))
        s.finisci()

      # ---- AC-758: due decisioni sulla stessa riga perdente: una frase con tutte e due; il modulo della riga con i due testi; decidere non sposta le carte
      block:
        let d = cartellaSm()
        verificaCo(d, "GestioneFileAP", duePerde)
        let clic = selGF & "|\"#rq-coerenza .cc-carta|@co-k1-vale-1|\"#rq-coerenza .cc-carta|@co-k2-vale-1|\"#rq-coerenza .cc-carta|@co-k1-correggi|@f-ok|ATTESA|\"#co-sopra .co-testo|?co-sopra-1|<#scheda>#co-sopra|<#scheda>#scheda-modulo label|\"#rq-coerenza .cc-carta|?co-mostra|?FINE"
        var s = lanciaCo(d, clic, vuotaSm)
        let q = sondeCo(s)
        rec("AC-758", "decidere non sposta le carte: dodici carte, e l'ordine è lo stesso prima e dopo ogni scelta",
          q.len >= 3 and "n=12" in q[0] and q[0] == q[1] and q[1] == q[2], cut($q, 700))
        let nuovo = readFile(d / "GestioneFileAP.csc")
        rec("AC-758", "la frase della versione nomina le due righe che prevalgono (una sola frase)",
          "-- VERSION 0.13: gf12 corretta: prevalgono ac1c e ac1e di GestioneConfigurazione" in nuovo, cut(nuovo, 500))
        rec("AC-758", "scritta la versione il modulo di gf12 è aperto, con sopra i testi interi delle due righe che prevalgono",
          q.len >= 5 and "n=2" in q[3] and "GUARANTEE ac1c" in q[4], cut($q, 1200))
        # la posizione vera, dopo l'arrivo dei dati: con più di dieci contrasti il modulo non deve finire sotto le carte
        proc voce(r: string): int =
          let i = r.find("voce=")
          if i < 0: return -99999
          var j = i + 5
          var n = ""
          while j < r.len and (r[j].isDigit or r[j] == '-'): n.add r[j]; inc j
          if n.len == 0: -99999 else: parseInt(n)
        rec("AC-758", "scritta la versione, con almeno dieci contrasti, il testo che prevale e il primo campo del modulo sono dentro la parte visibile della Scheda (e il riquadro Coerenza è ridotto)",
          q.len >= 9 and voce(q[5]) >= 0 and voce(q[5]) < 400 and voce(q[6]) >= 0 and voce(q[6]) < 700 and "n=0" in q[7] and "visibile" in q[8] and "Mostra" in q[8], cut($q, 1500))
        s.finisci()
        let d2 = cartellaSm()
        verificaCo(d2, "GestioneFileAP", duePerde)
        var sa = lanciaCo(d2, selGF & "|@co-k1-vale-1|@co-k1-correggi|@f-annulla|\"#co-sopra|\"#scheda-modulo:not([hidden])|?FINE", vuotaSm)
        let qa = sondeCo(sa)
        rec("AC-758", "se la persona annulla la nuova versione non si apre niente",
          qa.len >= 2 and "n=0" in qa[0] and "n=0" in qa[1] and "VERSION 0.12" in readFile(d2 / "GestioneFileAP.csc"), cut($qa, 500))
        sa.finisci()

      # ---- AC-759: approvare la riga senza cambiarla mostra l'avviso e si può confermare; cambiato il testo l'avviso non c'è più
      block:
        let d = cartellaSm()
        conRegistro(d)
        verificaCo(d, "GestioneFileAP", duePerde)
        var s = lanciaCo(d, selGF & "|@co-k1-vale-1|@co-k2-vale-1|@co-k1-correggi|@f-ok|@f-approva|ATTESA|?ap-contrasti|!a-ok|=a-num:D-23|!a-ok|<#scheda>#ap-contrasti|?co-mostra|?FINE", vuotaSm)
        let q = sondeCo(s)
        rec("AC-759", "approvare gf12 senza cambiarla: «gf12 è ancora in contrasto con ac1c…, ac1e…: il testo non è cambiato dopo la tua scelta», e con il numero si può confermare",
          q.len >= 3 and "visibile" in q[0] and "gf12 è ancora in contrasto con ac1c e ac1e di GestioneConfigurazione: il testo non è cambiato dopo la tua scelta" in q[0] and
          "acceso" in q[2], cut($q, 900))
        var vap = -99999
        let ia = if q.len > 4: q[3].find("voce=") else: -1
        if ia >= 0:
          var n = ""
          var j = ia + 5
          while j < q[3].len and (q[3][j].isDigit or q[3][j] == '-'): n.add q[3][j]; inc j
          if n.len > 0: vap = parseInt(n)
        rec("AC-759", "con almeno dieci contrasti l'avviso rosso dell'approvazione è dentro la parte visibile della Scheda, e il riquadro Coerenza è ridotto",
          q.len >= 5 and vap >= 0 and vap < 450 and "visibile" in q[4] and "Mostra" in q[4], cut($q, 900))
        s.finisci()
        # il testo cambiato fuori dopo la scelta: i contrasti diventano `cambiato`, niente avviso (approvazione di più righe, dall'elenco)
        let d2 = cartellaSm()
        verificaCo(d2, "GestioneFileAP", duePerde)
        var s2 = lanciaCo(d2, selGF & "|@co-k1-vale-1|@co-k2-vale-1|@co-k1-correggi|@f-ok|?FINE", vuotaSm)
        s2.finisci()
        writeFile(d2 / "GestioneFileAP.csc", readFile(d2 / "GestioneFileAP.csc").replace("Con «Salva in un archivio e svuota…» confermata", "Con «Salva in un archivio e svuota…» una volta confermata"))
        var s3 = lanciaCo(d2, selGF & "|?co-k1-cambiato|@a-sel-gf12|?ap-contrasti|?FINE", vuotaSm)
        let q3 = sondeCo(s3)
        rec("AC-759", "dopo il cambiamento del testo la carta dice «cambiato» e l'approvazione di gf12 dall'elenco non ha l'avviso",
          q3.len >= 2 and "Una delle due righe è cambiata" in q3[0] and "visibile" notin q3[1], cut($q3, 800))
        s3.finisci()

      # ---- AC-760: il modulo di una promessa accetta i testi lunghi del caso reale (gf12: 941 caratteri, verifica 563; gf14: 1560, verifica 790) e si corregge davvero
      block:
        proc rigaPromessa(raw, id: string): (string, string, int) =
          ## (frase, verifica, numero della riga) di GUARANTEE `id` nel file
          let l = raw.splitLines()
          for i, x in l:
            if x.strip.startsWith("GUARANTEE " & id & " ") and "VERBAL \"" in x:
              let a = x.find("VERBAL \"") + 8
              let v = l[i + 1]
              return (x[a ..< x.rfind('"')], v[v.find('"') + 1 ..< v.rfind('"')], i + 1)
        let base760 = readFile(casoSm / "GestioneFileAP.csc")
        let (f12, v12, _) = rigaPromessa(base760, "gf12")
        let (f14, v14, n14) = rigaPromessa(base760, "gf14")
        let nuovo12 = f12.replace("lascia calibrations/ e ", "")
        rec("AC-760", "la fixture ha le righe del caso reale: gf12 di 941 caratteri (verifica 563), gf14 di 1560 (verifica 790), senza `|` che spezzi la prova",
          f12.runeLen == 941 and v12.runeLen == 563 and f14.runeLen == 1560 and v14.runeLen == 790 and nuovo12 != f12 and '|' notin f12 & f14, $f12.runeLen & " " & $v12.runeLen & " " & $f14.runeLen & " " & $v14.runeLen)
        # il percorso dell'operatore: «Correggi gf12…», la versione, nel modulo cambia davvero il testo, salva
        let d = cartellaSm()
        conRegistro(d)
        verificaCo(d, "GestioneFileAP", duePerde)
        var s = lanciaCo(d, selGF & "|@co-k1-vale-1|@co-k2-vale-1|@co-k1-correggi|@f-ok|ATTESA|?e-f-frase|?e-f-chi|=f-frase:" & nuovo12 & "|?e-f-frase|@f-ok|?FINE", vuotaSm)
        let q = sondeCo(s)
        let dopo = readFile(d / "GestioneFileAP.csc")
        let (fd, vd, _) = rigaPromessa(dopo, "gf12")
        rec("AC-760", "nel modulo di gf12 (941 caratteri) il testo si cambia senza messaggi d'errore e «Salva» scrive: il .csc ha il testo nuovo e la verifica intatta",
          q.len >= 3 and q[0].strip.endsWith("visibile") and q[2].strip.endsWith("visibile") and fd == nuovo12 and vd == v12, cut($q & " | " & fd, 700))
        let chk = runExe(bcdd, @["check", "--dir", ".", "GestioneFileAP.csc"], d)
        rec("AC-760", "bcdd check sul risultato: nessun errore", chk.code == 0 and ("nessun errore" in chk.output or "no errors" in chk.output), cut(chk.output))
        s.finisci()
        # riaperta la finestra: i contrasti di gf12 risultano «cambiato» e l'approvazione di gf12 non avvisa
        var s2 = lanciaCo(d, selGF & "|?co-k1-cambiato|@a-sel-gf12|?ap-contrasti|?FINE", vuotaSm)
        let q2 = sondeCo(s2)
        rec("AC-760", "dopo la correzione i contrasti di gf12 risultano «cambiato» e l'approvazione non avvisa",
          q2.len >= 2 and "Una delle due righe è cambiata" in q2[0] and "visibile" notin q2[1], cut($q2, 600))
        s2.finisci()
        # gf14 (1560 caratteri), da approvare: il testo si accorcia (si può) e si allunga (il limite è la sua lunghezza, detto nel messaggio)
        let d3 = cartellaSm()
        let l14 = base760.splitLines()[n14 - 1]
        var raw3 = base760.replace(l14, "  GUARANTEE gf14 STATUS HYPOTHESIS: VERBAL \"" & f14 & "\"")
        writeFile(d3 / "GestioneFileAP.csc", raw3)
        let corto14 = f14[0 ..< f14.rfind(' ')]
        let lungo14 = f14 & " e ancora un pezzo"
        var s3 = lanciaCo(d3, "#alb:GestioneFileAP|#x-GestioneFileAP|#r-" & $n14 & "|=f-frase:" & lungo14 & "|?e-f-frase|=f-frase:" & corto14 & "|?e-f-frase|@f-ok|?FINE", vuotaSm)
        let q3 = sondeCo(s3)
        let (f3, v3, _) = rigaPromessa(readFile(d3 / "GestioneFileAP.csc"), "gf14")
        rec("AC-760", "gf14 (1560): più lunga di com'è il modulo dice «al massimo 1560 caratteri»; accorciata si salva e la verifica resta",
          q3.len >= 2 and "al massimo 1560 caratteri" in q3[0] and q3[1].strip.endsWith("visibile") and f3 == corto14 and v3 == v14, cut($q3 & " | " & $f3.runeLen, 700))
        s3.finisci()

    if getEnv("BCDD_TESTEDITOR_SOLO") == "coerenza":
      spegni(xvfb)
      acOrder.sort(proc(a, b: string): int = cmp(a, b))
      var tp, ta = 0
      for ac in acOrder:
        tp += acPass[ac]
        ta += acTotal[ac]
        echo align(ac, 5) & "  " & (if acPass[ac] == acTotal[ac]: "PASS " else: "FAIL ") & $acPass[ac] & "/" & $acTotal[ac]
        for dd in details[ac]: echo "        - " & dd
      echo "controlli (solo coerenza): " & $tp & "/" & $ta
      removeDir(tmpBase)
      quit(if tp == ta: 0 else: 1)


# 080:5:1 AC-184: bcdd senza GTK
block:
  let nim = readFile(root / "BcddTool.nimble")
  let a = nim.find("task test,")
  let b = nim.find("# 002:1:1")
  let blocco = if a >= 0: nim[a ..< (if b > a: b else: nim.len)] else: ""
  rec("AC-184", "il task test non nomina editor/", a >= 0 and "editor" notin blocco, "il task test nomina editor")
  rec("AC-184", "bin del pacchetto = bcdd", "bin           = @[\"bcdd\"]" in nim, "bin cambiato")
  let (ld, _) = execCmdEx("ldd " & quoteShell(bcdd))
  rec("AC-184", "ldd bcdd senza gtk, webkit, javascriptcore",
    "libgtk-3" notin ld and "libwebkit2gtk" notin ld and "libjavascriptcoregtk" notin ld, ld)
  var importa: seq[string]
  for f in walkFiles(root / "src" / "*.nim"):
    for l in readFile(f).splitLines():
      if l.strip().startsWith("import") and ("editor" in l or "gtk" in l.toLowerAscii): importa.add f & ": " & l
  rec("AC-184", "nessun file di src/ importa da editor/", importa.len == 0, importa.join("; "))

# 080:5:2 AC-185: la costruzione
block:
  for (ac, f) in [("AC-185", edRel), ("AC-185", edProva)]:
    rec(ac, "esiste " & f.extractFilename, fileExists(f), "manca")
    let (ld, _) = execCmdEx("ldd " & quoteShell(f))
    rec(ac, f.extractFilename & ": libwebkit2gtk-4.1 e libgtk-3, non la 4.0",
      "libwebkit2gtk-4.1" in ld and "libgtk-3" in ld and "libwebkit2gtk-4.0" notin ld, ld)
  rec("AC-185", "bcdd-editor accanto a bcdd", edRel.parentDir == bcdd.parentDir or bcdd == root / "bcdd", "")
  var piuRecente = fromUnix(0)
  for f in walkFiles(root / "editor" / "*.nim"): piuRecente = max(piuRecente, getLastModificationTime(f))
  for f in walkFiles(root / "editor" / "pagina" / "*"): piuRecente = max(piuRecente, getLastModificationTime(f))
  rec("AC-185", "gli editor non sono più vecchi dei sorgenti (rifare `nimble editor`)",
    fileExists(edRel) and fileExists(edProva) and getLastModificationTime(edRel) >= piuRecente and
    getLastModificationTime(edProva) >= piuRecente, "eseguibili vecchi")
  let nim = readFile(root / "BcddTool.nimble")
  let t = nim.find("task testeditor,")
  let bloccoT = if t >= 0: nim[t .. ^1] else: ""
  rec("AC-185", "testeditor lancia teditor con `passo` (codice d'uscita diverso da 0 se fallisce)",
    t >= 0 and "passo \"nim c -r" in bloccoT and "tests/teditor.nim" in bloccoT and "task editor," in nim and
    "proc passo(" in nim and "terminaNimble" in nim, "task mancante o senza passo")
  rec("AC-185", "task editor con -d:bcddEditorProva", "-d:bcddEditorProva" in nim and "--out:bcdd-editor " in nim, "")

# 080:5:3 AC-186: uso e casi che non aprono, senza display
block:
  let ambiente = envPulito()
  let uso = usoEditor() & "\n"
  proc senzaDisp(exe: string, args: seq[string], cwd = root): Res = runExe(exe, args, cwd, ambiente)
  for (exe, nome) in [(edRel, "release"), (edProva, "prova")]:
    for (etichetta, args) in [("--dir senza cartella", @["--dir"]), ("--dir a --dir a", @["--dir", "a", "--dir", "a"]),
        ("--x", @["--x", "--dir", "a"]), ("--dir=a", @["--dir=a"]), ("due NOMI", @["--dir", "a", "N1", "N2"]),
        ("NOME non valido", @["--dir", "a", "N-1"])]:
      let r = senzaDisp(exe, args)
      rec("AC-186", nome & " " & etichetta, r.code == 2 and r.errout == uso and r.output.len == 0,
        "codice " & $r.code & " stderr [" & cut(r.errout) & "]")
  # senza `--dir` si sceglie la cartella: senza display il messaggio è quello del display, non la riga d'uso
  for (exe, nome) in [(edRel, "release"), (edProva, "prova")]:
    for (etichetta, args) in [("nessun argomento", newSeq[string]()), ("solo NOME", @["Nome"]), ("--lang it", @["--lang", "it"])]:
      let r = senzaDisp(exe, args)
      rec("AC-186", nome & " " & etichetta & " senza display: dice del display", r.code == 2 and r.errout == "bcdd-editor: non riesco ad aprire il display\n" and r.output.len == 0,
        "codice " & $r.code & " stderr [" & cut(r.errout) & "]")
  for (exe, nome, figlio) in [(edRel, "release", "bcdd"), (edProva, "prova", "bcdd_prova")]:
    # editor da solo in una cartella
    let d = tmpBase / ("solo_" & nome)
    createDir d
    copyFile(exe, d / "bcdd-editor")
    setFilePermissions(d / "bcdd-editor", {fpUserExec, fpUserRead, fpUserWrite})
    let r = senzaDisp(d / "bcdd-editor", @["--dir", "prove/f3/luce"])
    rec("AC-186", nome & " senza bcdd accanto", r.code == 2 and r.errout == "bcdd-editor: non trovo bcdd in " & expandFilename(d) & "\n" and
      r.output.len == 0, "codice " & $r.code & " [" & cut(r.errout) & "]")
    discard figlio
  # cartella che non c'è, entità che non c'è
  let r1 = senzaDisp(edProva, @["--dir", "non_esiste"], root)
  rec("AC-186", "cartella che non c'è", r1.code == 2 and r1.errout == "bcdd-editor: cartella non trovata: non_esiste\n" and r1.output.len == 0, cut(r1.errout))
  let r2 = senzaDisp(edProva, @["--dir", "prove/f3/luce", "Inesistente"], root)
  rec("AC-186", "entità che non c'è", r2.code == 2 and r2.errout == "bcdd-editor: nessuna entità Inesistente in prove/f3/luce\n" and r2.output.len == 0, cut(r2.errout))
  # bcdd finti: nella cartella di lavoro c'è un solo x.csc
  let vero = runBcdd(@["check", "--json", "esempi/LuceScale.csc"]).output
  # A-4: uno `stato_di` mai visto e un tipo di blocco sconosciuto non fermano la lettura; il valore `profilo` è noto
  block:
    var j2 = parseJson(vero)
    for b in j2["blocchi"]:
      for g in b["garanzie"]: g["stato_di"] = %"altro"
    j2["blocchi"].add %*{"tipo": "FUTURO", "nome": "X", "intestazione_valida": true, "da": 90, "a": 91}
    rec("AC-186", "stato_di mai visto e blocco di tipo sconosciuto: la lettura riesce", leggiUscita("bcdd", "x.csc", $j2, 0).ok and "profilo" in statiDiNoti)
    rec("AC-186", "una forma 4 si rifiuta con il messaggio di versione", not leggiUscita("bcdd", "x.csc", vero.replace("\"versione\": 5", "\"versione\": 4"), 0).ok)
  let casiFinti = @[
    ("versione 4", vero.replace("\"versione\": 5", "\"versione\": 4"), "bcdd-check", "4"),
    ("versione 6", vero.replace("\"versione\": 5", "\"versione\": 6"), "bcdd-check", "6"),
    ("forma diversa", vero.replace("\"forma\": \"bcdd-check\"", "\"forma\": \"altro-check\""), "altro-check", "5"),
    ("non JSON", "ciao\n", "?", "?")]
  for (exe, nome, figlio) in [(edRel, "release", "bcdd"), (edProva, "prova", "bcdd_prova")]:
    for (etichetta, contenuto, forma, versione) in casiFinti:
      let d = tmpBase / ("finto_" & nome & "_" & etichetta.replace(" ", "_"))
      createDir d
      createDir d / "lavoro"
      writeFile(d / "lavoro" / "x.csc", "ENTITY X VERSION 0.1\n  PURPOSE \"x\"\nEND\n")
      copyFile(exe, d / "bcdd-editor")
      setFilePermissions(d / "bcdd-editor", {fpUserExec, fpUserRead, fpUserWrite})
      writeFile(d / "uscita.json", contenuto)
      writeFile(d / figlio, "#!/bin/sh\ncat '" & d / "uscita.json" & "'\nexit 0\n")
      setFilePermissions(d / figlio, {fpUserExec, fpUserRead, fpUserWrite})
      let r = senzaDisp(d / "bcdd-editor", @["--dir", d / "lavoro"], root)
      let atteso = "bcdd-editor conosce bcdd-check versione 5; " & expandFilename(d) / figlio & " risponde con forma " & forma &
        ", versione " & versione & ": non apro x.csc\n"
      rec("AC-186", nome & " bcdd finto: " & etichetta, r.code == 2 and r.errout == atteso and r.output.len == 0,
        "codice " & $r.code & " [" & cut(r.errout) & "] atteso [" & cut(atteso) & "]")
    let d = tmpBase / ("rotto_" & nome)
    createDir d
    createDir d / "lavoro"
    writeFile(d / "lavoro" / "x.csc", "ENTITY X VERSION 0.1\n  PURPOSE \"x\"\nEND\n")
    copyFile(exe, d / "bcdd-editor")
    setFilePermissions(d / "bcdd-editor", {fpUserExec, fpUserRead, fpUserWrite})
    writeFile(d / figlio, "#!/bin/sh\nprintf 'guasto di prova\\nseconda riga' >&2\nexit 3\n")
    setFilePermissions(d / figlio, {fpUserExec, fpUserRead, fpUserWrite})
    let r = senzaDisp(d / "bcdd-editor", @["--dir", d / "lavoro"], root)
    # un `check` che esce con un codice diverso da 0 e da 1 non ferma più l'avvio: il file è saltato e il caricamento continua (qui si ferma solo per il display
    # che manca: prima l'editor usciva con il messaggio di bcdd, «x.csc: guasto di prova…»)
    rec("AC-186", nome & " bcdd finto che fallisce (codice 3): il file è saltato (FS1), l'avvio prosegue e si ferma solo per il display", r.code == 2 and
      r.errout.startsWith("bcdd-editor: non riesco ad aprire il display") and "guasto di prova" notin r.errout, cut(r.errout))

# 080:6:0 AC-238: le forme della GRAMMATICA_F1 1.20 nel modello e nelle azioni: molteplicità di una parte, numeri con segno
block:
  let d = tmpBase / "w05"
  createDir d
  writeFile(d / "Sensore.csc", "ENTITY Sensore VERSION 0.1\n  STATUS HYPOTHESIS\n  PURPOSE \"s\"\nEND\n")
  writeFile(d / "Banco.csc", "ENTITY Banco VERSION 0.1\n  STATUS HYPOTHESIS\n  PURPOSE \"b\"\n  COMPOSED OF\n" &
    "    a : Sensore [1 .. 4]\n    b : Altro [2 .. 3]\nEND\n")
  let jb = jsonDi(@["--dir", ".", "Banco.csc"], d)
  let js = jsonDi(@["--dir", ".", "Sensore.csc"], d)
  let mw = buildBanco("w05", @[("Banco.csc", jb), ("Sensore.csc", js)])
  var molt: seq[string]
  for e in mw["entita"]:
    if e["nome"].getStr == "Banco":
      for p in e["parti"]: molt.add p["parte"].getStr & "=" & p["molteplicita"].getStr & (if p["trovata"].getBool: "+" else: "-")
  rec("AC-238", "il modello porta la molteplicità, anche di un posto la cui entità manca", molt == @["a=1 .. 4+", "b=2 .. 3-"], $molt)
  let raw = readFile(d / "Banco.csc")
  var err = ""
  let senzaA = togliParte(raw, jb, "Banco", "a", err)
  rec("AC-238", "si toglie un posto con la molteplicità", err == "" and "a : Sensore" notin senzaA and "b : Altro" in senzaA, err)
  err = ""
  let conC = aggiungiParte(raw, jb, "Banco", "c", "Sensore", err, "1 .. 2")
  rec("AC-238", "si scrive un posto con la molteplicità", err == "" and "    c : Sensore [1 .. 2]" in conC, err)
  let q = postoDiRiga("  a:B[2 .. 3]")
  rec("AC-238", "postoDiRiga legge e non legge", q.ok and q.parte == "a" and q.entita == "B" and q.molt == "2 .. 3" and
    not postoDiRiga("a : B [2 .. ]").ok and not postoDiRiga("a : B VERSION 0.1").ok, "")
  rec("AC-238", "valori con segno: Integer e Real sì, Duration no", validaValore("Integer", "-3", "") == "" and
    validaValore("Real", "-20.0", "") == "" and validaValore("Real", "--2", "") != "" and validaValore("Duration", "-2", "s") != "", "")

# 080:6:1 AC-210: il modello sulla luce delle scale
block:
  let luce = root / "prove" / "f3" / "luce"
  var caricati: seq[(string, JsonNode)]
  var nomi: seq[string]
  for f in walkFiles(luce / "*.csc"): nomi.add f.extractFilename
  nomi.sort()
  for f in nomi:
    let j = jsonDi(@["--dir", ".", f], luce)
    if j != nil: caricati.add (f, j)
  rec("AC-210", "tutti i file della luce si leggono", caricati.len == nomi.len and nomi.len >= 8, $caricati.len & "/" & $nomi.len)
  let m = buildBanco("luce", caricati)
  rec("AC-210", "lo stesso input dà lo stesso modello, byte per byte", $buildBanco("luce", caricati) == $m, "")
  proc ent(n: string): JsonNode =
    for e in m["entita"]:
      if e["nome"].getStr == n: return e
  let ls = ent("LuceScale")
  rec("AC-210", "LuceScale: esiste, con due parti e due connettori pubblici", ls != nil and ls["parti"].len == 2 and ls["offre"].len == 2 and ls["usa"].len == 0, "")
  if ls != nil:
    rec("AC-210", "LuceScale: un solo accoppiamento, Comando da pulsante a lampada",
      ls["accoppiamenti"].len == 1 and ls["accoppiamenti"][0]["csc"].getStr == "Comando" and
      ls["accoppiamenti"][0]["da"].getStr == "pulsante" and ls["accoppiamenti"][0]["a"].getStr == "lampada", $ls["accoppiamenti"])
    var pass: seq[string]
    for p in ls["passaggi"]: pass.add p["lato"].getStr & " " & p["csc"].getStr & " " & p["parte"].getStr
    rec("AC-210", "LuceScale: due passaggi, Pressione al pulsante e Luce alla lampada",
      pass.len == 2 and "OFFERS Pressione pulsante" in pass and "OFFERS Luce lampada" in pass, $pass)
    var liberiPubblici = 0
    for l in ls["liberi"]:
      if l["pubblico"].getBool: inc liberiPubblici
    rec("AC-210", "LuceScale: i connettori liberi sono due e sono quelli pubblici",
      ls["liberi"].len == 2 and liberiPubblici == 2 and ls["problemi"].len == 0, $ls["liberi"])
    rec("AC-210", "LuceScale: chiusa, nessun messaggio", ls["stato"].getStr == "chiusa" and ls["messaggi"].len == 0, ls["stato"].getStr)
  let pu = ent("Pulsante")
  rec("AC-210", "Pulsante: non scomposta", pu != nil and pu["stato"].getStr == "non_scomposta" and pu["parti"].len == 0, "")
  var comando: JsonNode
  for c in m["csc"]:
    if c["nome"].getStr == "Comando": comando = c
  rec("AC-210", "Comando: offerta da Pulsante, usata da Lampada (e da DaFuori, che la usa dal bordo)",
    comando != nil and $comando["offerta_da"] == "[\"Pulsante\"]" and "Lampada" in $comando["usata_da"], if comando != nil: $comando["usata_da"] else: "manca")
  let sp = ent("SenzaPulsante")
  rec("AC-210", "SenzaPulsante: zoppa, la lampada usa Comando e nessuno lo offre (E14)",
    sp != nil and sp["stato"].getStr == "zoppa" and sp["problemi"].len == 1 and sp["problemi"][0]["codice"].getStr == "E14" and
    sp["problemi"][0]["csc"].getStr == "Comando" and sp["problemi"][0]["parte"].getStr == "lampada" and
    sp["messaggi"].len == 1 and "Comando" in sp["messaggi"][0].getStr, if sp != nil: $sp["problemi"] & $sp["messaggi"] else: "manca")
  if sp != nil:
    rec("AC-210", "SenzaPulsante: Luce passa alla lampada",
      sp["passaggi"].len == 1 and sp["passaggi"][0]["parte"].getStr == "lampada" and sp["passaggi"][0]["csc"].getStr == "Luce", $sp["passaggi"])

# 080:6:2 AC-216: le composizioni della scheda, funzioni pure di edazioni, sui file della luce delle scale
block:
  let luce = root / "prove" / "f3" / "luce"
  proc caricaLuce(f: string): (string, JsonNode) = (readFile(luce / f), jsonDi(@["--dir", ".", f], luce))
  proc daTesto(t: string): JsonNode =
    ## check --json di un testo qualunque (scritto in una cartella a parte).
    let d = newWd0()
    writeFile(d / "x.csc", t)
    jsonDi(@["--dir", ".", "x.csc"], d)
  var err, idS: string
  # promessa nuova in un'entità che ne ha già una: la1 -> la2, dopo l'ultima promessa, VERIFY allineata sotto VERBAL
  block:
    let (raw, j) = caricaLuce("Lampada.csc")
    let r = aggiungiDich(raw, j, "ENTITY", "Lampada", Dich(genere: "promessa", frase: "Si spegne da sola", come: "INSPECTION", chi: "il registro"), err, idS)
    rec("AC-216", "promessa nuova: la2 dopo la1, VERIFY sotto VERBAL, il resto com'è",
      err == "" and idS == "la2" and r.splitLines() == (raw.replace("END\n", "  GUARANTEE la2: VERBAL \"Si spegne da sola\"\n" &
      "                 VERIFY BY INSPECTION \"il registro\"\nEND\n")).splitLines(), err & "\n" & r)
  # ipotesi nuova in una CSC che ha p1 e p-a1: p-a2, dopo l'ultima ipotesi
  block:
    let (raw, j) = caricaLuce("Pressione.csc")
    let r = aggiungiDich(raw, j, "CSC", "Pressione", Dich(genere: "ipotesi", frase: "Il pulsante non è guasto", come: "JUDGEMENT", chi: "l'operatore"), err, idS)
    rec("AC-216", "ipotesi nuova: p-a2 sotto p-a1, ASSUME allineata a GUARANTEE",
      err == "" and idS == "p-a2" and r.splitLines() == (raw.replace("END\n", "  ASSUME    p-a2: VERBAL \"Il pulsante non è guasto\"\n" &
      "                  VERIFY BY JUDGEMENT \"l'operatore\"\nEND\n")).splitLines(), err & "\n" & r)
  # senza promesse nel file: l'iniziale minuscola del nome (p1); l'ipotesi: p-a1
  block:
    let t = "CSC Pippo VERSION 0.1\n  PURPOSE \"x\"\n  EVENT IN a\nEND\n"
    let j = daTesto(t)
    let r1 = aggiungiDich(t, j, "CSC", "Pippo", Dich(genere: "promessa", frase: "F", come: "JUDGEMENT", chi: "C"), err, idS)
    rec("AC-216", "promessa nuova senza altre: id p1, prima di END", err == "" and idS == "p1" and r1.endsWith("  EVENT IN a\n  GUARANTEE p1: VERBAL \"F\"\n                VERIFY BY JUDGEMENT \"C\"\nEND\n"), r1)
    let r2 = aggiungiDich(r1, daTesto(r1), "CSC", "Pippo", Dich(genere: "ipotesi", frase: "F2", come: "INSPECTION", chi: "C2"), err, idS)
    rec("AC-216", "ipotesi nuova senza altre ipotesi: id p-a1", err == "" and idS == "p-a1" and r2.contains("  ASSUME    p-a1: VERBAL \"F2\"\n"), r2)
  # evento dopo l'ultimo evento; stato prima di END quando non ce n'è
  block:
    let (raw, j) = caricaLuce("Comando.csc")
    let r = aggiungiDich(raw, j, "CSC", "Comando", Dich(genere: "evento", id: "spegni", verso: "IN"), err, idS)
    rec("AC-216", "evento nuovo: dopo l'ultimo EVENT", err == "" and r.splitLines() == raw.replace("  EVENT OUT accendi\n", "  EVENT OUT accendi\n  EVENT IN spegni\n").splitLines(), err & r)
    let r2 = aggiungiDich(raw, j, "CSC", "Comando", Dich(genere: "stato", id: "durata", tipoDato: "Duration", valore: "60", unita: "s"), err, idS)
    rec("AC-216", "stato nuovo senza altri: prima di END", err == "" and r2.splitLines() == raw.replace("END\n", "  STATE durata : Duration INITIAL 60 s\nEND\n").splitLines(), err & r2)
    let (rawL, jL) = caricaLuce("Luce.csc")
    let r3 = aggiungiDich(rawL, jL, "CSC", "Luce", Dich(genere: "stato", id: "livello", tipoDato: "Integer", valore: "3"), err, idS)
    rec("AC-216", "stato nuovo: dopo l'ultimo STATE", err == "" and r3.splitLines() == rawL.replace("INITIAL false\n", "INITIAL false\n  STATE livello : Integer INITIAL 3\n").splitLines(), err & r3)
  # scopo; sostituzione di una promessa (id e rientro restano); togliere
  block:
    let (raw, j) = caricaLuce("Luce.csc")
    let r = cambiaScopo(raw, j, "CSC", "Luce", "La luce che si vede", err)
    rec("AC-216", "scopo cambiato: solo la riga PURPOSE", err == "" and r.splitLines()[1] == "  PURPOSE \"La luce che si vede\"" and
      r.splitLines().len == raw.splitLines().len and r.splitLines()[2 .. ^1] == raw.splitLines()[2 .. ^1] and r.splitLines()[0] == raw.splitLines()[0], r)
    let (rawP, jP) = caricaLuce("Pulsante.csc")
    let r2 = cambiaDich(rawP, jP, "ENTITY", "Pulsante", 5, "pu1", Dich(genere: "promessa", frase: "Ogni pressione accende", come: "JUDGEMENT", chi: "chi preme"), err)
    rec("AC-216", "promessa sostituita: id pu1 e rientro restano, due righe cambiate",
      err == "" and r2.splitLines() == (rawP.replace("\"A ogni pressione segue un accendi entro 0,1 s\"\n                 VERIFY BY INSPECTION \"pressioni e comandi registrati\"",
      "\"Ogni pressione accende\"\n                 VERIFY BY JUDGEMENT \"chi preme\"")).splitLines(), err & r2)
    let r3 = togliDich(rawP, jP, "ENTITY", "Pulsante", 5, "promessa", "pu1", err)
    rec("AC-216", "promessa tolta: le sue due righe se ne vanno", err == "" and r3.splitLines() == rawP.replace("  GUARANTEE pu1: VERBAL \"A ogni pressione segue un accendi entro 0,1 s\"\n                 VERIFY BY INSPECTION \"pressioni e comandi registrati\"\n", "").splitLines(), err & r3)
    let r4 = togliDich(rawP, jP, "ENTITY", "Pulsante", 4, "promessa", "pu1", err)
    rec("AC-216", "riga che non è più quella: rifiutato, niente testo", r4 == "" and err.len > 0, r4)
  # le righe che il modulo non conosce e il contratto
  block:
    let t = "CSC Canale VERSION 0.3\n  STATUS RATIFIED BY D-1\n  PURPOSE \"Un canale\"\n  CAPABILITY ricevi\n  EVENT OUT dato\n  GUARANTEE c1: VERBAL \"Ogni dato arriva una volta sola\"\n                VERIFY BY INSPECTION \"i dati registrati\"\n  -- un commento\n  GUARANTEE c2: VERBAL \"Su due\n    righe\"\n                VERIFY BY INSPECTION \"x\"\nEND\n"
    let j = daTesto(t)
    let b = bloccoDi(j, "CSC", "Canale")
    let note = dichiarazioniNote(j, b)
    var generi: seq[string]
    for d in note: generi.add d.genere & ":" & d.id & (if d.contratto: ":contratto" else: "")
    rec("AC-216", "le dichiarazioni note: scopo, evento e la promessa ratificata (contratto); CAPABILITY e la stringa su due righe no",
      generi == @["scopo:", "evento:dato", "promessa:c1:contratto", "promessa:c2:contratto"], $generi)
    let r = cambiaDich(t, j, "CSC", "Canale", 6, "c1", Dich(genere: "promessa", frase: "F", come: "JUDGEMENT", chi: "C"), err)
    rec("AC-216", "una promessa ratificata non si cambia dal modulo", r == "" and "contratto" in err, err)
    let tp = t.replace("  STATUS RATIFIED BY D-1\n", "").replace("  GUARANTEE c2", "  GUARANTEE c2 DETAILS c1")
    let jp = daTesto(tp)
    var g2: seq[string]
    for d in dichiarazioniNote(jp, bloccoDi(jp, "CSC", "Canale")): g2.add d.genere & ":" & d.id
    rec("AC-216", "senza STATUS: una promessa con DETAILS e una su più righe non sono conosciute", "promessa:c1" in g2 and "promessa:c2" notin g2, $g2)
  # i campi: frase, nome, valore
  block:
    let (raw, j) = caricaLuce("Comando.csc")
    discard aggiungiDich(raw, j, "CSC", "Comando", Dich(genere: "promessa", frase: "dice \"no\"", come: "JUDGEMENT", chi: "x"), err, idS)
    rec("AC-216", "frase con virgolette: rifiutata", err.len > 0, err)
    discard aggiungiDich(raw, j, "CSC", "Comando", Dich(genere: "promessa", frase: "a", come: "JUDGEMENT", chi: "riga\nsecond"), err, idS)
    rec("AC-216", "verifica su due righe: rifiutata", err.len > 0, err)
    discard aggiungiDich(raw, j, "CSC", "Comando", Dich(genere: "evento", id: "END", verso: "IN"), err, idS)
    rec("AC-216", "evento chiamato END (parola riservata): rifiutato", "riservata" in err, err)
    discard aggiungiDich(raw, j, "CSC", "Comando", Dich(genere: "evento", id: "accendi", verso: "IN"), err, idS)
    rec("AC-216", "evento con un nome già usato: rifiutato", "già" in err, err)
    discard aggiungiDich(raw, j, "CSC", "Comando", Dich(genere: "stato", id: "n", tipoDato: "Integer", valore: "tre"), err, idS)
    rec("AC-216", "stato Intero con valore «tre»: rifiutato", err.len > 0, err)
    discard aggiungiDich(raw, j, "CSC", "Comando", Dich(genere: "stato", id: "n", tipoDato: "Duration", valore: "5", unita: "min"), err, idS)
    rec("AC-216", "stato Durata con unità «min»: rifiutato", err.len > 0, err)
    let (rawE, jE) = caricaLuce("Lampada.csc")
    discard aggiungiDich(rawE, jE, "ENTITY", "Lampada", Dich(genere: "evento", id: "x", verso: "IN"), err, idS)
    rec("AC-216", "un'entità non ha eventi: rifiutato", err.len > 0, err)
  # ogni tipo di stato: scritto, riletto da check senza errori e riletto dal modulo con gli stessi valori
  block:
    var t = "CSC Giro VERSION 0.1\n  PURPOSE \"x\"\nEND\n"
    var ok = true
    var perche = ""
    for (nome, tipo, valore, unita) in [("a", "Boolean", "true", ""), ("b", "Integer", "42", ""), ("c", "Real", "0.5", ""),
        ("d", "String", "ciao come va", ""), ("e", "Duration", "250", "ms"), ("f", "String", "", "")]:
      let j = daTesto(t)
      let r = aggiungiDich(t, j, "CSC", "Giro", Dich(genere: "stato", id: nome, tipoDato: tipo, valore: valore, unita: unita), err, idS)
      if err.len > 0:
        ok = false
        perche &= nome & ": " & err & "\n"
        break
      t = r
    let j = daTesto(t)
    var riletti: seq[string]
    for d in dichiarazioniNote(j, bloccoDi(j, "CSC", "Giro")):
      if d.genere == "stato": riletti.add d.id & "/" & d.tipoDato & "/" & d.valore & "/" & d.unita
    rec("AC-216", "sei stati dei cinque tipi: scritti, e riletti con gli stessi valori",
      ok and riletti == @["a/Boolean/true/", "b/Integer/42/", "c/Real/0.5/", "d/String/ciao come va/", "e/Duration/250/ms", "f/String//"], perche & $riletti)
    rec("AC-216", "il risultato passa `bcdd check` senza errori", j["rapporto"]["errori"].len == 0, $j["rapporto"]["errori"])

# 080:6:3 AC-220 e AC-221: la casella di testo e Nuova versione, funzioni pure e modello
block:
  let luce = root / "prove" / "f3" / "luce"
  let ratDir = root / "prove" / "f3b" / "ratify"
  var err = ""
  let raw = readFile(luce / "Luce.csc")
  let rl = raw.splitLines()
  # AC-220: sostituisciTesto
  let r1 = sostituisciTesto(raw, 1, 1, "CSC Luce VERSION 0.1", "CSC Luce VERSION 0.2", err)
  rec("AC-220", "versione nell'intestazione: cambia solo la riga 1", err == "" and r1 == raw.replace("CSC Luce VERSION 0.1", "CSC Luce VERSION 0.2"), err & r1)
  let rawC = raw.replace("\n", "\r\n")
  let r2 = sostituisciTesto(rawC, 1, 1, "CSC Luce VERSION 0.1", "CSC Luce VERSION 0.3", err)
  rec("AC-220", "file con CRLF: la riga nuova ha CRLF, il resto uguale", err == "" and r2 == rawC.replace("CSC Luce VERSION 0.1", "CSC Luce VERSION 0.3"), err)
  let r3 = sostituisciTesto(raw, 3, 3, rl[2], "", err)
  rec("AC-220", "casella vuota: la riga se ne va, il resto uguale", err == "" and r3.splitLines() == rl[0 .. 1] & rl[3 .. ^1], err & r3)
  let r4 = sostituisciTesto(raw, 3, 3, rl[2], "  STATE accesa : Boolean INITIAL false\n  STATE spenta : Boolean INITIAL true\n", err)
  rec("AC-220", "una riga diventa due (il fine riga in fondo non fa una riga vuota)",
    err == "" and r4.splitLines() == rl[0 .. 2] & @["  STATE spenta : Boolean INITIAL true"] & rl[3 .. ^1], err & r4)
  err = ""
  let r5 = sostituisciTesto(raw, 1, 1, "CSC Altra VERSION 0.1", "CSC Altra VERSION 0.2", err)
  rec("AC-220", "righe non più quelle che la persona aveva davanti: rifiutato, niente testo", r5 == "" and "cambiate nel frattempo" in err, err)
  err = ""
  let r6 = sostituisciTesto(raw, 1, 99, rl[0], "x", err)
  rec("AC-220", "righe che non ci sono: rifiutato", r6 == "" and err.len > 0, err)
  # AC-220: il modello dà a ogni riga la sua dichiarazione
  block:
    let j16 = jsonDi(@["--dir", ".", "16_scenario.csc"], root / "prove")
    let m = buildBanco("p", @[("16_scenario.csc", j16)])
    var ranges: Table[int, (int, int)]
    for r in m["csc"][0]["scheda"]["righe"]:
      if r.hasKey("ca"): ranges[r["n"].getInt] = (r["ca"].getInt, r["cb"].getInt)
    rec("AC-220", "la casella: CAPABILITY la sua riga; uno SCENARIO arriva fino ai suoi passi; l'intestazione approvata del connettore non ha casella (D-236)",
      not ranges.hasKey(4) and ranges.getOrDefault(8) == (8, 8) and ranges.getOrDefault(26) == (26, 30) and ranges.getOrDefault(28) == (26, 30), $ranges)
    rec("AC-220", "la riga END non apre la casella", not ranges.hasKey(m["csc"][0]["scheda"]["righe"][m["csc"][0]["scheda"]["righe"].len - 1]["n"].getInt), "")
  block:
    let jl = jsonDi(@["--dir", ".", "LuceScale.csc"], luce)
    let m = buildBanco("l", @[("LuceScale.csc", jl)])
    var ranges: Table[int, (int, int)]
    for r in m["entita"][0]["scheda"]["righe"]:
      if r.hasKey("ca"): ranges[r["n"].getInt] = (r["ca"].getInt, r["cb"].getInt)
    rec("AC-220", "COMPOSED OF e le sue parti sono una sola dichiarazione; l'intestazione di un'entità è la sua riga sola", ranges.getOrDefault(1) == (1, 1) and ranges.getOrDefault(5) == (5, 7) and ranges.getOrDefault(7) == (5, 7), $ranges)
  # AC-221: numeri, composizione, errori
  rec("AC-221", "il numero proposto: 0.1 -> 0.2, 1.9 -> 1.10, 2 -> 3, 0.1.2 -> 0.1.3; un numero non puntato non ne ha",
    versioneSuccessiva("0.1") == "0.2" and versioneSuccessiva("1.9") == "1.10" and versioneSuccessiva("2") == "3" and
    versioneSuccessiva("0.1.2") == "0.1.3" and versioneSuccessiva("v1") == "" and not versioneValida("0..1") and not versioneValida("1."), "")
  let dR = newWd0()
  copyFile(luce / "Luce.csc", dR / "Luce.csc")
  discard runExe(bcddProva, @["ratify", "Luce.csc", "D-1"], dR)
  let rawR = readFile(dR / "Luce.csc")
  let jR = jsonDi(@["--dir", ".", "Luce.csc"], dR)
  let attesaR = "-- VERSION 0.2: Anche a metà\n" & rawR.replace("VERSION 0.1", "VERSION 0.2").replace("STATUS RATIFIED BY D-1", "STATUS HYPOTHESIS")
  err = ""
  let v1 = nuovaVersione(rawR, jR, "CSC", "Luce", "0.2", "Anche a metà", @[], err)
  rec("AC-221", "connettore approvato: commento sopra l'intestazione, numero nuovo, STATUS HYPOTHESIS, il resto uguale", err == "" and v1 == attesaR and "RATIFIED" in rawR, err & v1)
  let dV = newWd0()
  writeFile(dV / "Luce.csc", v1)
  let chk = runExe(bcdd, @["check", "--dir", ".", "Luce.csc"], dV)
  rec("AC-221", "il risultato passa `bcdd check` senza errori", chk.code == 0 and "esito: nessun errore" in chk.output, cut(chk.output))
  for (num, frase, quale) in [("0.1", "x", "numero uguale"), ("0..2", "x", "numero malformato"), ("0.2", "  ", "frase vuota"), ("0.2", "a\nb", "frase su due righe")]:
    err = ""
    let r = nuovaVersione(rawR, jR, "CSC", "Luce", num, frase, @[], err)
    rec("AC-221", quale & ": rifiutato, niente testo", r == "" and err.len > 0, err)
  err = ""
  let rId = nuovaVersione(rawR, jR, "CSC", "Luce", "0.2", "x", @["l1"], err)
  rec("AC-221", "una riga che non ha una sua decisione (l1 è contratto per l'intestazione): rifiutato", rId == "" and err.len > 0, err)
  # un'entità con una riga approvata con una sua decisione
  let rawE = readFile(ratDir / "Due.a1.dopo.csc")
  let jE = jsonDi(@["--dir", ".", "Due.a1.dopo.csc"], ratDir)
  err = ""
  let e0 = nuovaVersione(rawE, jE, "ENTITY", "Altra", "0.2", "x", @[], err)
  rec("AC-221", "entità, nessuna riga scelta: solo commento e numero; a1 resta approvata",
    err == "" and e0 == rawE.replace("ENTITY Altra VERSION 0.1", "-- VERSION 0.2: x\nENTITY Altra VERSION 0.2"), err & e0)
  let e1 = nuovaVersione(rawE, jE, "ENTITY", "Altra", "0.2", "x", @["a1"], err)
  rec("AC-221", "entità, a1 scelta: a1 torna STATUS HYPOTHESIS",
    err == "" and e1 == rawE.replace("ENTITY Altra VERSION 0.1", "-- VERSION 0.2: x\nENTITY Altra VERSION 0.2").replace("a1 STATUS RATIFIED BY D-1:", "a1 STATUS HYPOTHESIS:"), err & e1)
  # il modello: il bottone c'è dove serve, con l'elenco; la scheda sa che la versione è nuova
  let mR = buildBanco("r", @[("Luce.csc", jR)])
  let nvR = mR["csc"][0]["scheda"]["nv"]
  rec("AC-221", "il modello: connettore approvato ha nv (proposta 0.2, intestazione sì, elenco vuoto); non è ancora una versione nuova",
    nvR.kind == JObject and nvR["proposta"].getStr == "0.2" and nvR["intestazione"].getBool and nvR["righe"].len == 0 and not mR["csc"][0]["scheda"]["versione_nuova"].getBool, $nvR)
  let jVn = jsonDi(@["--dir", ".", "Luce.csc"], dV)
  let mV = buildBanco("v", @[("Luce.csc", jVn)])
  rec("AC-221", "il modello: dopo Nuova versione il bottone non c'è e la scheda dice «nuova versione»",
    mV["csc"][0]["scheda"]["nv"].kind == JNull and mV["csc"][0]["scheda"]["versione_nuova"].getBool, "")
  let mE = buildBanco("e", @[("Due.a1.dopo.csc", jE)])
  var nvE: JsonNode
  for e in mE["entita"]:
    if e["nome"].getStr == "Altra": nvE = e["scheda"]["nv"]
  rec("AC-221", "il modello: l'entità con a1 approvata ha il bottone, e a1 è nell'elenco", nvE != nil and nvE.kind == JObject and nvE["righe"].len == 1 and nvE["righe"][0]["id"].getStr == "a1" and not nvE["intestazione"].getBool, $nvE)
  # la forma `GUARANTEE l1 STATUS HYPOTHESIS:` che Nuova versione lascia alla riga rimessa da approvare si cambia ancora con il modulo
  block:
    let txt = rawR.replace("STATUS RATIFIED BY D-1\n  PURPOSE", "STATUS HYPOTHESIS\n  PURPOSE").replace("GUARANTEE l1:", "GUARANTEE l1 STATUS RATIFIED BY D-9:")
    let dd = newWd0()
    writeFile(dd / "x.csc", txt)
    err = ""
    let t3 = nuovaVersione(txt, jsonDi(@["--dir", ".", "x.csc"], dd), "CSC", "Luce", "0.2", "y", @["l1"], err)
    let dd2 = newWd0()
    writeFile(dd2 / "x.csc", t3)
    let jt = jsonDi(@["--dir", ".", "x.csc"], dd2)
    var trovata = false
    for d in dichiarazioniNote(jt, bloccoDi(jt, "CSC", "Luce")):
      if d.genere == "promessa" and d.id == "l1" and not d.contratto: trovata = true
    rec("AC-221", "la riga rimessa da approvare (`GUARANTEE l1 STATUS HYPOTHESIS:`) il modulo la conosce", err == "" and "l1 STATUS HYPOTHESIS:" in t3 and trovata, err & t3)

# 080:6:4 AC-222: la scelta grafica e la memoria dei check (P5), funzioni pure di edbcdd
block:
  # i display: ssh -X e -Y danno host:N, il locale è :N
  rec("AC-222", "display di rete (localhost:10.0, 192.168.1.5:0, host:0) = remoto", displayRemoto("localhost:10.0") and displayRemoto("192.168.1.5:0") and displayRemoto("host:0"), "")
  rec("AC-222", "display locale (:0, :77.0, unix:0, vuoto) = non remoto", not displayRemoto(":0") and not displayRemoto(":77.0") and not displayRemoto("unix:0") and not displayRemoto(""), "")
  let casi = [
    # (WEBKIT_DISABLE_COMPOSITING_MODE, BCDD_EDITOR_COMPOSITING, DISPLAY) -> (politica, remoto)
    (("", "", ":0"), (pgSpenta, false)),                      # locale: composizione spenta
    (("", "", "localhost:10.0"), (pgPredefinita, true)),      # ssh: la composizione resta com'è (accesa)
    (("", "", ""), (pgSpenta, false)),                        # senza display: locale
    (("1", "", ":0"), (pgPredefinita, false)),                # la variabile di WebKit nell'ambiente: non si tocca niente
    (("1", "off", "localhost:10.0"), (pgPredefinita, true)),  # ... e vince su tutto
    (("0", "on", ":0"), (pgPredefinita, false)),              # anche «0»: è presente, decide chi l'ha messa
    (("", "on", ":0"), (pgAccesa, false)),                    # la variabile dell'editor vince sulla rilevazione
    (("", "off", "localhost:10.0"), (pgSpenta, true)),
    (("", "ON", ":0"), (pgAccesa, false)),                    # maiuscole ammesse
    (("", "auto", "localhost:10.0"), (pgPredefinita, true)),
    (("", "auto", ":0"), (pgSpenta, false)),
    (("", "boh", ":0"), (pgSpenta, false)),                   # un valore sconosciuto vale auto
    (("", "boh", "localhost:10.0"), (pgPredefinita, true))]
  var sbagliati: seq[string]
  for (ing, att) in casi:
    let r = sceltaGrafica(ing[0], ing[1], ing[2])
    if (r.politica, r.remoto) != att: sbagliati.add $ing & " -> " & $(r.politica, r.remoto) & " invece di " & $att
  rec("AC-222", "la tabella delle precedenze: variabile WebKit, poi BCDD_EDITOR_COMPOSITING, poi il display (13 casi)", sbagliati.len == 0, sbagliati.join("; "))
  rec("AC-225", "metodo di input: xim senza server XIM passa al contesto semplice, il resto non si tocca",
    metodoInput("xim", "@im=none") == "gtk-im-context-simple" and metodoInput("xim", "") == "gtk-im-context-simple" and
    metodoInput("xim", "@im=ibus") == "" and metodoInput("ibus", "@im=none") == "" and metodoInput("", "@im=none") == "", "")
  # la memoria dei check: mai un risultato più vecchio della cartella
  var m: MemoCheck
  let j1 = %*{"v": 1}
  let j2 = %*{"v": 2}
  rec("AC-223", "memoria vuota: niente", m.daMemoria("D1", "A.csc") == nil, "")
  m.ricorda("D1", "D1", "A.csc", j1)
  rec("AC-223", "stessa cartella: il check si ritrova", m.daMemoria("D1", "A.csc") == j1 and m.daMemoria("D1", "B.csc") == nil, "")
  rec("AC-223", "la cartella è cambiata (un'altra impronta): niente, e la memoria è vuota", m.daMemoria("D2", "A.csc") == nil and m.voci.len == 0, "")
  m.ricorda("D2", "D3", "A.csc", j2)
  rec("AC-223", "la cartella è cambiata mentre bcdd lavorava: il risultato non si ricorda", m.daMemoria("D2", "A.csc") == nil and m.daMemoria("D3", "A.csc") == nil, "")
  m.ricorda("D3", "D3", "A.csc", j2)
  rec("AC-223", "dopo un'altra scrittura e il ritorno alla cartella di prima (come «Torna indietro») il vecchio risultato non c'è più",
    m.daMemoria("D3", "A.csc") == j2 and m.daMemoria("D1", "A.csc") == nil, "")
  m.ricorda("D9", "D9", "A.csc", j1)
  rec("AC-223", "un'impronta mai letta non entra nella memoria di un'altra", m.daMemoria("D3", "A.csc") == nil and m.voci.len == 0, "")

# 080:7:1 Con la finestra
const
  luceScaleAttesa = "ENTITY LuceScale VERSION 0.1\n  PURPOSE \"La luce delle scale\"\n  OFFERS Pressione\n  OFFERS Luce\n  COMPOSED OF\n    pulsante : Pulsante\n    lampada : Lampada\nEND\n"
  pulsanteAttesa = "ENTITY Pulsante VERSION 0.1\n  PURPOSE \"Il pulsante di un piano\"\n  OFFERS Pressione\n  OFFERS Comando\nEND\n"
  lampadaAttesa = "ENTITY Lampada VERSION 0.1\n  PURPOSE \"La lampada delle scale\"\n  OFFERS Luce\n  USES Comando\nEND\n"
  clicLuce = "@b-nuova|=f-nome:LuceScale|=f-scopo:La luce delle scale|@f-ok|" &
    "@b-pubblico|=f-csc:Pressione|=f-lato:OFFERS|@f-ok|@b-pubblico|=f-csc:Luce|=f-lato:OFFERS|@f-ok|@b-scomponi|" &
    "@b-parte|=f-parte:pulsante|=f-tipo:|=f-nuova:Pulsante|=f-scopo:Il pulsante di un piano|@f-ok|" &
    "@b-parte|=f-parte:lampada|=f-tipo:|=f-nuova:Lampada|=f-scopo:La lampada delle scale|@f-ok|" &
    "@b-passa|=f-passa:OFFERS Pressione|=f-parte:pulsante|@f-ok|@b-passa|=f-passa:OFFERS Luce|=f-parte:lampada|@f-ok|" &
    "@b-connettore|=f-csc:Comando|=f-offre:pulsante|=f-usa:lampada|@f-ok"

proc apriEPronto(s: var Sess, args: seq[string], cwd: string, extra: seq[(string, string)] = @[]): bool =
  s.avviaEditor(args, cwd, extra)
  attendi(s.trace, "pagina 1", 20)

if not xvfbOk:
  for ac in ["AC-211", "AC-212", "AC-213", "AC-215", "AC-217", "AC-218", "AC-219", "AC-220", "AC-221", "AC-222", "AC-223", "AC-224", "AC-196"]: senzaXvfb(ac, "sessione con Xvfb")
else:
  # --- AC-211: la luce delle scale costruita da una cartella vuota, con i clic
  block:
    let d = newWd0()
    var s = nuovaSessione()
    s.avviaEditor(@["--dir", d], root, @[("BCDD_EDITOR_PROVA_CLIC", clicLuce)])
    let fine = attendi(s.trace, "pagina 9", 40)
    rec("AC-211", "i nove disegni (apertura e otto azioni)", fine, cut(leggiSe(s.dir / "errori")) & " " & cut(leggiSe(s.trace), 600))
    sleep(300)
    raccogli(s)
    proc righeDi(f: string): seq[string] = leggiSe(d / f).splitLines()
    rec("AC-211", "LuceScale.csc riga per riga", righeDi("LuceScale.csc") == luceScaleAttesa.splitLines(), leggiSe(d / "LuceScale.csc"))
    rec("AC-211", "Pulsante.csc riga per riga", righeDi("Pulsante.csc") == pulsanteAttesa.splitLines(), leggiSe(d / "Pulsante.csc"))
    rec("AC-211", "Lampada.csc riga per riga", righeDi("Lampada.csc") == lampadaAttesa.splitLines(), leggiSe(d / "Lampada.csc"))
    let rif = newWd0()
    for n in ["Pressione", "Luce", "Comando"]:
      discard runExe(bcdd, @["new", n], rif)
      rec("AC-211", n & ".csc è quello di `bcdd new " & n & "`", leggiSe(d / (n & ".csc")) == leggiSe(rif / (n & ".csc")) and fileExists(d / (n & ".csc")), "")
    var nomi: seq[string]
    for f in walkFiles(d / "*"): (if not f.endsWith(".prima"): nomi.add f.extractFilename)
    nomi.sort()
    rec("AC-211", "nella cartella solo i sei file attesi", nomi == @["Comando.csc", "Lampada.csc", "Luce.csc", "LuceScale.csc", "Pressione.csc", "Pulsante.csc"], $nomi)
    let pag = paginaN(s, 9)
    rec("AC-211", "alla fine lo stato è «Chiusa»", "stato: Chiusa" in pag, cut(pag[max(0, pag.len - 300) .. ^1]))
    let chk = runExe(bcdd, @["check", "--dir", ".", "LuceScale.csc"], d)
    rec("AC-211", "bcdd check sul risultato: nessun errore", chk.code == 0 and "esito: nessun errore" in chk.output, cut(chk.output))
    s.finisci()

  # --- AC-212: nessuna scrittura senza azione, e la rilettura quando la finestra torna attiva
  block:
    let d = copiaCartella(root / "prove" / "f3" / "luce")
    var s = nuovaSessione()
    let pronto = apriEPronto(s, @["--dir", d, "LuceScale"], root)
    rec("AC-212", "la finestra si apre", pronto, cut(leggiSe(s.dir / "errori")))
    if pronto:
      let w = trovaFinestra(display, "BCDD editor")
      let prima = fotografia(d)
      sleep(1500)
      let pag1 = paginaN(s, 1)
      rec("AC-212", "la pagina mostra LuceScale e lo stato «Chiusa»", "LuceScale" in pag1 and "stato: Chiusa" in pag1, cut(pag1[max(0, pag1.len - 200) .. ^1]))
      focusAltrove(display, w)
      sleep(800)
      rec("AC-212", "fuori e ritorno senza cambiamenti: nessun disegno nuovo e «nessun cambiamento»",
        nDisegni(s) == 1 and attendi(s.trace, "controllato", 5), $nDisegni(s))
      rec("AC-212", "nessuna scrittura: file, contenuti e date di modifica uguali, nessun file nuovo", fotografia(d) == prima, "cartella cambiata")
      let nuovoTesto = leggiSe(d / "LuceScale.csc").replace("La luce delle scale", "La luce dei corridoi")
      writeFile(d / "LuceScale.csc", nuovoTesto)
      let dopoModifica = fotografia(d)
      focusAltrove(display, w)
      let ridisegnata = attendi(s.trace, "pagina 2", 10)
      rec("AC-212", "il file cambiato fuori: al ritorno la pagina si ridisegna col testo nuovo", ridisegnata and "La luce dei corridoi" in paginaN(s, 2), cut(paginaN(s, 2)))
      rec("AC-212", "la rilettura non scrive niente", fotografia(d) == dopoModifica, "cartella cambiata")
      raccogli(s)
      rec("AC-212", "nei lanci solo check (nessun save, nessun new senza un'azione)", azioniLanci(s).allIt(it == "check") and nLanci(s) >= 8, $azioniLanci(s))
    s.finisci()

  # --- AC-213: un'azione rifiutata non scrive niente e lo dice; il tema
  block:
    let d = copiaCartella(root / "prove" / "f3" / "luce")
    let prima = fotografia(d)
    var s = nuovaSessione()
    s.avviaEditor(@["--dir", d, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC",
      "@b-nuova|=f-nome:Lampada|=f-scopo:duplicata|@f-ok|@b-tema|@b-nuova|=f-nome:Nuova1|=f-scopo:una prova|@f-ok")])
    let fine = attendi(s.trace, "pagina 3", 30)
    rec("AC-213", "tre disegni", fine, cut(leggiSe(s.dir / "errori")) & cut(leggiSe(s.trace), 500))
    let pag2 = paginaN(s, 2)
    rec("AC-213", "il nome già usato: «Non riuscito» e il messaggio", "Non riuscito" in pag2 and "è già usato" in pag2, cut(pag2[max(0, pag2.len - 300) .. ^1]))
    raccogli(s)
    rec("AC-213", "nessun save per l'azione rifiutata: un solo save, quello della seconda", azioniLanci(s).count("save") == 1, $azioniLanci(s))
    var attesa = prima
    attesa["Nuova1.csc"] = ("ENTITY Nuova1 VERSION 0.1\n  PURPOSE \"una prova\"\nEND\n", fromUnix(0))
    let dopo = fotografia(d)
    var uguali = dopo.len == attesa.len
    for k, v in attesa:
      if k notin dopo: uguali = false
      elif k == "Nuova1.csc": uguali = uguali and dopo[k][0] == v[0]
      else: uguali = uguali and dopo[k] == v
    rec("AC-213", "Lampada.csc e gli altri uguali; Nuova1.csc è l'unico file nuovo, col testo atteso", uguali, $toSeq(dopo.keys))
    let pag3 = paginaN(s, 3)
    rec("AC-213", "il tema: dopo il clic sull'interruttore la pagina è nel tema giorno", "tema=tema-giorno" in pag3, cut(pag3[max(0, pag3.len - 120) .. ^1]))
    rec("AC-213", "all'avvio il tema è notte", "tema=tema-notte" in paginaN(s, 2), cut(pag2[max(0, pag2.len - 120) .. ^1]))
    s.finisci()

  # --- AC-248: un nome che su Windows indica un dispositivo non crea una CSC, su nessun sistema (come `bcdd new`)
  block:
    let d = copiaCartella(root / "prove" / "f3" / "luce")
    let prima = fotografia(d)
    var s = nuovaSessione()
    s.avviaEditor(@["--dir", d, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC", "@b-nuova|=f-nome:Con|=f-scopo:una prova|@f-ok")])
    let fine = attendi(s.trace, "pagina 2", 30)
    let p2 = paginaN(s, 2)
    rec("AC-248", "nuova entità «Con»: rifiutata con il messaggio del dispositivo", fine and "Non riuscito" in p2 and "Windows lo riserva per sé" in p2, cut(p2[max(0, p2.len - 300) .. ^1]))
    raccogli(s)
    rec("AC-248", "nessun save e la cartella identica", azioniLanci(s).count("save") == 0 and fotografia(d) == prima, $azioniLanci(s))
    s.finisci()

  # --- AC-224: collegare due entità libere: l'elenco con i lati, «Collega a…» con una e con due righe, i rifiuti, Annulla
  block:
    let luce = root / "prove" / "f3" / "luce"
    let lampada0 = readFile(luce / "Lampada.csc")
    let pulsante0 = readFile(luce / "Pulsante.csc")
    proc sess(entita, clic: string, attesa: string): (string, Sess, Table[string, (string, Time)]) =
      let d = copiaCartella(luce)
      let prima = fotografia(d)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, entita], root, @[("BCDD_EDITOR_PROVA_CLIC", clic)])
      discard attendi(s.trace, attesa, 30)
      sleep(300)
      raccogli(s)
      (d, s, prima)
    # una riga: Pulsante si collega a Lampada con Luce (di Lampada, che offre): Pulsante prende USES Luce, nient'altro cambia
    block:
      var (d, s, prima) = sess("Pulsante", "@b-collega|=f-altra:Lampada|=f-conn:b:OFFERS:Luce|@f-ok|@f-ok", "pagina 2")
      let nuovo = pulsante0.replace("  OFFERS Comando\n", "  OFFERS Comando\n  USES Luce\n")
      rec("AC-224", "Collega a… con una riga: solo Pulsante.csc cambia (USES Luce), riga per riga",
        nuovo != pulsante0 and readFile(d / "Pulsante.csc").splitLines() == nuovo.splitLines() and readFile(d / "Lampada.csc") == lampada0 and not fileExists(d / "Luce.csc.prima"), readFile(d / "Pulsante.csc"))
      rec("AC-224", "un solo save, nessun new", azioniLanci(s).count("save") == 1 and azioniLanci(s).count("new") == 0, $azioniLanci(s))
      s.finisci()
    # due righe e CSC nuova: Allarme lo offre Lampada, lo usa Pulsante; bcdd new, due save; poi Annulla riporta i due file, Allarme.csc resta
    block:
      let clic = "@b-collega|=f-altra:Lampada|=f-conn:|=f-csc:Allarme|=f-chi:Lampada|@f-ok|@f-ok"
      var (d, s, prima) = sess("Pulsante", clic, "pagina 2")
      let lamp = lampada0.replace("  OFFERS Luce\n", "  OFFERS Luce\n  OFFERS Allarme\n")
      let puls = pulsante0.replace("  OFFERS Comando\n", "  OFFERS Comando\n  USES Allarme\n")
      let rif = newWd0()
      discard runExe(bcdd, @["new", "Allarme"], rif)
      rec("AC-224", "Collega a… con due righe: OFFERS Allarme in Lampada, USES Allarme in Pulsante, riga per riga",
        readFile(d / "Lampada.csc").splitLines() == lamp.splitLines() and readFile(d / "Pulsante.csc").splitLines() == puls.splitLines(), readFile(d / "Lampada.csc") & readFile(d / "Pulsante.csc"))
      rec("AC-224", "Allarme.csc è quello di `bcdd new Allarme`; azioni: new e due save", leggiSe(d / "Allarme.csc") == leggiSe(rif / "Allarme.csc") and fileExists(d / "Allarme.csc") and
        azioniLanci(s).count("new") == 1 and azioniLanci(s).count("save") == 2, $azioniLanci(s))
      s.finisci()
      var (d2, s2, prima2) = sess("Pulsante", clic & "|@b-annulla|@f-ok", "pagina 3")
      rec("AC-224", "Annulla copre i due file: Lampada.csc e Pulsante.csc come prima, Allarme.csc resta",
        readFile(d2 / "Lampada.csc") == lampada0 and readFile(d2 / "Pulsante.csc") == pulsante0 and fileExists(d2 / "Allarme.csc") and azioniLanci(s2).count("save") == 4, $azioniLanci(s2))
      s2.finisci()
    # lato uguale e già collegate: nessuna conferma, il messaggio nel modulo, nessuna scrittura
    block:
      var (d, s, prima) = sess("Pulsante", "@b-collega|=f-altra:LuceScale|=f-conn:a:OFFERS:Pressione|@f-ok|?f-err|=f-altra:Lampada|=f-conn:a:OFFERS:Comando|@f-ok|?f-err", "sonda Q:f-err")
      sleep(800)
      raccogli(s)
      let sonde = leggiSe(s.trace).splitLines().filterIt("sonda Q:" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])
      rec("AC-224", "stesso lato: «LuceScale offre già Pressione: due entità che offrono non si collegano»", sonde.len >= 1 and "LuceScale offre già Pressione: due entità che offrono non si collegano" in sonde[0], $sonde)
      rec("AC-224", "già collegate: lo dice e non scrive", sonde.len >= 2 and "Pulsante e Lampada sono già collegate su Comando" in sonde[^1], $sonde)
      rec("AC-224", "nessuna scrittura: file uguali, nessun save né new", fotografia(d) == prima and azioniLanci(s).count("save") == 0 and azioniLanci(s).count("new") == 0, $azioniLanci(s))
      s.finisci()
    # l'elenco in «+ Connettore pubblico»: chi offre e chi usa; scegliere Luce propone «Usa» e scrive USES Luce
    block:
      var (d, s, prima) = sess("Pulsante", "@b-pubblico|?f-el-Luce|?f-el-Comando|?f-el-Pressione|@f-el-Luce|!f-csc|@f-ok", "pagina 2")
      let sonde = leggiSe(s.trace).splitLines().filterIt("sonda Q:" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])
      rec("AC-224", "l'elenco dice chi offre e chi usa",
        sonde.len >= 4 and "Luce: offerto da DaFuori, Lampada, LuceScale, SenzaPulsante, nessuno lo usa" in sonde[0] and "Comando: offerto da Pulsante, usato da DaFuori, Lampada" in sonde[1] and
        "Pressione: offerto da LuceScale, Pulsante, nessuno lo usa" in sonde[2] and "valore=Luce" in sonde[3], $sonde)
      let nuovo = pulsante0.replace("  OFFERS Comando\n", "  OFFERS Comando\n  USES Luce\n")
      rec("AC-224", "scegliere Luce propone il lato che manca: Pulsante.csc ha USES Luce", readFile(d / "Pulsante.csc").splitLines() == nuovo.splitLines(), readFile(d / "Pulsante.csc"))
      s.finisci()

  # --- AC-215: togliere e annullare: una prova per azione, sui file attesi riga per riga
  block:
    let luce = root / "prove" / "f3" / "luce"
    let lampada0 = readFile(luce / "Lampada.csc")
    let pulsante0 = readFile(luce / "Pulsante.csc")
    let luceScale0 = readFile(luce / "LuceScale.csc")
    proc cartellaSolo(d: string, prima: Table[string, (string, Time)], cambi: seq[(string, string)]): (bool, string) =
      ## Gli stessi file di prima, nessuno cancellato né nuovo; quelli in `cambi` riga per riga come attesi, gli altri com'erano.
      var nomi: seq[string]
      for f in walkFiles(d / "*"): (if not f.endsWith(".prima"): nomi.add f.extractFilename)
      nomi.sort()
      var nomiPrima = toSeq(prima.keys)
      nomiPrima.sort()
      if nomi != nomiPrima: return (false, "file: " & $nomi)
      for n in nomi:
        var atteso = prima[n][0]
        for (f, x) in cambi:
          if f == n: atteso = x
        if readFile(d / n).splitLines() != atteso.splitLines(): return (false, n & ":\n" & readFile(d / n))
      (true, "")
    proc sessione(clic: string, disegni: int, fermo: string = ""): (string, Sess, Table[string, (string, Time)]) =
      let d = copiaCartella(luce)
      let prima = fotografia(d)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC", clic)])
      discard attendi(s.trace, "pagina " & $disegni, 30)
      sleep(300)
      raccogli(s)
      (d, s, prima)

    # Scollega un passaggio al bordo: Luce da lampada
    block:
      var (d, s, prima) = sessione("@t-dentro|#pas-Luce-lampada|@b-togli|@f-ok", 2)
      let (ok, perche) = cartellaSolo(d, prima, @[("Lampada.csc", lampada0.replace("  OFFERS Luce\n", ""))])
      rec("AC-215", "Scollega un passaggio: Lampada.csc senza OFFERS Luce, nient'altro cambia, nessun file cancellato", ok, perche)
      let pag = paginaN(s, 2)
      rec("AC-215", "dopo lo scollegamento la luce non è più mantenuta: stato «Non chiusa»", "stato: Non chiusa" in pag and "Scritti i file: Lampada.csc" in pag, cut(pag[max(0, pag.len - 300) .. ^1]))
      s.finisci()
    # Scollega un accoppiamento fra due parti: Comando da pulsante a lampada
    block:
      var (d, s, prima) = sessione("@t-dentro|#acc-Comando|@b-togli|@f-ok", 2)
      let (ok, perche) = cartellaSolo(d, prima, @[("Pulsante.csc", pulsante0.replace("  OFFERS Comando\n", "")),
        ("Lampada.csc", lampada0.replace("  USES   Comando\n", ""))])
      rec("AC-215", "Scollega un accoppiamento: OFFERS Comando via da Pulsante e USES Comando via da Lampada, Comando.csc resta", ok, perche)
      s.finisci()
    # Togli parte, due volte: alla seconda se ne va anche COMPOSED OF
    block:
      var (d, s, prima) = sessione("@t-dentro|#p-lampada|@b-togli|@f-ok|@t-dentro|#p-pulsante|@b-togli|@f-ok", 3)
      let senzaLampada = luceScale0.replace("    lampada  : Lampada\n", "")
      let senzaParti = senzaLampada.replace("  COMPOSED OF\n    pulsante : Pulsante\n", "")
      let (ok, perche) = cartellaSolo(d, prima, @[("LuceScale.csc", senzaParti)])
      rec("AC-215", "Togli parte: via lampada, poi via pulsante e COMPOSED OF; Lampada.csc e Pulsante.csc restano", ok and senzaParti != senzaLampada and senzaLampada != luceScale0, perche)
      s.finisci()
    # Togli connettore pubblico dalla scatola da fuori
    block:
      var (d, s, prima) = sessione("#c-Luce|@b-togli|@f-ok", 2)
      let (ok, perche) = cartellaSolo(d, prima, @[("LuceScale.csc", luceScale0.replace("  OFFERS Luce\n", ""))])
      rec("AC-215", "Togli connettore pubblico: LuceScale.csc senza OFFERS Luce, Luce.csc resta", ok, perche)
      s.finisci()
    # Annulla l'ultima azione: la cartella torna com'era
    block:
      var (d, s, prima) = sessione("@t-dentro|#p-lampada|@b-togli|@f-ok|@b-annulla|@f-ok", 3)
      let (ok, perche) = cartellaSolo(d, prima, @[])
      rec("AC-215", "Annulla: dopo «togli parte» e «annulla» tutti i file sono com'erano, riga per riga", ok, perche)
      let pag = paginaN(s, 3)
      rec("AC-215", "l'annullamento riesce e lo dice", "Scritti i file: LuceScale.csc" in pag and "Non riuscito" notin pag, cut(pag[max(0, pag.len - 300) .. ^1]))
      rec("AC-215", "due save (l'azione e il suo annullamento) e nessun altro sottocomando di scrittura", azioniLanci(s).count("save") == 2 and azioniLanci(s).count("new") == 0, $azioniLanci(s))
      s.finisci()
    # Annulla non annulla se un file è cambiato fuori
    block:
      let d = copiaCartella(luce)
      let prima = fotografia(d)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC", "@t-dentro|#p-lampada|@b-togli|@f-ok|~|@b-annulla|@f-ok")])
      let fermo = attendi(s.trace, "attesa_fuoco", 30)
      rec("AC-215", "dopo l'azione la prova aspetta il ritorno del fuoco", fermo, cut(leggiSe(s.trace), 500))
      if fermo:
        let w = trovaFinestra(display, "BCDD editor")
        let fuori = luceScale0.replace("    lampada  : Lampada\n", "").replace("La luce delle scale", "La luce dei corridoi")
        writeFile(d / "LuceScale.csc", fuori)
        focusAltrove(display, w)
        discard attendi(s.trace, "pagina 4", 15)
        sleep(300)
        raccogli(s)
        let (ok, perche) = cartellaSolo(d, prima, @[("LuceScale.csc", fuori)])
        rec("AC-215", "il file cambiato fuori resta com'è (niente annullamento)", ok, perche)
        let pag = paginaN(s, 4)
        rec("AC-215", "la finestra dice che non annulla perché il file è cambiato", "Non riuscito" in pag and "modificato da un altro programma" in pag, cut(pag[max(0, pag.len - 300) .. ^1]))
        rec("AC-215", "un solo save: quello dell'azione", azioniLanci(s).count("save") == 1, $azioniLanci(s))
      s.finisci()

  # --- AC-217: la scheda che scrive: i moduli, una scrittura per azione, i file attesi riga per riga
  block:
    let luce = root / "prove" / "f3" / "luce"
    proc confronta(d: string, prima: Table[string, (string, Time)], cambi: seq[(string, string)]): (bool, string) =
      var nomi: seq[string]
      for f in walkFiles(d / "*"): (if not f.endsWith(".prima"): nomi.add f.extractFilename)
      nomi.sort()
      var nomiPrima = toSeq(prima.keys)
      nomiPrima.sort()
      if nomi != nomiPrima: return (false, "file: " & $nomi)
      for n in nomi:
        var atteso = prima[n][0]
        for (f, x) in cambi:
          if f == n: atteso = x
        if readFile(d / n).splitLines() != atteso.splitLines(): return (false, n & ":\n" & readFile(d / n))
      (true, "")
    let lampada0 = readFile(luce / "Lampada.csc")
    let pulsante0 = readFile(luce / "Pulsante.csc")
    let luce0 = readFile(luce / "Luce.csc")
    let comando0 = readFile(luce / "Comando.csc")
    # la sequenza: scopo di Luce; promessa a Lampada (prima una frase con virgolette, che non scrive); promessa di Pulsante cambiata;
    # evento e stato a Comando (prima un nome riservato, che non scrive); promessa c1 tolta
    block:
      let clic = "#c-Luce|@b-scopo|=f-frase:La luce che si vede dalle scale|@f-ok|" &
        "@t-dentro|#p-lampada|@b-promessa|=f-frase:Dice \"no\"|=f-come:INSPECTION|=f-chi:il registro|@f-ok|=f-frase:Si spegne da sola|@f-ok|" &
        "#p-pulsante|#r-5|=f-frase:Ogni pressione accende|=f-come:JUDGEMENT|=f-chi:chi preme|@f-ok|" &
        "#l-Comando|@b-evento|=f-nome-d:spegni|=f-verso:IN|@f-ok|" &
        "@b-stato|=f-nome-d:END|=f-tipo-d:Duration|=f-valore:60|@f-ok|=f-nome-d:durata|@f-ok|" &
        "#r-5|@f-togli|@f-ok"
      let d = copiaCartella(luce)
      let prima = fotografia(d)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC", clic)])
      let fine = attendi(s.trace, "pagina 7", 40)
      rec("AC-217", "i sette disegni (apertura e sei scritture)", fine, cut(leggiSe(s.dir / "errori")) & " " & cut(leggiSe(s.trace), 800))
      sleep(300)
      raccogli(s)
      let (ok, perche) = confronta(d, prima, @[
        ("Luce.csc", luce0.replace("\"Il confine fra la lampada e chi sta sulle scale: la luce che si vede\"", "\"La luce che si vede dalle scale\"")),
        ("Lampada.csc", lampada0.replace("END\n", "  GUARANTEE la2: VERBAL \"Si spegne da sola\"\n                 VERIFY BY INSPECTION \"il registro\"\nEND\n")),
        ("Pulsante.csc", pulsante0.replace("\"A ogni pressione segue un accendi entro 0,1 s\"\n                 VERIFY BY INSPECTION \"pressioni e comandi registrati\"",
          "\"Ogni pressione accende\"\n                 VERIFY BY JUDGEMENT \"chi preme\"")),
        ("Comando.csc", "CSC Comando VERSION 0.1\n  PURPOSE \"Il confine fra chi comanda la luce e la lampada\"\n  EVENT OUT accendi\n  EVENT IN spegni\n" &
          "  STATE durata : Duration INITIAL 60 s\nEND\n")])
      rec("AC-217", "i file alla fine sono quelli attesi, riga per riga; nessun file nuovo né cancellato", ok, perche)
      rec("AC-217", "sei save, nessun new; le due scritture rifiutate dal modulo non hanno lanciato niente", azioniLanci(s).count("save") == 6 and
        azioniLanci(s).count("new") == 0, $azioniLanci(s))
      let pag = paginaN(s, 7)
      rec("AC-217", "l'ultima scrittura riesce e lo dice", "Scritti i file: Comando.csc" in pag and "Non riuscito" notin pag, cut(pag[max(0, pag.len - 300) .. ^1]))
      let chk = runExe(bcdd, @["check", "--dir", ".", "Comando.csc"], d)
      rec("AC-217", "bcdd check sul risultato: nessun errore", chk.code == 0 and "esito: nessun errore" in chk.output, cut(chk.output))
      s.finisci()
    # togli e annulla: la cartella torna com'era
    block:
      let d = copiaCartella(luce)
      let prima = fotografia(d)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC", "@t-dentro|#p-lampada|#r-5|@f-togli|@f-ok|@b-annulla|@f-ok")])
      let fine = attendi(s.trace, "pagina 3", 30)
      rec("AC-217", "togli e annulla: tre disegni", fine, cut(leggiSe(s.dir / "errori")) & cut(leggiSe(s.trace), 600))
      sleep(300)
      raccogli(s)
      let (ok, perche) = confronta(d, prima, @[])
      rec("AC-217", "dopo «togli la promessa» e «annulla l'ultima azione» i file sono com'erano, riga per riga", ok, perche)
      rec("AC-217", "due save (togli e annulla)", azioniLanci(s).count("save") == 2, $azioniLanci(s))
      s.finisci()
    # una riga ratificata non apre il modulo; una riga che il modulo non conosce lo dice; una conosciuta lo apre
    block:
      let d = newWd0()
      writeFile(d / "Canale.csc", "CSC Canale VERSION 0.3\n  STATUS RATIFIED BY D-1\n  PURPOSE \"Un canale\"\n  CAPABILITY ricevi\n  EVENT OUT dato\n" &
        "  GUARANTEE c1: VERBAL \"Ogni dato arriva una volta sola\"\n                VERIFY BY INSPECTION \"i dati registrati\"\nEND\n")
      writeFile(d / "Nodo.csc", "ENTITY Nodo VERSION 0.1\n  PURPOSE \"Un nodo\"\n  OFFERS Canale\nEND\n")
      let prima = fotografia(d)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "Nodo"], root, @[("BCDD_EDITOR_PROVA_CLIC",
        "#c-Canale|#r-6|?scheda-modulo|?scheda-nota|#r-4|?scheda-modulo|?scheda-nota|#r-5|?scheda-modulo")])
      let fine = attendi(s.trace, "Evento dato", 30)
      rec("AC-217", "la prova arriva in fondo", fine, cut(leggiSe(s.dir / "errori")) & cut(leggiSe(s.trace), 900))
      raccogli(s)
      let tr = leggiSe(s.trace)
      let sonde = tr.splitLines().filterIt("sonda Q:" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])
      rec("AC-217", "riga ratificata: il modulo resta nascosto e la nota dice che è contratto",
        sonde.len >= 5 and sonde[0].startsWith("scheda-modulo nascosto") and sonde[1].startsWith("scheda-nota visibile Questa riga è già approvata"), $sonde)
      rec("AC-217", "riga che il modulo non conosce (CAPABILITY): si apre la casella di testo (D-234), non un modulo",
        sonde.len >= 5 and sonde[2].startsWith("scheda-modulo visibile La riga 4 di Canale") and "Il testo, com'è nel file" in sonde[2] and sonde[3].startsWith("scheda-nota nascosto"), $sonde)
      rec("AC-217", "riga conosciuta (EVENT): il modulo si apre riempito", sonde.len >= 5 and sonde[4].startsWith("scheda-modulo visibile Evento dato"), $sonde)
      rec("AC-217", "niente è stato scritto: file uguali e nessun save", fotografia(d) == prima and azioniLanci(s).count("save") == 0, $azioniLanci(s))
      s.finisci()


  # --- AC-218: Completa, con tests/bcdd_prova e l'LLM finto (mai il bcdd di release, mai l'LLM vero)
  block:
    let rf = root / "prove" / "f2" / "refine"
    let fintoLlm = root / "prove" / "f2" / "ULlmFinto.sh"
    let lampadaC = "ENTITY Lampada VERSION 0.1\n  PURPOSE \"La lampada\"\n  OFFERS Luce\nEND\n"
    proc cartellaCompleta(): string =
      result = newWd0()
      copyFile(rf / "Luce.csc", result / "Luce.csc")
      writeFile(result / "Lampada.csc", lampadaC)
    proc ambienteFinto(s: Sess, extra: seq[(string, string)] = @[]): seq[(string, string)] =
      createDir s.dir / "aux"
      @[("BCDD_LLM", fintoLlm), ("BCDD_ATTESA_LLM", "30"), ("BCDD_ORA", "2026-10-16T18:00:00+02:00"),
        ("BCDD_REGISTRO", s.dir / "chiamate.tsv"), ("BCDD_FINTO_CONTA", s.dir / "aux" / "conta"),
        ("BCDD_FINTO_RISPOSTA", rf / "risposte" / "buona.json"), ("BCDD_FINTO_RISPOSTA_2", rf / "risposte" / "buona_seconda.json")] & extra
    proc nomiFile(d: string): seq[string] =
      for f in walkFiles(d / "*"): (if not f.endsWith(".prima"): result.add f.extractFilename)
      result.sort()
    proc lanciRefine(s: Sess): seq[string] = righe(s.lanci).filterIt(it.startsWith("refine "))
    proc sondeP(s: Sess): seq[string] = leggiSe(s.trace).splitLines().filterIt("sonda Q:" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])
    # un giro completo: domanda, risposta, accetta p1 e scarta p2, scrivi; poi «Torna indietro di un'azione»
    block:
      let d = cartellaCompleta()
      var s = nuovaSessione()
      let clic = "#c-Luce|@b-completa|?scheda-completa|=c-testo-1:fra tre minuti circa|@c-avanti|@c-acc-p1|@c-sca-p2|?scheda-completa|@c-scrivi|" &
        "@b-annulla|@f-ok"
      s.avviaEditor(@["--dir", d, "Lampada"], root, ambienteFinto(s) & @[("BCDD_EDITOR_PROVA_CLIC", clic)])
      let fine = attendi(s.trace, "pagina 5", 60)
      rec("AC-218", "i cinque disegni (apertura, tempo 1, tempo 2, scrittura, torna indietro)", fine, cut(leggiSe(s.dir / "errori")) & " " & cut(leggiSe(s.trace), 900))
      sleep(300)
      raccogli(s)
      let sonde = leggiSe(s.trace).splitLines().filterIt("sonda Q:" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])
      rec("AC-218", "la domanda dell'LLM compare, con le sue tre scelte e «Salta»", sonde.len >= 2 and "Domanda dell'LLM" in sonde[0] and
        "Dopo quanto tempo senza pressioni la luce si deve spegnere?" in sonde[0] and "dopo tre minuti" in sonde[0] and "Salta" in sonde[0] and
        "Avanti" in sonde[0], $sonde)
      rec("AC-218", "le proposte: due righe proposte, Accetta e Scarta; le parole della grammatica solo nel testo delle righe", sonde.len >= 2 and
        sonde[1].count("Riga proposta") == 2 and "Accettata" in sonde[1] and "Scartata" in sonde[1] and "Scrivi le righe accettate" in sonde[1] and
        "Lascia stare" in sonde[1] and "1 riga accettata, ancora da approvare." in sonde[1] and
        sonde[1].count("Precisa la promessa g2.") == 2, $sonde)
      rec("AC-218", "tre refine, tutti con --json: tempo 1, tempo 2, tempo 3; nessun refine senza --json",
        lanciRefine(s).len == 3 and lanciRefine(s).allIt(" --json " in it or it.contains("--json")) and
        lanciRefine(s)[0].endsWith("--json Luce.csc --csc Luce --modello veloce") and lanciRefine(s)[1].endsWith("--json --answers Luce.csc") and
        lanciRefine(s)[2].endsWith("--json --accept Luce.csc") and righe(s.lanci).filterIt(it.startsWith("refine") and "--json" notin it).len == 0,
        $lanciRefine(s))
      # dopo «Torna indietro» il CSC è com'era; il dialogo che prima non c'era resta, e la finestra lo dice
      rec("AC-218", "il tempo 3 lo scrive bcdd refine (nessun save); «Torna indietro» è un solo save, quello di Luce.csc (il dialogo nuovo non si cancella)", azioniLanci(s).count("save") == 1, $azioniLanci(s))
      rec("AC-218", "Luce.csc torna com'era; il dialogo, che prima non c'era, resta con le risposte", leggiSe(d / "Luce.csc") == readFile(rf / "Luce.csc") and
        leggiSe(d / "Luce.csc.dialogo") == readFile(rf / "T01_buona.dialogo") and nomiFile(d) == @["Lampada.csc", "Luce.csc", "Luce.csc.dialogo"],
        $nomiFile(d) & " " & cut(leggiSe(d / "Luce.csc")))
      let pag5 = paginaN(s, 5)
      rec("AC-218", "la finestra dice che il dialogo resta", "Luce.csc.dialogo resta" in pag5 or "il file Luce.csc.dialogo resta" in pag5, cut(pag5[max(0, pag5.len - 300) .. ^1]))
      s.finisci()
    # lo stesso giro, fermato dopo la scrittura: guardare i file del tempo 3 (senza «Torna indietro»)
    block:
      let d = cartellaCompleta()
      var s = nuovaSessione()
      let clic = "#c-Luce|@b-completa|=c-testo-1:fra tre minuti circa|@c-avanti|@c-acc-p1|@c-sca-p2|@c-scrivi"
      s.avviaEditor(@["--dir", d, "Lampada"], root, ambienteFinto(s) & @[("BCDD_EDITOR_PROVA_CLIC", clic)])
      let fine = attendi(s.trace, "pagina 4", 60)
      rec("AC-218", "quattro disegni (apertura, tempo 1, tempo 2, scrittura)", fine, cut(leggiSe(s.dir / "errori")) & " " & cut(leggiSe(s.trace), 900))
      sleep(300)
      raccogli(s)
      rec("AC-218", "Luce.csc è T01_buona.dopo.csc, riga per riga", leggiSe(d / "Luce.csc").splitLines() == readFile(rf / "T01_buona.dopo.csc").splitLines(), leggiSe(d / "Luce.csc"))
      rec("AC-218", "il dialogo è T01_buona.dialogo; nessun giro rimasto; nessun file in più", leggiSe(d / "Luce.csc.dialogo") == readFile(rf / "T01_buona.dialogo") and
        nomiFile(d) == @["Lampada.csc", "Luce.csc", "Luce.csc.dialogo"], $nomiFile(d))
      let pag = paginaN(s, 4)
      rec("AC-218", "dopo la scrittura le righe nuove sono nel file e lo stato è senza errori; nessun save (scrive bcdd refine)",
        "Scritti i file: Luce.csc, Luce.csc.dialogo" in pag and "Non riuscito" notin pag and azioniLanci(s).count("save") == 0, cut(pag[max(0, pag.len - 400) .. ^1]))
      let chk = runExe(bcdd, @["check", "--dir", ".", "Luce.csc"], d)
      rec("AC-218", "bcdd check sul risultato: nessun errore", chk.code == 0 and "esito: nessun errore" in chk.output, cut(chk.output))
      s.finisci()
    # «Lascia stare»: niente scritto, giro chiuso
    block:
      let d = cartellaCompleta()
      let prima = fotografia(d)
      var s = nuovaSessione()
      let clic = "#c-Luce|@b-completa|=c-testo-1:fra tre minuti circa|@c-avanti|@c-acc-p1|@c-lascia"
      s.avviaEditor(@["--dir", d, "Lampada"], root, ambienteFinto(s) & @[("BCDD_EDITOR_PROVA_CLIC", clic)])
      let fine = attendi(s.trace, "pagina 4", 60)
      rec("AC-218", "Lascia stare: quattro disegni", fine, cut(leggiSe(s.dir / "errori")) & " " & cut(leggiSe(s.trace), 900))
      sleep(300)
      raccogli(s)
      rec("AC-218", "Lascia stare: la cartella è identica (file, contenuti, date), nessun giro, nessun dialogo", fotografia(d) == prima, $nomiFile(d))
      rec("AC-218", "Lascia stare: tempo 1, tempo 2, --cancel; nessun save", lanciRefine(s).len == 3 and lanciRefine(s)[2].endsWith("--json --cancel Luce.csc") and
        azioniLanci(s).count("save") == 0, $lanciRefine(s))
      s.finisci()
    # Ferma: SIGINT a bcdd, la finestra non si blocca, niente scritto
    block:
      let d = cartellaCompleta()
      let prima = fotografia(d)
      var s = nuovaSessione()
      let clic = "#c-Luce|>b-completa|?scheda-completa|>c-ferma"
      s.avviaEditor(@["--dir", d, "Lampada"], root, ambienteFinto(s, @[("BCDD_FINTO_ATTESA", "25")]) & @[("BCDD_EDITOR_PROVA_CLIC", clic)])
      let t0 = epochTime()
      let fine = attendi(s.trace, "pagina 2", 30)
      let durata = epochTime() - t0
      rec("AC-218", "Ferma: la finestra riceve la fine del processo molto prima dei 25 s dell'LLM lento", fine and durata < 15.0, cut(leggiSe(s.dir / "errori")) & " " & formatFloat(durata) & " " & cut(leggiSe(s.trace), 900))
      sleep(300)
      raccogli(s)
      let sonde = leggiSe(s.trace).splitLines().filterIt("sonda Q:" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])
      rec("AC-218", "durante l'attesa la scheda dice «Chiedo all'LLM…» e offre Ferma", sonde.len >= 1 and "Chiedo all'LLM…" in sonde[0] and "Ferma" in sonde[0], $sonde)
      rec("AC-218", "dopo Ferma la scheda dice «Fermato» e la cartella è identica, senza giro", "Fermato. Non è stato scritto niente." in paginaN(s, 2) and fotografia(d) == prima,
        cut(paginaN(s, 2)[max(0, paginaN(s, 2).len - 300) .. ^1]) & $nomiFile(d))
      s.finisci()
    # un giro rimasto aperto (finestra chiusa a metà): la scheda chiede Riprendi o Chiudi il giro; «Chiudi il giro» lo chiude senza scrivere
    block:
      let d = cartellaCompleta()
      var s = nuovaSessione()
      let env = ambienteFinto(s)
      let r1 = runExe(bcddProva, @["refine", "--json", "Luce.csc", "--csc", "Luce"], d, envPulito(env))
      let prima = fotografia(d)
      s.avviaEditor(@["--dir", d, "Lampada"], root, env & @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|@b-completa|?scheda-completa|@c-chiudi-giro")])
      let fine = attendi(s.trace, "pagina 3", 40)
      rec("AC-218", "giro aperto: tre disegni (apertura, giro aperto, giro chiuso)", r1.code == 0 and fine, r1.errout & cut(leggiSe(s.dir / "errori")) & " " & cut(leggiSe(s.trace), 900))
      sleep(300)
      raccogli(s)
      let sonde = leggiSe(s.trace).splitLines().filterIt("sonda Q:" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])
      rec("AC-218", "giro aperto: la scheda offre Riprendi e Chiudi il giro", sonde.len >= 1 and "Riprendi" in sonde[0] and "Chiudi il giro" in sonde[0], $sonde)
      var dopo = nomiFile(d)
      rec("AC-218", "giro aperto: chiuso, il file .giro non c'è più e il CSC è com'era", not ("Luce.csc.giro" in dopo) and leggiSe(d / "Luce.csc") == readFile(rf / "Luce.csc") and
        prima.len == dopo.len + 1, $dopo)
      s.finisci()
    # «Riprendi»: `refine --json --show`, nessuna chiamata all'LLM; il giro prosegue come se non si fosse interrotto
    block:
      # finestra chiusa dopo il tempo 1 con domande: Riprendi, stessa domanda, rispondi, proposte, accetta p1 e scarta p2, scrivi
      let d = cartellaCompleta()
      var s = nuovaSessione()
      let env = ambienteFinto(s)
      let r1 = runExe(bcddProva, @["refine", "--json", "Luce.csc", "--csc", "Luce"], d, envPulito(env))
      let clic = "#c-Luce|@b-completa|?scheda-completa|@c-riprendi|?scheda-completa|=c-testo-1:fra tre minuti circa|@c-avanti|@c-acc-p1|@c-sca-p2|@c-scrivi"
      s.avviaEditor(@["--dir", d, "Lampada"], root, env & @[("BCDD_EDITOR_PROVA_CLIC", clic)])
      let fine = attendi(s.trace, "pagina 5", 60)
      rec("AC-227", "Riprendi dopo il tempo 1: cinque disegni (apertura, giro aperto, domande, proposte, scrittura)", r1.code == 0 and fine,
        r1.errout & cut(leggiSe(s.dir / "errori")) & " " & cut(leggiSe(s.trace), 900))
      sleep(300)
      raccogli(s)
      let sonde = sondeP(s)
      rec("AC-227", "Riprendi dopo il tempo 1: la stessa domanda con le sue scelte; nessuna richiesta all'LLM per rimostrarla",
        sonde.len >= 2 and "Riprendi" in sonde[0] and "Domanda dell'LLM" in sonde[1] and "Dopo quanto tempo senza pressioni la luce si deve spegnere?" in sonde[1] and
        "dopo tre minuti" in sonde[1], $sonde)
      rec("AC-227", "i refine della finestra sono: tempo 1 (trova il giro aperto), --show, tempo 2, tempo 3; il --show è con --json e con --csc",
        lanciRefine(s).len == 4 and lanciRefine(s)[1].endsWith("--json Luce.csc --csc Luce --show") and lanciRefine(s)[2].endsWith("--json --answers Luce.csc") and
        lanciRefine(s)[3].endsWith("--json --accept Luce.csc"), $lanciRefine(s))
      rec("AC-227", "Luce.csc e dialogo come nel giro senza interruzione",
        leggiSe(d / "Luce.csc").splitLines() == readFile(rf / "T01_buona.dopo.csc").splitLines() and leggiSe(d / "Luce.csc.dialogo") == readFile(rf / "T01_buona.dialogo") and
        nomiFile(d) == @["Lampada.csc", "Luce.csc", "Luce.csc.dialogo"], $nomiFile(d))
      s.finisci()
    block:
      # finestra chiusa dopo il tempo 2: Riprendi mostra subito le proposte
      let d = cartellaCompleta()
      var s = nuovaSessione()
      let env = ambienteFinto(s)
      let r1 = runExe(bcddProva, @["refine", "--json", "Luce.csc", "--csc", "Luce"], d, envPulito(env))
      let r2 = runExe("/bin/sh", @["-c", "printf '%s' '{\"risposte\": [{\"n\": 1, \"testo\": \"fra tre minuti circa\"}]}' | '" & bcddProva & "' refine --json --answers Luce.csc"], d, envPulito(env))
      let clic = "#c-Luce|@b-completa|@c-riprendi|?scheda-completa|@c-acc-p1|@c-sca-p2|@c-scrivi"
      s.avviaEditor(@["--dir", d, "Lampada"], root, env & @[("BCDD_EDITOR_PROVA_CLIC", clic)])
      let fine = attendi(s.trace, "pagina 4", 60)
      rec("AC-227", "Riprendi dopo il tempo 2: quattro disegni (apertura, giro aperto, proposte, scrittura)", r1.code == 0 and r2.code == 0 and fine,
        r2.errout & cut(leggiSe(s.dir / "errori")) & " " & cut(leggiSe(s.trace), 900))
      sleep(300)
      raccogli(s)
      let sonde = sondeP(s)
      rec("AC-227", "Riprendi dopo il tempo 2: due righe proposte, senza nuova richiesta all'LLM", sonde.len >= 1 and sonde[0].count("Riga proposta") == 2 and
        lanciRefine(s).len == 3 and lanciRefine(s)[1].endsWith("--show") and lanciRefine(s)[2].endsWith("--json --accept Luce.csc"), $sonde & $lanciRefine(s))
      rec("AC-227", "Luce.csc e dialogo come nel giro senza interruzione",
        leggiSe(d / "Luce.csc").splitLines() == readFile(rf / "T01_buona.dopo.csc").splitLines() and leggiSe(d / "Luce.csc.dialogo") == readFile(rf / "T01_buona.dialogo"), cut(leggiSe(d / "Luce.csc")))
      s.finisci()
    block:
      # il file è cambiato dopo che il giro era stato lasciato a metà: Riprendi non scrive niente, chiude il giro e mostra le risposte da copiare
      let d = cartellaCompleta()
      var s = nuovaSessione()
      let env = ambienteFinto(s)
      let r1 = runExe(bcddProva, @["refine", "--json", "Luce.csc", "--csc", "Luce"], d, envPulito(env))
      let r2 = runExe("/bin/sh", @["-c", "printf '%s' '{\"risposte\": [{\"n\": 1, \"testo\": \"fra tre minuti circa\"}]}' | '" & bcddProva & "' refine --json --answers Luce.csc"], d, envPulito(env))
      let modificato = readFile(d / "Luce.csc").replace("\nEND", "\n  -- un commento\nEND")
      writeFile(d / "Luce.csc", modificato)
      s.avviaEditor(@["--dir", d, "Lampada"], root, env & @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|@b-completa|@c-riprendi|?scheda-completa")])
      let fine = attendi(s.trace, "pagina 3", 60)
      rec("AC-227", "file cambiato: tre disegni (apertura, giro aperto, copia)", r1.code == 0 and r2.code == 0 and fine, cut(leggiSe(s.dir / "errori")) & " " & cut(leggiSe(s.trace), 900))
      sleep(300)
      raccogli(s)
      let sonde = sondeP(s)
      rec("AC-227", "file cambiato: la scheda dice che il file è cambiato e mostra le risposte da copiare",
        sonde.len >= 1 and "Il file è cambiato" in sonde[0] and "fra tre minuti circa" in sonde[0], $sonde)
      rec("AC-227", "file cambiato: Luce.csc è com'era dopo la modifica, il giro è chiuso (niente .giro), niente save",
        leggiSe(d / "Luce.csc") == modificato and not ("Luce.csc.giro" in nomiFile(d)) and azioniLanci(s).count("save") == 0, $nomiFile(d))
      s.finisci()
    # un connettore a parte proposto dall'LLM: il bottone lo crea con `bcdd new`
    block:
      let d = cartellaCompleta()
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "Lampada"], root, ambienteFinto(s, @[("BCDD_FINTO_RISPOSTA", rf / "risposte" / "csc_a_parte.json")]) &
        @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|@b-completa|?scheda-completa|@c-crea-Pulsante|@f-ok|?scheda-completa|@c-lascia")])
      let fine = attendi(s.trace, "pagina 4", 40)
      rec("AC-218", "connettore a parte: quattro disegni", fine, cut(leggiSe(s.dir / "errori")) & " " & cut(leggiSe(s.trace), 900))
      sleep(300)
      raccogli(s)
      let sonde = leggiSe(s.trace).splitLines().filterIt("sonda Q:" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])
      rec("AC-218", "connettore a parte: la scheda dice perché e offre «Crea il connettore Pulsante»; dopo, «c'è già»", sonde.len >= 2 and
        "Connettore a parte: Pulsante" in sonde[0] and "Crea il connettore Pulsante" in sonde[0] and "il pulsante ha una spia" in sonde[0] and
        "Il connettore Pulsante c'è già" in sonde[1], $sonde)
      let rif = newWd0()
      discard runExe(bcddProva, @["new", "Pulsante"], rif)
      # lo scopo del file è la prima frase del motivo dell'LLM (il campo del modulo, non modificato)
      let attesoP = leggiSe(rif / "Pulsante.csc").splitLines().mapIt(if it.startsWith("  PURPOSE"): "  PURPOSE \"il pulsante ha una spia con stati e tempi suoi, che non sono quelli della luce\"" else: it)
      rec("AC-218", "connettore a parte: Pulsante.csc è quello di `bcdd new Pulsante` con lo scopo dal motivo; un new; il giro è chiuso; Luce.csc com'era",
        fileExists(d / "Pulsante.csc") and leggiSe(d / "Pulsante.csc").splitLines() == attesoP and azioniLanci(s).count("new") == 1 and
        nomiFile(d) == @["Lampada.csc", "Luce.csc", "Pulsante.csc"] and leggiSe(d / "Luce.csc") == readFile(rf / "Luce.csc"), $nomiFile(d))
      s.finisci()
    # file con errori: Completa non parte e lo dice, con l'elenco; nessun refine lanciato
    block:
      let d = cartellaCompleta()
      writeFile(d / "Luce.csc", readFile(rf / "Luce.csc").replace("GUARANTEE g2:", "GUARANTEE g1:"))
      let prima = fotografia(d)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "Lampada"], root, ambienteFinto(s) & @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|@b-completa|?scheda-completa")])
      let fine = attendi(s.trace, "sonda Q:scheda-completa", 30)
      sleep(300)
      raccogli(s)
      let sonde = leggiSe(s.trace).splitLines().filterIt("sonda Q:" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])
      rec("AC-218", "errori nel file: «Completa non parte», con l'elenco, e nessun refine", fine and sonde.len >= 1 and "Completa non parte" in sonde[0] and "●" in sonde[0] and
        lanciRefine(s).len == 0 and fotografia(d) == prima, $sonde & $lanciRefine(s))
      s.finisci()

    # --- AC-219: Approva. L'oracolo è `bcdd_prova ratify` lanciato a mano su una copia: i file devono essere gli stessi.
    proc cartellaApprova(testo: string): string =
      result = newWd0()
      regProva(result, [7, 9, 11, 12])
      writeFile(result / "Luce.csc", testo)
      writeFile(result / "Lampada.csc", lampadaC)
    proc oracolo(testo: string, chiamate: seq[seq[string]]): string =
      let r = cartellaApprova(testo)
      for a in chiamate: discard runExe(bcddProva, a, r)
      leggiSe(r / "Luce.csc")
    proc lanciRatify(s: Sess): seq[string] = righe(s.lanci).filterIt(it.startsWith("ratify "))
    proc sondeDi(s: Sess): seq[string] = leggiSe(s.trace).splitLines().filterIt("sonda Q:" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])
    let luce2 = readFile(rf / "Luce.csc")
    let luce3 = luce2.replace("END\n", "  GUARANTEE g3: VERBAL \"Chi è ancora sulle scale non resta al buio\"\n                VERIFY BY JUDGEMENT \"l'operatore\"\nEND\n")
    let luceDopo = readFile(rf / "T01_buona.dopo.csc")
    proc rat(args: varargs[string]): seq[string] = @["ratify", "Luce.csc", "--dir", ".", "--csc", "Luce"] & @args
    # una riga: dal modulo della promessa, Approva, il numero, Approva; il numero non è mai proposto
    block:
      let d = cartellaApprova(luce2)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "Lampada"], root, @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|#r-10|@f-approva|?scheda-approva|!a-ok|!a-num|=a-num:D-9|!a-ok|@a-ok")])
      let fine = attendi(s.trace, "pagina 2", 40)
      rec("AC-219", "una riga: due disegni (apertura e approvazione)", fine, cut(leggiSe(s.dir / "errori")) & " " & cut(leggiSe(s.trace), 900))
      sleep(300)
      raccogli(s)
      let sonde = sondeDi(s)
      rec("AC-219", "una riga: il campo del numero compare vuoto, con Approva e Annulla; Approva è spento finché il numero non è D-9",
        sonde.len >= 4 and "Approva la promessa g1 di Luce" in sonde[0] and "Riferimento della decisione (per esempio D-12)" in sonde[0] and "Annulla" in sonde[0] and
        sonde[1] == "a-ok spento" and sonde[2] == "a-num acceso valore=" and sonde[3] == "a-ok acceso", $sonde)
      rec("AC-219", "una riga: Luce.csc è quello di `bcdd ratify … g1 D-9`, e c'è un solo ratify",
        leggiSe(d / "Luce.csc") == oracolo(luce2, @[rat("g1", "D-9")]) and lanciRatify(s) == @["ratify Luce.csc --dir . --csc Luce g1 D-9"], $lanciRatify(s))
      let pag = paginaN(s, 2)
      rec("AC-219", "una riga: la riga è verde «approvata (D-9)» e il messaggio dice quante sono approvate",
        "approvata (D-9)" in pag and "1 riga approvata (D-9)" in pag and "Non riuscito" notin pag, cut(pag[max(0, pag.len - 400) .. ^1]))
      s.finisci()
    # due righe scelte (g1 e g3, non g2), un ratify per riga nell'ordine dell'elenco; poi «Torna indietro di un'azione» le riporta tutte com'erano
    block:
      let d = cartellaApprova(luce3)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "Lampada"], root, @[("BCDD_EDITOR_PROVA_CLIC",
        "#c-Luce|=a-num:D-7|@a-sel-g1|@a-sel-g3|?scheda-approva|!a-ok|@a-ok|@b-annulla|@f-ok")])
      let fine = attendi(s.trace, "pagina 3", 40)
      rec("AC-219", "due righe: tre disegni (apertura, approvazione, torna indietro)", fine, cut(leggiSe(s.dir / "errori")) & " " & cut(leggiSe(s.trace), 900))
      sleep(300)
      raccogli(s)
      let sonde = sondeDi(s)
      rec("AC-219", "due righe: l'elenco «Da approvare» ha le tre righe con le caselle e «Approva le righe scelte»",
        sonde.len >= 2 and "Da approvare" in sonde[0] and "Promessa g1" in sonde[0] and "Promessa g2" in sonde[0] and "Promessa g3" in sonde[0] and
        "Approva le righe scelte" in sonde[0] and sonde[1] == "a-ok acceso", $sonde)
      rec("AC-219", "due righe: due ratify, g1 poi g3, con lo stesso numero",
        lanciRatify(s) == @["ratify Luce.csc --dir . --csc Luce g1 D-7", "ratify Luce.csc --dir . --csc Luce g3 D-7"], $lanciRatify(s))
      let pag2 = paginaN(s, 2)
      rec("AC-219", "due righe: due righe verdi «approvata (D-7)», la terza no, e il messaggio dice due",
        pag2.count("approvata (D-7)") == 2 and "2 righe approvate (D-7)" in pag2 and "Non riuscito" notin pag2,
        cut(pag2[max(0, pag2.len - 400) .. ^1]))
      rec("AC-219", "due righe: lo stato dopo le due approvazioni è quello di bcdd (g1 e g3 contratto, g2 no)",
        oracolo(luce3, @[rat("g1", "D-7"), rat("g3", "D-7")]).count("RATIFIED BY D-7") == 2, "")
      rec("AC-219", "torna indietro dopo due righe: un solo save, e Luce.csc è com'era prima della prima",
        azioniLanci(s).count("save") == 1 and leggiSe(d / "Luce.csc") == luce3 and "Non riuscito" notin paginaN(s, 3), cut(paginaN(s, 3)[max(0, paginaN(s, 3).len - 400) .. ^1]))
      s.finisci()
    # il connettore intero: prima l'elenco, poi il numero, un ratify solo; il bottone si spegne perché l'intestazione ora è contratto
    block:
      let d = cartellaApprova(luceDopo)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "Lampada"], root, @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|@b-approva-intero|?scheda-approva|=a-num:D-11|@a-ok|!b-approva-intero")])
      let fine = attendi(s.trace, "sonda Q:b-approva-intero", 40)
      rec("AC-219", "connettore intero: due disegni e la sonda finale", fine, cut(leggiSe(s.dir / "errori")) & " " & cut(leggiSe(s.trace), 900))
      sleep(300)
      raccogli(s)
      let sonde = sondeDi(s)
      rec("AC-219", "connettore intero: l'elenco dice che cosa sarà approvato e che cosa resta da approvare, prima del numero",
        sonde.len >= 2 and "Saranno approvate:" in sonde[0] and "L'intestazione del connettore Luce" in sonde[0] and "Evento pressione" in sonde[0] and
        "Stato accesa" in sonde[0] and "Promessa g1" in sonde[0] and "Promessa g2:" in sonde[0] and
        sonde[0].find("Restano da approvare (una per una):") > sonde[0].find("Promessa g2:") and
        sonde[0].find("Promessa g2a") > sonde[0].find("Restano da approvare") and
        sonde[0].find("Riferimento della decisione") > sonde[0].find("Promessa g2a"), $sonde)
      rec("AC-219", "connettore intero: Luce.csc è quello di `bcdd ratify … D-11`, e c'è un solo ratify",
        leggiSe(d / "Luce.csc") == oracolo(luceDopo, @[rat("D-11")]) and lanciRatify(s) == @["ratify Luce.csc --dir . --csc Luce D-11"], $lanciRatify(s))
      rec("AC-219", "connettore intero: il messaggio dice cinque righe e una che resta; il bottone ora è spento",
        "5 righe approvate (D-11); 1 riga resta da approvare" in paginaN(s, 2) and sonde.len >= 2 and sonde[1] == "b-approva-intero spento", $sonde & cut(paginaN(s, 2)[max(0, paginaN(s, 2).len - 300) .. ^1]))
      s.finisci()
    # un file con errori: Approva non parte, né per le righe né per il connettore intero; nessun ratify
    block:
      let d = cartellaApprova(luce2.replace("GUARANTEE g2:", "GUARANTEE g1:"))
      let prima = fotografia(d)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "Lampada"], root, @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|?scheda-approva|@b-approva-intero|?scheda-approva")])
      let fine = attendi(s.trace, "sonda Q:scheda-approva", 40)
      sleep(1500)
      raccogli(s)
      let sonde = sondeDi(s)
      rec("AC-219", "file con errori: la scheda dice «Prima correggi gli errori», con l'elenco, per le righe e per il connettore intero",
        fine and sonde.len >= 2 and sonde.allIt("Prima correggi gli errori: un file con errori non si approva." in it and "●" in it and "Approva le righe scelte" notin it),
        $sonde & cut(leggiSe(s.dir / "errori")))
      rec("AC-219", "file con errori: nessun ratify, la cartella è identica", lanciRatify(s).len == 0 and fotografia(d) == prima, $lanciRatify(s))
      s.finisci()
    # numero non valido o nessuna riga scelta: il bottone resta spento, il campo parte vuoto
    block:
      let d = cartellaApprova(luce3)
      let prima = fotografia(d)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "Lampada"], root, @[("BCDD_EDITOR_PROVA_CLIC",
        "#c-Luce|!a-ok|!a-num|=a-num:D12|@a-sel-g1|!a-ok|?a-num-err|=a-num:D-|!a-ok|=a-num:D-12|!a-ok|@a-sel-g1|!a-ok|?scheda-nota")])
      let fine = attendi(s.trace, "sonda Q:scheda-nota", 40)
      sleep(500)
      raccogli(s)
      let sonde = sondeDi(s)
      rec("AC-219", "numero non valido: spento senza righe scelte; il campo parte vuoto; D12 e D- lasciano il bottone spento; D-12 con una riga lo accende; senza la riga si rispegne",
        fine and sonde.len >= 8 and sonde[0] == "a-ok spento" and sonde[1] == "a-num acceso valore=" and sonde[2] == "a-ok spento" and
        "Scrivilo così" in sonde[3] and sonde[4] == "a-ok spento" and sonde[5] == "a-ok acceso" and sonde[6] == "a-ok spento", $sonde)
      rec("AC-219", "numero non valido: nessun ratify, la cartella è identica", lanciRatify(s).len == 0 and fotografia(d) == prima, $lanciRatify(s))
      s.finisci()
    # dopo «Scrivi le righe accettate» di Completa: lo stesso elenco, con la riga appena scritta (g2a) già scelta e le altre no
    block:
      let d = cartellaCompleta()
      regProva(d, [5])
      var s = nuovaSessione()
      let clic = "#c-Luce|@b-completa|=c-testo-1:fra tre minuti circa|@c-avanti|@c-acc-p1|@c-sca-p2|@c-scrivi|!a-sel-g2a|!a-sel-g1|=a-num:D-5|@a-ok"
      s.avviaEditor(@["--dir", d, "Lampada"], root, ambienteFinto(s) & @[("BCDD_EDITOR_PROVA_CLIC", clic)])
      let fine = attendi(s.trace, "pagina 5", 60)
      rec("AC-219", "dopo Completa: cinque disegni (apertura, due tempi, scrittura, approvazione)", fine, cut(leggiSe(s.dir / "errori")) & " " & cut(leggiSe(s.trace), 900))
      sleep(300)
      raccogli(s)
      let sonde = sondeDi(s)
      rec("AC-219", "dopo Completa: g2a, appena scritta, è già scelta; g1 no", sonde.len >= 2 and sonde[0] == "a-sel-g2a acceso scelto=true" and sonde[1] == "a-sel-g1 acceso scelto=false", $sonde)
      rec("AC-219", "dopo Completa: si approva solo g2a (un ratify), e il file è quello di `bcdd ratify … g2a D-5`",
        lanciRatify(s) == @["ratify Luce.csc --dir . --csc Luce g2a D-5"] and leggiSe(d / "Luce.csc") == oracolo(luceDopo, @[rat("g2a", "D-5")]), $lanciRatify(s))
      s.finisci()

  # --- AC-220 e AC-221: la casella di testo e Nuova versione, con tests/bcdd_prova
  block:
    let luce = root / "prove" / "f3" / "luce"
    let rf = root / "prove" / "f2" / "refine"
    let lampadaC = "ENTITY Lampada VERSION 0.1\n  PURPOSE \"La lampada\"\n  OFFERS Luce\nEND\n"
    proc sondeP(s: Sess): seq[string] = leggiSe(s.trace).splitLines().filterIt("sonda Q:" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])
    proc nSave(s: Sess): int = azioniLanci(s).count("save")
    proc cartellaLuce(testo: string): string =
      result = newWd0()
      writeFile(result / "Luce.csc", testo)
      writeFile(result / "Lampada.csc", lampadaC)
    proc ratifica(d: string, chiamate: seq[seq[string]]) =
      for a in chiamate: discard runExe(bcddProva, a, d)
    # --- AC-220: la casella, una dopo l'altra: versione dell'intestazione (con il nome sbagliato che avvisa), CAPABILITY, un commento
    # svuotato (con conferma), un testo con un errore (scritto lo stesso), Torna indietro
    block:
      let d = newWd0()
      writeFile(d / "Prova.csc", "CSC Prova VERSION 0.1\n  PURPOSE \"Una prova\"\n  -- da svuotare\n  CAPABILITY Accendi\n  EVENT IN premuto\n" &
        "  GUARANTEE p1: VERBAL \"Una promessa\"\n                VERIFY BY JUDGEMENT \"l'operatore\"\nEND\n")
      writeFile(d / "Ent.csc", "ENTITY Ent VERSION 0.1\n  PURPOSE \"x\"\n  OFFERS Prova\nEND\n")
      var s = nuovaSessione()
      let clic = "#c-Prova|#r-1|!f-testo|=f-testo:CSC Altro VERSION 0.1|?e-f-testo|=f-testo:CSC Prova VERSION 0.2|@f-ok|" &
        "#r-4|=f-testo:  CAPABILITY Spegni|@f-ok|" &
        "#r-3|=f-testo:|@f-ok|?scheda-modulo|@f-ok|" &
        "#r-3|=f-testo:  CAPABILITY Spegni\n  CAPABILITY Spegni|@f-ok|" &
        "@b-annulla|@f-ok"
      s.avviaEditor(@["--dir", d, "Ent"], root, @[("BCDD_EDITOR_PROVA_CLIC", clic)])
      let fine = attendi(s.trace, "pagina 6", 40)
      rec("AC-220", "i sei disegni (apertura, quattro scritture, torna indietro)", fine, cut(leggiSe(s.dir / "errori")) & " " & cut(leggiSe(s.trace), 900))
      sleep(300)
      raccogli(s)
      let sonde = sondeP(s)
      rec("AC-220", "la casella dell'intestazione mostra la riga com'è; con un altro nome dice «Il file resta Prova.csc…»",
        sonde.len >= 3 and sonde[0] == "f-testo acceso valore=CSC Prova VERSION 0.1" and
        sonde[1] == "e-f-testo visibile Il file resta Prova.csc: se cambi il nome, il controllo segnala un errore.", $sonde)
      rec("AC-220", "svuotare un commento chiede conferma in una frase, con «Torna indietro»",
        sonde.len >= 3 and sonde[2].startsWith("scheda-modulo visibile Tolgo la riga 3 da Prova?") and "Torna indietro di un'azione" in sonde[2], $sonde)
      rec("AC-220", "cinque save: versione, CAPABILITY, commento tolto, testo con errore, torna indietro", nSave(s) == 5, $azioniLanci(s))
      rec("AC-220", "il testo con l'errore è scritto lo stesso e la pagina dà il messaggio di bcdd (nome già usato)",
        "nome già usato alla riga 3" in paginaN(s, 5) and "Non riuscito" notin paginaN(s, 5), cut(paginaN(s, 5)[max(0, paginaN(s, 5).len - 500) .. ^1]))
      let attesa = "CSC Prova VERSION 0.2\n  PURPOSE \"Una prova\"\n  CAPABILITY Spegni\n  EVENT IN premuto\n" &
        "  GUARANTEE p1: VERBAL \"Una promessa\"\n                VERIFY BY JUDGEMENT \"l'operatore\"\nEND\n"
      rec("AC-220", "dopo Torna indietro Prova.csc è riga per riga quello delle prime tre scritture", leggiSe(d / "Prova.csc").splitLines() == attesa.splitLines(), leggiSe(d / "Prova.csc"))
      rec("AC-220", "Ent.csc non è stato toccato", leggiSe(d / "Ent.csc") == "ENTITY Ent VERSION 0.1\n  PURPOSE \"x\"\n  OFFERS Prova\nEND\n", "")
      s.finisci()
    # righe approvate: né la STATUS né la promessa aprono la casella (la nota dice Nuova versione); nessuna scrittura
    block:
      let d = cartellaLuce(readFile(luce / "Luce.csc"))
      ratifica(d, @[@["ratify", "Luce.csc", "D-1"]])
      let prima = fotografia(d)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "Lampada"], root, @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|#r-2|?scheda-nota|?f-testo|#r-5|?scheda-nota|?f-testo|#r-1|?scheda-nota|?f-testo")])
      let fine = attendi(s.trace, "sonda Q:f-testo", 30)
      sleep(500)
      raccogli(s)
      let sonde = sondeP(s)
      rec("AC-220", "riga approvata: la nota dice «per cambiarla usa Nuova versione» e la casella non c'è, per STATUS e per la promessa",
        fine and sonde.len >= 6 and sonde[0] == "scheda-nota visibile Questa riga è già approvata (fa parte del contratto): per cambiarla usa Nuova versione." and
        sonde[1] == "f-testo assente" and sonde[2] == sonde[0] and sonde[3] == "f-testo assente", $sonde)
      rec("AC-220", "l'intestazione di un connettore approvato non apre la casella: stessa nota, f-testo assente (D-236)",
        sonde.len >= 6 and sonde[4] == sonde[0] and sonde[5] == "f-testo assente", $sonde)
      rec("AC-220", "nessuna scrittura: file uguali e nessun save", fotografia(d) == prima and nSave(s) == 0, $azioniLanci(s))
      s.finisci()
    # STATUS RATIFIED scritto nella casella non approva niente: bcdd save lo rifiuta; e un testo non cambiato non scrive
    block:
      let d = newWd0()
      copyFile(rf / "Luce.csc", d / "Luce.csc")
      writeFile(d / "Lampada.csc", lampadaC)
      let prima = fotografia(d)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "Lampada"], root, @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|#r-4|@f-ok|?scheda-nota|#r-4|=f-testo:  STATUS RATIFIED BY D-5|@f-ok")])
      let fine = attendi(s.trace, "pagina 2", 30)
      sleep(500)
      raccogli(s)
      let sonde = sondeP(s)
      rec("AC-220", "testo non cambiato: «non ho scritto niente», nessun save", sonde.len >= 1 and sonde[0] == "scheda-nota visibile Il testo non è cambiato: non ho scritto niente.", $sonde)
      rec("AC-220", "STATUS RATIFIED BY nella casella: rifiutato da bcdd save, il messaggio è mostrato, il file è uguale",
        fine and nSave(s) == 1 and "Non riuscito" in paginaN(s, 2) and fotografia(d) == prima, cut(paginaN(s, 2)[max(0, paginaN(s, 2).len - 400) .. ^1]))
      s.finisci()
    # un messaggio che rimandava a un editor di testo apre la casella sulla riga di cui parla
    block:
      let d = newWd0()
      discard runExe(bcddProva, @["new", "Canale"], d)
      writeFile(d / "Nodo.csc", "ENTITY Nodo VERSION 0.1\n  PURPOSE \"Un nodo\"\n  OFFERS Canale  -- una nota\nEND\n")
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "Nodo"], root, @[("BCDD_EDITOR_PROVA_CLIC", "#c-Canale|@b-togli|@f-ok|!f-testo|?scheda-modulo|=f-testo:  OFFERS Canale|@f-ok")])
      let fine = attendi(s.trace, "pagina 3", 30)
      sleep(500)
      raccogli(s)
      let sonde = sondeP(s)
      rec("AC-220", "togli una riga di forma strana: l'errore lo dice e la casella si apre su quella riga",
        fine and "la riga 3 di Nodo è scritta in un modo che qui non so togliere: cambiala nella casella di testo" in paginaN(s, 2) and sonde.len >= 2 and
        sonde[0] == "f-testo acceso valore=  OFFERS Canale  -- una nota" and sonde[1].startsWith("scheda-modulo visibile La riga 3 di Nodo"), $sonde)
      rec("AC-220", "la riga riscritta senza il commento: un solo save, file riga per riga",
        nSave(s) == 1 and leggiSe(d / "Nodo.csc").splitLines() == "ENTITY Nodo VERSION 0.1\n  PURPOSE \"Un nodo\"\n  OFFERS Canale\nEND\n".splitLines(), leggiSe(d / "Nodo.csc"))
      s.finisci()

    # --- AC-221: Nuova versione
    let rawR = (let dd = cartellaLuce(readFile(luce / "Luce.csc")); ratifica(dd, @[@["ratify", "Luce.csc", "D-1"]]); readFile(dd / "Luce.csc"))
    let attesaR = "-- VERSION 0.2: Anche a metà\n" & rawR.replace("VERSION 0.1", "VERSION 0.2").replace("STATUS RATIFIED BY D-1", "STATUS HYPOTHESIS")
    # connettore approvato, nessuna riga scelta: prima gli errori (frase vuota, numero uguale), poi la scrittura giusta
    block:
      let d = cartellaLuce(rawR)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "Lampada"], root, @[("BCDD_EDITOR_PROVA_CLIC",
        "#c-Luce|?b-versione|@b-versione|!f-versione|@f-ok|?e-f-frase|=f-frase:Anche a metà|=f-versione:0.1|@f-ok|?e-f-versione|=f-versione:0.2|@f-ok|?scheda-vers|?b-versione")])
      let fine = attendi(s.trace, "sonda Q:b-versione assente", 30)
      sleep(500)
      raccogli(s)
      let sonde = sondeP(s)
      rec("AC-221", "il bottone c'è; il numero è già riempito con 0.2; frase vuota e numero uguale a quello di adesso sono rifiutati con il loro messaggio",
        fine and sonde.len >= 6 and sonde[0] == "b-versione visibile Nuova versione" and sonde[1] == "f-versione acceso valore=0.2" and
        sonde[2] == "e-f-frase visibile Scrivi che cosa cambia, in una frase." and
        sonde[3] == "e-f-versione visibile È il numero di adesso (0.1): scrivine uno diverso.", $sonde)
      rec("AC-221", "una sola save, e Luce.csc è riga per riga: commento sopra, 0.2, STATUS HYPOTHESIS, il resto uguale",
        nSave(s) == 1 and leggiSe(d / "Luce.csc").splitLines() == attesaR.splitLines(), leggiSe(d / "Luce.csc"))
      rec("AC-221", "sotto il titolo: «nuova versione da approvare»; il bottone non c'è più",
        sonde.len >= 6 and sonde[4] == "scheda-vers visibile nuova versione da approvare" and sonde[5] == "b-versione assente", $sonde)
      let chk = runExe(bcdd, @["check", "--dir", ".", "Luce.csc"], d)
      rec("AC-221", "bcdd check sul risultato: nessun errore", chk.code == 0 and "esito: nessun errore" in chk.output, cut(chk.output))
      s.finisci()
    # Torna indietro dopo Nuova versione: `bcdd save --undo` rimette il testo esatto di prima e toglie Luce.csc.prima
    block:
      let d = cartellaLuce(rawR)
      let prima = fotografia(d)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "Lampada"], root, @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|@b-versione|=f-frase:Anche a metà|@f-ok|@b-annulla|@f-ok")])
      let fine = attendi(s.trace, "pagina 3", 30)
      sleep(500)
      raccogli(s)
      let p3 = paginaN(s, 3)
      rec("AC-221", "Torna indietro dopo Nuova versione riesce: Luce.csc è com'era, byte per byte, e Luce.csc.prima non c'è più",
        fine and "Non riuscito" notin p3 and "Scritti i file: Luce.csc" in p3 and leggiSe(d / "Luce.csc") == prima["Luce.csc"][0] and
        not fileExists(d / "Luce.csc.prima"), cut(p3[max(0, p3.len - 500) .. ^1]))
      rec("AC-221", "due lanci di save: la scrittura e `save --undo --expect`", azioniLanci(s).count("save") == 2 and
        righe(s.lanci).filterIt(it.startsWith("save ") and " --undo " in it).len == 1, $azioniLanci(s) & " " & $righe(s.lanci))
      s.finisci()
    # righe con una loro decisione: nessuna scelta all'inizio; una scelta torna gialla, l'altra resta verde; poi la riga gialla si cambia con il modulo
    block:
      let d = newWd0()
      copyFile(rf / "Luce.csc", d / "Luce.csc")
      writeFile(d / "Lampada.csc", lampadaC)
      ratifica(d, @[@["ratify", "Luce.csc", "--dir", ".", "--csc", "Luce", "g1", "D-9"], @["ratify", "Luce.csc", "--dir", ".", "--csc", "Luce", "g2", "D-8"]])
      let base = readFile(d / "Luce.csc")
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "Lampada"], root, @[("BCDD_EDITOR_PROVA_CLIC",
        "#c-Luce|@b-versione|?scheda-modulo|!v-sel-g1|!v-sel-g2|=f-frase:Più pronta|=f-versione:0.2|@v-sel-g1|@f-ok|#r-11|=f-frase:Una pressione accende subito la luce|@f-ok")])
      let fine = attendi(s.trace, "pagina 3", 30)
      sleep(500)
      raccogli(s)
      let sonde = sondeP(s)
      rec("AC-221", "l'elenco: «Rimetti da approvare anche queste…», g1 e g2 con la loro frase, nessuna casella scelta",
        sonde.len >= 3 and "Rimetti da approvare anche queste (per poterle cambiare)" in sonde[0] and "Promessa g1: «Una pressione accende la luce»" in sonde[0] and
        "Promessa g2:" in sonde[0] and sonde[1] == "v-sel-g1 acceso scelto=false" and sonde[2] == "v-sel-g2 acceso scelto=false", $sonde)
      let attesa = base.replace("CSC Luce VERSION 0.1", "-- VERSION 0.2: Più pronta\nCSC Luce VERSION 0.2").replace("g1 STATUS RATIFIED BY D-9:", "g1 STATUS HYPOTHESIS:").
        replace("\"Una pressione accende la luce\"\n                VERIFY", "\"Una pressione accende subito la luce\"\n" & repeat(' ', "  GUARANTEE g1 STATUS HYPOTHESIS: ".len) & "VERIFY")
      rec("AC-221", "g1 scelta e poi cambiata con il modulo: due save; g2 resta approvata con la sua decisione; file riga per riga",
        fine and nSave(s) == 2 and leggiSe(d / "Luce.csc").splitLines() == attesa.splitLines() and "g2 STATUS RATIFIED BY D-8:" in attesa, leggiSe(d / "Luce.csc"))
      let chk = runExe(bcdd, @["check", "--dir", ".", "Luce.csc"], d)
      rec("AC-221", "bcdd check sul risultato: nessun errore", chk.code == 0 and "esito: nessun errore" in chk.output, cut(chk.output))
      s.finisci()

  # --- AC-196: la rete
  block:
    let (o, c) = execCmdEx("unshare -rn " & quoteShell(getAppFilename()) & " --rete-interna", workingDir = root)
    var conn = -1
    var stray: seq[string]
    var pagina, viva = false
    for l in o.splitLines():
      if l.startsWith("CONNESSIONI "): conn = parseInt(l[12 .. ^1])
      if l.startsWith("STRAY "): stray.add l[6 .. ^1]
      if l == "PAGINA true": pagina = true
      if l == "VIVA true": viva = true
    rec("AC-196", "la sessione dentro unshare -rn gira, con la pagina disegnata", pagina and c == 0, "codice " & $c & " " & cut(o))
    rec("AC-196", "l'ascoltatore riceve 0 connessioni", conn == 0, "connessioni " & $conn)
    rec("AC-196", "ss non mostra mai un socket oltre all'ascoltatore, nessuno in ascolto dell'editor", stray.len == 0, stray.join(" | "))
    rec("AC-196", "l'editor è rimasto vivo per tutta la sonda", viva, o)

# la scelta grafica letta dalla traccia, e la memoria dei check contata sui lanci
if xvfbOk:
  # AC-222: sotto Xvfb il display è :N, quindi locale; la variabile dell'editor e quella di WebKit cambiano la scelta
  for (nome, extra, atteso) in [("senza variabili: locale, composizione spenta", newSeq[(string, string)](), "remoto=false politica=pgSpenta"),
      ("BCDD_EDITOR_COMPOSITING=on", @[("BCDD_EDITOR_COMPOSITING", "on")], "remoto=false politica=pgAccesa"),
      ("WEBKIT_DISABLE_COMPOSITING_MODE nell'ambiente: non si tocca", @[("WEBKIT_DISABLE_COMPOSITING_MODE", "1")], "remoto=false politica=pgPredefinita")]:
    var s = nuovaSessione()
    let pronto = apriEPronto(s, @["--dir", "prove/f3/luce", "LuceScale"], root, extra)
    rec("AC-222", "la finestra si apre (" & nome & ")", pronto, cut(leggiSe(s.dir / "errori")))
    rec("AC-222", "la traccia dice la scelta: " & nome, ("grafica " & atteso) in leggiSe(s.trace), cut(leggiSe(s.trace)))
    s.finisci()
  # AC-223: due azioni di fila. All'apertura 8 check (cartella fredda); la rilettura di ogni azione si risponde dalla memoria,
  # dopo ogni scrittura si rileggono gli 8 file più quello nuovo
  block:
    let d = copiaCartella(root / "prove" / "f3" / "luce")
    var s = nuovaSessione()
    s.avviaEditor(@["--dir", d, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC",
      "@b-nuova|=f-nome:Alfa|=f-scopo:Un caso|@f-ok|@b-nuova|=f-nome:Beta|=f-scopo:Un altro caso|@f-ok")])
    let fine = attendi(s.trace, "pagina 3", 30)
    rec("AC-223", "i tre disegni (apertura e due azioni)", fine, cut(leggiSe(s.dir / "errori")) & cut(leggiSe(s.trace), 500))
    sleep(300)
    raccogli(s)
    let az = azioniLanci(s)
    rec("AC-223", "lanci: 8 check all'apertura, poi (rilettura dalla memoria) solo la scrittura e i check dopo di essa: 8+9+10 check, 2 scritture",
      az.count("check") == 8 + 9 + 10 and az.count("new") + az.count("save") == 2, $az.count("check") & " check, " & $az)
    rec("AC-223", "la traccia dice che la rilettura dell'azione è venuta dalla memoria (8 volte per azione)",
      righe(s.trace).countIt("check_in_memoria" in it) >= 16, $righe(s.trace).countIt("check_in_memoria" in it))
    rec("AC-223", "i file nuovi ci sono e sono quelli di `bcdd new`", fileExists(d / "Alfa.csc") and fileExists(d / "Beta.csc"), "")
    let pag3 = paginaN(s, 3)
    rec("AC-223", "l'ultimo disegno mostra Alfa e Beta", "Alfa" in pag3 and "Beta" in pag3, cut(pag3))
    s.finisci()
  # AC-223: una scrittura fatta da un altro programma fra due azioni non si perde (la memoria non serve il vecchio)
  block:
    let d = copiaCartella(root / "prove" / "f3" / "luce")
    var s = nuovaSessione()
    s.avviaEditor(@["--dir", d, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC",
      "@b-nuova|=f-nome:Alfa|=f-scopo:Un caso|@f-ok|~|@b-pubblico|=f-csc:Canale|=f-lato:OFFERS|@f-ok")])
    let attesa = attendi(s.trace, "attesa_fuoco", 30)
    rec("AC-223", "la prima azione è fatta e la prova aspetta il fuoco", attesa, cut(leggiSe(s.dir / "errori")) & cut(leggiSe(s.trace), 500))
    if attesa:
      let w = trovaFinestra(display, "BCDD editor")
      writeFile(d / "Alfa.csc", leggiSe(d / "Alfa.csc").replace("Un caso", "Un caso cambiato fuori"))
      focusAltrove(display, w)
      let fine = attendi(s.trace, "pagina 4", 30)
      rec("AC-223", "dopo la scrittura esterna e la seconda azione: quattro disegni", fine, cut(leggiSe(s.dir / "errori")) & cut(leggiSe(s.trace), 700))
      sleep(300)
      rec("AC-223", "il disegno dopo la scrittura esterna ha il testo nuovo, non quello in memoria", "Un caso cambiato fuori" in paginaN(s, 3), cut(paginaN(s, 3)))
      rec("AC-223", "la seconda azione (+ Connettore pubblico su Alfa) riesce sul file com'è adesso: ha il testo di fuori e il connettore nuovo",
        "Un caso cambiato fuori" in leggiSe(d / "Alfa.csc") and "OFFERS Canale" in leggiSe(d / "Alfa.csc") and "Non riuscito" notin paginaN(s, 4) and
        "mentre lo leggevo" notin paginaN(s, 4), cut(leggiSe(d / "Alfa.csc")) & cut(paginaN(s, 4)))
    s.finisci()
  # AC-223: «Torna indietro» non rimette il disegno di prima dalla memoria: la scheda torna ad avere la promessa tolta
  block:
    let d = copiaCartella(root / "prove" / "f3" / "luce")
    var s = nuovaSessione()
    s.avviaEditor(@["--dir", d, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC", "@t-dentro|#p-lampada|#r-5|@f-togli|@f-ok|@b-annulla|@f-ok")])
    let fine = attendi(s.trace, "pagina 3", 30)
    rec("AC-223", "togli la promessa e torna indietro: tre disegni", fine, cut(leggiSe(s.dir / "errori")) & cut(leggiSe(s.trace), 500))
    const promessa = "Dopo un accendi la luce è piena"
    rec("AC-223", "dopo «togli» la scheda non ha più la promessa; dopo «torna indietro» ce l'ha di nuovo",
      promessa notin paginaN(s, 2) and promessa in paginaN(s, 3), "")
    s.finisci()

# il tasto destro non apre un menu (il numero delle finestre visibili non cambia)
if xvfbOk:
  var s = nuovaSessione()
  let pronto = apriEPronto(s, @["--dir", "prove/f3/luce", "LuceScale"], root)
  if pronto:
    let w = trovaFinestra(display, "BCDD editor")
    sleep(1000)
    proc visibili(): int = xdo(display, @["search", "--onlyvisible", "--name", ""]).splitLines().filterIt(it.len > 0).len
    let prima = visibili()
    discard xdo(display, @["mousemove", "--window", w, "300", "300", "click", "3"])
    sleep(1500)
    let dopo = visibili()
    rec("AC-196", "il tasto destro sulla vista non apre finestre (menu): visibili prima e dopo uguali", w.len > 0 and prima >= 1 and prima == dopo,
      "prima " & $prima & " dopo " & $dopo)
  else: rec("AC-196", "il tasto destro: la finestra si apre", false, cut(leggiSe(s.dir / "errori")))
  s.finisci()

# 080:7:10 AC-227..AC-230: l'albero delle entità, la ricerca, Metti dentro, Sposta in, Togli l'entità.
# Una cartella di prova con un'entità in due posti (Pulsante), un giro (Ciclo e Figlio), un posto senza entità (voce : Altoparlante)
# e due entità con righe approvate (Saldata, Padre). Il trascinamento si prova qui con gli eventi del trascinamento (a mano lo prova l'operatore).
const
  alAscensore = "ENTITY Ascensore VERSION 0.1\n  PURPOSE \"La cabina\"\n  COMPOSED OF\n    su    : Pulsante\n    giu   : Pulsante\n    motore : Motore\nEND\n"
  alCitofono = "ENTITY Citofono VERSION 0.1\n  PURPOSE \"Il citofono\"\n  COMPOSED OF\n    pulsante : Pulsante\n    voce : Altoparlante\nEND\n"
  alPulsante = "ENTITY Pulsante VERSION 0.1\n  PURPOSE \"Il pulsante\"\nEND\n"
  alMotore = "ENTITY Motore VERSION 0.1\n  PURPOSE \"Il motore\"\nEND\n"
  alCavo = "ENTITY Cavo VERSION 0.1\n  PURPOSE \"Un cavo\"\nEND\n"
  alCiclo = "ENTITY Ciclo VERSION 0.1\n  PURPOSE \"Un giro\"\n  COMPOSED OF\n    figlio : Figlio\nEND\n"
  alFiglio = "ENTITY Figlio VERSION 0.1\n  PURPOSE \"Dentro il giro\"\n  COMPOSED OF\n    ciclo : Ciclo\nEND\n"
  alSaldata = "ENTITY Saldata VERSION 0.1\n  PURPOSE \"Una entità con una promessa approvata\"\n  GUARANTEE s1 STATUS RATIFIED BY D-1: VERBAL \"Fa quello che deve\"\n                VERIFY BY INSPECTION \"il rapporto\"\nEND\n"
  alPadre = "ENTITY Padre VERSION 0.1\n  PURPOSE \"Un contenitore con una promessa approvata\"\n  COMPOSED OF\n    figlia : Figlia\n  GUARANTEE p1 STATUS RATIFIED BY D-1: VERBAL \"Contiene la figlia\"\n                VERIFY BY INSPECTION \"il rapporto\"\nEND\n"
  alFiglia = "ENTITY Figlia VERSION 0.1\n  PURPOSE \"La figlia\"\nEND\n"

proc cartellaAlbero(): string =
  let d = newWd0()
  for (n, t) in [("Ascensore", alAscensore), ("Citofono", alCitofono), ("Pulsante", alPulsante), ("Motore", alMotore), ("Cavo", alCavo),
      ("Ciclo", alCiclo), ("Figlio", alFiglio), ("Saldata", alSaldata), ("Padre", alPadre), ("Figlia", alFiglia)]:
    writeFile(d / (n & ".csc"), t)
  d

proc sondeDi(s: Sess): seq[string] = leggiSe(s.trace).splitLines().filterIt("sonda Q:" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])

proc sessAlbero(d, clic, attesa: string): Sess =
  result = nuovaSessione()
  result.avviaEditor(@["--dir", d], root, @[("BCDD_EDITOR_PROVA_CLIC", clic)])
  discard attendi(result.trace, attesa, 40)
  sleep(500)
  raccogli(result)

block:
  # AC-227: l'albero (8.2) e la ricerca (8.3)
  let d = cartellaAlbero()
  let prima = fotografia(d)
  var s = sessAlbero(d, "^|#tri:Ciclo/figlio|^|=albero-cerca:puls|^|:albero-cerca:Escape|!albero-cerca|=albero-cerca:motore|:albero-cerca:Enter|?scheda-nome|" &
    "=albero-cerca:|#alb:Ascensore/su|!b-sposta|@b-albero|^|@b-albero|^|=albero-cerca:zzz|^", "sonda Q:^albero aperto larg=196 righe=0")
  let q = sondeDi(s)
  let ok = q.len >= 9
  rec("AC-227", "la sessione risponde a tutte le sonde", ok, cut($q, 600))
  if ok:
    let a0 = q[0]
    proc pos(t, x: string): int = t.find(x)
    rec("AC-227", "in cima le entità che non occupano posti, in ordine alfabetico; Pulsante e Motore, che occupano posti, non sono in cima",
      pos(a0, "1:Ascensore") in 1 .. pos(a0, "1:Cavo") and pos(a0, "1:Cavo") < pos(a0, "1:Citofono") and "1:Pulsante" notin a0 and "1:Motore" notin a0 and "1:Figlia" notin a0, cut(a0, 500))
    rec("AC-227", "sotto Ascensore i suoi posti nell'ordine di COMPOSED OF, come «posto — Entità» (pulsante : Pulsante è solo «Pulsante»)",
      pos(a0, "2:su — Pulsante") < pos(a0, "2:giu — Pulsante") and pos(a0, "2:giu — Pulsante") < pos(a0, "2:Motore") and "1:Citofono>[sospesa] | 2:Pulsante[" in a0, cut(a0, 500))
    rec("AC-227", "un'entità in più posti ha il segno ≡ con «anche in: …»; il pallino dà lo stato (chiusa, sospesa)",
      "≡(anche in: Ascensore (giu), Citofono)" in a0 and "≡(anche in: Ascensore (su, giu))" in a0 and "1:Ascensore>[chiusa]" in a0 and "1:Citofono>[sospesa]" in a0, cut(a0, 500))
    rec("AC-227", "un posto senza entità nella cartella è grigio, «parte mancante»", "2:voce — Altoparlante[mancante]{parte mancante" in a0, cut(a0, 500))
    rec("AC-227", "un giro: il ciclo si apre una volta e il ramo ripetuto ha ↻ e non si apre oltre",
      "1:Ciclo>[chiusa]" in a0 and "2:Figlio=[chiusa]" in a0 and "3:Ciclo[chiusa]{↻(" in q[1] and "4:" notin q[1], cut(q[1], 500))
    rec("AC-227", "la ricerca «puls»: i rami che portano a Pulsante, aperti, con la parte che combacia (Puls); niente Cavo né Motore",
      "<Puls>" in q[2] and "righe=5" in q[2] and "2:su — Pulsante" in q[2] and "Cavo" notin q[2] and "Motore" notin q[2], cut(q[2], 500))
    rec("AC-227", "Esc svuota il campo", q[3].endsWith("valore="), q[3])
    rec("AC-227", "Invio sceglie il primo risultato: la scheda è Motore", "Motore" in q[4], q[4])
    rec("AC-227", "un posto scelto nell'albero mostra «Sposta in…» nella scheda", "acceso" in q[5], q[5])
    rec("AC-227", "il bottone chiude e riapre il riquadro", "chiuso" in q[6] and "aperto" in q[7] and "righe=14" in q[7], q[6][0 .. 30] & " / " & q[7][0 .. 30])
    rec("AC-227", "una ricerca senza risultati non mostra nessuna riga", "righe=0" in q[8], q[8])
  rec("AC-227", "l'albero non scrive niente: file uguali, nessun save", fotografia(d) == prima and azioniLanci(s).count("save") == 0, $azioniLanci(s))
  s.finisci()

block:
  # AC-228: Metti dentro e Sposta in, con il bottone e con il trascinamento, e Torna indietro
  let orig = cartellaAlbero()
  let clicMetti = "#alb:Cavo|@b-metti|?f-dove-Pulsante|?f-dove-Cavo|=f-cerca:cit|@f-dove-Citofono|?f-frase|=f-posto:cavo|@f-ok"
  let citMetti = alCitofono.replace("    voce : Altoparlante\n", "    voce : Altoparlante\n    cavo : Cavo\n")
  block:
    let d = cartellaAlbero()
    var s = sessAlbero(d, clicMetti, "pagina 2")
    let q = sondeDi(s)
    rec("AC-228", "Metti dentro con il bottone: Citofono.csc ha il posto nuovo, riga per riga; gli altri file sono quelli di prima",
      readFile(d / "Citofono.csc").splitLines() == citMetti.splitLines() and readFile(d / "Cavo.csc") == alCavo and readFile(d / "Ascensore.csc") == alAscensore, readFile(d / "Citofono.csc"))
    rec("AC-228", "un solo save; la frase dice «Metto Cavo dentro Citofono, al posto:» e il nome proposto è «cavo»; l'elenco non offre Cavo (se stesso)",
      azioniLanci(s).count("save") == 1 and q.len >= 3 and "Metto Cavo dentro Citofono, come parte con il nome:" in q[2] and "assente" in q[1], $azioniLanci(s) & " " & cut($q, 300))
    s.finisci()
  block:
    let d = cartellaAlbero()
    var s = sessAlbero(d, clicMetti & "|@b-annulla|@f-ok", "pagina 3")
    rec("AC-228", "Torna indietro rimette Citofono.csc com'era (byte per byte); un save in più", readFile(d / "Citofono.csc") == alCitofono and azioniLanci(s).count("save") == 2, $azioniLanci(s))
    s.finisci()
  block:
    # le regole: nome già usato, un giro, un'entità dentro se stessa
    let d = cartellaAlbero()
    let prima = fotografia(d)
    var s = sessAlbero(d, "#alb:Cavo|@b-metti|@f-dove-Ascensore|=f-posto:su|?e-f-posto|!f-ok|#alb:Ascensore|@b-metti|?f-dove-Pulsante|?f-dove-Motore|?f-dove-Ascensore|?f-dove-Cavo", "sonda Q:f-dove-Cavo")
    let q = sondeDi(s)
    rec("AC-228", "nome già usato: il modulo lo dice prima di scrivere e «Sì» è spento",
      q.len >= 2 and "Ascensore ha già una parte che si chiama su." in q[0] and "spento" in q[1], cut($q, 300))
    rec("AC-228", "Ascensore non si mette dentro se stessa né dentro ciò che contiene (Pulsante, Motore): l'elenco non li offre; Cavo sì",
      q.len >= 6 and "assente" in q[2] and "assente" in q[3] and "assente" in q[4] and "visibile" in q[5], cut($q, 400))
    rec("AC-228", "nessuna scrittura", fotografia(d) == prima and azioniLanci(s).count("save") == 0, $azioniLanci(s))
    s.finisci()
  block:
    # il trascinamento: un'entità su un'altra apre «Metti dentro»; un posto su un'entità apre «Sposta in»; un giro non è un bersaglio
    let d = cartellaAlbero()
    let prima = fotografia(d)
    var s = sessAlbero(d, "/Cavo>Ascensore|?f-frase|@f-annulla|/Ascensore>Ascensore/su|/Citofono/pulsante>Cavo|?f-frase|@f-annulla|/Cavo>Cavo|/Padre>Ciclo/figlio/ciclo", "sonda Q:/trascina rifiutato")
    sleep(700)
    let q = sondeDi(s)
    let ok = q.len >= 7
    rec("AC-228", "il trascinamento: Cavo su Ascensore è accettato e apre «Metto Cavo dentro Ascensore»", ok and "accettato" in q[0] and "Metto Cavo dentro Ascensore, come parte con il nome:" in q[1], cut($q, 400))
    rec("AC-228", "Ascensore su un posto di ciò che contiene farebbe un giro: rifiutato", ok and "rifiutato" in q[2], cut($q, 400))
    rec("AC-228", "un posto (pulsante di Citofono) su Cavo apre «Sposto la parte pulsante (Pulsante) da Citofono a Cavo»", ok and "accettato" in q[3] and "Sposto la parte pulsante (Pulsante) da Citofono a Cavo, con il nome:" in q[4], cut($q, 400))
    rec("AC-228", "un'entità su se stessa non è un bersaglio", ok and "rifiutato" in q[5], cut($q, 400))
    rec("AC-228", "il trascinamento da solo non scrive: file uguali", fotografia(d) == prima and azioniLanci(s).count("save") == 0, $azioniLanci(s))
    s.finisci()
  block:
    # Sposta in con il bottone: un posto passa da Citofono ad Ascensore (due save: prima l'arrivo, poi la partenza), poi Torna indietro
    let d = cartellaAlbero()
    let clic = "#alb:Citofono/pulsante|@b-sposta|@f-dove-Ascensore|?f-frase|=f-posto:pulsanteC|@f-ok"
    var s = sessAlbero(d, clic, "pagina 2")
    let q = sondeDi(s)
    rec("AC-228", "Sposta in: il posto è tolto da Citofono.csc e scritto in Ascensore.csc, riga per riga",
      readFile(d / "Citofono.csc").splitLines() == alCitofono.replace("    pulsante : Pulsante\n", "").splitLines() and
      readFile(d / "Ascensore.csc").splitLines() == alAscensore.replace("    motore : Motore\n", "    motore : Motore\n    pulsanteC : Pulsante\n").splitLines(), readFile(d / "Citofono.csc") & readFile(d / "Ascensore.csc"))
    rec("AC-228", "due save, nessun altro file toccato; la frase dice da dove a dove", azioniLanci(s).count("save") == 2 and q.len >= 1 and "Sposto la parte pulsante (Pulsante) da Citofono a Ascensore, con il nome:" in q[0] and
      readFile(d / "Cavo.csc") == alCavo, $azioniLanci(s) & cut($q, 200))
    s.finisci()
    let d2 = cartellaAlbero()
    var s2 = sessAlbero(d2, clic & "|@b-annulla|@f-ok", "pagina 3")
    rec("AC-228", "Torna indietro rimette tutti e due i file com'erano", readFile(d2 / "Citofono.csc") == alCitofono and readFile(d2 / "Ascensore.csc") == alAscensore and azioniLanci(s2).count("save") == 4, $azioniLanci(s2))
    s2.finisci()
  block:
    # Sposta in con il trascinamento in un'entità senza COMPOSED OF: la riga e COMPOSED OF entrano in Cavo
    let d = cartellaAlbero()
    var s = sessAlbero(d, "/Citofono/pulsante>Cavo|@f-ok", "pagina 2")
    rec("AC-228", "trascinando un posto su Cavo: COMPOSED OF e il posto entrano in Cavo.csc, il posto esce da Citofono.csc",
      readFile(d / "Cavo.csc").splitLines() == alCavo.replace("  PURPOSE \"Un cavo\"\n", "  PURPOSE \"Un cavo\"\n  COMPOSED OF\n    pulsante : Pulsante\n").splitLines() and
      readFile(d / "Citofono.csc").splitLines() == alCitofono.replace("    pulsante : Pulsante\n", "").splitLines(), readFile(d / "Cavo.csc") & readFile(d / "Citofono.csc"))
    s.finisci()

block:
  # AC-229: Togli l'entità (8.5): i posti, il file, i connettori che restano, Torna indietro, i rifiuti, la marcia indietro da sola
  block:
    let d = cartellaAlbero()
    let clic = "#alb:Ascensore/su|@b-togli-entita|?f-frase|@f-ok|^"
    var s = sessAlbero(d, clic, "sonda Q:^albero")
    let q = sondeDi(s)
    rec("AC-229", "la conferma elenca i posti: «L'entità Pulsante è usata come 3 parti: su e giu in Ascensore, pulsante in Citofono. Tolgo anche queste parti.»",
      q.len >= 1 and "L'entità Pulsante è usata come 3 parti: su e giu in Ascensore, pulsante in Citofono. Tolgo anche queste parti." in q[0], cut($q, 400))
    rec("AC-229", "i file attesi: Ascensore.csc senza su e giu, Citofono.csc senza pulsante, Pulsante.csc tolto (con Pulsante.csc.prima «tolto»)",
      readFile(d / "Ascensore.csc").splitLines() == alAscensore.replace("    su    : Pulsante\n    giu   : Pulsante\n", "").splitLines() and
      readFile(d / "Citofono.csc").splitLines() == alCitofono.replace("    pulsante : Pulsante\n", "").splitLines() and not fileExists(d / "Pulsante.csc") and
      leggiSe(d / "Pulsante.csc.prima") == "tolto\n" & alPulsante, "")
    rec("AC-229", "tre save (due entità che contengono, poi il file); l'albero non ha più Pulsante; Motore resta sotto Ascensore",
      azioniLanci(s).count("save") == 3 and q.len >= 2 and "Pulsante" notin q[1].replace("Pulsante.csc", "") and "2:Motore" in q[1], $azioniLanci(s) & cut($q, 400))
    s.finisci()
    let d2 = cartellaAlbero()
    var s2 = sessAlbero(d2, clic & "|@b-annulla|@f-ok", "pagina 3")
    rec("AC-229", "Torna indietro: il file torna, i posti tornano, tutti e tre byte per byte; FILE.prima di Pulsante non c'è più",
      readFile(d2 / "Ascensore.csc") == alAscensore and readFile(d2 / "Citofono.csc") == alCitofono and readFile(d2 / "Pulsante.csc") == alPulsante and
      not fileExists(d2 / "Pulsante.csc.prima") and azioniLanci(s2).count("save") == 6, $azioniLanci(s2))
    s2.finisci()
  block:
    # un'entità senza posti: la frase semplice; i connettori restano
    let d = cartellaAlbero()
    writeFile(d / "Cavo.csc", alCavo.replace("  PURPOSE \"Un cavo\"\n", "  PURPOSE \"Un cavo\"\n  OFFERS Segnale\n"))
    discard runExe(bcdd, @["new", "Segnale"], d)
    var s = sessAlbero(d, "#alb:Cavo|@b-togli-entita|?f-frase|@f-ok", "pagina 2")
    let q = sondeDi(s)
    rec("AC-229", "«Tolgo l'entità Cavo? Il file Cavo.csc viene tolto; i suoi connettori restano.»; Cavo.csc se ne va e Segnale.csc resta",
      q.len >= 1 and "Tolgo l'entità Cavo? Il file Cavo.csc viene tolto; i suoi connettori restano." in q[0] and not fileExists(d / "Cavo.csc") and fileExists(d / "Segnale.csc") and
      azioniLanci(s).count("save") == 1, cut($q, 300) & $azioniLanci(s))
    s.finisci()
  block:
    # i rifiuti: righe approvate, scritto niente
    let d = cartellaAlbero()
    let prima = fotografia(d)
    var s = sessAlbero(d, "#alb:Saldata|@b-togli-entita|?f-frase|?f-ok|#alb:Padre/figlia|@b-togli-entita|?f-frase|?f-ok|@f-annulla|@b-sposta|?f-frase|?f-ok", "sonda Q:f-ok assente", )
    sleep(800)
    let q = sondeDi(s)
    let ok = q.len >= 6
    rec("AC-229", "entità con righe approvate: «Saldata ha righe approvate: non si toglie» e niente «Sì»", ok and "Saldata ha righe approvate: non si toglie." in q[0] and "assente" in q[1], cut($q, 500))
    rec("AC-229", "posto in un'entità con righe approvate: il rifiuto dice il posto e il motivo",
      ok and "Padre ha righe approvate: la parte figlia non si toglie, quindi non tolgo Figlia." in q[2] and "assente" in q[3], cut($q, 500))
    rec("AC-229", "«Sposta in…» dallo stesso posto: «Padre ha righe approvate: la parte figlia non si toglie.»", ok and "Padre ha righe approvate: la parte figlia non si toglie." in q[4] and "assente" in q[5], cut($q, 500))
    rec("AC-229", "nessun file scritto, nessun save", fotografia(d) == prima and azioniLanci(s).count("save") == 0, $azioniLanci(s))
    s.finisci()
  block:
    # una scrittura che fallisce a metà: i file già scritti tornano da soli e lo dice. Pulsante.csc.prima è una cartella: `save --remove` non può scrivere il suo «prima»
    let d = cartellaAlbero()
    createDir(d / "Pulsante.csc.prima")
    var s = sessAlbero(d, "#alb:Ascensore/su|@b-togli-entita|@f-ok|?esito|!b-annulla", "sonda Q:b-annulla")
    let q = sondeDi(s)
    rec("AC-229", "il file non si toglie e i file dei posti tornano com'erano; l'esito lo dice",
      readFile(d / "Ascensore.csc") == alAscensore and readFile(d / "Citofono.csc") == alCitofono and readFile(d / "Pulsante.csc") == alPulsante and
      q.len >= 2 and "Non riuscito" in q[0] and "Ho rimesso com'erano i file già scritti." in q[0], cut($q, 600))
    rec("AC-229", "non c'è niente a cui tornare indietro (l'azione è stata ritirata)", q.len >= 2 and "spento" in q[1], cut($q, 300))
    s.finisci()

block:
  # AC-230: con l'albero aperto nessuna barra va a capo (la misura a 1024 e 1280 è nelle foto; qui alla larghezza di apertura)
  let d = cartellaAlbero()
  var s = sessAlbero(d, "#alb:Ascensore|@t-dentro|%|^", "sonda Q:^albero")
  let q = sondeDi(s)
  var ok = false
  if q.len >= 2:
    let r = q[0]
    let h = parseInt(r.split(" h=")[1].split(" ")[0])
    let sez = r.split("sez_testa=")[1].split(" ")[0].split(",").mapIt(parseInt(it.strip()))
    let azH = parseInt(r.split("azioni_h=")[1].split(" ")[0])
    ok = r.contains("righe_testo=1 ") and h <= 36 and sez.len == 3 and sez.allIt(it <= 19) and r.contains("azioni_righe=1 ") and azH <= 28 and "aperto" in q[1]
  rec("AC-230", "albero aperto: barra in alto, testa di Entità, Banco e Scheda e barra dei bottoni del Banco su una riga", ok, cut($q, 500))
  s.finisci()

block:
  # AC-231: Porta fuori (8.8): il bottone, la fascia, la conferma con dove resta, Torna indietro, il rifiuto su righe approvate
  block:
    let d = cartellaAlbero()
    let clic = "#alb:Ascensore/motore|@b-porta-fuori|?f-frase|@f-ok|^"
    var s = sessAlbero(d, clic, "sonda Q:^albero")
    let q = sondeDi(s)
    rec("AC-231", "la conferma di un'entità in un solo posto: «Porto fuori Motore da Ascensore? Tolgo la parte motore da Ascensore; il file Motore.csc resta.», senza «resta in»",
      q.len >= 1 and "Porto fuori Motore da Ascensore? Tolgo la parte motore da Ascensore; il file Motore.csc resta." in q[0] and "resta in" notin q[0], cut($q, 400))
    rec("AC-231", "Ascensore.csc senza la riga motore, riga per riga; un solo save; gli altri file uguali",
      readFile(d / "Ascensore.csc").splitLines() == alAscensore.replace("    motore : Motore\n", "").splitLines() and azioniLanci(s).count("save") == 1 and
      readFile(d / "Motore.csc") == alMotore and readFile(d / "Citofono.csc") == alCitofono, $azioniLanci(s) & readFile(d / "Ascensore.csc"))
    rec("AC-231", "Motore sale al primo livello dell'albero ed è la scelta", q.len >= 2 and "1:Motore*" in q[1], cut($q, 600))
    s.finisci()
    let d2 = cartellaAlbero()
    var s2 = sessAlbero(d2, clic & "|@b-annulla|@f-ok", "pagina 3")
    rec("AC-231", "Torna indietro di un'azione rimette Ascensore.csc byte per byte (un save in più)", readFile(d2 / "Ascensore.csc") == alAscensore and azioniLanci(s2).count("save") == 2, $azioniLanci(s2))
    s2.finisci()
  block:
    # un'entità in più posti: la conferma dice dove resta; non sale al primo livello
    let d = cartellaAlbero()
    var s = sessAlbero(d, "#alb:Citofono/pulsante|@b-porta-fuori|?f-frase|@f-ok|^", "sonda Q:^albero")
    let q = sondeDi(s)
    rec("AC-231", "«Pulsante resta in: Ascensore.» nella conferma",
      q.len >= 1 and "Porto fuori Pulsante da Citofono? Tolgo la parte pulsante da Citofono; il file Pulsante.csc resta. Pulsante resta in: Ascensore." in q[0], cut($q, 400))
    rec("AC-231", "Citofono.csc senza pulsante; Pulsante non è al primo livello", readFile(d / "Citofono.csc").splitLines() == alCitofono.replace("    pulsante : Pulsante\n", "").splitLines() and
      q.len >= 2 and "1:Pulsante" notin q[1] and azioniLanci(s).count("save") == 1, cut($q, 600))
    s.finisci()
  block:
    # il rifiuto: Padre ha righe approvate, niente scritto, niente «Sì»
    let d = cartellaAlbero()
    let prima = fotografia(d)
    var s = sessAlbero(d, "#alb:Padre/figlia|@b-porta-fuori|?f-frase|?f-ok", "sonda Q:f-ok assente")
    let q = sondeDi(s)
    rec("AC-231", "Padre ha righe approvate: «Padre ha righe approvate: la parte figlia non si toglie.» e niente «Sì»; nessun file scritto",
      q.len >= 2 and "Padre ha righe approvate: la parte figlia non si toglie." in q[0] and "assente" in q[1] and fotografia(d) == prima and azioniLanci(s).count("save") == 0, cut($q, 400))
    s.finisci()
  block:
    # la fascia: a riposo nascosta; un posto trascinato la raggiunge e apre la stessa conferma; un'entità del primo livello no; il trascinamento da solo non scrive
    let d = cartellaAlbero()
    let prima = fotografia(d)
    var s = sessAlbero(d, "?fascia-fuori|/Ascensore/su>FUORI|?f-frase|@f-annulla|/Ascensore>FUORI", "sonda Q:/trascina rifiutato")
    sleep(500)
    let q = sondeDi(s)
    rec("AC-231", "la fascia «Fuori da tutte» è nascosta a riposo", q.len >= 1 and "nascosto" in q[0] and "Fuori da tutte" in q[0], cut($q, 300))
    rec("AC-231", "un posto lasciato sulla fascia: accettato, apre «Porto fuori Pulsante da Ascensore? …»", q.len >= 3 and "accettato" in q[1] and "Porto fuori Pulsante da Ascensore? Tolgo la parte su da Ascensore;" in q[2], cut($q, 500))
    rec("AC-231", "la fascia compare nel dragstart di un posto e non sposta il layout (overlay): albero e riga trascinata restano dove sono", q.len >= 2 and "fascia=visibile layout=fermo" in q[1], cut($q, 500))
    rec("AC-231", "un'entità del primo livello sulla fascia: rifiutato, la fascia non compare; nessun file scritto", q.len >= 4 and "rifiutato fascia=nascosta" in q[3] and fotografia(d) == prima and azioniLanci(s).count("save") == 0, cut($q, 500))
    s.finisci()
  block:
    # la barra dei bottoni del Banco con il posto scelto e il bottone in più: una riga, niente nel menu «Altro…» (alla larghezza di apertura; a 1024 vedi la misura xwd)
    let d = cartellaAlbero()
    var s = sessAlbero(d, "#alb:Citofono/pulsante|%", "sonda Q:%barra")
    let q = sondeDi(s)
    rec("AC-231", "con il posto scelto: «Sposta in…» e «Porta fuori…» sulla stessa riga della barra", q.len >= 1 and "azioni_righe=1 " in q[0] and "azioni_h=" in q[0], cut($q, 400))
    s.finisci()

# 080:7:10 AC-232..AC-234: il riquadro di Completa, i connettori non usati, lo scopo dal motivo
block:
  let rfD = root / "prove" / "f2" / "refine"
  let fintoD = root / "prove" / "f2" / "ULlmFinto.sh"
  proc cartellaD(): string =
    result = newWd0()
    copyFile(rfD / "Luce.csc", result / "Luce.csc")
    writeFile(result / "Lampada.csc", "ENTITY Lampada VERSION 0.1\n  PURPOSE \"La lampada\"\n  OFFERS Luce\nEND\n")
  proc ambD(s: Sess, extra: seq[(string, string)] = @[]): seq[(string, string)] =
    createDir s.dir / "aux"
    @[("BCDD_LLM", fintoD), ("BCDD_ATTESA_LLM", "30"), ("BCDD_ORA", "2026-10-16T18:00:00+02:00"),
      ("BCDD_REGISTRO", s.dir / "chiamate.tsv"), ("BCDD_FINTO_CONTA", s.dir / "aux" / "conta"),
      ("BCDD_FINTO_RISPOSTA", rfD / "risposte" / "buona.json"), ("BCDD_FINTO_RISPOSTA_2", rfD / "risposte" / "buona_seconda.json")] & extra
  proc nomiD(d: string): seq[string] =
    for f in walkFiles(d / "*"): (if not f.endsWith(".prima"): result.add f.extractFilename)
    result.sort()
  # AC-232 (10.1): il riquadro di Completa sparisce scegliendo un'altra cosa, il giro resta, tornando c'è «Riprendi»
  block:
    let d = cartellaD()
    var s = nuovaSessione()
    s.avviaEditor(@["--dir", d, "Lampada"], root, ambD(s) & @[("BCDD_EDITOR_PROVA_CLIC",
      "#c-Luce|@b-completa|?scheda-completa|#alb:Lampada|?scheda-completa|#c-Luce|@b-completa|?scheda-completa|@c-riprendi|?scheda-completa")])
    let fine = attendi(s.trace, "sonda Q:scheda-completa", 40)
    sleep(1500)
    raccogli(s)
    let q = sondeDi(s)
    rec("AC-232", "la prova arriva in fondo con le cinque sonde", fine and q.len >= 4, cut($q, 600) & cut(leggiSe(s.dir / "errori")))
    rec("AC-232", "nella Scheda di Luce il riquadro «Completa il connettore Luce» c'è", q.len >= 1 and "visibile" in q[0] and "Completa il connettore Luce" in q[0], cut($q, 300))
    rec("AC-232", "scegliendo Lampada il riquadro è nascosto", q.len >= 2 and "nascosto" in q[1], cut($q, 300))
    rec("AC-232", "tornando su Luce, Completa dice «C'è un giro di Completa lasciato a metà su il connettore Luce» e Riprendi lo mostra",
      q.len >= 4 and "lasciato a metà su il connettore Luce" in q[2] and "visibile" in q[3] and "Completa il connettore Luce" in q[3], cut($q, 600))
    rec("AC-232", "Luce.csc non è stato toccato e niente è stato salvato", readFile(d / "Luce.csc") == readFile(rfD / "Luce.csc") and azioniLanci(s).count("save") == 0, $azioniLanci(s))
    s.finisci()
  # AC-233 (10.2): il gruppo «Connettori non usati», la ricerca, Togli il connettore, Torna indietro, il rifiuto
  proc cartellaNU(): string =
    result = cartellaD()
    discard runExe(bcddProva, @["new", "Segnale"], result)
    discard runExe(bcddProva, @["new", "Spia"], result)
    writeFile(result / "Canale.csc", "CSC Canale VERSION 0.3\n  STATUS RATIFIED BY D-1\n  PURPOSE \"Un canale\"\n  CAPABILITY ricevi\n  EVENT OUT dato\n" &
      "  GUARANTEE c1: VERBAL \"Ogni dato arriva una volta sola\"\n                VERIFY BY INSPECTION \"i dati registrati\"\nEND\n")
  block:
    let d = cartellaNU()
    var s = sessAlbero(d, "^|=albero-cerca:spi|^|=albero-cerca:|#tri:@csc|^|#alb:@csc/Segnale|?scheda-nome|!b-togli-csc|#c-Luce|!b-togli-csc", "sonda Q:b-togli-csc assente")
    let q = sondeDi(s)
    let ok = q.len >= 6
    rec("AC-233", "la sessione risponde a tutte le sonde", ok, cut($q, 800))
    if ok:
      rec("AC-233", "in fondo all'albero «Connettori non usati (3)», chiuso: sono Canale, Segnale, Spia; Luce, usata da Lampada, non c'è",
        "Connettori non usati (3)=" in q[0] and "2:Canale" notin q[0] and "Luce" notin q[0].replace("Lampada", ""), cut(q[0], 500))
      rec("AC-233", "la ricerca «spi» lo apre e mostra Spia (con la parte che combacia)", "Connettori non usati (3)>" in q[1] and "2:Spia" in q[1] or "<Spi>" in q[1], cut(q[1], 500))
      rec("AC-233", "aperto: Canale, Segnale, Spia in ordine alfabetico", q[2].find("2:Canale") in 1 .. q[2].find("2:Segnale") and q[2].find("2:Segnale") < q[2].find("2:Spia"), cut(q[2], 500))
      rec("AC-233", "clic su Segnale: la Scheda è Segnale e c'è «Togli il connettore…»", "Segnale" in q[3] and "acceso" in q[4], cut($q, 400))
      rec("AC-233", "Luce, usata da Lampada, non ha il bottone", "assente" in q[5], cut($q, 400))
    s.finisci()
  block:
    let d = cartellaNU()
    let alSegnale = readFile(d / "Segnale.csc")
    let clic = "#tri:@csc|#alb:@csc/Segnale|@b-togli-csc|?f-frase|@f-ok|^"
    var s = sessAlbero(d, clic, "sonda Q:^albero")
    let q = sondeDi(s)
    rec("AC-233", "«Tolgo il connettore Segnale? Il file Segnale.csc viene tolto; nessuna entità lo usa.»", q.len >= 1 and "Tolgo il connettore Segnale? Il file Segnale.csc viene tolto; nessuna entità lo usa." in q[0], cut($q, 400))
    rec("AC-233", "Segnale.csc è tolto (con Segnale.csc.prima «tolto»), un save, gli altri file non cambiano; il gruppo dice 2",
      not fileExists(d / "Segnale.csc") and leggiSe(d / "Segnale.csc.prima") == "tolto\n" & alSegnale and azioniLanci(s).count("save") == 1 and fileExists(d / "Spia.csc") and
      q.len >= 2 and "Connettori non usati (2)" in q[1], cut($q, 500) & $azioniLanci(s))
    s.finisci()
    let d2 = cartellaNU()
    let al2 = readFile(d2 / "Segnale.csc")
    var s2 = sessAlbero(d2, clic & "|@b-annulla|@f-ok", "pagina 3")
    rec("AC-233", "Torna indietro rimette Segnale.csc byte per byte e toglie il .prima", readFile(d2 / "Segnale.csc") == al2 and not fileExists(d2 / "Segnale.csc.prima") and azioniLanci(s2).count("save") == 2, $azioniLanci(s2))
    s2.finisci()
  block:
    let d = cartellaNU()
    let prima = fotografia(d)
    var s = sessAlbero(d, "#tri:@csc|#alb:@csc/Canale|@b-togli-csc|?f-frase|?f-ok", "sonda Q:f-ok assente")
    let q = sondeDi(s)
    rec("AC-233", "Canale ha righe approvate: «Canale ha righe approvate: non si toglie.», niente «Sì», nessun file scritto",
      q.len >= 2 and "Canale ha righe approvate: non si toglie." in q[0] and "assente" in q[1] and fotografia(d) == prima and azioniLanci(s).count("save") == 0, cut($q, 400))
    s.finisci()
  # AC-234 (10.3): «Crea il connettore X» apre il modulo con lo scopo dal motivo; file atteso riga per riga; una sola azione per Torna indietro
  block:
    let d = cartellaD()
    var s = nuovaSessione()
    s.avviaEditor(@["--dir", d, "Lampada"], root, ambD(s, @[("BCDD_FINTO_RISPOSTA", rfD / "risposte" / "csc_a_parte.json")]) &
      @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|@b-completa|?scheda-completa|@c-crea-Pulsante|!f-scopo|?scheda-modulo|=f-scopo:Il pulsante che accende la luce|@f-ok")])
    let fine = attendi(s.trace, "azione csc_nuova", 40)
    sleep(500)
    raccogli(s)
    let q = sondeDi(s)
    rec("AC-234", "la prova arriva in fondo", fine and q.len >= 3, cut(leggiSe(s.dir / "errori")) & cut($q, 600))
    rec("AC-234", "il campo Scopo è già riempito con il motivo; il motivo intero sta sotto",
      q.len >= 3 and "valore=il pulsante ha una spia con stati e tempi suoi, che non sono quelli della luce" in q[1] and "Il motivo dell'LLM: il pulsante ha una spia" in q[2], cut($q, 600))
    let rif = newWd0()
    discard runExe(bcddProva, @["new", "Pulsante"], rif)
    let atteso = leggiSe(rif / "Pulsante.csc").splitLines().mapIt(if it.startsWith("  PURPOSE"): "  PURPOSE \"Il pulsante che accende la luce\"" else: it)
    rec("AC-234", "Pulsante.csc è quello di `bcdd new` con lo scopo scritto nel campo, riga per riga; un new e una save",
      leggiSe(d / "Pulsante.csc").splitLines() == atteso and azioniLanci(s).count("new") == 1 and azioniLanci(s).count("save") == 1, $azioniLanci(s))
    s.finisci()
    let d2 = cartellaD()
    var s2 = nuovaSessione()
    s2.avviaEditor(@["--dir", d2, "Lampada"], root, ambD(s2, @[("BCDD_FINTO_RISPOSTA", rfD / "risposte" / "csc_a_parte.json")]) &
      @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|@b-completa|@c-crea-Pulsante|@f-ok|@b-annulla|@f-ok")])
    discard attendi(s2.trace, "azione annulla", 40)
    sleep(500)
    raccogli(s2)
    rec("AC-234", "un solo Torna indietro rimette lo scopo di `bcdd new` (il file resta): due scritture annullate insieme",
      leggiSe(d2 / "Pulsante.csc") == leggiSe(rif / "Pulsante.csc") and azioniLanci(s2).count("save") == 2, $azioniLanci(s2))
    s2.finisci()
  # AC-236: Veloce (all'apertura) e Accurato passano l'opzione giusta; Riprendi usa e mostra il modello del giro
  block:
    let d = cartellaD()
    var s = nuovaSessione()
    s.avviaEditor(@["--dir", d, "Lampada"], root, ambD(s) & @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|!m-veloce|@b-completa|?scheda-completa|@c-lascia")])
    discard attendi(s.trace, "azione completa_chiudi", 40)
    sleep(500)
    raccogli(s)
    let q = sondeDi(s)
    let rv = righe(s.lanci).filterIt(it.startsWith("refine "))
    rec("AC-236", "all'apertura la scelta è Veloce; Completa passa `--modello veloce` (tempo 1)",
      q.len >= 1 and "acceso" in q[0] and rv.len >= 1 and rv[0].endsWith("--json Luce.csc --csc Luce --modello veloce"), cut($q, 300) & $rv)
    rec("AC-236", "il riquadro mostra «Modello del giro: Veloce»", q.len >= 2 and "Modello del giro: Veloce" in q[1], cut($q, 500))
    s.finisci()
    let d2 = cartellaD()
    var s2 = nuovaSessione()
    s2.avviaEditor(@["--dir", d2, "Lampada"], root, ambD(s2) & @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|@m-accurato|!m-accurato|@b-completa|?scheda-completa|@c-lascia")])
    discard attendi(s2.trace, "azione completa_chiudi", 40)
    sleep(500)
    raccogli(s2)
    let q2 = sondeDi(s2)
    let ra = righe(s2.lanci).filterIt(it.startsWith("refine "))
    rec("AC-236", "scegliendo Accurato, Completa passa `--modello accurato` e il riquadro dice «Modello del giro: Accurato»",
      ra.len >= 1 and ra[0].endsWith("--json Luce.csc --csc Luce --modello accurato") and q2.len >= 2 and "Modello del giro: Accurato" in q2[1], cut($q2, 500) & $ra)
    s2.finisci()
    # Riprendi: il giro è Accurato (fatto fuori dalla finestra), la scelta accanto a Completa è Veloce: Riprendi usa e mostra Accurato, senza --modello
    let d3 = cartellaD()
    var s3 = nuovaSessione()
    let env3 = ambD(s3)
    let r1 = runExe(bcddProva, @["refine", "--json", "Luce.csc", "--csc", "Luce", "--modello", "accurato"], d3, envPulito(env3))
    s3.avviaEditor(@["--dir", d3, "Lampada"], root, env3 & @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|@b-completa|@c-riprendi|?scheda-completa|!m-veloce")])
    discard attendi(s3.trace, "sonda Q:m-veloce", 40)
    sleep(300)
    raccogli(s3)
    let q3 = sondeDi(s3)
    let rr = righe(s3.lanci).filterIt(it.startsWith("refine ") and "--show" in it)
    rec("AC-236", "Riprendi mostra «Modello del giro: Accurato» anche con Veloce scelto accanto a Completa (la scelta è spenta mentre il giro è aperto); il --show non porta --modello",
      r1.code == 0 and q3.len >= 2 and "Modello del giro: Accurato" in q3[0] and "spento" in q3[1] and rr.len == 1 and "--modello" notin rr[0], r1.errout & cut($q3, 500) & $rr)
    s3.finisci()
  # AC-237: Completa da zero dallo scopo: righe d'interfaccia, promesse nuove, scopo da compilare
  proc cartellaSpia(scopo: string): string =
    result = newWd0()
    writeFile(result / "Spia.csc", readFile(rfD / "Spia_nuova.csc").replace("da scrivere: in una frase, di che cosa è responsabile Spia", scopo))
    writeFile(result / "Lampada.csc", "ENTITY Lampada VERSION 0.1\n  PURPOSE \"La lampada\"\n  OFFERS Spia\nEND\n")
  block:
    let d = cartellaSpia("La spia di un apparecchio")
    var s = nuovaSessione()
    s.avviaEditor(@["--dir", d, "Lampada"], root, ambD(s, @[("BCDD_FINTO_RISPOSTA", rfD / "risposte" / "interfaccia_da_zero.json")]) &
      @[("BCDD_EDITOR_PROVA_CLIC", "#c-Spia|@b-completa|?scheda-completa|@c-acc-i1|@c-acc-p1|?scheda-completa|@c-scrivi|?letto")])
    let fine = attendi(s.trace, "sonda Q:letto", 40)
    sleep(800)
    raccogli(s)
    let q = sondeDi(s)
    rec("AC-237", "la prova arriva in fondo", fine and q.len >= 2, cut(leggiSe(s.dir / "errori")) & cut(leggiSe(s.trace), 900))
    rec("AC-237", "tre carte «Riga d'interfaccia» con la riga e il motivo (la quarta, STATE accesa, ha il suo motivo), due «Promessa nuova» / «Presupposto nuovo»",
      q.len >= 1 and q[0].count("Riga d'interfaccia") == 3 and "STATE accesa : Boolean INITIAL false" in q[0] and "la spia è accesa o spenta" in q[0] and
      "TYPE Colore" in q[0] and "EVENT OUT cambio(colore: Colore)" in q[0] and "Promessa nuova" in q[0] and "Presupposto nuovo" in q[0] and "Precisa la promessa" notin q[0], cut($q, 900))
    rec("AC-237", "dopo Accetta: «2 righe accettate»", q.len >= 2 and "2 righe accettate" in q[1], cut(q[1] & "", 300))
    # l'oracolo: bcdd_prova da riga di comando, stessi passi, stesso file
    let d2 = cartellaSpia("La spia di un apparecchio")
    var sO = nuovaSessione()
    let env2 = ambD(sO, @[("BCDD_FINTO_RISPOSTA", rfD / "risposte" / "interfaccia_da_zero.json")])
    let o1 = runExe(bcddProva, @["refine", "--json", "Spia.csc", "--csc", "Spia"], d2, envPulito(env2))
    let pr = startProcess(bcddProva, workingDir = d2, args = @["refine", "--json", "--accept", "Spia.csc"], env = envPulito(env2), options = {})
    pr.inputStream.write("{\"accettate\": [\"i1\", \"p1\"]}")
    pr.inputStream.close()
    discard pr.outputStream.readAll()
    discard pr.waitForExit()
    pr.close()
    let f = leggiSe(d / "Spia.csc")
    rec("AC-237", "Spia.csc dopo «Scrivi» è quello della riga di comando con le stesse due accettate, riga per riga",
      o1.code == 0 and f.splitLines() == leggiSe(d2 / "Spia.csc").splitLines() and "  STATE accesa : Boolean INITIAL false" in f and "GUARANTEE g1 STATUS HYPOTHESIS:" in f and "TYPE Colore" notin f and "ASSUME a1" notin f,
      "o1=" & $o1.code & " uguali=" & $(f.splitLines() == leggiSe(d2 / "Spia.csc").splitLines()) & " diff1=" & $f.splitLines().len & "/" & $leggiSe(d2 / "Spia.csc").splitLines().len)
    rec("AC-237", "la scrittura la fa `bcdd refine --accept`: nessuna save della finestra", azioniLanci(s).count("save") == 0, $azioniLanci(s))
    s.finisci()
  block:
    # righe d'interfaccia scartate: la carta dice perché e non ha i bottoni
    let d = cartellaD()
    var s = nuovaSessione()
    s.avviaEditor(@["--dir", d, "Lampada"], root, ambD(s, @[("BCDD_FINTO_RISPOSTA", rfD / "risposte" / "interfaccia_scartate.json")]) &
      @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|@b-completa|?scheda-completa|?c-acc-i1|?c-acc-i3|?c-acc-i4")])
    let fine = attendi(s.trace, "sonda Q:c-acc-i4", 40)
    sleep(300)
    raccogli(s)
    let q = sondeDi(s)
    rec("AC-237", "righe scartate: «Una riga d'interfaccia non si può accettare: …» con la riga fra virgolette; i1 (tipo non dichiarato) e i4 (nome già usato) senza «Accetta», i3 con",
      fine and q.len >= 4 and q[0].count("Una riga d'interfaccia non si può accettare") >= 2 and "assente" in q[1] and "visibile" in q[2] and "assente" in q[3], cut($q, 900))
    s.finisci()
  block:
    # scopo ancora «da compilare»: il primo clic apre Cambia lo scopo con la frase, nessun refine
    let d = cartellaSpia("da scrivere: in una frase, di che cosa è responsabile Spia")
    let prima = fotografia(d)
    var s = nuovaSessione()
    s.avviaEditor(@["--dir", d, "Lampada"], root, ambD(s) & @[("BCDD_EDITOR_PROVA_CLIC", "#c-Spia|@b-completa|?scheda-modulo|?f-scopo-prima|?scheda-completa")])
    let fine = attendi(s.trace, "sonda Q:scheda-completa", 40)
    sleep(300)
    raccogli(s)
    let q = sondeDi(s)
    rec("AC-237", "scopo da compilare: si apre «Scopo di Spia» con «Completa parte dallo scopo: scrivi prima lo scopo.»; il riquadro di Completa non si apre; nessun refine",
      fine and q.len >= 3 and "Scopo di Spia" in q[0] and "Completa parte dallo scopo: scrivi prima lo scopo." in q[1] and "nascosto" in q[2] and
      righe(s.lanci).filterIt(it.startsWith("refine ")).len == 0 and fotografia(d) == prima, cut($q, 600))
    s.finisci()
  block:
    # file cambiato fra il tempo 1 e la scrittura: la copia comprende le righe d'interfaccia accettate
    let d = cartellaSpia("La spia di un apparecchio")
    var s = nuovaSessione()
    s.avviaEditor(@["--dir", d, "Lampada"], root, ambD(s, @[("BCDD_FINTO_RISPOSTA", rfD / "risposte" / "interfaccia_da_zero.json"), ("BCDD_FINTO_TOCCA", d / "Spia.csc")]) &
      @[("BCDD_EDITOR_PROVA_CLIC", "#c-Spia|@b-completa|@c-acc-i1|@c-acc-p1|@c-scrivi|?scheda-completa")])
    let fine = attendi(s.trace, "sonda Q:scheda-completa", 60)
    sleep(300)
    raccogli(s)
    let q = sondeDi(s)
    rec("AC-237", "file cambiato: la copia mostra «Riga d'interfaccia accettata i1» con la riga e la promessa accettata",
      fine and q.len >= 1 and "Il file è cambiato" in q[0] and "Riga d'interfaccia accettata i1" in q[0] and "STATE accesa : Boolean INITIAL false" in q[0] and "Riga accettata p1" in q[0], "fine=" & $fine & cut($q, 900) & cut(leggiSe(s.trace), 900))
    s.finisci()

# 080:7:11 AC-235: aprire l'entità di un posto: doppio clic (albero e Banco), «Apri…», Invio, catena in alto, parte mancante
block:
  proc cartellaPalazzo(): string =
    result = cartellaAlbero()
    writeFile(result / "Palazzo.csc", "ENTITY Palazzo VERSION 0.1\n  PURPOSE \"Il palazzo\"\n  COMPOSED OF\n    asc : Ascensore\nEND\n")
  block:
    # il doppio clic nell'albero (clic, clic, dblclick come il mouse): un'entità composta si apre da dentro, una semplice da fuori; l'albero evidenzia il posto
    let d = cartellaPalazzo()
    let prima = fotografia(d)
    var s = sessAlbero(d, "#tri:Palazzo/asc|&alb:Palazzo/asc|?banco-hint|?scheda-nome|?percorso|^|&alb:Palazzo/asc/motore|?banco-hint|?scheda-nome|?percorso|^|#pc:1|?banco-hint|?percorso", "sonda Q:percorso")
    sleep(600)
    let q = sondeDi(s)
    let ok = q.len >= 10
    rec("AC-235", "la sessione risponde a tutte le sonde", ok, cut($q, 900))
    if ok:
      rec("AC-235", "doppio clic su asc — Ascensore: Ascensore da dentro, scheda Ascensore, catena «Palazzo / Ascensore», il posto evidenziato nell'albero",
        "Costruisci Ascensore" in q[0] and "Ascensore" in q[1] and q[2].endsWith("Palazzo / Ascensore") and "2:asc — Ascensore*" in q[3], cut($q, 700))
      rec("AC-235", "doppio clic su motore (Motore, senza parti): Motore da fuori; catena «Palazzo / Ascensore / Motore»",
        "Fai clic su una scatola" in q[4] and "Motore" in q[5] and q[6].endsWith("Palazzo / Ascensore / Motore") and "3:Motore*" in q[7], cut($q, 700))
      rec("AC-235", "clic su «Ascensore» nella catena torna all'Ascensore da dentro",
        "Costruisci Ascensore" in q[8] and q[9].endsWith("Palazzo / Ascensore"), cut($q, 700))
    rec("AC-235", "niente scritto", fotografia(d) == prima and azioniLanci(s).count("save") == 0, $azioniLanci(s))
    s.finisci()
  block:
    # sul Banco: il doppio clic su una parte
    let d = cartellaPalazzo()
    var s = sessAlbero(d, "#alb:Palazzo|@t-dentro|&p-asc|?banco-hint|?scheda-nome|?percorso|&p-motore|?banco-hint|?percorso", "sonda Q:percorso")
    sleep(600)
    let q = sondeDi(s)
    rec("AC-235", "Banco: doppio clic sulla parte asc: Ascensore da dentro, catena «Palazzo / Ascensore»",
      q.len >= 4 and "Costruisci Ascensore" in q[0] and "Ascensore" in q[1] and q[2].endsWith("Palazzo / Ascensore"), cut($q, 600))
    rec("AC-235", "Banco: doppio clic sulla parte motore: Motore da fuori, catena «Palazzo / Ascensore / Motore»",
      q.len >= 5 and "Fai clic su una scatola" in q[3] and q[4].endsWith("Palazzo / Ascensore / Motore"), cut($q, 600))
    s.finisci()
  block:
    # il bottone «Apri Motore» nella scheda del posto (e dopo il clic il percorso è la catena); Invio sul posto fa lo stesso
    let d = cartellaAlbero()
    var s = sessAlbero(d, "#alb:Ascensore/motore|?b-apri|!b-apri|@b-apri|?scheda-nome|?banco-hint|?percorso|!b-apri", "sonda Q:b-apri assente")
    let q = sondeDi(s)
    rec("AC-235", "scheda del posto: «Apri Motore» acceso; dopo, Motore da fuori, catena «Ascensore / Motore»; il bottone non c'è più (nessun posto scelto)",
      q.len >= 6 and "Apri Motore" in q[0] and "acceso" in q[1] and "Motore" in q[2] and "Fai clic su una scatola" in q[3] and q[4].endsWith("Ascensore / Motore") and "assente" in q[5], cut($q, 700))
    s.finisci()
    var s2 = sessAlbero(d, "#alb:Ascensore/su|:alb:Ascensore/su:Enter|?scheda-nome|?percorso", "sonda Q:percorso")
    let q2 = sondeDi(s2)
    rec("AC-235", "Invio sul posto scelto nell'albero apre l'entità (Pulsante, catena «Ascensore / Pulsante»)", q2.len >= 2 and "Pulsante" in q2[0] and q2[1].endsWith("Ascensore / Pulsante"), cut($q2, 400))
    s2.finisci()
  block:
    # una parte mancante non si apre: il bottone è spento e il doppio clic non fa niente
    let d = cartellaAlbero()
    let prima = fotografia(d)
    var s = sessAlbero(d, "#alb:Citofono/voce|?b-apri|!b-apri|&alb:Citofono/voce|?percorso|?scheda-nome", "sonda Q:scheda-nome")
    let q = sondeDi(s)
    rec("AC-235", "parte mancante: «Apri Altoparlante» spento; il doppio clic non la apre (resta Citofono)",
      q.len >= 4 and "Apri Altoparlante" in q[0] and "spento" in q[1] and q[2].endsWith("/ Citofono") and "Citofono" in q[3] and fotografia(d) == prima, cut($q, 500))
    s.finisci()
  block:
    # a 1024 e alla larghezza di apertura: con «Apri…» la riga dei bottoni della scheda del posto non cambia di numero di righe (misura xwd, qui il conto)
    let d = cartellaAlbero()
    var s = sessAlbero(d, "#alb:Ascensore/motore|%", "sonda Q:%barra")
    let q = sondeDi(s)
    rec("AC-235", "con il posto scelto e «Apri…» la barra in alto sta su una riga", q.len >= 1 and "righe_testo=1 " in q[0], cut($q, 400))
    s.finisci()

# 080:7:9 AC-226: la barra in alto e la testa dei riquadri stanno su una riga, anche nella vista da dentro con un nome lungo
block:
  let d = copiaCartella(root / "prove" / "f3" / "luce")
  let lungo = "LuceScalaDelPianoTerraConNomeMoltoLungoPerLaProvaXYZ"
  writeFile(d / (lungo & ".csc"), readFile(d / "LuceScale.csc").replace("LuceScale", lungo))
  var s = nuovaSessione()
  s.avviaEditor(@["--dir", d, lungo], root, @[("BCDD_EDITOR_PROVA_CLIC", "@t-dentro|%")])
  let fine = attendi(s.trace, "sonda Q:%barra", 30)
  sleep(300)
  raccogli(s)
  let sonde = leggiSe(s.trace).splitLines().filterIt("sonda Q:%barra" in it)
  var ok = false
  var mis = cut(leggiSe(s.dir / "errori")) & " " & $sonde
  if fine and sonde.len == 1:
    let r = sonde[0]
    let h = parseInt(r.split(" h=")[1].split(" ")[0])
    let sez = r.split("sez_testa=")[1].split(" ")[0].split(",").mapIt(parseInt(it.strip()))
    let azH = parseInt(r.split("azioni_h=")[1].split(" ")[0])
    ok = r.contains("righe_testo=1 ") and h <= 36 and sez.len == 3 and sez.allIt(it <= 19) and r.contains("azioni_righe=1 ") and azH <= 28
  rec("AC-226", "vista da dentro con nome lungo: barra in alto, testa di Banco e Scheda e barra dei bottoni del Banco su una riga", ok, mis)
  s.finisci()

# 080:8:1 La pagina e i sorgenti (AC-196, AC-214)
let paginaDir = root / "editor" / "pagina"
block:
  let html = readFile(paginaDir / "pagina.html")
  const csp = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; img-src data:\">"
  rec("AC-196", "la pagina contiene la CSP così com'è", csp in html and html.count("Content-Security-Policy") == 1, "")
  rec("AC-196", "la pagina non ha script propri", "<script" notin html.toLowerAscii(), "")
  var urls: seq[string]
  const svgNs = "http://www.w3.org/2000/svg"
  var nSvg = 0
  for f in ["pagina.html", "pagina.css", "pagina.js"]:
    var t = readFile(paginaDir / f)
    nSvg += t.count(svgNs)
    t = t.replace("var SVGNS = '" & svgNs & "';", "")
    for w in ["http:", "https:", "ws:", "file:"]:
      if w in t: urls.add f & ":" & w
  rec("AC-196", "nei sorgenti della pagina nessun http:, https:, ws:, file: (salvo SVGNS)", urls.len == 0, urls.join(", "))
  rec("AC-196", "il nome dello spazio SVG compare una sola volta, nella costante SVGNS, per intero",
    nSvg == 1 and "var SVGNS = '" & svgNs & "';" in readFile(paginaDir / "pagina.js"), $nSvg & " volte")
  # 080:9:2 Banco e Scheda seguono la finestra (misurato con le foto sotto Xvfb): pagina alta quanto la finestra, riquadri allungati, scorrimento dentro i riquadri
  let css0 = readFile(paginaDir / "pagina.css")
  rec("AC-196", "il CSS allunga Banco e Scheda fino alla barra STATO e li fa scorrere dentro (niente min-height:100vh sulla pagina)",
    ".colonne { display: flex; flex-wrap: nowrap; gap: var(--sp-3); align-items: stretch;" in css0 and ".colonne > .pannello { min-height: 0; overflow-y: auto; }" in css0 and
    "html, body { height: 100%; overflow: hidden; }" in css0 and "min-height: 100vh" notin css0, "")
  rec("AC-196", "il divisore fra Banco e Scheda c'è (cursore di ridimensionamento, larghezza minima, sparisce sotto i 900 px)",
    "id=\"divisore\"" in html and "cursor: col-resize" in css0 and ".divisore { display: none; }" in css0 and "min-width: 300px" in css0 and
    "'mousemove'" in readFile(paginaDir / "pagina.js"), "")
  # 080:9:3 I nomi delle variabili del divisore non coincidono con nessuna variabile definita nel CSS (--pb del tema usato come fattore di flex lasciava i riquadri fermi)
  block:
    var definite: seq[string]
    var i = 0
    while i < css0.len - 2:
      if css0[i] == '-' and css0[i+1] == '-' and (i == 0 or css0[i-1] in {'{', ';', ' '}):
        var j = i + 2
        while j < css0.len and (css0[j] in {'a'..'z', '0'..'9', '-'}): inc j
        if j < css0.len and css0[j] == ':': definite.add css0[i ..< j]
        i = j
      else: inc i
    var usate: seq[string]
    for riga in readFile(paginaDir / "pagina.js").splitLines:
      let k = riga.find("setProperty('--")
      if k >= 0:
        let da = k + len("setProperty('")
        let fine = riga.find('\'', da)
        if fine > da: usate.add riga[da ..< fine]
    var collide: seq[string]
    for u in usate:
      if u in definite: collide.add u
    rec("AC-196", "le variabili che il divisore scrive (--quota-banco, --quota-scheda) non coincidono con variabili definite nel CSS (colori del tema compresi)",
      usate.len == 3 and "--quota-banco" in usate and "--quota-scheda" in usate and "--larg-albero" in usate and collide.len == 0 and definite.len > 20 and "--pb" in definite and
      "var(--quota-banco, 5)" in css0 and "var(--quota-scheda, 5)" in css0, "collisioni: " & collide.join(", ") & "; usate: " & usate.join(", "))
  var vietate: seq[string]
  let js0 = readFile(paginaDir / "pagina.js")
  let js = js0 & "\n" & js0.multiReplace(("' + '", ""), ("\" + \"", ""), ("'+'", ""), ("\"+\"", ""))
  for w in ["innerHTML", "outerHTML", "insertAdjacentHTML", "document.write", "eval", "Function("]:
    if w in js: vietate.add w
  rec("AC-196", "pagina.js: testo solo con textContent (niente innerHTML, document.write, eval)", vietate.len == 0, vietate.join(", "))
  let finBase = readFile(root / "editor" / "edfinestra.nim")
  let fin = finBase & "\n" & readFile(root / "editor" / "edgtkfin.nim")     # il legame con GTK sta in edgtkfin.nim
  rec("AC-196", "decide-policy e context-menu collegati; load_html senza base_uri",
    "\"decide-policy\"" in fin and "\"context-menu\"" in fin and "webkit_web_view_load_html(vista, cstring(sc.html), nil)" in fin and
    "html: paginaHtmlBase.replace(\"/*LINGUA*/\", $lingua)" in fin, "")
  rec("AC-196", "enable-developer-extras falso; contesto effimero; composizione non spenta dal programma",
    "webkit_settings_set_enable_developer_extras(s, 0)" in fin and "webkit_web_context_new_ephemeral()" in fin and
    "putEnv(\"WEBKIT_DISABLE_COMPOSITING_MODE\"" notin fin, "")
  rec("AC-196", "il ponte accetta solo le cinque azioni del banco, con i campi esatti",
    "campiEsatti" in fin and "messaggioValido" in fin and "nuova_entita" in fin and "connettore" in fin, "")
  var vietateEd: seq[string]
  for f in walkFiles(root / "editor" / "*.nim"):
    var t = readFile(f)
    # la scadenza del limite di un lancio di `bcdd` è una sorgente di GLib con scadenza nel contesto privato dell'attesa (`g_timeout_source_new`): non è un timer
    # della finestra né un osservatore (non ripete, non gira nel ciclo della pagina); ogni altro `g_timeout` resta vietato
    if f.extractFilename in ["edgtk.nim", "edgtkfin.nim"]: t = t.replace("g_timeout_source_new", "")
    for w in ["g_timeout", "g_idle", "setTimeout", "setInterval", "g_file_monitor", "inotify", "sleep(", "claude", "BCDD_LLM", "osproc", "startProcess"]:
      if w in t and not (w == "g_idle" and f.extractFilename in ["edgtk.nim", "edgtkfin.nim"]): vietateEd.add f.extractFilename & ": " & w        # `g_idle_add` solo per il passo successivo del caricamento (una volta, senza ritardo: non è un timer)
  for w in ["setTimeout", "setInterval", "requestAnimationFrame"]:
    if w in js0: vietateEd.add "pagina.js: " & w
  rec("AC-214", "nei sorgenti di editor/ nessun timer, osservatore di file, refine, ratify, claude, osproc", vietateEd.len == 0, vietateEd.join(", "))
  rec("AC-214", "in tutte le sessioni l'editor ha lanciato solo check, save, new, refine, ratify, consistency e simplify (refine solo con --json, controllato in AC-218)",
    azioniViste.len >= 3 and azioniViste.allIt(it in ["check", "save", "new", "refine", "ratify", "consistency", "simplify"]), $azioniViste)

# 080:8:1 A-14 BCDD 1.0-beta: lista delle parole, colorazione, contrasto, forma 5, forme concrete, piano di prova, profili, rapporto
# Cartelle congelate in editor/prove/w12/ (mai casi vivi); le prove con la finestra usano tests/bcdd_prova.
block:
  # AC-239: la lista delle 136 parole coincide con la GRAMMATICA_F1 §2.3 (AC-322), «+ Stato» rifiuta Record e accetta C1
  var dalGrammatica: seq[string]
  let gram = readFile(root / "GRAMMATICA_F1.md").splitLines()
  var dentro, fence = false
  for l in gram:
    if l.startsWith("Le **parole chiave** sono in inglese"): dentro = true
    if dentro and l.startsWith("In totale le parole chiave"): break
    if dentro:
      if l.startsWith("```"): fence = not fence
      elif fence: dalGrammatica.add l.splitWhitespace
  dalGrammatica.add @["true", "false", "requested", "accepted", "rejected", "completed", "failed", "_"]
  let setG = dalGrammatica.toHashSetLocal
  let setE = @paroleRiservate.toHashSetLocal
  rec("AC-239", "la lista di edazioni.nim ha 136 parole e coincide con la §2.3 della grammatica", paroleRiservate.len == 136 and setG == setE and dalGrammatica.len == 136,
    $paroleRiservate.len & " " & $dalGrammatica.len)
  rec("AC-239", "il nome «Record» di uno stato si rifiuta, «C1» e «V2» si accettano", validaNomeD("Record", @[]).len > 0 and validaNomeD("C1", @[]) == "" and validaNomeD("V2", @[]) == "" and
    validaNomeD("Duration", @[]).len > 0, validaNomeD("Record", @[]) & "|" & validaNomeD("C1", @[]))

block:
  # AC-240: coloraRighe (funzione pura)
  let seg = coloraRigheSu(@["  GUARANTEE g: VERBAL \"una -- due", "tre\" -- commento", "  STATE C1 : Boolean INITIAL false", "    VERIFY V1 C1 ; V2 \"x\"",
    "    @0.5 s e <= 3 ms -> REFINES", "  IMPORT PROFILE Segnale VERSION 0.3", "  GUARANTEE g2: FADE x"], @[(4, 4)], @[(7, 7, @["FADE"])])
  proc ha(r: int, t, c: string): bool =
    for (x, y) in seg[r - 1]:
      if x == t and y == c: return true
  rec("AC-240", "una stringa su due righe: un solo segmento «stringa» per riga, anche con «--» dentro", ha(1, "\"una -- due", "stringa") and ha(2, "tre\"", "stringa"))
  rec("AC-240", "un commento dopo una stringa che ha chiuso", ha(2, "-- commento", "commento"))
  rec("AC-240", "C1 come nome di stato: nessuna classe; nel VERIFY di un'estensione: contesto", not ha(3, "C1", "contesto") and ha(4, "C1", "contesto") and ha(4, "V2", "contesto") and ha(4, "VERIFY", "chiave"),
    $seg[2] & " " & $seg[3])
  rec("AC-240", "un numero con unità, «<=» e «->» come segni, REFINES ritirata", ha(5, "0.5 s", "numero") and ha(5, "3 ms", "numero") and ha(5, "<=", "segno") and ha(5, "->", "segno") and ha(5, "REFINES", "ritirata"), $seg[4])
  rec("AC-240", "il nome di un'estensione importata prende la classe «estensione»; senza importarla, no", ha(7, "FADE", "estensione") and not (block: (let t = coloraRigheSu(@["  GUARANTEE g2: FADE x"]); t[0].anyIt(it.classe == "estensione"))), $seg[6])

block:
  # AC-241: contrasto delle variabili --hl-* sui quattro sfondi (normale, da approvare, approvata, errore), nei due temi: almeno 4,5:1
  let css = readFile(root / "editor" / "pagina" / "pagina.css")
  proc variabili(tema: string): Table[string, string] =
    for l in css.splitLines():
      if l.startsWith("." & tema & "{"):
        for parte in l[l.find('{') + 1 ..< l.rfind('}')].split(';'):
          let kv = parte.split(':', 1)
          if kv.len == 2: result[kv[0].strip] = kv[1].strip
  proc lum(h: string): float =
    proc f(c: float): float = (if c <= 0.03928: c / 12.92 else: pow((c + 0.055) / 1.055, 2.4))
    let (r, g, b) = (parseHexInt(h[1 .. 2]).float / 255, parseHexInt(h[3 .. 4]).float / 255, parseHexInt(h[5 .. 6]).float / 255)
    0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
  proc contrasto(a, b: string): float =
    let (x, y) = (lum(a), lum(b))
    (max(x, y) + 0.05) / (min(x, y) + 0.05)
  for tema in ["tema-notte", "tema-giorno"]:
    let v = variabili(tema)
    var peggio = 99.0
    var quale = ""
    var n = 0
    for k, c in v:
      if not k.startsWith("--hl-"): continue
      inc n
      for sfondo in ["--code", "--ipo", "--ok", "--badbg"]:
        let r = contrasto(c, v[sfondo])
        if r < peggio:
          peggio = r
          quale = k & " su " & sfondo
    rec("AC-241", tema & ": otto colori di classe, ognuno almeno 4,5:1 sui quattro sfondi", n == 8 and peggio >= 4.5, $n & " " & quale & " " & formatFloat(peggio, ffDecimal, 2))

if not xvfbOk:
  for ac in ["AC-242", "AC-243", "AC-244", "AC-245", "AC-246", "AC-247"]: senzaXvfb(ac, "sessione con Xvfb")
else:
  let fixW12 = root / "editor" / "prove" / "w12" / "luce"
  block:
    # AC-242: la forma 5 con una CSC con formule, un BINDING con nome, una VERIFICATION, un profilo importato; sezioni 12-15 nei loro riquadri
    let d = copiaCartella(fixW12)
    let prima = fotografia(d)
    var s = sessAlbero(d, "#alb:@csc|#alb:@csc/Luce|?lg-b0|?lg-b1|?r-11|?r-2|?rq-non-eseguiti|@lg-b0|?rq-forme|?scheda-nome|!b-approva-forme|@lg-b1|?rq-copertura|?nota-piano|?b-approva-forme|" &
      "#alb:@pro|#alb:@pro/Segnale|?rq-giudicare|?scheda-tipo|?r-5|$", "sonda Q:$visibili")
    let q = sondeDi(s)
    let ok = q.len >= 15
    rec("AC-242", "la finestra apre la cartella (forma 5) e risponde a tutte le sonde", ok, cut($q, 600))
    if ok:
      rec("AC-242", "le linguette Forme concrete (con il nome) e Piano di prova ci sono", "Forme concrete · «forme»" in q[0] and "Piano di prova" in q[1], q[0] & " / " & q[1])
      rec("AC-242", "una formula ha il grado accanto al nome breve (formale), una frase a parole verbale", "formale" in q[2] and "GUARANTEE l1" in q[2], q[2])
      rec("AC-242", "la riga IMPORT PROFILE dice dove sta il profilo e in che stato", "trovato in Segnale.csc, da approvare" in q[3], q[3])
      rec("AC-242", "sezione 15: tre controlli non eseguiti nel riquadro del connettore, con le righe", "Controlli che bcdd non esegue (4)" in q[4] and "storie: riga 18" in q[4] and "coerenza di presupposti e promesse: righe 11, 12" in q[4] and "coerenza dei dettagli: riga 10" in q[4], q[4])
      rec("AC-242", "sezione 12: gli elementi senza forma concreta, senza codici d'errore", "Elementi senza forma concreta: STATE modo, STATE livello, EVENT IN pressione, EVENT OUT accendi" in q[5] and "Forme concrete «forme» di Luce" in q[6], q[5] & " / " & q[6])
      rec("AC-242", "il bottone Approva le forme concrete c'è e funziona (forme con nome)", "acceso" in q[7], q[7])
      rec("AC-242", "sezione 13: il mezzo «telecamera osserva: nessuna» e «Non eseguite: l1, l2»; il piano non si approva",
        "telecamera osserva: nessuna" in q[8] and "Non eseguite: l1, l2" in q[8] and "Il piano di prova non ha uno stato di approvazione" in q[9] and "assente" in q[10], q[8] & " / " & q[9] & " / " & q[10])
      rec("AC-242", "sezione 14: il profilo ha le sue due voci «Da giudicare» e la sua scheda; il profilo sta nell'albero", "Da giudicare (2)" in q[11] and "Estensione FADE: controlla che il significato spieghi che cosa vuol dire la forma" in q[11] and "non ripeta una forma che il linguaggio ha già" in q[11] and "Profilo" in q[12], q[11] & " / " & q[12])
    rec("AC-242", "aprire e guardare non scrive niente: file uguali, nessun save", fotografia(d) == prima and azioniLanci(s).count("save") == 0, $azioniLanci(s))
    s.finisci()
  block:
    # AC-243: la casella con la formula su due righe (U5) e con la storia intera (REPEAT), e l'avviso della riga che chiede un seguito
    let d = copiaCartella(fixW12)
    var s = sessAlbero(d, "#alb:@csc|#alb:@csc/Luce|#r-12|!f-testo|=f-testo:  GUARANTEE l2: ALWAYS (accesa AND|?f-seguito|@f-annulla|#r-20|!f-testo|@f-annulla|#r-21|!f-testo|@f-annulla|$", "sonda Q:$visibili")
    let q = sondeDi(s)
    let ok = q.len >= 5
    rec("AC-243", "la sessione risponde a tutte le sonde", ok, cut($q, 600))
    if ok:
      rec("AC-243", "clic sulla seconda riga di una formula: la casella ha le due righe", "valore=  GUARANTEE l2: ALWAYS (accesa AND¶                        modo)" in q[0], q[0])
      rec("AC-243", "una riga che finisce con AND dice che continua sulla riga che segue", "«AND»" in q[1] and "continua sulla riga che segue" in q[1], q[1])
      rec("AC-243", "clic su REPEAT e su un passo ripetuto: la casella ha la storia intera, dalla riga SCENARIO",
        "valore=  SCENARIO s1 EXPECT ADMITTED¶    @0 s     pressione¶    REPEAT FOREVER EVERY 1 s¶    @0.5 s   accendi" in q[2] and q[2] == q[3].replace("f-testo", "f-testo"), q[2] & " / " & q[3])
    rec("AC-243", "la sola lettura non scrive: nessun save", azioniLanci(s).count("save") == 0)
    s.finisci()
  block:
    # AC-244: scrivere: una formula su due righe dal modulo, una forma concreta, un mezzo, la riga tolta
    let d = copiaCartella(fixW12)
    var s = sessAlbero(d, "#alb:@csc|#alb:@csc/Luce|@b-promessa|=f-come:FORMULA|?f-chi|=f-formula:ALWAYS (accesa" & "\n" & "OR modo)|@f-ok|@lg-b0|@b-forma|=f-elemento:modo|=f-frase:il selettore|@f-ok|" &
      "@lg-b1|@b-mezzo|=f-nome:cam2|@f-oss-modo|=f-risoluzione:1|=f-unita-r:s|@f-ok|$", "sonda Q:$visibili")
    let t = leggiSe(d / "Luce.csc").splitLines()
    var ixF = -1
    for i, l in t:
      if l.startsWith("  GUARANTEE ") and "ALWAYS (accesa" in l and "l2" notin l: ixF = i
    rec("AC-244", "«+ Promessa» scritta come formula: due righe, la seconda rientrata sotto la formula, nessun VERIFY",
      ixF >= 0 and t[ixF + 1].len > 0 and t[ixF + 1].strip == "OR modo)" and t[ixF + 1].find('O') == t[ixF].find("ALWAYS") and "VERIFY" notin t[ixF + 1], $t)
    rec("AC-244", "la forma concreta si aggiunge dopo l'ultima riga BIND", "  BIND accesa: VERBAL \"la plafoniera è piena\"" in t and t.find("  BIND modo: VERBAL \"il selettore\"") == t.find("  BIND accesa: VERBAL \"la plafoniera è piena\"") + 1, $t)
    rec("AC-244", "il mezzo si aggiunge dopo l'ultimo MEANS", t.find("  MEANS cam2 OBSERVES modo RESOLUTION 1 s") == t.find("  MEANS telecamera OBSERVES accesa RESOLUTION 40 ms") + 1, $t)
    rec("AC-244", "tre save, una per azione", azioniLanci(s).count("save") == 3, $azioniLanci(s))
    s.finisci()
  block:
    # AC-245: creare: forme concrete (con nome), piano di prova, profilo, scheletro di un'estensione; togliere
    let d = copiaCartella(fixW12)
    var s = sessAlbero(d, "#alb:@csc|#alb:@csc/Luce|@b-forme-nuove|=f-nome:Record|?e-f-nome|=f-nome:f2|@f-ok|@b-piano-nuovo|@f-ok|@b-profilo|=f-nome:Nuovo|=f-frase:Un profilo di prova|@f-ok|" &
      "#alb:@pro|#alb:@pro/Segnale|@b-estensione|!f-testo|@f-annulla|$", "sonda Q:$visibili")
    let q = sondeDi(s)
    let t = leggiSe(d / "Luce.csc")
    rec("AC-245", "un nome che è una parola del linguaggio si rifiuta nel modulo", q.len >= 1 and "parola del linguaggio" in q[0], cut($q, 300))
    rec("AC-245", "le forme concrete nuove in fondo al file, con il nome e STATUS HYPOTHESIS; il piano di prova dopo",
      t.endsWith("BINDING Luce VERSION 0.1 AS f2\n  STATUS HYPOTHESIS\nEND\nVERIFICATION Luce VERSION 0.1\nEND\n"), t[max(0, t.len - 150) .. ^1])
    rec("AC-245", "il profilo è un file nuovo Nuovo.csc", leggiSe(d / "Nuovo.csc") == "PROFILE Nuovo VERSION 0.1\n  STATUS HYPOTHESIS\n  PURPOSE \"Un profilo di prova\"\nEND\n", leggiSe(d / "Nuovo.csc"))
    rec("AC-245", "«+ Estensione» apre la casella con lo scheletro prima dell'END del profilo", q.len >= 2 and q.anyIt("f-testo acceso" in it and "EXTENSION NOME" in it and it.endsWith("  END¶END")), cut($q, 500))
    rec("AC-245", "tre scritture (forme, piano, profilo)", azioniLanci(s).count("save") == 3 and azioniLanci(s).count("new") == 0, $azioniLanci(s))
    s.finisci()
  block:
    # AC-246: approvare: forme concrete con nome (--all), profilo, dettaglio di DEFINE; Torna indietro; forme concrete senza nome: bottone spento
    for (etichetta, clic, atteso, cartella) in [
        ("forme concrete con nome (--all)", "#alb:@csc|#alb:@csc/Luce|@lg-b0|@b-approva-forme|?scheda-approva|=a-num:D-9|@a-ok", "ratify Luce.csc --dir . --csc forme --all D-9", ""),
        ("profilo", "#alb:@pro|#alb:@pro/Segnale|@b-approva-profilo|?scheda-approva|=a-num:D-10|@a-ok", "ratify Segnale.csc --dir . --csc Segnale D-10", ""),
        ("dettaglio di DEFINE", "#alb:@csc|#alb:@csc/Luce|@a-sel-K2|=a-num:D-11|@a-ok", "ratify Luce.csc --dir . --csc Luce K2 D-11", "")]:
      let d = copiaCartella(fixW12)
      regProva(d, [9, 10, 11])
      let prima = fotografia(d)
      var s = sessAlbero(d, clic & "|@b-annulla|@f-ok|$", "sonda Q:$visibili")
      sleep(800)
      raccogli(s)
      let lanci = righe(s.lanci)
      rec("AC-246", etichetta & ": il comando è " & atteso, atteso in lanci, $lanci)
      rec("AC-246", etichetta & ": dopo Torna indietro i file sono come prima", fotografia(d).pairs.toSeq.filterIt(it[0].endsWith(".csc")).allIt(it[0] in prima and prima[it[0]][0] == it[1][0]), "")
      s.finisci()
    block:
      let d = newWd0()
      writeFile(d / "Luce.csc", "CSC Luce VERSION 0.1\n  PURPOSE \"x\"\n  STATE accesa : Boolean INITIAL false\n  GUARANTEE l1: ALWAYS accesa\nEND\nBINDING Luce VERSION 0.1\n  STATUS HYPOTHESIS\nEND\n")
      var s = sessAlbero(d, "#alb:@csc|#alb:@csc/Luce|@lg-b0|!b-approva-forme|?nota-senza-nome|@b-nome|!f-testo|$", "sonda Q:$visibili")
      let q = sondeDi(s)
      rec("AC-246", "forme concrete senza nome nel file del connettore: Approva spento, la frase, «Dai un nome…» apre la casella con AS già aggiunto",
        q.len >= 3 and "spento" in q[0] and "per approvarle, dai loro un nome" in q[1] and q[2].endsWith("BINDING Luce VERSION 0.1 AS "), cut($q, 500))
      rec("AC-246", "nessuna scrittura", azioniLanci(s).count("save") == 0 and azioniLanci(s).count("ratify") == 0, $azioniLanci(s))
      s.finisci()
  block:
    # AC-247: misura a 1024 e 1280 px, due temi, con le linguette Forme concrete e Piano di prova aperte: nessuna barra va a capo
    for larg in ["1024x700", "1280x800"]:
      let d = copiaCartella(fixW12)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d], root, @[("BCDD_EDITOR_PROVA_DIM", larg), ("BCDD_EDITOR_PROVA_CLIC", "#alb:@csc|#alb:@csc/Luce|@lg-b0|%|@lg-b1|%|@b-tema|%|@lg-b0|%|$")])
      discard attendi(s.trace, "sonda Q:$visibili", 40)
      sleep(300)
      let q = sondeDi(s)
      let barre = q.filterIt(it.startsWith("%barra"))
      rec("AC-247", larg & ": quattro misure (due linguette, due temi), la barra in alto su una riga, la barra del Banco su una riga",
        barre.len == 4 and barre.allIt("righe_testo=1 tops=1" in it and "azioni_righe=1" in it), cut($barre, 700))
      s.finisci()

# 080:8:1 L-E1..L-E11: l'editor nelle due lingue. Le prove di sopra girano in italiano (BCDD_LANG=it); qui la lingua si sceglie per sessione.
block lingue:
  let fixLingue = root / "editor" / "prove" / "lingue"
  let paroleSpia = ["riga", "righe", "errore", "errori", "nessun", "nessuna", "della", "è", "non", "manca", "alla", "deve", "con", "senza",
    "connettore", "promessa", "approva", "scheda"]
  proc paroleDi(t: string): seq[string] =
    ## Le parole (lettere, anche non ASCII, e il trattino basso) in minuscolo ASCII dove si può.
    var cur = ""
    for c in t:
      if c in {'a'..'z', 'A'..'Z', '_'} or ord(c) >= 128: cur.add c.toLowerAscii
      else:
        if cur.len > 0: result.add cur
        cur = ""
    if cur.len > 0: result.add cur
  proc spie(t: string): seq[string] = paroleDi(t).filterIt(it in paroleSpia).deduplicate
  proc sessLingua(args: seq[string], clic: string, extra: seq[(string, string)] = @[], cartella = "", nome = ""): Sess =
    result = nuovaSessione()
    let d = if cartella.len > 0: cartella else: copiaCartella(fixLingue)
    result.avviaEditor(args & @["--dir", d] & (if nome.len > 0: @[nome] else: @[]), root, @[("BCDD_EDITOR_PROVA_CLIC", clic & "|$")] & extra)
    discard attendi(result.trace, "sonda Q:$visibili", 40)
    sleep(300)
  # il giro delle viste che mostra più testo: l'entità, il connettore, le sue linguette, il rapporto
  let giro = "#c-Light|?scheda-righe|?scheda-rapporto|?scheda-azioni|?stato-msg|@lg-b0|?scheda-rapporto|?scheda-azioni|@lg-b1|?scheda-rapporto|?scheda-azioni|?albero|?azioni"
  proc tuttoIlTesto(s: Sess): string =
    ## il testo della pagina e le risposte della sonda, senza il nome dell'elemento con cui la sonda le introduce
    paginaN(s, 1) & "\n" & sondeDi(s).mapIt(it[it.find(' ') + 1 .. ^1]).join("\n")

  # --- L-E1 e L-E6: inglese di partenza, parole spia, parità di registrazione fra le due lingue
  var testoEn, testoIt: string
  var qEn, qIt: seq[string]
  block:
    var s = sessLingua(@[], giro, @[("BCDD_LANG", "")], "", "Hall")
    testoEn = tuttoIlTesto(s)
    qEn = sondeDi(s)
    rec("L-E1", "senza --lang, scelta e BCDD_LANG: la pagina è in inglese, <html lang=\"en\">", "lingua=en" in paginaN(s, 1) and "Outside view" in paginaN(s, 1), cut(paginaN(s, 1)[max(0, paginaN(s, 1).len - 120) .. ^1]))
    rec("L-E1", "nessuna parola spia nel testo della pagina e delle schede (il contenuto dei file è inglese)", spie(testoEn).len == 0, $spie(testoEn) & " " & cut(testoEn, 300))
    rec("L-E1", "i riquadri 12-15 e la citazione non trovata ci sono (la sonda ha di che guardare)",
      "Elements without a concrete form" in testoEn or "STATE on" in testoEn, cut($qEn, 400))
    s.finisci()
  block:
    var s = sessLingua(@["--lang", "it"], giro, @[("BCDD_LANG", "en")], "", "Hall")
    testoIt = tuttoIlTesto(s)
    qIt = sondeDi(s)
    rec("L-E1", "con --lang it la pagina è in italiano, <html lang=\"it\">, anche con BCDD_LANG=en", "lingua=it" in paginaN(s, 1) and "Vista da fuori" in paginaN(s, 1), cut(paginaN(s, 1)[max(0, paginaN(s, 1).len - 120) .. ^1]))
    s.finisci()
  # L-E6: stessi identificativi, stesse righe, stessi conteggi nelle due lingue
  block:
    var fonte = ""
    for f in walkFiles(fixLingue / "*.csc"): fonte.add readFile(f) & "\n"
    let noti = ["light", "hall", "lamp", "ghost", "absent", "camera", "g1", "g2", "g2a", "press"].toHashSet
    proc firma(t0: string): seq[string] =
      ## i numeri e le parole che stanno nei file (nomi, id), nell'ordine in cui compaiono
      ## il motivo scritto sotto «Semplifica» («Press “Check consistency” first») contiene la parola `press`, che qui è anche il nome di un elemento: non è un identificativo
      let t = t0.replace("Press “Check consistency” first", "")
      for w in t.splitWhitespace():
        for p in paroleDi(w): (if p in noti and p.len > 1: result.add p)
        var num = ""
        for c in w:
          if c in {'0'..'9'}: num.add c
          elif num.len > 0:
            result.add num
            num = ""
        if num.len > 0: result.add num
    let fEn = qEn.mapIt(firma(it))
    let fIt = qIt.mapIt(firma(it))
    rec("L-E6", "stesso numero di risposte, e per ognuna stessi identificativi e numeri nello stesso ordine in italiano e in inglese",
      qEn.len == qIt.len and qEn.len >= 10 and fEn == fIt, "en " & $fEn & "\n it " & $fIt)
    let tuttoEn = qEn.join(" ")
    let tuttoIt = qIt.join(" ")
    rec("L-E6", "i riquadri della sezione 12, 13, 14, 15, la citazione non trovata e la CSC mancante dicono la stessa cosa nelle due lingue",
      "Elements without a concrete form: STATE on, EVENT IN press" in tuttoEn and "camera observes: g2" in tuttoEn and "To be judged (1)" in tuttoEn and
      "not found: profile Absent" in tuttoEn and "Missing connector (1)" in tuttoEn and
      "Elementi senza forma concreta: STATE on, EVENT IN press" in tuttoIt and "camera osserva: g2" in tuttoIt and "Da giudicare (1)" in tuttoIt and
      "non trovato: profilo Absent" in tuttoIt and "Senza connettore (1)" in tuttoIt, cut(tuttoEn, 600) & " / " & cut(tuttoIt, 600))
  block:
    let vecchio = getEnv("BCDD_EDITOR_PROVA_VECCHIO")
    if vecchio.len == 0 or not fileExists(vecchio):
      nonEsercitato("L-E1", "la sonda deve fallire con l'editor di f8ebbdea", "BCDD_EDITOR_PROVA_VECCHIO non è impostata")
    else:
      edProvaCorrente = vecchio
      var s = sessLingua(@[], giro, @[("BCDD_LANG", "")], "", "Hall")
      let t = tuttoIlTesto(s)
      s.finisci()
      edProvaCorrente = edProva
      rec("L-E1", "con l'editor di f8ebbdea e bcdd inglese la sonda delle parole spia trova parole italiane (la prova misura)", spie(t).len >= 5, $spie(t))
      rec("L-E6", "con l'editor di f8ebbdea e bcdd inglese la registrazione non è la stessa (la prova misura)",
        "Elementi senza forma concreta" in t or "Forme concrete" in t or "Connettore" in t, cut(t, 300))

  # --- L-E2: ogni lancio di bcdd porta --lang in testa, con la lingua effettiva, anche con BCDD_LANG diversa
  block:
    var s = sessLingua(@["--lang", "en"], "@b-nuova|=f-nome:Nuova1|=f-scopo:one try|@f-ok", @[("BCDD_LANG", "it")])
    discard attendi(s.trace, "pagina 2", 30)
    sleep(300)
    let l = righe(s.lanci & ".completi")
    rec("L-E2", "ogni lancio comincia con --lang en (check, save), con BCDD_LANG=it nell'ambiente",
      l.len >= 4 and l.allIt(it.startsWith("--lang en ")) and l.anyIt(" check " in it) and l.anyIt(" save " in it), $l)
    s.finisci()
    let fin = readFile(root / "editor" / "edfinestra.nim")
    rec("L-E2", "i tre punti di lancio (sincrono, refine, e quello comune di consistency e simplify) costruiscono gli argomenti con --lang e la lingua effettiva",
      fin.count("@[programma, \"--lang\", $lingua] & args") == 3, "")

  # --- L-E3: la scelta nell'interfaccia, la scelta ricordata, le precedenze
  block:
    let d = copiaCartella(fixLingue)
    var s = sessLingua(@[], "?scheda-nome|#c-Light|?scheda-nome|@l-it|?scheda-nome|?stato-msg|?l-it", @[("BCDD_LANG", "")], d, "Hall")
    # 080:8:2 `$` due volte: la prima chiude il giro di prima della scelta, la seconda quello di dopo
    discard attendi(s.trace, "pagina 2", 30)
    sleep(800)
    let q = sondeDi(s)
    let f = s.dir / "xdg_config" / "bcdd-editor" / "lingua"
    rec("L-E3", "il clic su Italiano: il file lingua contiene it, la pagina è ridisegnata in italiano, la selezione (Light) è la stessa",
      leggiSe(f) == "it\n" and "lingua=it" in paginaN(s, 2) and "Vista da fuori" in paginaN(s, 2) and q.len >= 3 and "Light" in q[1], cut(paginaN(s, 2)[max(0, paginaN(s, 2).len - 100) .. ^1]) & " " & $q & " " & leggiSe(f))
    let l = righe(s.lanci & ".completi")
    let iDopo = l.mapIt(it.startsWith("--lang it ")).find(true)
    rec("L-E3", "bcdd è rilanciato con la lingua nuova: prima solo --lang en, poi --lang it",
      iDopo > 0 and l[0 ..< iDopo].allIt(it.startsWith("--lang en ")) and l[iDopo .. ^1].allIt(it.startsWith("--lang it ")), $l)
    s.finisci()
    let cfg = s.dir / "xdg_config"
    # riaprendo senza --lang vale la scelta ricordata; --lang la scavalca; con BCDD_LANG e senza file vale BCDD_LANG; contenuto non valido = assente
    proc lingua1(args: seq[string], extra: seq[(string, string)]): string =
      var s2 = sessLingua(args, "?stato-chip", extra, copiaCartella(fixLingue))
      result = paginaN(s2, 1)
      result = (if "lingua=it" in result: "it" elif "lingua=en" in result: "en" else: "?")
      s2.finisci()
    let conFile = @[("XDG_CONFIG_HOME", cfg), ("BCDD_LANG", "en")]
    rec("L-E3", "riaprendo senza --lang e con BCDD_LANG=en la scelta ricordata (it) vale", lingua1(@[], conFile) == "it", "")
    rec("L-E3", "--lang en scavalca la scelta ricordata", lingua1(@["--lang", "en"], conFile) == "en", "")
    rec("L-E3", "senza file e senza --lang vale BCDD_LANG (it)", lingua1(@[], @[("BCDD_LANG", "it")]) == "it", "")
    let cfg2 = tmpBase / "cfg_non_valida"
    createDir(cfg2 / "bcdd-editor")
    writeFile(cfg2 / "bcdd-editor" / "lingua", "fr\n")
    rec("L-E3", "un file con contenuto non valido vale come assente (qui BCDD_LANG=it)", lingua1(@[], @[("XDG_CONFIG_HOME", cfg2), ("BCDD_LANG", "it")]) == "it", "")
    rec("L-E3", "...e senza BCDD_LANG vale l'inglese", lingua1(@[], @[("XDG_CONFIG_HOME", cfg2), ("BCDD_LANG", "")]) == "en", "")
    let vuota = tmpBase / "cfg_vuota"
    createDir(vuota)
    # lingua del sistema, senza --lang, senza scelta ricordata (XDG_CONFIG_HOME vuota), senza BCDD_LANG
    let cfgS = tmpBase / "cfg_sistema"
    createDir(cfgS)
    let sv = @[("XDG_CONFIG_HOME", cfgS), ("BCDD_LANG", "")]
    rec("L-E12", "LANG=it_IT.UTF-8: italiano", lingua1(@[], sv & @[("LANG", "it_IT.UTF-8")]) == "it", "")
    rec("L-E12", "LC_ALL=en_US.UTF-8 con LANG=it_IT.UTF-8: inglese (vale LC_ALL)", lingua1(@[], sv & @[("LC_ALL", "en_US.UTF-8"), ("LANG", "it_IT.UTF-8")]) == "en", "")
    rec("L-E12", "LANG=C: inglese", lingua1(@[], sv & @[("LANG", "C")]) == "en", "")
    rec("L-E12", "BCDD_LANG=en con LANG=it_IT.UTF-8: inglese", lingua1(@[], @[("XDG_CONFIG_HOME", cfgS), ("BCDD_LANG", "en"), ("LANG", "it_IT.UTF-8")]) == "en", "")
    rec("L-E12", "il ripiego sul sistema non scrive la scelta ricordata", not fileExists(cfgS / "bcdd-editor" / "lingua"), "")
    let cfgR = tmpBase / "cfg_sistema_ricordata"
    createDir(cfgR / "bcdd-editor")
    writeFile(cfgR / "bcdd-editor" / "lingua", "it\n")
    rec("L-E12", "scelta ricordata it con LANG=C: italiano", lingua1(@[], @[("XDG_CONFIG_HOME", cfgR), ("BCDD_LANG", ""), ("LANG", "C")]) == "it", "")
    let r = runExe(edProva, @["--lang", "fr", "--dir", fixLingue], root, envPulito([("BCDD_LANG", ""), ("XDG_CONFIG_HOME", vuota)]))
    rec("L-E3", "--lang fr: codice 2 e il messaggio nella lingua che varrebbe senza l'opzione", r.code == 2 and "--lang accepts it or en: fr" in r.errout, r.errout)
    let r2 = runExe(edProva, @["--lang", "en", "--x"], root, envPulito([("XDG_CONFIG_HOME", vuota)]))
    rec("L-E3", "argomento sconosciuto: la riga d'uso con --lang (it con BCDD_LANG=it)", r2.code == 2 and r2.errout.startsWith("uso: bcdd-editor [--lang it|en] [--dir CARTELLA]... [NOME]"), r2.errout)

  # --- L-E4: il comando della lingua è spento con modifiche non salvate e con un giro di Completa aperto
  block:
    var s = sessLingua(@["--lang", "en"], "!l-it|@b-nuova|=f-nome:Pippo|!l-it|~l-it|@f-annulla|!l-it", @[("BCDD_LANG", "")])
    let q = sondeDi(s)
    rec("L-E4", "acceso a modulo chiuso, spento dopo aver scritto in un modulo (la descrizione dice perché), di nuovo acceso dopo Cancel",
      q.len >= 4 and "acceso" in q[0] and "spento" in q[1] and "unsaved" in q[2] and "acceso" in q[3], $q)
    s.finisci()
  block:
    let rf = root / "prove" / "f2" / "refine"
    let d = newWd0()
    copyFile(rf / "Luce.csc", d / "Luce.csc")
    var s = nuovaSessione()
    createDir s.dir / "aux"
    s.avviaEditor(@["--lang", "en", "--dir", d], root, @[("BCDD_EDITOR_PROVA_CLIC", "#alb:@csc|#alb:@csc/Luce|@b-completa|!l-it|~l-it|$"), ("BCDD_LLM", root / "prove" / "f2" / "ULlmFinto.sh"),
      ("BCDD_ATTESA_LLM", "30"), ("BCDD_ORA", "2026-10-16T18:00:00+02:00"), ("BCDD_REGISTRO", s.dir / "chiamate.tsv"), ("BCDD_FINTO_CONTA", s.dir / "aux" / "conta"),
      ("BCDD_FINTO_RISPOSTA", rf / "risposte" / "buona.json"), ("BCDD_FINTO_RISPOSTA_2", rf / "risposte" / "buona_seconda.json"), ("BCDD_LANG", "")])
    discard attendi(s.trace, "sonda Q:$visibili", 40)
    sleep(300)
    let q = sondeDi(s)
    rec("L-E4", "con un giro di Completa aperto il comando è spento e dice di chiuderlo", q.len >= 2 and "spento" in q[0] and "Complete round" in q[1], $q)
    s.finisci()

  # --- L-E5: gli accoppiamenti C-4..C-13 sono sostituiti da campi strutturati
  block:
    var tutto = ""
    for f in ["edmodello.nim", "edfinestra.nim", "edazioni.nim", "edbcdd.nim"]: tutto.add readFile(root / "editor" / f) & "\n"
    let js = readFile(root / "editor" / "pagina" / "pagina.js")
    var presenti: seq[string]
    for w in ["ripulisci", "senzaRigaN", "statoCitato", "parolePiane"]:
      if w in tutto or w in js: presenti.add w
    for w in ["(riga \\d+)", "/^da compilare/", ".indexOf('--accept')", ".indexOf('risposte_fallite')", ".indexOf('fase proposte')", "indexOf('non trovato')", "startsWith(\"riga \")", "startsWith(\"PROFILE \")"]:
      if w in tutto or w in js or w.replace("\\", "\\\\") in js: presenti.add w
    rec("L-E5", "nessuna funzione dei vecchi accoppiamenti e nessuna ricerca di sottostringhe nei messaggi di bcdd", presenti.len == 0, $presenti)

  # --- L-E7: Completa da zero con lo scopo ancora da compilare, nelle due lingue dell'interfaccia e dei due prefissi dello scheletro
  block:
    for (ui, prefisso, atteso) in [("en", "to be filled in: what Light is responsible for", "Complete starts from the purpose"), ("en", "da compilare: di che cosa è responsabile Light", "Complete starts from the purpose"),
        ("it", "to be filled in: what Light is responsible for", "Completa parte dallo scopo"), ("it", "da compilare: di che cosa è responsabile Light", "Completa parte dallo scopo")]:
      let d = newWd0()
      writeFile(d / "Light.csc", "CSC Light VERSION 0.1\n  PURPOSE \"" & prefisso & "\"\nEND\n")
      var s = sessLingua(@["--lang", ui], "#alb:@csc|#alb:@csc/Light|@b-completa|?f-scopo-prima", @[("BCDD_LANG", "")], d)
      let q = sondeDi(s)
      rec("L-E7", ui & ", «" & prefisso[0 .. 8] & "…»: apre «scrivi prima lo scopo»", q.len >= 1 and "visibile" in q[0] and atteso in q[0] and azioniLanci(s).count("refine") == 0, $q & " " & $azioniLanci(s))
      s.finisci()

  # --- L-E8: parità dei cataloghi (pagina e Nim)
  block:
    let sorg = readFile(root / "editor" / "pagina" / "testi.js")
    let a0 = sorg.find("var TESTI = ")
    let corpo = sorg[a0 + len("var TESTI = ") .. sorg.rfind(";") - 1]
    var j: JsonNode
    try: j = parseJson(corpo)
    except CatchableError: j = nil
    rec("L-E8", "testi.js si legge come JSON, con le sole due lingue it ed en", j != nil and j.kind == JObject and toSeq(j.keys).sorted == @["en", "it"], "")
    if j != nil and j.kind == JObject and j.hasKey("it") and j.hasKey("en"):
      let ki = toSeq(j["it"].keys).sorted
      let ke = toSeq(j["en"].keys).sorted
      rec("L-E8", "TESTI.it e TESTI.en: le stesse chiavi (" & $ki.len & ")", ki == ke and ki.len > 400, $ki.filterIt(it notin ke) & $ke.filterIt(it notin ki))
      proc segn(t: string): seq[string] =
        var i = 0
        while i < t.len:
          if t[i] == '{':
            var k = i + 1
            while k < t.len and t[k] in {'0'..'9'}: inc k
            if k < t.len and t[k] == '}' and k > i + 1: result.add t[i .. k]
            i = k
          else: inc i
        result = result.deduplicate.sorted
      var vuoti, diversi: seq[string]
      for k in ki:
        let vi = j["it"][k].getStr
        let ve = j["en"][k].getStr
        if vi.strip.len == 0 or ve.strip.len == 0: vuoti.add k
        if segn(vi) != segn(ve): diversi.add k
      rec("L-E8", "nessun valore vuoto e gli stessi segnaposto per chiave nelle due lingue (pagina)", vuoti.len == 0 and diversi.len == 0, $vuoti & $diversi)
      # le chiavi usate nella pagina esistono tutte
      let js = readFile(root / "editor" / "pagina" / "pagina.js") & readFile(root / "editor" / "pagina" / "pagina.html")
      var usate: seq[string]
      var i = 0
      while true:
        i = js.find("T('", i)
        if i < 0: break
        let k = js.find('\'', i + 3)
        usate.add js[i + 3 ..< k]
        i = k
      var mancano: seq[string]
      for u in usate.deduplicate:
        if u notin ki and not ki.anyIt(it.startsWith(u)): mancano.add u
      rec("L-E8", "ogni chiave T('…') della pagina c'è nel catalogo", mancano.len == 0, $mancano)
    var vuotiN, diversiN: seq[string]
    for k in Chiave:
      let (vi, ve) = (voci[k].it, voci[k].en)
      if vi.strip.len == 0 or ve.strip.len == 0: vuotiN.add $k
      proc segnN(t: string): seq[string] =
        for c in '1' .. '9': (if ("$" & $c) in t: result.add "$" & $c)
      if segnN(vi) != segnN(ve): diversiN.add $k
    rec("L-E8", "edtesti.nim: nessun valore vuoto, stessi segnaposto per chiave nelle due lingue (" & $(ord(high(Chiave)) + 1) & " voci)", vuotiN.len == 0 and diversiN.len == 0, $vuotiN & $diversiN)

  # --- L-E9: nessun testo fuori dai cataloghi (parole spia o lettere accentate dentro un letterale)
  block:
    proc letterali(src: string, apici: set[char]): seq[(int, string)] =
      ## i letterali fra apici nelle righe che non sono commenti (euristica: toglie `//` o `#` a fine riga fuori dai letterali)
      var n = 0
      for riga in src.splitLines:
        inc n
        let t = riga.strip
        if t.startsWith("//") or t.startsWith("#"): continue
        var i = 0
        while i < riga.len:
          let c = riga[i]
          if c in apici:
            var k = i + 1
            while k < riga.len and riga[k] != c:
              if riga[k] == '\\': inc k
              inc k
            if k < riga.len: result.add (n, riga[i + 1 ..< k])
            i = k + 1
          elif c == '/' and i + 1 < riga.len and riga[i + 1] == '/': break
          elif c == '#' and apici == {'"'}: break
          else: inc i
    # eccezioni, con il motivo: nomi di classi CSS e di attributi, parole del linguaggio BCDD in un letterale, valori di protocollo
    let eccezioni = ["STATUS RATIFIED BY", "COMPOSED OF", "BIND ", "pannello scheda", "completa approva"]     # parole del linguaggio BCDD e classi CSS di pagina.html
    var fuori: seq[string]
    for (f, apici) in [("pagina/pagina.js", {'\''}), ("pagina/pagina.html", {'"'}), ("edmodello.nim", {'"'}), ("edfinestra.nim", {'"'}), ("edazioni.nim", {'"'}), ("bcddeditor.nim", {'"'}), ("edbcdd.nim", {'"'})]:
      var src = readFile(root / "editor" / f)
      if f.endsWith(".html"):
        # nell'HTML contano solo i testi fra i tag e gli attributi di testo: gli attributi `data-t*` hanno chiavi
        src = src.replace("<style>", "<!--").replace("</style>", "-->")
      for (n, t) in letterali(src, apici):
        let sp = spie(t)
        var accentata = false
        for c in t:
          if c in {'\xC3'}: accentata = true      # À-ÿ in UTF-8 cominciano con 0xC3
        # i nomi di classi, id e selettori CSS (con trattino, #, o una sola parola minuscola) non sono testo per la persona
        let identificatore = t.len > 0 and (t.allCharsInSet({'a'..'z', '0'..'9', '_', '-', '#', '.', ',', ' ', ':', '@', '>', '[', ']', '=', '"'}) and ('-' in t or '#' in t or ' ' notin t.strip))
        if (sp.len > 0 or accentata) and not identificatore and not eccezioni.anyIt(it in t):
          fuori.add f & ":" & $n & " «" & cut(t, 60) & "»"
    rec("L-E9", "nessun letterale con parole spia o lettere accentate fuori dai cataloghi", fuori.len == 0, fuori.join("\n        "))

  # --- L-E10: le correzioni di revisione linguistica stanno nel catalogo italiano
  block:
    let testiIt = readFile(root / "editor" / "pagina" / "testi.js")
    var nim = ""
    for k in Chiave: nim.add voci[k].it & "\n"
    let attese = [
      ("tooltip delle forme senza STATUS HYPOTHESIS", "non sono da approvare"),
      ("«Dai un nome…»: dopo AS", "scrivilo in fondo alla riga, dopo AS"),
      ("scheletro dell'estensione", "sostituisci NOME e completa i testi «da completare»"),
      ("nome non valido, con i verbi", "non è valido: usa lettere, cifre e il trattino basso (_), comincia con una lettera, al massimo 64 caratteri"),
      ("«Esiste già un nome uguale»", "Esiste già un nome uguale"),
      ("gruppo «Senza connettore»", "\"Senza connettore\""),
      ("il piano di prova non ha uno stato di approvazione", "Il piano di prova non ha uno stato di approvazione"),
      ("«Unità della risoluzione»", "Unità della risoluzione")]
    for (che, frase) in attese:
      rec("L-E10", che, frase in testiIt, "")
    rec("L-E10", "la formulazione del nome non valido è la stessa in Nim", "non è valido: usa lettere, cifre e il trattino basso (_), comincia con una lettera, al massimo 64 caratteri" in nim, "")
    rec("L-E10", "niente più «non va bene: ci vogliono», «C'è già:» né PROFILE e «non c'è» nelle descrizioni dei gruppi",
      "ci vogliono" notin testiIt & nim and "\"C'è già" notin testiIt and "(PROFILE)" notin testiIt and "il cui connettore non c'è" notin testiIt, "")
    # le prove che mancavano: gruppo «Senza connettore», «Togli» su blocco e su profilo, IMPORT «non trovato», messaggio del punto 0a
    let w12 = root / "editor" / "prove" / "w12" / "luce"
    block:
      let d = newWd0()
      writeFile(d / "Forme.csc", "BINDING Luce VERSION 0.1 AS forme\n  STATUS HYPOTHESIS\nEND\n")
      var s = sessLingua(@["--lang", "it"], "?albero", @[], d)
      let q = sondeDi(s)
      rec("L-E10", "il gruppo «Senza connettore (1)» c'è nell'albero", q.len >= 1 and "Senza connettore (1)" in q[0], $q)
      s.finisci()
    block:
      let d = copiaCartella(w12)
      removeFile(d / "Segnale.csc")
      var s = sessLingua(@["--lang", "it"], "#alb:@csc|#alb:@csc/Luce|?scheda-righe", @[], d)
      let q = sondeDi(s)
      rec("L-E10", "IMPORT di un profilo che non c'è: la riga dice «non trovato: profilo Segnale»", q.len >= 1 and "non trovato: profilo Segnale" in q[0], cut($q, 400))
      s.finisci()
    # il titolo delle forme concrete con un nome uguale alla parola («forms» / «forme»): il nome sta fra virgolette, la parola resta parola
    for (ui, atteso, tab) in [("en", "Concrete forms “forms” of Light", "Concrete forms · “forms”"), ("it", "Forme concrete «forms» di Light", "Forme concrete · «forms»")]:
      var s = sessLingua(@["--lang", ui], "#c-Light|@lg-b0|?scheda-nome|?scheda-linguette", @[("BCDD_LANG", "")], "", "Hall")
      let q = sondeDi(s)
      rec("L-E10", ui & ": il titolo delle forme concrete con il nome «forms» è «" & atteso & "»", q.len >= 2 and atteso in q[0] and tab in q[1], $q)
      s.finisci()
    block:
      var s = sessLingua(@["--lang", "it"], "#alb:@csc|#alb:@csc/Luce|@lg-b0|?scheda-nome", @[], copiaCartella(w12))
      let q = sondeDi(s)
      rec("L-E10", "it: con il nome «forme» il titolo è «Forme concrete «forme» di Luce»", q.len >= 1 and "Forme concrete «forme» di Luce" in q[0], $q)
      s.finisci()
    block:
      let d = copiaCartella(w12)
      var s = sessLingua(@["--lang", "it"], "#alb:@csc|#alb:@csc/Luce|@lg-b0|@b-togli-blocco|?scheda-modulo", @[], d)
      let q = sondeDi(s)
      rec("L-E10", "«Togli le forme concrete…»: la conferma nomina le forme, il connettore e il file",
        q.len >= 1 and "Tolgo le forme concrete «forme» di Luce dal file Luce.csc?" in q[0] and "Torna indietro di un'azione" in q[0], cut($q, 400))
      s.finisci()
    block:
      let d = newWd0()
      copyFile(w12 / "Segnale.csc", d / "Segnale.csc")
      var s = sessLingua(@["--lang", "it"], "#alb:@pro|#alb:@pro/Segnale|@b-togli-profilo|?scheda-modulo", @[], d)
      let q = sondeDi(s)
      rec("L-E10", "«Togli il profilo…»: la conferma nomina il profilo e il file", q.len >= 1 and "Tolgo il profilo Segnale? Si toglie il file Segnale.csc" in q[0], cut($q, 400))
      s.finisci()
    block:
      let d = copiaCartella(w12)
      regProva(d, [11])
      var s = sessLingua(@["--lang", "it"], "#alb:@csc|#alb:@csc/Luce|@a-sel-K2|=a-num:D-11|@a-ok", @[], d)
      discard attendi(s.trace, "pagina 2", 30)
      sleep(500)
      let p2 = paginaN(s, 2)
      rec("L-E10", "punto 0a: dopo Approva restano da approvare finché il profilo non è approvato", "restano da approvare finché il profilo Segnale non è approvato" in p2, cut(p2[max(0, p2.len - 300) .. ^1]))
      s.finisci()

  # --- L-E11: la suite esistente gira in italiano (BCDD_LANG=it): il resto di questo file; gli attesi cambiati sono quelli di L-E10
  rec("L-E11", "la suite gira con BCDD_LANG=it e lingua dell'editor it", getEnv("BCDD_LANG") == "it" and lingua == lgIt, getEnv("BCDD_LANG"))


# --- AC-248: le regole di Windows dell'editor, che si provano anche su Linux, e la forma del livello WebView2 (la finestra si prova sul PC)
block:
  rec("AC-248", "citaArgomento: senza spazi invariato, vuoto e con spazi fra virgolette, barre e virgolette come CommandLineToArgvW",
    citaArgomento("--lang") == "--lang" and citaArgomento("") == "\"\"" and citaArgomento("a b") == "\"a b\"" and
    citaArgomento("a\"b") == "\"a\\\"b\"" and citaArgomento("c:\\x y\\") == "\"c:\\x y\\\\\"" and
    lineaComando(@["bcdd.exe", "--lang", "it", "a b"]) == "bcdd.exe --lang it \"a b\"", citaArgomento("c:\\x y\\"))
  rec("AC-248", "nomi di dispositivo (CON, nul.csc, Com1, LPT9) rifiutati, COM0 e Console accettati",
    nomeDispositivoWindows("CON") and nomeDispositivoWindows("nul.csc") and nomeDispositivoWindows("Com1.csc") and nomeDispositivoWindows("LPT9") and
    not nomeDispositivoWindows("COM0") and not nomeDispositivoWindows("Console.csc") and not nomeDispositivoWindows("Luce.csc"), "")
  rec("AC-248", "nomeFileAccettabile: né / né \\ né :, né dispositivi, né vuoto",
    nomeFileAccettabile("Luce.csc") and not nomeFileAccettabile("a/b.csc") and not nomeFileAccettabile("a\\b.csc") and not nomeFileAccettabile("c:b.csc") and
    not nomeFileAccettabile("AUX.csc") and not nomeFileAccettabile(""), "")
  let ed = root / "editor"
  let w2 = readFile(ed / "edwebview2.nim")
  let cc = readFile(ed / "windows" / "edwv2.cc")
  let fin = readFile(ed / "edfinestra.nim")
  rec("AC-248", "edfinestra non lega GTK né WebKit (sta in edgtkfin) né WebView2 (sta in edwebview2)",
    "webkit_" notin fin and "gtk_" notin fin and "webview_" notin fin and "import edfin," in fin, "")
  rec("AC-248", "livello WebView2: menu, tasti del browser, zoom, navigazione oltre la prima, finestre nuove e permessi chiusi; processi senza console",
    "put_AreDefaultContextMenusEnabled(FALSE)" in cc and "put_AreBrowserAcceleratorKeysEnabled(FALSE)" in cc and "put_IsZoomControlEnabled(FALSE)" in cc and
    "put_Cancel(TRUE)" in cc and "put_Handled(TRUE)" in cc and "COREWEBVIEW2_PERMISSION_STATE_DENY" in cc and
    "CREATE_NO_WINDOW" in readFile(ed / "edprocwin.nim"), "")
  rec("AC-248", "livello WebView2: niente innerHTML né eval nel Nim, DevTools solo con la versione di prova e la variabile, nessun accesso alla rete",
    "innerHTML" notin w2 and "webview_navigate" notin w2 and "when defined(bcddEditorProva): getEnv(\"BCDD_EDITOR_DEVTOOLS\")" in w2.replace("let debug = ", "") , "")

# 080:9:1 Verdetto compatto

# 080:10:1 AC-249: senza `--dir` si sceglie la cartella con la finestra del sistema; l'ultima cartella è ricordata
if not xvfbOk:
  senzaXvfb("AC-249", "sessione con Xvfb")
else:
  let titoloScelta = "Scegli una o più cartelle con i file CSC"
  block:
    # (a) la finestra compare, parte dalla cartella ricordata (se c'è ancora), e Esc annulla con codice 0 e senza messaggi
    let cartellaA = copiaCartella(root / "prove" / "f3" / "luce")
    var s = nuovaSessione()
    createDir s.dir / "xdg_config" / "bcdd-editor"
    writeFile(s.dir / "xdg_config" / "bcdd-editor" / "cartella", cartellaA & "\n")
    s.avviaEditor(@[], root)
    let w = trovaFinestra(display, titoloScelta, 10)
    rec("AC-249", "senza --dir compare la finestra di scelta della cartella (titolo dal catalogo)", w.len > 0, "nessuna finestra")
    rec("AC-249", "...che parte dall'ultima cartella ricordata", attendi(s.trace, "scelta cartella iniziale=" & cartellaA, 5), leggiSe(s.trace))
    rec("AC-249", "...e l'editor non si è aperto intanto", "pagina 1" notin leggiSe(s.trace), "")
    if w.len > 0:
      discard xdo(display, @["windowfocus", "--sync", w])
      discard xdo(display, @["key", "--window", w, "Escape"])
      discard xdo(display, @["key", "Escape"])
    var fineA = epochTime() + 5.0
    while s.p.running and epochTime() < fineA: sleep(100)
    rec("AC-249", "Esc nella finestra: l'editor esce con 0 e senza messaggi", not s.p.running and s.p.peekExitCode == 0 and leggiSe(s.dir / "errori").len == 0,
      "in corso " & $s.p.running & " errori [" & leggiSe(s.dir / "errori") & "]")
    s.finisci()
  block:
    # (a2) la cartella ricordata non c'è più: la finestra parte senza cartella
    var s = nuovaSessione()
    createDir s.dir / "xdg_config" / "bcdd-editor"
    writeFile(s.dir / "xdg_config" / "bcdd-editor" / "cartella", tmpBase / "non_c_e_piu" & "\n")
    s.avviaEditor(@[], root)
    rec("AC-249", "cartella ricordata sparita: la finestra parte senza cartella", attendi(s.trace, "scelta cartella iniziale=\n", 8), leggiSe(s.trace))
    s.finisci()
  block:
    # (b) scelta di una cartella (la finestra è sostituita dal gancio della versione di prova): si apre e si ricorda
    let cartellaB = copiaCartella(root / "prove" / "f3" / "luce")
    var s = nuovaSessione()
    s.avviaEditor(@["--lang", "it"], root, @[("BCDD_EDITOR_PROVA_CARTELLA", cartellaB)])
    rec("AC-249", "scelta una cartella l'editor si apre su quella", attendi(s.trace, "pagina 1", 20) and trovaFinestra(display, "BCDD editor [^:]*: " & cartellaB, 5).len > 0, leggiSe(s.trace))
    let f = s.dir / "xdg_config" / "bcdd-editor" / "cartella"
    rec("AC-249", "...e la ricorda (percorso assoluto + LF, accanto al file della lingua)", leggiSe(f) == cartellaB & "\n", "[" & leggiSe(f) & "]")
    s.finisci()
    # al giro dopo la finestra parte da lì
    var s2 = nuovaSessione()
    createDir s2.dir / "xdg_config" / "bcdd-editor"
    writeFile(s2.dir / "xdg_config" / "bcdd-editor" / "cartella", readFile(f))
    s2.avviaEditor(@[], root)
    rec("AC-249", "riaprendo senza --dir la finestra parte dalla cartella ricordata", attendi(s2.trace, "scelta cartella iniziale=" & cartellaB & "\n", 8), leggiSe(s2.trace))
    s2.finisci()
  block:
    # (c) annullare: codice 0, nessun messaggio, nessuna finestra dell'editor, nessun file ricordato
    var s = nuovaSessione()
    s.avviaEditor(@[], root, @[("BCDD_EDITOR_PROVA_CARTELLA", "-")])
    let codice = s.p.waitForExit(10000)
    rec("AC-249", "annullando la scelta l'editor esce con 0, senza messaggi e senza aprirsi",
      codice == 0 and leggiSe(s.dir / "errori").len == 0 and "pagina 1" notin leggiSe(s.trace) and not fileExists(s.dir / "xdg_config" / "bcdd-editor" / "cartella"),
      "codice " & $codice & " errori [" & leggiSe(s.dir / "errori") & "]")
    s.finisci()
  block:
    # (d) con --dir non cambia niente: nessuna finestra di scelta, la cartella è ricordata
    let cartellaD = copiaCartella(root / "prove" / "f3" / "luce")
    var s = nuovaSessione()
    s.avviaEditor(@["--dir", cartellaD], root, @[("BCDD_EDITOR_PROVA_CARTELLA", "-")])
    rec("AC-249", "con --dir l'editor si apre senza la scelta (anche col gancio che annullerebbe)", attendi(s.trace, "pagina 1", 20) and "scelta" notin leggiSe(s.trace), leggiSe(s.trace))
    rec("AC-249", "...e ricorda la cartella", leggiSe(s.dir / "xdg_config" / "bcdd-editor" / "cartella") == cartellaD & "\n", "")
    s.finisci()
  block:
    # --dir con una cartella che non c'è: l'errore di prima, e niente da ricordare
    var s = nuovaSessione()
    s.avviaEditor(@["--dir", tmpBase / "non_c_e"], root)
    let codice = s.p.waitForExit(10000)
    rec("AC-249", "--dir con una cartella che non c'è: codice 2 e nessuna cartella ricordata", codice == 2 and not fileExists(s.dir / "xdg_config" / "bcdd-editor" / "cartella"), "codice " & $codice)
    s.finisci()

# 080:11:1 AC-250: più cartelle, tutte uguali; la finestra di scelta moderna
if not xvfbOk:
  senzaXvfb("AC-250", "sessione con Xvfb")
else:
  let luce = root / "prove" / "f3" / "luce"
  proc cartellaAltra(): string =
    ## Una cartella con un solo file, `Altra.csc`, scritto da `bcdd new`.
    result = newWd0()
    discard runBcdd(@["new", "Altra"], result)
  proc cartellaDoppia(): string =
    ## Una cartella con un file che ha lo stesso nome di uno della cartella `luce`.
    result = newWd0()
    copyFile(luce / "Pulsante.csc", result / "Pulsante.csc")
  proc sonde250(s: Sess): seq[string] = leggiSe(s.trace).splitLines().filterIt("sonda Q:" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])
  block:
    # (a) due --dir: la finestra le mostra, ogni check le riceve tutte nell'ordine, l'insieme è ricordato, il file nuovo nasce nella cartella evidenziata
    let a = copiaCartella(luce)
    let b = cartellaAltra()
    var s = nuovaSessione()
    s.avviaEditor(@["--lang", "it", "--dir", a, "--dir", b, "LuceScale"], root,
      @[("BCDD_EDITOR_PROVA_CLIC", "@b-cartelle|?cartelle-elenco|?cartelle-nota|#car:1|?cartelle-nota|@b-nuova|=f-nome:Nuova|=f-scopo:una prova|@f-ok")])
    let fine = attendi(s.trace, "pagina 3", 40)
    rec("AC-250", "due --dir: l'editor si apre, titolo con la prima cartella e «+1»", attendi(s.trace, "pagina 1", 20) and trovaFinestra(display, "BCDD editor [^:]*: " & a & " \\+1", 5).len > 0, leggiSe(s.trace))
    rec("AC-250", "...e ricorda le due cartelle, una per riga", leggiSe(s.dir / "xdg_config" / "bcdd-editor" / "cartella") == a & "\n" & b & "\n", "[" & leggiSe(s.dir / "xdg_config" / "bcdd-editor" / "cartella") & "]")
    let l = righe(s.lanci)
    rec("AC-250", "il check di un file della prima cartella riceve tutte le cartelle, nell'ordine (`.` per la sua)",
      l.anyIt(it == "check --json --dir . --dir " & b & " LuceScale.csc"), $l)
    rec("AC-250", "il check del file della seconda cartella: la prima per percorso, la sua `.`",
      l.anyIt(it == "check --json --dir " & a & " --dir . Altra.csc"), $l)
    let q = sonde250(s)
    rec("AC-250", "l'elenco è raggruppato per cartella: i file di ognuna sotto la sua",
      q.len >= 1 and q[0].find(a.lastPathPart) >= 0 and q[0].find("LuceScale.csc") > q[0].find(a.lastPathPart) and q[0].find(b.lastPathPart) > q[0].find("LuceScale.csc") and
      q[0].find("Altra.csc") > q[0].find(b.lastPathPart), $q)
    rec("AC-250", "la nota dice la cartella evidenziata (la prima), poi la seconda dopo il clic",
      q.len >= 3 and ("nella cartella evidenziata: " & a) in q[1] and ("nella cartella evidenziata: " & b) in q[2], $q)
    rec("AC-250", "il file nuovo nasce nella cartella selezionata (la seconda), non nella prima", fine and fileExists(b / "Nuova.csc") and not fileExists(a / "Nuova.csc"), cut(leggiSe(s.trace), 600))
    rec("AC-250", "...e `save` lo scrive con la cartella corrente della seconda", l.anyIt(it == "save Nuova.csc --expect nuovo"), $l)
    s.finisci()
  block:
    # (b) «Aggiungi cartella…» (gancio di prova): l'insieme cresce, è ricordato; un nome doppio è tenuto una volta sola e c'è l'avviso
    let a = copiaCartella(luce)
    let c = cartellaDoppia()
    var s = nuovaSessione()
    s.avviaEditor(@["--lang", "it", "--dir", a, "LuceScale"], root,
      @[("BCDD_EDITOR_PROVA_AGGIUNGI", c & "|" & a), ("BCDD_EDITOR_PROVA_CLIC", "@b-cartelle|!b-cartella-togli|@b-cartella-aggiungi|?cartelle-elenco|?avviso|?esito|!b-cartella-togli")])
    discard attendi(s.trace, "pagina 2", 40)
    sleep(300)
    let q = sonde250(s)
    rec("AC-250", "con una cartella sola «Togli cartella» è spento", q.len >= 1 and "spento" in q[0], $q)
    rec("AC-250", "«Aggiungi cartella…» aggiunge la cartella nuova; quella già nell'elenco è rifiutata con una frase",
      q.len >= 4 and (c.lastPathPart) in q[1] and ("«" & a & "» è già nell'elenco") in q[3], $q)
    rec("AC-250", "il file con lo stesso nome è lasciato fuori e l'avviso lo dice, con la cartella tenuta e quella lasciata fuori",
      q.len >= 3 and "Pulsante.csc è in più cartelle" in q[2] and ("si usa quello in " & a) in q[2] and ("Quello in " & c & " non si usa") in q[2], $q)
    rec("AC-250", "...e `bcdd` controlla Pulsante.csc una volta sola (quello della prima cartella)", righe(s.lanci).filterIt(it.endsWith(" Pulsante.csc") and c in it).len == 1 and not righe(s.lanci).anyIt(it.contains("--dir " & a & " --dir .")), $righe(s.lanci))
    rec("AC-250", "...e «Togli cartella» ora è acceso", q.len >= 5 and "acceso" in q[4], $q)
    rec("AC-250", "l'insieme ricordato ha le due cartelle", leggiSe(s.dir / "xdg_config" / "bcdd-editor" / "cartella") == a & "\n" & c & "\n", "[" & leggiSe(s.dir / "xdg_config" / "bcdd-editor" / "cartella") & "]")
    s.finisci()
  block:
    # (c) «Togli cartella» toglie la evidenziata e riscrive l'insieme; l'ultima non si toglie
    let a = copiaCartella(luce)
    let b = cartellaAltra()
    var s = nuovaSessione()
    s.avviaEditor(@["--lang", "it", "--dir", a, "--dir", b, "LuceScale"], root,
      @[("BCDD_EDITOR_PROVA_CLIC", "@b-cartelle|#car:1|@b-cartella-togli|?cartelle-elenco|!b-cartella-togli")])
    discard attendi(s.trace, "pagina 3", 40)
    sleep(300)
    let q = sonde250(s)
    rec("AC-250", "togliendo la seconda restano la prima e i suoi file", q.len >= 2 and a.lastPathPart in q[0] and b.lastPathPart notin q[0] and "LuceScale.csc" in q[0], $q)
    rec("AC-250", "...l'insieme ricordato è la sola prima cartella e i file della seconda non sono toccati",
      leggiSe(s.dir / "xdg_config" / "bcdd-editor" / "cartella") == a & "\n" and fileExists(b / "Altra.csc"), "[" & leggiSe(s.dir / "xdg_config" / "bcdd-editor" / "cartella") & "]")
    rec("AC-250", "...e l'ultima cartella non si toglie (comando spento)", q.len >= 2 and "spento" in q[1], $q)
    s.finisci()
  block:
    # (d) la finestra di scelta all'avvio con più cartelle (gancio): tutte aperte e ricordate; una senza percorso locale è rifiutata con un messaggio
    let a = copiaCartella(luce)
    let b = cartellaAltra()
    var s = nuovaSessione()
    s.avviaEditor(@["--lang", "it"], root, @[("BCDD_EDITOR_PROVA_CARTELLA", a & "|" & b)])
    rec("AC-250", "la scelta di due cartelle le apre tutte e due, nell'ordine, e le ricorda",
      attendi(s.trace, "pagina 1", 20) and leggiSe(s.dir / "xdg_config" / "bcdd-editor" / "cartella") == a & "\n" & b & "\n", cut(leggiSe(s.trace)))
    s.finisci()
    var s2 = nuovaSessione()
    s2.avviaEditor(@["--lang", "it"], root, @[("BCDD_EDITOR_PROVA_CARTELLA", a & "|!smb://server/condivisa")])
    let codice = s2.p.waitForExit(10000)
    let err = leggiSe(s2.dir / "errori")
    rec("AC-250", "una cartella senza percorso locale: messaggio chiaro, codice 2, niente aperto né ricordato",
      codice == 2 and "«smb://server/condivisa» non si può usare perché" in err and "pagina 1" notin leggiSe(s2.trace) and not fileExists(s2.dir / "xdg_config" / "bcdd-editor" / "cartella"),
      "codice " & $codice & " [" & err & "]")
    s2.finisci()
  block:
    # (e) il file di una riga di vale come insieme di una cartella; una cartella ricordata sparita non si riapre
    let a = copiaCartella(luce)
    var s = nuovaSessione()
    createDir s.dir / "xdg_config" / "bcdd-editor"
    writeFile(s.dir / "xdg_config" / "bcdd-editor" / "cartella", tmpBase / "sparita" & "\n" & a & "\n")
    s.avviaEditor(@[], root)
    rec("AC-250", "la finestra di scelta parte dalla prima cartella ricordata che esiste ancora", attendi(s.trace, "scelta cartella iniziale=" & a & "\n", 8), leggiSe(s.trace))
    s.finisci()
  block:
    # (f) il percorso scritto a mano con Ctrl+L, nella finestra GTK vera: la cartella si apre e si ricorda
    let a = copiaCartella(luce)
    var s = nuovaSessione()
    s.avviaEditor(@["--lang", "it"], root)
    let w = trovaFinestra(display, "Scegli una o più cartelle con i file CSC", 10)
    if w.len > 0:
      discard xdo(display, @["windowfocus", "--sync", w])
      discard xdo(display, @["key", "ctrl+l"])
      sleep(300)
      discard xdo(display, @["type", "--delay", "20", a])
      sleep(300)
      discard xdo(display, @["key", "Return"])
      sleep(500)
      if not attendi(s.trace, "pagina 1", 3): discard xdo(display, @["key", "Return"])
    rec("AC-250", "GTK: Ctrl+L, il percorso scritto, Invio: l'editor si apre su quella cartella e la ricorda",
      w.len > 0 and attendi(s.trace, "pagina 1", 15) and leggiSe(s.dir / "xdg_config" / "bcdd-editor" / "cartella") == a & "\n", "finestra " & w & " " & cut(leggiSe(s.trace)))
    s.finisci()
  # sorgenti: la finestra moderna di Windows e le opzioni di GTK
  let ed250 = root / "editor"
  let pw = readFile(ed250 / "edprocwin.nim")
  let gt = readFile(ed250 / "edgtkfin.nim")
  rec("AC-250", "Windows: IFileOpenDialog con FOS_PICKFOLDERS, FOS_FORCEFILESYSTEM e FOS_ALLOWMULTISELECT, risultati con GetResults; niente SHBrowseForFolderW",
    "fosPickFolders" in pw and "fosForceFileSystem" in pw and "fosAllowMultiSelect" in pw and "27)(d" in pw and "sigdnFileSysPath" in pw and "SHBrowseForFolderW" notin pw, "")
  rec("AC-250", "GTK: scelta multipla e local-only spento; il percorso locale con g_file_get_path, la cartella senza percorso è rifiutata",
    "gtk_file_chooser_set_select_multiple(d, 1)" in gt and "gtk_file_chooser_set_local_only(d, 0)" in gt and "g_file_get_path" in gt and "rifiutate.add" in gt, "")

block:
  # AC-417: il comando «Ricarica»
  if not xvfbOk: senzaXvfb("AC-417", "sessione con Xvfb")
  else:
    block:
      # (a) senza modifiche: ricarica SEMPRE, anche se la firma della cartella è uguale (il ritorno del fuoco l'ha già aggiornata), e ridisegna; nessuna scrittura
      let d = copiaCartella(root / "prove" / "f3" / "luce")
      let f = d / "LuceScale.csc"
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", "it", "--dir", d, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC", "~|!b-ricarica|~b-ricarica|@b-ricarica|?esito")])
      let pronto = attendi(s.trace, "attesa_fuoco", 40)
      rec("AC-417", "la finestra si apre e il comando aspetta il ritorno del fuoco", pronto, cut(leggiSe(s.dir / "errori")))
      if pronto:
        let w = trovaFinestra(display, "BCDD editor")
        let lanciPrima = nLanci(s)
        writeFile(f, leggiSe(f).replace("La luce delle scale", "La luce delle scalo"))   # stessa lunghezza
        let dopo = fotografia(d)
        focusAltrove(display, w)
        let fine = attendi(s.trace, "pagina 3", 20)
        sleep(300)
        raccogli(s)
        rec("AC-417", "il ritorno del fuoco ridisegna (file cambiato) e il clic su Ricarica ridisegna ancora, con la firma già uguale: tre disegni", fine and nDisegni(s) == 3 and "controllato" notin leggiSe(s.trace), $nDisegni(s) & " " & righe(s.trace).filterIt(not it.contains("lancio")).join(" / "))
        rec("AC-417", "il disegno di Ricarica ha il testo cambiato fuori", "La luce delle scalo" in paginaN(s, 3), cut(paginaN(s, 3)))
        rec("AC-417", "bcdd è stato rilanciato da Ricarica: tre giri di check su tutti i file (apertura, ritorno del fuoco, Ricarica)", lanciPrima > 0 and nLanci(s) >= 3 * lanciPrima and azioniLanci(s).allIt(it == "check"), $azioniLanci(s))
        rec("AC-417", "Ricarica non scrive niente", fotografia(d) == dopo, "cartella cambiata")
        let q = sondeDi(s)
        rec("AC-417", "il comando è acceso, con la dicitura «Ricarica» e il suggerimento in italiano", q.len >= 2 and "acceso" in q[0] and "titolo=Rilegge i file dal disco e rifà il controllo" in q[1], $q)
        rec("AC-417", "lo Stato dice «ricaricato dal disco»", q.len >= 3 and "ricaricato dal disco" in q[2], $q)
      s.finisci()
    block:
      # (b) con una modifica non salvata: compare la scelta; «annulla» tiene la modifica (nessun disegno, nessun lancio); «ricarica» la perde
      let d = copiaCartella(root / "prove" / "f3" / "luce")
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", "it", "--dir", d, "LuceScale"], root,
        @[("BCDD_EDITOR_PROVA_CLIC", "@b-nuova|=f-nome:Zeta|@b-ricarica|?avviso|@f-ricarica-no|!f-nome|?avviso|@b-ricarica|@f-ricarica-si|?f-nome|?avviso")])
      let fine = attendi(s.trace, "pagina 2", 40)
      sleep(400)
      raccogli(s)
      let q = sondeDi(s)
      rec("AC-417", "la sessione risponde a tutte le sonde e disegna due volte (apertura e ricarica)", fine and q.len >= 5 and nDisegni(s) == 2, $nDisegni(s) & " " & $q)
      if q.len >= 5:
        rec("AC-417", "con la modifica non salvata compare la scelta con le due uscite", "visibile" in q[0] and "C'è una modifica non salvata" in q[0] and "Ricarica e perdi la modifica" in q[0] and "Annulla e tieni la modifica" in q[0], cut(q[0]))
        rec("AC-417", "«Annulla» tiene la modifica: il campo ha ancora il valore e la scelta sparisce", "valore=Zeta" in q[1] and "nascosto" in q[2], $q)
        rec("AC-417", "«Ricarica e perdi la modifica» chiude il modulo: la modifica è persa", "assente" in q[3] and "nascosto" in q[4], $q)
      rec("AC-417", "niente è scritto: nessun save, nessun new, Zeta.csc non esiste", azioniLanci(s).allIt(it == "check") and not fileExists(d / "Zeta.csc"), $azioniLanci(s))
      s.finisci()
    # nessun timer né osservatore di file nel comando (e-8)
    let fin = readFile(root / "editor" / "edfinestra.nim")
    let i0 = fin.find("if az == \"ricarica\":")
    rec("AC-417", "il comando non introduce timer né osservatori: nessun g_timeout né monitor nella sua parte", i0 > 0 and "timeout" notin fin[i0 ..< i0 + 600] and "monitor" notin fin[i0 ..< i0 + 600].toLowerAscii, "")
    rec("AC-417", "nel ramo comune: l'azione sta in edfinestra.nim, che serve sia GTK sia WebView2 (il ponte passa da alMessaggio), la pagina è la stessa", i0 > 0 and "edfinestra" in readFile(root / "editor" / "bcddeditor.nim") and "alMessaggio" in fin, "")

block:
  # AC-418: i riferimenti interni nei testi. Fonte dei nomi: `check --json` (blocchi, dichiarazioni, garanzie), niente dal testo.
  let d = newWd0()
  writeFile(d / "TrasportoLicenza.csc", "CSC TrasportoLicenza VERSION 0.2\n  STATUS HYPOTHESIS\n  PURPOSE \"Il trasporto dei documenti\"\n" &
    "  TYPE DocumentoLicenza := VERBAL \"un documento di licenza\"\n  EVENT IN  consegna(documento: DocumentoLicenza)\n" &
    "  GUARANTEE tl2: VERBAL \"Ogni consegna completa riceve esattamente un esito\"\n                 VERIFY BY INSPECTION \"le consegne e gli esiti registrati\"\n" &
    "  ASSUME tl-a1: VERBAL \"Il telefono risponde\"\n                VERIFY BY JUDGEMENT \"l'operatore\"\nEND\n")
  writeFile(d / "Sessione.csc", "CSC Sessione VERSION 0.1\n  STATUS HYPOTHESIS\n  PURPOSE \"Per la consegna vale quanto promesso da tl2 di TrasportoLicenza, e il presupposto tl-a1 resta valido\"\n" &
    "  EVENT OUT apri_sessione()\n  GUARANTEE tl2: VERBAL \"La sessione non si chiude senza tl-a1 e tl2bis, ne' per un tipo DocumentoLicenza\"\n" &
    "                 VERIFY BY INSPECTION \"il registro della sessione, con Sessione e senza\"\nEND\n")
  writeFile(d / "Impianto.csc", "ENTITY Impianto VERSION 0.1\n  PURPOSE \"L'impianto\"\n  OFFERS Sessione\n  USES   TrasportoLicenza\nEND\n")
  var caricati: seq[(string, JsonNode)]
  for f in ["Sessione.csc", "TrasportoLicenza.csc"]: caricati.add (f, jsonDi(@["--dir", ".", f], d))
  let nomi = buildBanco("w20", caricati)["nomi"]
  proc trova(nome, blocco: string): JsonNode =
    for o in nomi:
      if o["nome"].getStr == nome and o["blocco"].getStr == blocco: return o
  let t2 = trova("tl2", "TrasportoLicenza")
  rec("AC-418", "il modello ha i nomi dichiarati con tipo, file, riga e testo: promessa tl2 col suo VERBAL e il suo VERIFY",
    t2 != nil and t2["genere"].getStr == "GUARANTEE" and t2["file"].getStr == "TrasportoLicenza.csc" and t2["riga"].getInt == 6 and
    "VERBAL \"Ogni consegna" in t2["testo"].getStr and "\nVERIFY BY INSPECTION" in t2["testo"].getStr, $t2)
  rec("AC-418", "il presupposto con il trattino (tl-a1), il tipo, l'evento, il connettore sono nomi dichiarati",
    trova("tl-a1", "TrasportoLicenza") != nil and trova("tl-a1", "TrasportoLicenza")["genere"].getStr == "ASSUME" and
    trova("DocumentoLicenza", "TrasportoLicenza")["genere"].getStr == "TYPE" and trova("consegna", "TrasportoLicenza")["genere"].getStr == "EVENT" and
    trova("Sessione", "Sessione")["genere"].getStr == "CSC", "")
  rec("AC-418", "lo stesso nome in due connettori dà due voci (tl2 in Sessione e in TrasportoLicenza); una parola non dichiarata non c'è",
    trova("tl2", "Sessione") != nil and trova("tl2bis", "Sessione") == nil and nomi.getElems.allIt(it["nome"].getStr != "senza"), "")
  rec("AC-418", "lo stesso input dà lo stesso modello dei nomi, byte per byte", $nomi == $buildBanco("w20", caricati)["nomi"], "")
  block:
    if not xvfbOk: senzaXvfb("AC-418", "sessione con Xvfb")
    else:
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", "it", "--dir", d, "Impianto"], root,
        @[("BCDD_EDITOR_PROVA_CLIC", "#c-Sessione|(tl2|(tl-a1|(tl2bis|(DocumentoLicenza|(Sessione|(senza|)tl2|)tl-a1|?scheda-nome")])
      let pronto = attendi(s.trace, "pagina 1", 40)
      sleep(800)
      raccogli(s)
      let q = sondeDi(s)
      rec("AC-418", "la sessione risponde a tutte le sonde", pronto and q.len >= 9, $q.len & " " & cut(leggiSe(s.trace)))
      if q.len >= 9:
        rec("AC-418", "al passaggio su tl2 la finestrella c'è, dentro la finestra; prima la promessa della stessa CSC (Sessione), poi quella di TrasportoLicenza, ognuna col VERBAL e il VERIFY",
          "(tl2 visibile dentro=true" in q[0] and q[0].find("Promessa tl2, in Sessione") > 0 and q[0].find("Promessa tl2, in Sessione") < q[0].find("Promessa tl2, in TrasportoLicenza") and
          "ne' per un tipo" in q[0] and "VERIFY BY INSPECTION" in q[0] and "Ogni consegna completa" in q[0] and "\u00b6" in q[0], cut(q[0], 600))
        rec("AC-418", "tl-a1 (nome con trattino) è riconosciuto intero e dice presupposto, connettore e file",
          "visibile" in q[1] and "Presupposto tl-a1, in TrasportoLicenza (TrasportoLicenza.csc)" in q[1] and "Il telefono risponde" in q[1], cut(q[1]))
        rec("AC-418", "tl2bis non è un nome: nessun riferimento (la parola intera, non il prefisso tl2)", "assente" in q[2], q[2])
        rec("AC-418", "il tipo e il nome della CSC hanno la finestrella; «senza» (parola comune) no",
          "Tipo DocumentoLicenza" in q[3] and "Connettore Sessione, in Sessione" in q[4] and "assente" in q[5], cut(q[3] & " / " & q[4] & " / " & q[5]))
        rec("AC-418", "il clic su tl2 resta nella scheda di Sessione e evidenzia la sua promessa (riga 5, la più vicina)", "riga=r-5" in q[6] and "scheda=Sessione" in q[6], q[6])
        rec("AC-418", "il clic su tl-a1 porta alla scheda di TrasportoLicenza, alla riga della dichiarazione (8, la scheda la evidenzia)",
          "riga=r-8" in q[7] and "scheda=TrasportoLicenza" in q[7] and "TrasportoLicenza" in q[8], q[7] & " / " & q[8])
      s.finisci()
  let js = readFile(root / "editor" / "pagina" / "pagina.js")
  let i1 = js.find("// ---- i riferimenti interni:")
  let i2 = js.find("function creaRiga(")
  let parte = if i1 > 0 and i2 > i1: js[i1 ..< i2] else: ""
  rec("AC-418", "il codice dei riferimenti non usa innerHTML, né timer, né rete, né il menu del tasto destro", parte.len > 1000 and "innerHTML" notin parte and "setTimeout" notin parte and
    "setInterval" notin parte and "fetch" notin parte and "contextmenu" notin parte, "")
  let tj = readFile(root / "editor" / "pagina" / "testi.js")
  rec("AC-418", "i testi nuovi ci sono nelle due lingue", tj.count("\"rif_testa\"") == 2 and tj.count("\"rif_altre\"") == 2 and tj.count("\"rif_altra\"") == 2 and tj.count("\"rif_tipo_GUARANTEE\"") == 2, "")

  # ==== AC-403..AC-416, AC-419..AC-422 (e W-22): riferimenti a documenti esterni, decisioni, primo D-nnn libero ====
  # Il modello (edrif) si prova senza finestra; la finestra, il clic e il ponte sotto Xvfb. Mai i documenti vivi: copia congelata in editor/prove/w21/Progetto.
  block w21:
    proc scrivi(f, testo: string) =
      createDir(f.parentDir)
      writeFile(f, testo)
    proc cscCon(intest, corpo: string): string =
      intest & "CSC Prova VERSION 0.1\n  STATUS HYPOTHESIS\n  PURPOSE \"" & corpo & "\"\nEND\n"
    proc extFiles(dirCsc: string, files: seq[string], principale = ""): JsonNode =
      var fin: seq[FileIn]
      for f in files: fin.add (f, dirCsc, jsonDi(@["--dir", ".", f], dirCsc))
      analisiRiferimenti(fin, paroleRiservate, principale = (if principale.len > 0: principale else: radiceW(dirCsc)))[0]
    proc extDi(dirCsc, file: string, principale = ""): JsonNode = extFiles(dirCsc, @[file], principale)[file]
    proc voce(x: JsonNode, k: string): JsonNode = (if k in x["voci"]: x["voci"][k] else: newJNull())
    proc cod(x: JsonNode, k: string): string = (let v = voce(x, k); if v.kind == JObject and not v["ok"].getBool: v["cod"].getStr else: "")
    proc nRighe(v: JsonNode): int = (if v.kind == JObject and v.hasKey("testo"): v["testo"].getStr.splitLines.len else: -1)
    proc nelle(x: JsonNode, riga: int): int = (if $riga in x["linee"]: x["linee"][$riga].len else: 0)

    # -- il documento con una riga per ogni forma (AC-404, 405, 419, 420, 421, 422)
    let docMd = [
      "# Documento", "", "## <a id=\"sez\"></a>5.2 Sezione", "testo sezione", "### Sotto", "testo sotto", "## Altra sezione", "testo altra", "",
      "| Col | Val |", "|---|---|", "| a | 1 |", "| <a id=\"rigab\"></a>b | 2 |", "| c | 3 |", "",
      "Paragrafo <a id=\"par\"></a>con ancora", "seconda riga", "",
      "**B1id** paragrafo dopo riga vuota", "- **B2a** elemento con trattino", "  continua b2a", "* **B2b** con asterisco", "3. **B2c** numerato",
      "    - **B2d** annidato di quattro spazi", "", "| **B3id** | seconda |", "", "## **B4id** titolo con id", "sotto b4", "",
      "testo **Y** a metà riga", "**Y2** è la seconda riga di un paragrafo", "", "| a | **Y3** |", "", "```", "**Y4** dentro il codice", "```", "",
      "`**Y5**` in codice in linea", "", "**caso Y6** con spazi", "", "***Y7*** triplo", "", "- **Q-1** domanda", "- **Q-1** risposta", "",
      "<a id=\"Z\"></a>paragrafo con l'ancora Z", "", "**Z** blocco con lo stesso id", "", "**W** maiuscolo", "", "**w** minuscolo", "",
      "<a id=\"Dup\"></a>uno", "", "<a id=\"dup\"></a>due", "", "<a id=\"vuota\"></a>", "", "## Fine"]
    proc riga1(marc: string): int = docMd.find(docMd.filterIt(marc in it)[0]) + 1
    let dA = newWd0()
    scrivi(dA / "docs" / "doc.md", docMd.join("\n") & "\n")
    scrivi(dA / "docs" / "doc2.md", "- **Q-1** domanda\n- <a id=\"Q-1\"></a>**Q-1** risposta\n")
    scrivi(dA / "docs" / "html.md", "<a id=\"html\"></a>testo <b>x</b> e <script>alert(1)</script> fine\n")
    var lungo: seq[string]
    for i in 1 .. 60: lungo.add "riga " & $i
    lungo[0] = "<a id=\"lungo\"></a>riga 1"
    scrivi(dA / "docs" / "lungo.md", lungo.join("\n") & "\n")
    var defs = ""
    for (e, d) in [("Sez", "sez"), ("RigaB", "rigab"), ("Par", "par"), ("B1", "B1id"), ("B2a", "B2a"), ("B2b", "B2b"), ("B2c", "B2c"), ("B2d", "B2d"), ("B3", "B3id"),
        ("B4", "B4id"), ("YY", "Y"), ("Y2", "Y2"), ("Y3", "Y3"), ("Y4", "Y4"), ("Y5", "Y5"), ("Y6", "Y6"), ("Y7", "Y7"), ("QQ", "Q-1"), ("ZZ", "Z"), ("WW", "W"), ("Ww", "w"),
        ("Dup", "Dup"), ("Vuota", "vuota"), ("NoId", "nonce")]:
      defs.add "-- [" & e & "]: ../docs/doc.md#" & d & "\n"
    defs.add "-- [Q2]: ../docs/doc2.md#Q-1\n-- [Html]: ../docs/html.md#html\n-- [Lungo]: ../docs/lungo.md#lungo\n-- [File]: ../docs/doc.md\n"
    var usi: seq[string]
    for e in ["Sez", "RigaB", "Par", "B1", "B2a", "B2b", "B2c", "B2d", "B3", "B4", "YY", "Y2", "Y3", "Y4", "Y5", "Y6", "Y7", "QQ", "ZZ", "WW", "Ww", "Dup", "Vuota", "NoId", "Q2", "Html", "Lungo", "File"]:
      usi.add "[" & e & "]"
    scrivi(dA / "csc" / "Prova.csc", cscCon(defs, usi.join(" ")))
    let xa = extDi(dA / "csc", "Prova.csc")
    rec("AC-404", "ancora su un titolo `##` con un `###` dentro: dal titolo alla riga prima del `##` successivo (T1)",
      nRighe(voce(xa, "e:Sez")) == 4 and voce(xa, "e:Sez")["testo"].getStr.contains("testo sotto") and not voce(xa, "e:Sez")["testo"].getStr.contains("testo altra") and
      voce(xa, "e:Sez")["riga"].getInt == riga1("5.2 Sezione"), $voce(xa, "e:Sez"))
    rec("AC-405", "ancora su una riga di tabella: l'intestazione e quella riga, senza `|---|` (T2)",
      voce(xa, "e:RigaB")["testo"].getStr == "| Col | Val |\n| b | 2 |", $voce(xa, "e:RigaB"))
    rec("AC-419", "B1: il paragrafo dopo la riga vuota è un blocco `**ID**`; il blocco è il paragrafo con l'elenco attaccato (T4)",
      voce(xa, "e:B1")["riga"].getInt == riga1("**B1id**") and nRighe(voce(xa, "e:B1")) == 6 and "B2d" in voce(xa, "e:B1")["testo"].getStr, $voce(xa, "e:B1"))
    rec("AC-419", "B2: elemento di elenco con `- `, `* `, `3. ` e rientro di 4 spazi; l'elemento con la sua continuazione e i figli (T3)",
      voce(xa, "e:B2a")["riga"].getInt == riga1("**B2a**") and nRighe(voce(xa, "e:B2a")) == 2 and nRighe(voce(xa, "e:B2b")) == 1 and
      nRighe(voce(xa, "e:B2c")) == 2 and nRighe(voce(xa, "e:B2d")) == 1 and voce(xa, "e:B2d")["riga"].getInt == riga1("**B2d**"),
      $voce(xa, "e:B2a") & $voce(xa, "e:B2b") & $voce(xa, "e:B2c") & $voce(xa, "e:B2d"))
    rec("AC-419", "B3: prima cella di una tabella (la tabella intera, T2); B4: titolo `## **X** …` (T1 fino alla riga prima di `## Fine`)",
      voce(xa, "e:B3")["riga"].getInt == riga1("**B3id**") and nRighe(voce(xa, "e:B3")) == 1 and voce(xa, "e:B4")["riga"].getInt == riga1("## **B4id**") and
      voce(xa, "e:B4")["testo"].getStr.startsWith("## **B4id**") and not voce(xa, "e:B4")["testo"].getStr.contains("Fine"), $voce(xa, "e:B3") & $voce(xa, "e:B4"))
    var tutteRF2 = true
    for e in ["YY", "Y2", "Y3", "Y4", "Y5", "Y6", "Y7"]: tutteRF2 = tutteRF2 and cod(xa, "e:" & e) == "RF-2"
    rec("AC-420", "le non-forme di B5 (a metà riga, seconda riga di paragrafo, seconda cella, codice delimitato, codice in linea, grassetto con spazi, triplo): RF-2",
      tutteRF2, $(["YY", "Y2", "Y3", "Y4", "Y5", "Y6", "Y7"].mapIt(cod(xa, "e:" & it))))
    rec("AC-420", "il motivo di RF-2 dice «né un blocco che comincia con **Y**»", voce(xa, "e:YY")["cod"].getStr == "RF-2" and voce(xa, "e:YY")["a"].getStr == "Y", $voce(xa, "e:YY"))
    rec("AC-421", "due elementi `- **Q-1** …` nello stesso file: RF-10 con le due righe", cod(xa, "e:QQ") == "RF-10" and voce(xa, "e:QQ")["b"].getStr == $riga1("**Q-1** domanda") & ", " & $(riga1("**Q-1** domanda") + 1), $voce(xa, "e:QQ"))
    rec("AC-421", "con `<a id=\"Q-1\"></a>` sul secondo l'ancora vince (X1): risolto sulla riga della risposta",
      voce(xa, "e:Q2")["ok"].getBool and voce(xa, "e:Q2")["riga"].getInt == 2 and "risposta" in voce(xa, "e:Q2")["testo"].getStr, $voce(xa, "e:Q2"))
    rec("AC-422", "`<a id=\"Z\"></a>` su un paragrafo e un blocco `**Z**` altrove: vale l'ancora (X1)",
      voce(xa, "e:ZZ")["riga"].getInt == riga1("<a id=\"Z\"></a>") and "l'ancora Z" in voce(xa, "e:ZZ")["testo"].getStr, $voce(xa, "e:ZZ"))
    rec("AC-422", "`**W**` e `**w**`: ognuno sul proprio blocco, nessun RF-10 (confronto esatto)",
      voce(xa, "e:WW")["riga"].getInt == riga1("**W** maiuscolo") and voce(xa, "e:Ww")["riga"].getInt == riga1("**w** minuscolo"), $voce(xa, "e:WW") & $voce(xa, "e:Ww"))
    rec("AC-406", "RF-5 per due ancore che differiscono solo per le maiuscole (con le due righe); RF-9 per l'ancora con il blocco vuoto; RF-2 per un id che non c'è",
      cod(xa, "e:Dup") == "RF-5" and voce(xa, "e:Dup")["b"].getStr == $riga1("id=\"Dup\"") & ", " & $riga1("id=\"dup\"") and cod(xa, "e:Vuota") == "RF-9" and cod(xa, "e:NoId") == "RF-2", $voce(xa, "e:Dup") & $voce(xa, "e:Vuota"))
    rec("AC-406", "destinazione `percorso.md` senza `#`: l'intestazione e il primo titolo del file (D5 b)", voce(xa, "e:File")["ok"].getBool and voce(xa, "e:File")["testo"].getStr == "# Documento" and voce(xa, "e:File")["riga"].getInt == 1, $voce(xa, "e:File"))
    let marcaAnc = voce(xa, "e:Html")
    rec("AC-410", "il blocco con `<b>x</b>` e `<script>` è testo nel modello (resa e pagina verificate sotto)", marcaAnc["ok"].getBool and "<b>x</b>" in marcaAnc["testo"].getStr and "<script>alert(1)</script>" in marcaAnc["testo"].getStr, $marcaAnc)
    let vl = voce(xa, "e:Lungo")
    rec("AC-411", "un blocco di 60 righe: 40 righe e «continua in FILE, riga N» con N = 41 (T5)", nRighe(vl) == 40 and vl["oltre"].getInt == 41 and vl["nomefile"].getStr == "lungo.md", $nRighe(vl) & " " & $vl["oltre"])
    # T5 sui caratteri: righe lunghe, meno di 40 righe ma più di 4000 caratteri
    scrivi(dA / "docs" / "larga.md", "<a id=\"larga\"></a>" & "x".repeat(1500) & "\n" & "y".repeat(1500) & "\n" & "z".repeat(1500) & "\n")
    scrivi(dA / "csc" / "Larga.csc", cscCon("-- [Larga]: ../docs/larga.md#larga\n", "[Larga]"))
    let vg = voce(extDi(dA / "csc", "Larga.csc"), "e:Larga")
    rec("AC-411", "oltre 4000 caratteri il testo si ferma all'ultima riga intera (2 righe) e dice da dove continua", vg["testo"].getStr.len == 3001 and vg["oltre"].getInt == 3, $vg["testo"].getStr.len & " " & $vg["oltre"])

    # -- i codici RF-1 … RF-9 e le forme non valide (AC-406), il testo che non è un riferimento (AC-407), definizioni (AC-408, AC-409)
    scrivi(dA / "docs" / "grande.md", "<a id=\"g\"></a>x\n" & "a".repeat(4 * 1024 * 1024))
    scrivi(dA / "docs" / "nonutf.md", "<a id=\"u\"></a>\xff\xfe non utf8\n")
    var d6 = ""
    for (e, d) in [("Manca", "../docs/manca.md#x"), ("Dop", "../docs/doc.md#sez"), ("Dop", "../docs/doc.md#par"), ("Abs", "/etc/x.md#a"), ("Bar", "..\\docs\\doc.md#a"),
        ("NonMd", "../docs/doc.txt#a"), ("Sch", "ftp:x.md#a"), ("Idx", "../docs/doc.md#a b"), ("Maiu", "../Docs/doc.md#sez"), ("Gr", "../docs/grande.md#g"), ("Ut", "../docs/nonutf.md#u")]:
      d6.add "-- [" & e & "]: " & d & "\n"
    scrivi(dA / "csc" / "Rotti.csc", cscCon(d6, "[Manca] [Indef] [Dop] [Abs] [Bar] [NonMd] [Sch] [Idx] [Maiu] [Gr] [Ut] e D-77"))
    let xr = extDi(dA / "csc", "Rotti.csc")
    rec("AC-406", "RF-1: il file non esiste", cod(xr, "e:Manca") == "RF-1" and voce(xr, "e:Manca")["a"].getStr == "../docs/manca.md", $voce(xr, "e:Manca"))
    rec("AC-406", "RF-3: etichetta senza definizione; RF-4: due definizioni diverse, con le due righe",
      cod(xr, "e:Indef") == "RF-3" and cod(xr, "e:Dop") == "RF-4" and voce(xr, "e:Dop")["a"].getStr == "2" and voce(xr, "e:Dop")["b"].getStr == "3", $voce(xr, "e:Indef") & $voce(xr, "e:Dop"))
    rec("AC-406", "RF-6: percorso assoluto, `\\`, non `.md`, schema, id non valido, maiuscole diverse dal disco, file oltre 4 MB, file non UTF-8",
      [cod(xr, "e:Abs"), cod(xr, "e:Bar"), cod(xr, "e:NonMd"), cod(xr, "e:Sch"), cod(xr, "e:Idx"), cod(xr, "e:Maiu"), cod(xr, "e:Gr"), cod(xr, "e:Ut")].allIt(it == "RF-6") and
      @[voce(xr, "e:Abs")["a"].getStr, voce(xr, "e:Bar")["a"].getStr, voce(xr, "e:NonMd")["a"].getStr, voce(xr, "e:Sch")["a"].getStr, voce(xr, "e:Idx")["a"].getStr, voce(xr, "e:Maiu")["a"].getStr,
        voce(xr, "e:Gr")["a"].getStr, voce(xr, "e:Ut")["a"].getStr] == @["assoluto", "barra", "non_md", "schema", "id", "maiuscole", "grande", "utf8"] and voce(xr, "e:Maiu")["b"].getStr == "docs", $xr["voci"])
    rec("AC-406", "RF-8: nessun registro delle decisioni (un solo avviso per file nel contatore); i link rotti contati e in ordine di riga",
      cod(xr, "d:77") == "RF-8" and xr["rotti"].len == 11 + 1 and xr["rotti"].getElems.mapIt(it.getInt) == xr["rotti"].getElems.mapIt(it.getInt).sorted, $xr["rotti"])
    let dReg = newWd0()
    scrivi(dReg / "WORK_REGISTER.md", "| ID | tipo |\n|---|---|\n| D-5 | decisione | cinque |\n| D-419 | decisione | quattrocento |\n| D-419 | decisione | ripetuta |\n")
    scrivi(dReg / "csc" / "Prova.csc", cscCon("", "come D-5 e D-9999 e D-419"))
    let xd = extDi(dReg / "csc", "Prova.csc")
    rec("AC-406", "RF-7: la decisione non è nel registro, con il percorso del registro; le altre sono risolte; D-419 compare due volte (avviso, non errore)",
      cod(xd, "d:9999") == "RF-7" and voce(xd, "d:9999")["a"].getStr == "../WORK_REGISTER.md" and voce(xd, "d:5")["ok"].getBool and voce(xd, "d:419")["volte"].getInt == 2 and
      voce(xd, "d:419")["testo"].getStr.contains("quattrocento"), $xd["voci"])
    var tuttiTesti = true
    block:
      let tj = readFile(root / "editor" / "pagina" / "testi.js")
      for k in ["rf1", "rf2", "rf3", "rf4", "rf5", "rf6", "rf7", "rf8", "rf9", "rf10", "rf6_assoluto", "rf6_barra", "rf6_non_md", "rf6_schema", "rf6_id", "rf6_percorso", "rf6_maiuscole", "rf6_grande", "rf6_utf8",
          "rife_testa", "rife_continua", "rife_apri_file", "rife_apri_browser", "rotti_n", "ap_libero", "ap_gia_nel_registro"]:
        if tj.count("\"" & k & "\":") != 2: tuttiTesti = false
    rec("AC-406", "RF-1 … RF-10 e i testi della finestrella: ogni chiave nelle due lingue", tuttiTesti, "")
    scrivi(dA / "csc" / "Testo.csc", cscCon("-- [C8-OP-4]: ../docs/doc.md#sez\n", "[A] e [0 .. 100] e [DA VERIFICARE: x] e [ C5 I11 ] e [[x]] e `[C8-OP-4]` e `[Sez]` e [x]"))
    let xt = extDi(dA / "csc", "Testo.csc")
    rec("AC-407", "`[A]`, `[0 .. 100]`, `[DA VERIFICARE: x]`, `[ C5 I11 ]`, `[[x]]` e le quadre fra apici non sono riferimenti né errori; `[x]` (un carattere) neppure",
      xt["linee"].len == 0 and xt["voci"].len == 0 and xt["rotti"].len == 0, $xt["linee"])
    scrivi(dA / "csc" / "Coda.csc", "CSC Coda VERSION 0.1\n  STATUS HYPOTHESIS\n  PURPOSE \"usa [Yy] qui\"\n  EVENT IN y() -- [Yy]: ../docs/doc.md#sez\nEND\n")
    let xc = extDi(dA / "csc", "Coda.csc")
    rec("AC-408", "una definizione in coda a una dichiarazione non vale (D1): `[Yy]` è RF-3", cod(xc, "e:Yy") == "RF-3", $xc["voci"])
    scrivi(dA / "csc" / "Uno.csc", cscCon("-- [Solo]: ../docs/doc.md#sez\n", "[Solo]"))
    scrivi(dA / "csc" / "Due.csc", "CSC Due VERSION 0.1\n  STATUS HYPOTHESIS\n  PURPOSE \"usa [Solo]\"\nEND\n")
    let xm = extFiles(dA / "csc", @["Uno.csc", "Due.csc"])
    scrivi(dA / "csc" / "Inl.csc", cscCon("", "vedi [testo](../docs/doc.md#sez) e [altro](nonesiste.md) e [vuoto](a b.md) e [nulla]()"))
    let xi = extDi(dA / "csc", "Inl.csc")
    rec("AC-407", "riferimento in linea `[testo](destinazione)` (§4.4): risolto sulla destinazione; rotto se non si risolve; senza chiusura, con spazi o vuoto non è un riferimento",
      voce(xi, "i:testo=../docs/doc.md#sez")["ok"].getBool and voce(xi, "i:testo=../docs/doc.md#sez")["riga"].getInt == 3 and cod(xi, "i:altro=nonesiste.md") == "RF-1" and xi["voci"].len == 2, $xi["voci"])
    rec("AC-409", "definizione solo nel primo file, uso nel secondo: RF-3 nel secondo, risolto nel primo (D3)", voce(xm["Uno.csc"], "e:Solo")["ok"].getBool and cod(xm["Due.csc"], "e:Solo") == "RF-3", "")

    # -- decisioni e registro (AC-412, AC-413), D-nnn libero (AC-415)
    let dS = newWd0()
    let radice = dS / "ProgettoBase"
    scrivi(radice / "WORK_REGISTER.md", "| ID | tipo |\n|---|---|\n| D-378 | decisione | ratificata |\n| D-413 | decisione | ratifica TrasportoLicenza |\n")
    scrivi(radice / "sub" / "WORK_REGISTER.md", "# registro locale senza decisioni\n")
    scrivi(radice / "sub" / "csc" / "D.csc", "-- Con D-413 e ProgettoBase D-378 e ServizioAlfa D-02 e RATIFIED BY D-378 (nel commento)\nCSC D VERSION 0.1\n  STATUS HYPOTHESIS\n  PURPOSE \"vedi ProgettoBase D-378, D-413 e TerzoBeta D-5\"\nEND\n")
    let xs = extDi(radice / "sub" / "csc", "D.csc")
    rec("AC-412", "il registro intermedio senza decisioni si salta (G2): D-413 e D-378 sono risolti sul registro della radice, indicato con il percorso relativo",
      voce(xs, "d:413")["ok"].getBool and voce(xs, "d:378")["ok"].getBool and voce(xs, "d:413")["reg"].getStr == "../../WORK_REGISTER.md" and xs["reg"].getStr == "../../WORK_REGISTER.md", $xs["voci"])
    rec("AC-412", "`Con D-413` (una sola maiuscola) è un riferimento; `ProgettoBase D-378` (nome del registro) lo è; `ServizioAlfa D-02` e `TerzoBeta D-5` (altro registro) sono testo, senza errore",
      nelle(xs, 1) >= 3 and "d:2" notin xs["voci"] and "d:5" notin xs["voci"] and xs["rotti"].len == 0, $xs["linee"])
    var n378 = 0
    for x in xs["linee"]["1"]:
      if x[2].getStr == "d:378": inc n378
    rec("AC-412", "`RATIFIED BY D-378` in un commento: la parola BY non è un qualificatore (K2, scelta sulle parole del linguaggio)", n378 == 2, $xs["linee"]["1"])
    let fz = root / "editor" / "prove" / "w21" / "Progetto" / "subprojects" / "GruppoLicenze" / "csc"
    let progettoW21 = root / "editor" / "prove" / "w21" / "Progetto"          # la principale della copia congelata è la cartella del progetto, sopra il gruppo
    let xf = extDi(fz, "TrasportoLicenza.csc", progettoW21)
    rec("AC-403", "copia congelata di TrasportoLicenza.csc e dei due contract non modificati: i sei riferimenti mostrano i blocchi di §8 (11, 1, 10, 6, ·, 7 righe; RC-LI-8 è 10 righe ma 4208 caratteri: T5 ne mostra 9)",
      [nRighe(voce(xf, "e:C8-OP-4")), nRighe(voce(xf, "e:C8-RC-3")), nRighe(voce(xf, "e:RC-LI-6")), nRighe(voce(xf, "e:RC-LI-7")), nRighe(voce(xf, "e:RC-LI-9"))] == @[11, 1, 10, 6, 7] and
      nRighe(voce(xf, "e:RC-LI-8")) == 9 and voce(xf, "e:RC-LI-8")["oltre"].getInt == 36, $xf["voci"].getFields.keys.toSeq)
    rec("AC-403", "`[RC-LI-9]` mostra le righe 40-46 (riga di partenza 40, punti 1-6) e `[C8-OP-4]` parte dalla riga 11", voce(xf, "e:RC-LI-9")["riga"].getInt == 40 and voce(xf, "e:RC-LI-9")["testo"].getStr.contains("6. esito della libreria") and
      voce(xf, "e:C8-OP-4")["riga"].getInt == 11 and voce(xf, "e:RC-LI-9")["dest"].getStr.endsWith("PROTOCOL_CONTRACT_1.2.md#RC-LI-9"), $voce(xf, "e:RC-LI-9"))
    rec("AC-412", "`STATUS RATIFIED BY D-413` nella copia congelata mostra la riga D-413 del registro del progetto, saltando quello del gruppo",
      voce(xf, "d:413")["ok"].getBool and "TrasportoLicenza 0.2" in voce(xf, "d:413")["testo"].getStr and xf["reg"].getStr == "../../../WORK_REGISTER.md", $voce(xf, "d:413"))
    let dG = newWd0()
    scrivi(dG / "csc" / "G.csc", "-- [Registro delle decisioni]: altro/REG.md\nCSC G VERSION 0.1\n  STATUS HYPOTHESIS\n  PURPOSE \"vedi D-7\"\nEND\n")
    scrivi(dG / "csc" / "altro" / "REG.md", "| D-7 | decisione | nel registro scelto |\n")
    scrivi(dG / "WORK_REGISTER.md", "| D-7 | decisione | nel registro sbagliato |\n")
    let xg = extDi(dG / "csc", "G.csc")
    rec("AC-413", "`[Registro delle decisioni]: altro/REG.md` fissa il registro (G1): D-7 si risolve lì e non nel WORK_REGISTER.md salendo",
      voce(xg, "d:7")["ok"].getBool and "scelto" in voce(xg, "d:7")["testo"].getStr and xg["reg"].getStr == "altro/REG.md", $xg["voci"])
    scrivi(dA / "csc" / "Url.csc", cscCon("-- [Sito]: https://example.org/x\n", "vedi [Sito]"))
    let xu = extDi(dA / "csc", "Url.csc")
    rec("AC-414", "una destinazione `https://example.org/x`: la voce è un URL, non letta, apribile dal solo clic; nessun codice di rete in edrif",
      voce(xu, "e:Sito")["t"].getStr == "url" and apribili.getOrDefault("Url.csc\0e:Sito") == "https://example.org/x" and
      not readFile(root / "editor" / "edrif.nim").contains("httpclient") and not readFile(root / "editor" / "edrif.nim").contains("nativesockets") and
      not readFile(root / "editor" / "edrif.nim").contains("std/net"), $xu["voci"])
    # P2 (AC-415): il primo libero è 1 + il massimo fra le righe del registro e i RATIFIED BY dei file che usano quel registro
    let dP = newWd0()
    scrivi(dP / "WORK_REGISTER.md", "| D-419 | decisione | ultima |\n| D-3 | decisione | tre |\n")
    scrivi(dP / "csc" / "A.csc", cscCon("", "uno"))
    scrivi(dP / "csc" / "B.csc", "CSC B VERSION 0.1\n  STATUS RATIFIED BY D-425\n  PURPOSE \"due\"\nEND\n")
    let xp = extFiles(dP / "csc", @["A.csc", "B.csc"])
    rec("AC-415", "registro con massimo D-419 e una CSC con `RATIFIED BY D-425`: primo libero D-426, per tutti i file di quel registro", xp["A.csc"]["libero"].getInt == 426 and xp["B.csc"]["libero"].getInt == 426, $xp["A.csc"]["libero"])
    let dQ = newWd0()
    scrivi(dQ / "csc" / "A.csc", cscCon("", "senza registro né numeri"))
    rec("AC-415", "senza alcun numero: D-1", extDi(dQ / "csc", "A.csc")["libero"].getInt == 1, "")
    # E4 (AC-416): un file `.md` si legge una volta per caricamento; Ricarica (azzeraRif) lo rilegge
    let dE = newWd0()
    scrivi(dE / "docs" / "m.md", "<a id=\"m\"></a>testo vecchio\n")
    scrivi(dE / "csc" / "E.csc", cscCon("-- [Mm]: ../docs/m.md#m\n", "[Mm]"))
    azzeraRif()
    let e1 = voce(extDi(dE / "csc", "E.csc"), "e:Mm")["testo"].getStr
    scrivi(dE / "docs" / "m.md", "<a id=\"m\"></a>testo nuovo\n")
    let e2 = voce(extDi(dE / "csc", "E.csc"), "e:Mm")["testo"].getStr
    azzeraRif()
    let e3 = voce(extDi(dE / "csc", "E.csc"), "e:Mm")["testo"].getStr
    rec("AC-416", "dopo la modifica del `.md`, senza Ricarica il testo è quello vecchio; dopo Ricarica (azzeraRif) è quello nuovo", e1 == "testo vecchio" and e2 == "testo vecchio" and e3 == "testo nuovo", e1 & "/" & e2 & "/" & e3)
    let fin = readFile(root / "editor" / "edfinestra.nim")
    let iR = fin.find("if az == \"ricarica\":")
    rec("AC-416", "il comando Ricarica azzera la memoria dei `.md` e del registro; lo stesso fa il cambio di cartelle; nessun timer né osservatore", iR > 0 and "azzeraRif()" in fin[iR ..< iR + 400] and
      "azzeraRif()" in fin[fin.find("proc gestisciCartelle") ..< fin.find("proc gestisciCartelle") + 900] and not readFile(root / "editor" / "edrif.nim").contains("timeout") and
      not readFile(root / "editor" / "edrif.nim").contains("monitor"), "")
    # E6: il controllo dei link non blocca niente: i contatori non entrano in nessuna condizione di blocco della pagina
    let js6 = readFile(root / "editor" / "pagina" / "pagina.js")
    var rottiBlocca = false
    for r in js6.splitLines:
      if ("fx.rotti" in r or ".rotti" in r) and "disabled" in r: rottiBlocca = true
    rec("AC-406", "i link rotti non bloccano salvataggio, Completa, Approva né bcdd: `rotti` serve solo al contatore e nessun `disabled` ne dipende (E6)",
      js6.count("rotti") >= 3 and not rottiBlocca, "")
    let jsr = readFile(root / "editor" / "pagina" / "pagina.js")
    let r1 = jsr.find("// ---- i riferimenti a documenti esterni:")
    let r2 = jsr.find("function creaRiga(")
    let parteR = if r1 > 0 and r2 > r1: jsr[r1 ..< r2] else: ""
    rec("AC-410", "il codice dei riferimenti esterni non usa innerHTML, né timer, né rete, né il menu del tasto destro; il testo mostrato entra con textContent o nodi di testo",
      parteR.len > 1500 and "innerHTML" notin parteR and "setTimeout" notin parteR and "setInterval" notin parteR and "fetch" notin parteR and "contextmenu" notin parteR and "XMLHttpRequest" notin parteR, $parteR.len)

    # -- la finestra: il passaggio del mouse, il clic con la finestrella fissa, il pulsante, il contatore e il modulo Approva (sotto Xvfb)
    scrivi(dA / "csc" / "Fin.csc", "-- [Sez]: ../docs/doc.md#sez\n-- [Html]: ../docs/html.md#html\n-- [Sito]: https://example.org/x\n-- [NoId]: ../docs/doc.md#nonce\n" &
      "CSC Fin VERSION 0.1\n  STATUS HYPOTHESIS\n  PURPOSE \"Vedi [Sez] e [Html] e [Sito] e [NoId] e [Manca]\"\nEND\n")
    scrivi(dA / "csc" / "Radice.csc", "ENTITY Radice VERSION 0.1\n  PURPOSE \"La radice\"\n  OFFERS Fin\nEND\n")
    block:
      if not xvfbOk: senzaXvfb("AC-403", "sessione con Xvfb")
      else:
        var s = nuovaSessione()
        s.avviaEditor(@["--lang", "it", "--dir", dA / "csc", "Radice"], root,
          @[("BCDD_EDITOR_PROVA_CLIC", "#c-Fin|(e:Sez|(e:Html|(e:Sito|(e:NoId|(e:Manca|)e:Sito|>rife-apri|?scheda-rotti|)e:Sez|?rif-tip")])
        let pronto = attendi(s.trace, "pagina 1", 40)
        sleep(900)
        raccogli(s)
        let q = sondeDi(s)
        rec("AC-403", "la sessione risponde a tutte le sonde", pronto and q.len >= 9, $q.len & " " & cut($q, 1500))
        if q.len >= 9:
          rec("AC-403", "al passaggio del mouse la finestrella mostra l'intestazione (etichetta, percorso, #ID, riga) e il blocco dell'ancora, dentro la finestra",
            "(e:Sez visibile dentro=true" in q[0] and "Sez · ../docs/doc.md#sez · riga 3" in q[0] and "testo sotto" in q[0] and "testo altra" notin q[0], cut(q[0], 500))
          rec("AC-410", "il blocco con `<b>x</b>` e `<script>` si mostra come testo: nessun elemento creato nella pagina",
            "<b>x</b>" in q[1] and "<script>alert(1)</script>" in q[1] and "[elementi=0]" in q[1], cut(q[1], 500))
          rec("AC-414", "l'URL: la finestrella mostra l'indirizzo, senza leggerlo", "https://example.org/x" in q[2] and "visibile" in q[2], cut(q[2]))
          rec("AC-406", "un riferimento rotto ha il motivo con il suo codice nella finestrella (RF-2 e RF-3)",
            "Riferimento non risolto (RF-2)" in q[3] and "né un blocco che comincia con **nonce**" in q[3] and "Riferimento non risolto (RF-3)" in q[4] and "l'etichetta [Manca] non ha una definizione" in q[4], cut(q[3] & " / " & q[4], 600))
          rec("AC-414", "il clic su un URL lascia la finestrella fissa con «Apri nel browser»; il pulsante manda `apri_rif` e la versione di prova non lancia niente",
            "fissa=true" in q[5] and "pulsante=Apri nel browser" in q[5] and "apri_rif https://example.org/x" in leggiSe(s.trace), q[5] & " " & cut(leggiSe(s.trace), 300))
          rec("AC-406", "il contatore «riferimenti non risolti: N» conta i due riferimenti non risolti del file (RF-2 e RF-3)", "visibile riferimenti non risolti: 2" in q[6], q[6])
          rec("AC-403", "il clic su un riferimento a un file lascia la finestrella fissa con «Apri il file»", "fissa=true" in q[7] and "pulsante=Apri il file" in q[7], q[7])
        s.finisci()
        # la copia congelata del gruppo di licenze nella finestra: le righe che l'operatore proverà
        var s2 = nuovaSessione()
        s2.avviaEditor(@["--lang", "it", "--dir", progettoW21, "--dir", fz, "Impianto"], root,
          @[("BCDD_EDITOR_PROVA_CLIC", "#c-TrasportoLicenza|(e:RC-LI-9|(d:413|(e:C8-OP-4|)e:RC-LI-9|>rife-apri")])
        let pronto2 = attendi(s2.trace, "pagina 1", 40)
        sleep(900)
        raccogli(s2)
        let q2 = sondeDi(s2)
        rec("AC-403", "la copia congelata del gruppo di licenze nella finestra: la sessione risponde", pronto2 and q2.len >= 4, $q2.len & " " & cut(leggiSe(s2.trace)))
        if q2.len >= 4:
          rec("AC-403", "passaggio su `[RC-LI-9]` (nel commento iniziale della scheda): intestazione con riga 40 e punti 1-6; su `[C8-OP-4]` la riga 11",
            "riga 40" in q2[0] and "6. esito della libreria" in q2[0] and "riga 11C8-OP-4" in q2[2], cut(q2[0], 400))
          rec("AC-412", "passaggio su D-413 (STATUS RATIFIED BY D-413): la riga del registro del progetto, con il percorso del registro", "D-413 · registro delle decisioni: ../../../WORK_REGISTER.md" in q2[1] and "TrasportoLicenza 0.2" in q2[1], cut(q2[1], 400))
          rec("AC-403", "«Apri il file» manda `apri_rif` col percorso del documento letto (mai uno scelto dalla pagina)",
            leggiSe(s2.trace).contains("apri_rif " & fz.parentDir.parentDir.parentDir / "docs" / "contracts" / "protocollo" / "PROTOCOL_CONTRACT_1.2.md"), cut(leggiSe(s2.trace), 400))
        s2.finisci()
        # W-22: il primo D-nnn libero accanto al campo, non scritto nel campo, e la riga del registro se il numero c'è già
        let dW = newWd0()
        scrivi(dW / "WORK_REGISTER.md", "| D-419 | decisione | quattrocentodiciannove |\n")
        scrivi(dW / "Luce.csc", "CSC Luce VERSION 0.1\n  STATUS HYPOTHESIS\n  PURPOSE \"La luce\"\n  EVENT IN accendi()\n  GUARANTEE g1: VERBAL \"La luce si accende\"\n                VERIFY BY INSPECTION \"il registro\"\nEND\n")
        scrivi(dW / "Altra.csc", "CSC Altra VERSION 0.1\n  STATUS RATIFIED BY D-425\n  PURPOSE \"altro\"\nEND\n")
        scrivi(dW / "Lampada.csc", "ENTITY Lampada VERSION 0.1\n  PURPOSE \"La lampada\"\n  OFFERS Luce\nEND\n")
        var s3 = nuovaSessione()
        s3.avviaEditor(@["--lang", "it", "--dir", dW, "Lampada"], root,
          @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|@b-approva-intero|?a-num-libero|!a-num|=a-num:D-419|?a-num-reg|=a-num:D-500|?a-num-reg|!a-ok")])
        let pronto3 = attendi(s3.trace, "pagina 1", 40)
        sleep(900)
        raccogli(s3)
        let q3 = sondeDi(s3)
        rec("AC-415", "il modulo Approva risponde a tutte le sonde", pronto3 and q3.len >= 5, $q3.len & " " & cut(leggiSe(s3.trace)))
        if q3.len >= 5:
          rec("AC-415", "il modulo mostra «Primo numero libero: D-426» accanto al campo e il campo resta vuoto (P3, D-185)", "Primo numero libero: D-426" in q3[0] and "Non è prenotato" in q3[0] and "valore=" in q3[1] and "valore=D" notin q3[1], q3[0] & " / " & q3[1])
          rec("AC-415", "un numero già nel registro (D-419): se ne mostra la riga, come informazione; un numero che non c'è: l'avviso di A2 e Approva spento (BCDD/W-35, D-435)",
            "D-419 è già nel registro" in q3[2] and "quattrocentodiciannove" in q3[2] and "già nel registro" notin q3[3] and "a-ok spento" in q3[4], q3[2] & " / " & q3[3] & " / " & q3[4])
        s3.finisci()

# 080:9:1 AC-443..AC-451: «Rinomina…» in bcdd-editor, sulla cartella sintetica di prove/rinomina (copia, mai i file vivi).
# Il motore è `bcdd rename` (provato da tests/trinomina.nim); qui si prova la finestra: il modulo, l'anteprima, la conferma, i casi di rifiuto, il giornale.
block:
  let sint = root / "prove" / "rinomina" / "sintetica"
  let fintoLlm9 = root / "prove" / "f2" / "ULlmFinto.sh"
  let rf9 = root / "prove" / "f2" / "refine"
  proc copiaSint(): string =
    result = newWd0()
    copyDir(sint, result)
  proc tuttoSint(d: string): Table[string, string] =
    for sub in ["luce", "comuni"]:
      for f in walkDirRec(d / sub, yieldFilter = {pcFile}, relative = true): result[sub / f] = readFile(d / sub / f)
  proc nomiSint(d: string): seq[string] =
    for k in tuttoSint(d).keys: result.add k
    result.sort()
  proc anteprimaRef(d: string, args: seq[string]): JsonNode =
    ## L'anteprima di `bcdd rename` lanciata direttamente, con le stesse cartelle dell'editor (`luce` poi `comuni`)
    let r = runExe(bcddProva, @["rename", "Luce.csc", "--dir", ".", "--dir", d / "comuni", "--dry-run", "--json"] & args, d / "luce", envPulito())
    try: result = parseJson(r.output)
    except CatchableError: result = nil
  proc lanciRen(s: Sess): seq[string] = righe(s.lanci).filterIt(it.startsWith("rename "))
  proc argsEditor(d: string, nome: string): seq[string] = @["--lang", "it", "--dir", d / "luce", "--dir", d / "comuni", nome]
  if not xvfbOk: senzaXvfb("AC-443", "sessione con Xvfb")
  else:
    # ---- AC-443, AC-444, AC-445: la scheda di Luce, il modulo, l'anteprima, la conferma con un testo tolto
    block:
      let d = copiaSint()
      let ref0 = anteprimaRef(d, @["csc", "Luce", "Lampadina"])
      var nr0, nf0 = 0
      if ref0 != nil and ref0.kind == JObject and ref0.hasKey("file"):
        for f in ref0["file"]:
          nr0 += f["modifiche"].len
          if f["modifiche"].len > 0 or f["nome_nuovo"].kind == JString: inc nf0
      let sintesi = "Cambiano " & $nr0 & " righe in " & $nf0 & " file."
      var s = nuovaSessione()
      let clic = "@b-nuova|=f-nome:Zeta|=f-scopo:una prova|@f-ok|!b-annulla|#alb:LuceScale|#c-Luce|?scheda-nome|@b-rinomina|?f-rin-nome|!f-rin-nome|!rin-mostra|" &
        "=f-rin-nome:END|?e-f-rin-nome|!rin-mostra|=f-rin-nome:Luce-2|?e-f-rin-nome|!rin-mostra|=f-rin-nome:Luce|?e-f-rin-nome|!rin-mostra|" &
        "=f-rin-nome:Lampadina|?e-f-rin-nome|!rin-mostra|@rin-mostra|?rin-sintesi|?rin-righe|?rin-testi|?rin-b-t5|?rin-cartelle|?rin-controllo|!rin-ok|" &
        "@rin-t-t1|!rin-t-t1|@rin-ok|?scheda-nome|!b-annulla|?esito"
      s.avviaEditor(argsEditor(d, "LuceScale"), root, @[("BCDD_EDITOR_PROVA_CLIC", clic)])
      let fine = attendi(s.trace, "pagina 4", 60)
      sleep(500)
      raccogli(s)
      let q = sondeDi(s)
      rec("AC-443", "la sessione risponde a tutte le sonde e disegna quattro volte (apertura, Zeta, anteprima, scrittura con Ricarica)", fine and q.len >= 24 and ref0 != nil,
        $q.len & " " & cut(leggiSe(s.dir / "errori")) & " " & cut(leggiSe(s.trace), 600))
      if q.len >= 24:
        rec("AC-443", "prima di cominciare «Torna indietro» è acceso (la creazione di Zeta), la scheda è quella di Luce", "acceso" in q[0] and "Luce" in q[1], q[0] & " / " & q[1])
        rec("AC-443", "il modulo ha il campo «Nome nuovo» già riempito con «Luce»; «Mostra che cosa cambia» è spento (nome uguale)", "valore=Luce" in q[3] and "spento" in q[4] and "visibile" in q[2], q[2] & " / " & q[3] & " / " & q[4])
        rec("AC-443", "«END»: sotto il campo il motivo (parola riservata) e il bottone spento", "riservata" in q[5] and "spento" in q[6], q[5] & " / " & q[6])
        rec("AC-443", "«Luce-2»: il nome non è valido, bottone spento", "non è valido" in q[7] and "spento" in q[8], q[7] & " / " & q[8])
        rec("AC-443", "«Luce»: è uguale a quello di adesso, bottone spento", "uguale" in q[9] and "spento" in q[10], q[9] & " / " & q[10])
        rec("AC-443", "«Lampadina»: nessun motivo e «Mostra che cosa cambia» acceso", q[11].endsWith("visibile ") and "acceso" in q[12], q[11] & " / " & q[12])
        rec("AC-444", "la sintesi dice quante righe e quanti file cambiano (come li conta bcdd rename)", sintesi in q[13], q[13] & " vs " & sintesi)
        rec("AC-444", "le righe per file con prima e dopo: «CSC Luce VERSION 0.1» diventa «CSC Lampadina VERSION 0.1», anche in comuni/Corridoio.csc",
          "luce/Luce.csc" in q[14] and "CSC Luce VERSION 0.1" in q[14] and "CSC Lampadina VERSION 0.1" in q[14] and "comuni/Corridoio.csc" in q[14], cut(q[14], 400))
        rec("AC-444", "i testi: t1, t2, t3, t4, t6 con la casella; t5 (riga approvata) senza casella, in grigio, «resta Luce: riga approvata»",
          "t1 " in q[15] and "t2 " in q[15] and "t3 " in q[15] and "t4 " in q[15] and "t6 " in q[15] and "visibile" in q[16] and "t5 [=]" in q[16] and "resta Luce: riga approvata" in q[16], cut(q[15], 300) & " / " & q[16])
        rec("AC-444", "la riga fissa sulle cartelle aperte e «il controllo di bcdd resta uguale»", "Solo le cartelle aperte" in q[17] and "resta uguale su" in q[18], q[17] & " / " & q[18])
        rec("AC-445", "il bottone Rinomina c'è; t1 era scelto e dopo il clic non lo è più", "acceso" in q[19] and "scelto=false" in q[20], q[19] & " / " & q[20])
        let lr = lanciRen(s)
        rec("AC-444", "il primo comando è l'anteprima: --dry-run --json, con la cartella corrente (.) e l'altra per intero (le --dir di check)",
          lr.len >= 2 and ("--dir . --dir " & d / "comuni") in lr[0] and "--dry-run --json csc Luce Lampadina" in lr[0] and lr[0].startsWith("rename Luce.csc"), $lr)
        rec("AC-445", "il secondo comando ha --expect, i testi scelti uno per uno (t2 t3 t4 t6, non t1 né t5) e nessun --text default",
          lr.len >= 2 and "--expect sha256:" in lr[1] and "--text-at t2 --text-at t3 --text-at t4 --text-at t6" in lr[1] and "t1" notin lr[1] and "--text default" notin lr[1] and "--dry-run" notin lr[1], $lr)
        rec("AC-445", "Ricarica fatta: la scheda è quella di Lampadina; «Torna indietro» svuotato; lo Stato dice come tornare indietro",
          "Lampadina" in q[21] and "spento" in q[22] and "Rinominato Luce in Lampadina" in q[23] and "Per tornare indietro rinomina Lampadina in Luce." in q[23], q[21] & " / " & q[22] & " / " & q[23])
      let dopo = tuttoSint(d)
      rec("AC-445", "i file: Lampadina.csc c'è, Luce.csc no; la riga 1 di Lampadina.csc ha ancora «Luce» (t1 tolto), la 4 ha «Lampadina» (t2)",
        "luce/Lampadina.csc" in dopo and "luce/Luce.csc" notin dopo and dopo.getOrDefault("luce/Lampadina.csc").splitLines()[0].contains("-- Luce:") and
        dopo.getOrDefault("luce/Lampadina.csc").splitLines()[3].contains("La Lampadina si accende"), $nomiSint(d))
      rec("AC-445", "nessun file di lavoro né giornale rimasti, nessun save oltre alla creazione di Zeta", nomiSint(d).allIt(not it.contains(".bcdd-rinomina") and not it.contains(".rinomina-")) and
        azioniLanci(s).count("save") == 1 and azioniLanci(s).count("rename") == 2, $azioniLanci(s))
      s.finisci()
    # ---- AC-446: un elemento approvato: la spiegazione e «Nuova versione…», nessuna scrittura
    block:
      let d = copiaSint()
      let prima = tuttoSint(d)
      var s = nuovaSessione()
      s.avviaEditor(argsEditor(d, "Pulsante"), root, @[("BCDD_EDITOR_PROVA_CLIC",
        "#c-Comando|?scheda-nome|@b-rinomina|=f-rin-nome:Interruttore|@rin-mostra|?rin-approvato|?rin-bloccanti|?rin-versione|!rin-ok|!f-rin-nome|!rin-mostra")])
      let fine = attendi(s.trace, "pagina 2", 60)
      sleep(400)
      raccogli(s)
      let q = sondeDi(s)
      rec("AC-446", "la sessione risponde a tutte le sonde", fine and q.len >= 7, $q.len & " " & cut(leggiSe(s.trace), 600))
      if q.len >= 7:
        rec("AC-446", "il riquadro dice che il nome è contratto e serve una versione nuova con una decisione nuova",
          "Il nome fa parte del contratto approvato: non si cambia con un clic. Serve una versione nuova, con una decisione nuova." in q[1], q[1])
        rec("AC-446", "l'elenco dei bloccanti ha la riga 1 di Comando.csc e D-5", "Comando.csc, riga 1: CSC Comando VERSION 0.1" in q[2] and "D-5" in q[2], q[2])
        rec("AC-446", "c'è «Nuova versione di Comando.csc…» (BCDD/W-41, NB1); non c'è il bottone Rinomina; il campo e «Mostra» sono spenti", "visibile Nuova versione di Comando.csc…" in q[3] and "assente" in q[4] and "spento" in q[5] and "spento" in q[6], $q)
      rec("AC-446", "nessuna scrittura: solo l'anteprima, file identici", lanciRen(s).len == 1 and "--dry-run" in lanciRen(s)[0] and azioniLanci(s).count("save") == 0 and tuttoSint(d) == prima, $lanciRen(s))
      s.finisci()
    # ---- AC-447: una modifica non salvata, poi «Rinomina…»
    block:
      let d = copiaSint()
      var s = nuovaSessione()
      s.avviaEditor(argsEditor(d, "LuceScale"), root, @[("BCDD_EDITOR_PROVA_CLIC",
        "#c-Luce|@b-promessa|=f-frase:Una promessa non salvata|@b-rinomina|?avviso|@f-rinomina-no|!f-frase|?avviso|@b-rinomina|@f-rinomina-si|!f-frase|?f-rin-nome|!f-rin-nome|?avviso")])
      let fine = attendi(s.trace, "pagina 2", 60)
      sleep(500)
      raccogli(s)
      let q = sondeDi(s)
      rec("AC-447", "la sessione risponde a tutte le sonde e disegna due volte (apertura e Ricarica)", fine and q.len >= 7 and nDisegni(s) == 2, $q.len & " " & $nDisegni(s) & " " & cut(leggiSe(s.trace), 600))
      if q.len >= 7:
        rec("AC-447", "con la modifica non salvata la striscia ha le due scelte", "visibile" in q[0] and "C'è una modifica non salvata: rinominando la perdi." in q[0] and
          "Rinomina e perdi la modifica" in q[0] and "Annulla e tieni la modifica" in q[0], cut(q[0]))
        rec("AC-447", "«Annulla e tieni la modifica» lascia il testo e chiude la striscia", "Una promessa non salvata" in q[1] and "nascosto" in q[2] and nDisegni(s) >= 1, q[1] & " / " & q[2])
        rec("AC-447", "«Rinomina e perdi la modifica»: la modifica è scartata (il campo non c'è più), il modulo di rinomina è aperto con il nome di adesso",
          "assente" in q[3] and "visibile" in q[4] and "valore=Luce" in q[5] and "nascosto" in q[6], q[3] & " / " & q[4] & " / " & q[5] & " / " & q[6])
      rec("AC-447", "bcdd è stato rilanciato dalla Ricarica; niente è scritto", azioniLanci(s).count("save") == 0 and azioniLanci(s).count("rename") == 0, $azioniLanci(s))
      s.finisci()
    # ---- AC-448: l'anteprima, un file cambiato da fuori, la conferma
    block:
      let d = copiaSint()
      var s = nuovaSessione()
      s.avviaEditor(argsEditor(d, "LuceScale"), root, @[("BCDD_EDITOR_PROVA_CLIC",
        "~|#c-Luce|@b-rinomina|=f-rin-nome:Lampadina|@rin-mostra|~|@rin-ok|?rin-esito|?rin-ricarica|!rin-ok|!f-rin-nome")])
      let pronto = attendi(s.trace, "attesa_fuoco", 40)
      rec("AC-448", "la finestra si apre e aspetta il ritorno del fuoco", pronto, cut(leggiSe(s.dir / "errori")))
      if pronto:
        let w = trovaFinestra(display, "BCDD editor")
        focusAltrove(display, w)                       # il primo ritorno del fuoco: niente è cambiato
        let seconda = attendi(s.trace, "pagina 2", 40)
        var att2 = false
        let fineAtt = epochTime() + 40.0
        while epochTime() < fineAtt and not att2:
          att2 = righe(s.trace).countIt("attesa_fuoco" in it) >= 2
          sleep(50)
        rec("AC-448", "l'anteprima è mostrata e la finestra aspetta il secondo ritorno del fuoco", seconda and att2, cut(leggiSe(s.trace), 600))
        if att2:
          writeFile(d / "luce" / "Pressione.csc", readFile(d / "luce" / "Pressione.csc") & "-- cambiato da fuori\n")
          let dopo = tuttoSint(d)
          focusAltrove(display, w)
          let fine = attendi(s.trace, "pagina 3", 40)      # il ritorno del fuoco rilegge (un commento in fondo non cambia il modello: nessun ridisegno)
          sleep(400)
          raccogli(s)
          let q = sondeDi(s)
          rec("AC-448", "la sessione risponde a tutte le sonde (apertura, anteprima, esito)", fine and q.len >= 4, $q.len & " " & cut(leggiSe(s.trace), 600))
          if q.len >= 4:
            rec("AC-448", "il riquadro dice che i file sono cambiati dopo l'anteprima e offre «Ricarica»", "sono cambiati dopo l'anteprima" in q[0] and "visibile" in q[1] and "Ricarica" in q[1], q[0] & " / " & q[1])
            rec("AC-448", "il bottone Rinomina non c'è più e il campo è spento", "assente" in q[2] and "spento" in q[3], q[2] & " / " & q[3])
          rec("AC-448", "nessun file scritto: i file sono quelli di prima della conferma, nessun giornale", tuttoSint(d) == dopo and azioniLanci(s).count("rename") == 2, $azioniLanci(s))
      s.finisci()
    # ---- AC-449: un giornale lasciato da una rinomina interrotta (bcdd_prova ferma dopo 3 operazioni): la striscia, le azioni spente, Ripristina
    block:
      let d = copiaSint()
      let prima = tuttoSint(d)
      let p0 = anteprimaRef(d, @["csc", "Luce", "Lampadina"])
      let imp = if p0 != nil and p0.hasKey("impronta"): p0["impronta"].getStr else: ""
      let rI = runExe(bcddProva, @["rename", "Luce.csc", "--dir", ".", "--dir", d / "comuni", "--expect", imp, "--json", "csc", "Luce", "Lampadina"], d / "luce",
        envPulito([("BCDD_RINOMINA_PROVA_FERMA", "3")]))
      rec("AC-449", "la rinomina di prova si ferma dopo tre operazioni (codice 99) e lascia i giornali in luce/ e in comuni/",
        rI.code == 99 and fileExists(d / "luce" / ".bcdd-rinomina") and fileExists(d / "comuni" / ".bcdd-rinomina"), $rI.code & " " & cut(rI.errout))
      let interrotto = tuttoSint(d)
      var s = nuovaSessione()
      s.avviaEditor(argsEditor(d, "LuceScale"), root, @[("BCDD_EDITOR_PROVA_CLIC",
        "?avviso|!b-nuova|!b-pubblico|!b-versione|!b-rinomina|!b-promessa|!b-ricarica|@f-ripristina|?avviso|!b-nuova|!b-rinomina")])
      let fine = attendi(s.trace, "pagina 2", 60)
      sleep(500)
      raccogli(s)
      let q = sondeDi(s)
      rec("AC-449", "la sessione risponde a tutte le sonde e disegna due volte (apertura, Ripristina)", fine and q.len >= 10 and nDisegni(s) == 2, $q.len & " " & $nDisegni(s) & " " & cut(leggiSe(s.trace), 600))
      if q.len >= 10:
        rec("AC-449", "all'apertura la striscia dice quale rinomina si è fermata (Luce → Lampadina) e che non si scrive nulla; c'è «Ripristina»",
          "visibile" in q[0] and "Una rinomina si è fermata a metà (Luce → Lampadina): finché non la ripristini non si scrive nulla." in q[0] and "Ripristina" in q[0], cut(q[0]))
        rec("AC-449", "le azioni che scrivono sono spente (Nuova entità, connettore pubblico, Promessa, Rinomina…); Ricarica resta accesa",
          "spento" in q[1] and "spento" in q[2] and "spento" in q[4] and "spento" in q[5] and "acceso" in q[6], $q[1 .. 6])
        rec("AC-449", "Ripristina: la striscia sparisce e le azioni tornano accese", "nascosto" in q[7] and "acceso" in q[8] and "acceso" in q[9], q[7] & " / " & q[8] & " / " & q[9])
      rec("AC-449", "i file sono com'erano prima della rinomina; nessun giornale né file di lavoro", tuttoSint(d) == prima and interrotto != prima and not fileExists(d / "luce" / ".bcdd-rinomina") and
        not fileExists(d / "comuni" / ".bcdd-rinomina"), $nomiSint(d))
      rec("AC-449", "il ripristino è `bcdd rename --recover CARTELLA` (e nessuna scrittura dell'editor)", righe(s.lanci).anyIt(it.startsWith("rename --recover ")) and azioniLanci(s).count("save") == 0, $azioniLanci(s))
      s.finisci()
    # ---- AC-450: il posto dal Banco, l'identificativo dal modulo di una promessa e dalla casella di una storia
    block:
      # il posto
      let d = copiaSint()
      var s = nuovaSessione()
      s.avviaEditor(argsEditor(d, "LuceScale"), root, @[("BCDD_EDITOR_PROVA_CLIC",
        "@t-dentro|#p-lampada|!b-rinomina-posto|@b-rinomina-posto|=f-rin-nome:plafoniera|@rin-mostra|@rin-ok")])
      let fine = attendi(s.trace, "pagina 3", 60)
      sleep(500)
      raccogli(s)
      let q = sondeDi(s)
      rec("AC-450", "il posto: la sessione risponde e disegna tre volte (apertura, anteprima, scrittura); «Rinomina il posto…» c'è accanto a «Togli»", fine and q.len >= 1 and "acceso" in q[0], $q.len & " " & $nDisegni(s) & " " & cut(leggiSe(s.trace), 600))
      let lr = lanciRen(s)
      rec("AC-450", "il comando è `part lampada plafoniera` con --csc LuceScale (anteprima e scrittura)", lr.len == 2 and lr.allIt(" --csc LuceScale " in it and it.endsWith("part lampada plafoniera")), $lr)
      let dopo = tuttoSint(d)
      let ls = dopo.getOrDefault("luce/LuceScale.csc").splitLines()
      rec("AC-450", "come AC-429: solo la riga 7 di LuceScale.csc (`plafoniera  : Lampada`); Corridoio.csc invariato",
        ls.len >= 7 and ls[6] == "    plafoniera  : Lampada" and dopo["comuni/Corridoio.csc"] == tuttoSint(sint)["comuni/Corridoio.csc"], cut(ls.join("|")))
      s.finisci()
      # l'identificativo dal modulo di la1
      let d2 = copiaSint()
      var s2 = nuovaSessione()
      s2.avviaEditor(argsEditor(d2, "LuceScale"), root, @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|#r-6|@f-rinomina-id|=f-rin-nome:la-base|@rin-mostra|@rin-ok")])
      let fine2 = attendi(s2.trace, "pagina 3", 60)
      sleep(500)
      raccogli(s2)
      let lr2 = lanciRen(s2)
      rec("AC-450", "l'identificativo dal modulo: il comando è `id la1 la-base` con --csc Luce", fine2 and lr2.len == 2 and lr2.allIt(" --csc Luce " in it and it.endsWith("id la1 la-base")), $lr2 & " " & cut(leggiSe(s2.trace), 600))
      let l2 = tuttoSint(d2).getOrDefault("luce/Luce.csc").splitLines()
      rec("AC-450", "come AC-428: righe 6 e 8 di Luce.csc", l2.len >= 8 and l2[5].contains("GUARANTEE la-base:") and l2[7].contains("DETAILS la-base:"), cut(l2.join("|")))
      s2.finisci()
      # l'identificativo dalla casella di una storia (s1)
      let d3 = copiaSint()
      var s3 = nuovaSessione()
      s3.avviaEditor(argsEditor(d3, "LuceScale"), root, @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|#r-10|@f-rinomina-id|=f-rin-nome:s-spenta|@rin-mostra|@rin-ok")])
      let fine3 = attendi(s3.trace, "pagina 3", 60)
      sleep(500)
      raccogli(s3)
      let lr3 = lanciRen(s3)
      rec("AC-450", "l'identificativo dalla casella di una storia: il comando è `id s1 s-spenta` con --csc Luce", fine3 and lr3.len == 2 and lr3.allIt(" --csc Luce " in it and it.endsWith("id s1 s-spenta")), $lr3 & " " & cut(leggiSe(s3.trace), 600))
      let l3 = tuttoSint(d3)
      rec("AC-450", "come AC-428: riga 10 di Luce.csc e riga 3 di LuceProva.csc", l3.getOrDefault("luce/Luce.csc").splitLines()[9].contains("SCENARIO s-spenta") and
        l3.getOrDefault("luce/LuceProva.csc").splitLines()[2].contains("TRANSLATES s-spenta"), "")
      s3.finisci()
    # ---- AC-451: un giro di Completa aperto: i bottoni di rinomina spenti (l'LLM finto, lento, e «Ferma»)
    block:
      let d = newWd0()
      copyFile(rf9 / "Luce.csc", d / "Luce.csc")
      writeFile(d / "Lampada.csc", "ENTITY Lampada VERSION 0.1\n  PURPOSE \"La lampada\"\n  OFFERS Luce\nEND\n")
      var s = nuovaSessione()
      createDir s.dir / "aux"
      let amb = @[("BCDD_LLM", fintoLlm9), ("BCDD_ATTESA_LLM", "30"), ("BCDD_ORA", "2026-10-16T18:00:00+02:00"), ("BCDD_REGISTRO", s.dir / "chiamate.tsv"),
        ("BCDD_FINTO_CONTA", s.dir / "aux" / "conta"), ("BCDD_FINTO_RISPOSTA", rf9 / "risposte" / "buona.json"), ("BCDD_FINTO_RISPOSTA_2", rf9 / "risposte" / "buona_seconda.json"),
        ("BCDD_FINTO_ATTESA", "25")]
      s.avviaEditor(@["--lang", "it", "--dir", d, "Lampada"], root, amb & @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|!b-rinomina|>b-completa|!b-rinomina|>c-ferma")])
      let fine = attendi(s.trace, "pagina 2", 40)
      sleep(400)
      raccogli(s)
      let q = sondeDi(s)
      rec("AC-451", "la sessione risponde a tutte le sonde", fine and q.len >= 2, $q.len & " " & cut(leggiSe(s.trace), 600))
      if q.len >= 2:
        rec("AC-451", "prima di Completa «Rinomina…» è acceso; con il giro aperto è spento", "acceso" in q[0] and "spento" in q[1], $q)
      s.finisci()
    # ---- AC-473: «scrittura» con ripristino riuscito (R2): il messaggio nel riquadro e «Ricarica», nessuna Ricarica automatica
    block:
      let d = copiaSint()
      let prima = tuttoSint(d)
      var s = nuovaSessione()
      s.avviaEditor(argsEditor(d, "LuceScale"), root, @[("BCDD_RINOMINA_PROVA_ERRORE", "3"), ("BCDD_EDITOR_PROVA_CLIC",
        "#c-Luce|@b-rinomina|=f-rin-nome:Lampadina|@rin-mostra|@rin-ok|?rin-esito|!f-rin-nome|!rin-mostra|?rin-ricarica|!rin-ok")])
      let fine = attendi(s.trace, "pagina 3", 60)
      sleep(700)
      raccogli(s)
      let q = sondeDi(s)
      rec("AC-473", "la sessione risponde a tutte le sonde: tre disegni (apertura, anteprima, esito) e nessuno in più, cioè nessuna Ricarica automatica",
        fine and q.len >= 5 and nDisegni(s) == 3, $q.len & " " & $nDisegni(s) & " " & cut(leggiSe(s.trace), 600))
      if q.len >= 5:
        rec("AC-473", "il riquadro ha il messaggio di bcdd senza il prefisso «bcdd rename: »: «non riesco a scrivere …; i file già scritti sono tornati com'erano»",
          "non riesco a scrivere" in q[0] and "i file già scritti sono tornati com'erano" in q[0] and "bcdd rename: " notin q[0], q[0])
        rec("AC-473", "campo e «Mostra che cosa cambia» spenti, il bottone «Ricarica» c'è, «Rinomina» non c'è più", "spento" in q[1] and "spento" in q[2] and "visibile Ricarica" in q[3] and "assente" in q[4], $q)
      rec("AC-473", "tutti i file della cartella sintetica sono identici a prima; nessun giornale né file di lavoro", tuttoSint(d) == prima and
        not fileExists(d / "luce" / ".bcdd-rinomina") and not fileExists(d / "comuni" / ".bcdd-rinomina") and nomiSint(d).allIt(not it.contains(".rinomina-")), $nomiSint(d))
      s.finisci()
      # il clic su «Ricarica»: un disegno in più, il modulo chiuso, la scheda di Luce
      let d2 = copiaSint()
      var s2 = nuovaSessione()
      s2.avviaEditor(argsEditor(d2, "LuceScale"), root, @[("BCDD_RINOMINA_PROVA_ERRORE", "3"), ("BCDD_EDITOR_PROVA_CLIC",
        "#c-Luce|@b-rinomina|=f-rin-nome:Lampadina|@rin-mostra|@rin-ok|@rin-ricarica|?scheda-modulo|?scheda-nome")])
      let fine2 = attendi(s2.trace, "pagina 4", 60)
      sleep(500)
      raccogli(s2)
      let q2 = sondeDi(s2)
      rec("AC-473", "dopo il clic su «Ricarica»: un disegno in più (quattro), il modulo chiuso, la scheda di Luce",
        fine2 and q2.len >= 2 and nDisegni(s2) == 4 and "nascosto" in q2[0] and "Luce" in q2[1], $q2.len & " " & $nDisegni(s2) & " " & $q2 & " " & cut(leggiSe(s2.trace), 400))
      s2.finisci()
    # ---- AC-474: cartelle omonime: le etichette del riquadro; con una sola cartella sintetica come in AC-444
    block:
      let d = copiaSint()
      let altro = d / "altro" / "luce"
      createDir(altro)
      writeFile(altro / "Atrio.csc", readFile(d / "comuni" / "Corridoio.csc").replace("Corridoio", "Atrio"))
      let eL = lastPathPart(d) & "/luce"                  # d/luce e d/altro/luce: l'ultimo segmento è uguale, il penultimo no
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", "it", "--dir", d / "luce", "--dir", d / "comuni", "--dir", altro, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC",
        "#c-Luce|@b-rinomina|=f-rin-nome:Lampadina|@rin-mostra|*#rin-righe .rin-file|*#rin-pannello .rin-file-nuovo|?rin-testi")])
      let fine = attendi(s.trace, "pagina 2", 60)
      sleep(500)
      raccogli(s)
      let q = sondeDi(s)
      rec("AC-474", "la sessione risponde a tutte le sonde", fine and q.len >= 3, $q.len & " " & cut(leggiSe(s.dir / "errori")) & " " & cut(leggiSe(s.trace), 600))
      if q.len >= 3:
        rec("AC-474", "le due cartelle `luce` hanno etichette diverse, il più breve tratto che le distingue: «" & eL & "» e «altro/luce»; `comuni` resta «comuni»",
          (eL & "/Luce.csc => " & d / "luce") in q[0] and ("comuni/Corridoio.csc => " & d / "comuni") in q[0] and ("altro/luce/Atrio.csc => " & altro) in q[0], q[0])
        rec("AC-474", "nessuna etichetta è il solo ultimo segmento ambiguo (`luce/…`)", not q[0].contains(" | luce/") and not q[0].startsWith("Q:") and q[0].find("] luce/") < 0, q[0])
        rec("AC-474", "anche il file rinominato (Luce.csc → Lampadina.csc) porta l'etichetta e il percorso assoluto nel titolo", (eL & "/Luce.csc") in q[1] and ("=> " & d / "luce") in q[1], q[1])
        rec("AC-474", "le righe dei testi portano la stessa etichetta", eL & "/" in q[2] or "luce/" in q[2], cut(q[2]))
      s.finisci()
    # ---- AC-475: il modulo di rinomina non è una modifica non salvata
    block:
      let d = copiaSint()
      let prima = tuttoSint(d)
      var s = nuovaSessione()
      s.avviaEditor(argsEditor(d, "LuceScale"), root, @[("BCDD_EDITOR_PROVA_CLIC",
        "#c-Luce|@b-rinomina|=f-rin-nome:Lampadina|!l-en|@rin-mostra|@rin-t-t1|!rin-t-t1|!l-en|@b-ricarica|?avviso|?scheda-modulo|" &
        "#c-Luce|@b-rinomina|=f-rin-nome:Lampadina|!l-en|#c-Pressione|@b-rinomina|?avviso|!f-rin-nome|=f-rin-nome:Interruttore|!l-en|@l-en|?scheda-modulo|!f-rin-nome|?avviso")])
      let fine = attendi(s.trace, "pagina 4", 60)
      sleep(600)
      raccogli(s)
      let q = sondeDi(s)
      rec("AC-475", "la sessione risponde a tutte le sonde e disegna quattro volte (apertura, anteprima, Ricarica, cambio di lingua)", fine and q.len >= 12 and nDisegni(s) == 4,
        $q.len & " " & $nDisegni(s) & " " & cut(leggiSe(s.trace), 600))
      if q.len >= 12:
        rec("AC-475", "scrivendo il nome la lingua resta cambiabile; anche dopo l'anteprima e dopo il clic sulla casella di t1",
          "acceso" in q[0] and "scelto=false" in q[1] and "acceso" in q[2], q[0] & " / " & q[1] & " / " & q[2])
        rec("AC-475", "(a) Ricarica: nessuna striscia di conferma, il modulo è chiuso", "nascosto" in q[3] and "nascosto" in q[4], q[3] & " / " & q[4])
        rec("AC-475", "(b) «Rinomina…» di un altro connettore con il modulo scritto: la lingua restava cambiabile, nessuna striscia di E1, si apre il modulo di Pressione",
          "acceso" in q[5] and "nascosto" in q[6] and "acceso" in q[7] and "valore=Pressione" in q[7], q[5] & " / " & q[6] & " / " & q[7])
        rec("AC-475", "(c) cambio di lingua con il nome scritto: nessun rifiuto, modulo chiuso, campo assente, nessuna striscia",
          "acceso" in q[8] and "nascosto" in q[9] and "assente" in q[10] and "nascosto" in q[11], $q[8 .. 11])
      rec("AC-475", "nessuna scrittura lanciata (solo l'anteprima) e file identici", lanciRen(s).len == 1 and "--dry-run" in lanciRen(s)[0] and azioniLanci(s).count("save") == 0 and tuttoSint(d) == prima, $lanciRen(s))
      s.finisci()
    # ---- AC-476: l'elenco delle cartelle e il riferimento interno mostrano le cartelle come il riquadro di rinomina
    block:
      let d = copiaSint()
      let altro = d / "altro" / "luce"
      createDir(altro)
      writeFile(altro / "Atrio.csc", readFile(d / "comuni" / "Corridoio.csc").replace("Corridoio", "Atrio"))
      let eL = lastPathPart(d) & "/luce"
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", "it", "--dir", d / "luce", "--dir", d / "comuni", "--dir", altro, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC",
        "@b-cartelle|*#cartelle-elenco .car-testa")])
      let fine = attendi(s.trace, "pagina 1", 60)
      sleep(500)
      raccogli(s)
      let q = sondeDi(s)
      rec("AC-476", "la sessione risponde", fine and q.len >= 1, $q.len & " " & cut(leggiSe(s.trace), 400))
      if q.len >= 1:
        rec("AC-476", "l'elenco delle cartelle ha le etichette «" & eL & "», «comuni» e «altro/luce», ciascuna con il percorso assoluto nel titolo",
          (eL & " => " & d / "luce") in q[0] and ("comuni => " & d / "comuni") in q[0] and ("altro/luce => " & altro) in q[0], q[0])
      s.finisci()
    # ---- AC-536..AC-546: le parti che hanno il nome dell'entità, sulla stessa cartella sintetica (copia)
    block:
      proc senzaPrima(t: Table[string, string]): Table[string, string] =
        for k, v in t:
          if not k.endsWith(".prima"): result[k] = v
      proc rigaDi(d, f: string, n: int): string =
        let l = readFile(d / f).splitLines()
        if l.len >= n: l[n - 1] else: ""
      proc lanciPart(s: Sess): seq[string] = lanciRen(s).filterIt(" part " in it)
      proc scriviEntita(d, sub, nome, corpo: string) =
        writeFile(d / sub / (nome & ".csc"), "ENTITY " & nome & " VERSION 0.1\n  PURPOSE \"Una prova\"\n  OFFERS Luce VERSION 0.1\n  COMPOSED OF\n" & corpo & "END\n")
      proc codiceCheck(d: string): int =
        runExe(bcddProva, @["check", "--strict", "Corridoio.csc", "--dir", d / "luce", "--dir", "."], d / "comuni", envPulito()).code
      let vaiLampada = "#alb:Lampada|@b-rinomina|=f-rin-nome:Plafoniera|@rin-mostra|"
      # ---- AC-536: l'anteprima di Lampada -> Plafoniera propone le due parti; nessuna scrittura
      block:
        let d = copiaSint()
        let prima = tuttoSint(d)
        var s = nuovaSessione()
        s.avviaEditor(argsEditor(d, "Lampada"), root, @[("BCDD_EDITOR_PROVA_CLIC", vaiLampada & "?rin-sintesi|?rin-parti|!rin-p-LuceScale|!rin-p-Corridoio|!rin-ok|?rin-parti-titolo")])
        let fine = attendi(s.trace, "pagina 2", 60)
        sleep(500)
        raccogli(s)
        let q = sondeDi(s)
        rec("AC-536", "la sessione risponde a tutte le sonde e disegna due volte (apertura, anteprima)", fine and q.len >= 6 and nDisegni(s) == 2, $q.len & " " & $nDisegni(s) & " " & cut(leggiSe(s.trace), 600))
        if q.len >= 6:
          let p = q[1]
          rec("AC-536", "la sezione ha il titolo di P8 e due righe nell'ordine di P6: LuceScale (luce/LuceScale.csc, riga 7) poi Corridoio (comuni/Corridoio.csc, riga 6)",
            "Parti con lo stesso nome dell'entità: si rinominano anche quelle spuntate." in q[5] and "lampada → plafoniera (LuceScale), luce/LuceScale.csc, riga 7" in p and
            "lampada → plafoniera (Corridoio), comuni/Corridoio.csc, riga 6" in p and p.find("LuceScale") < p.find("(Corridoio)"), cut(p, 500))
          rec("AC-536", "entrambe le caselle sono scelte e la sintesi dice «Si rinominano anche 2 parti.»", "scelto=true" in q[2] and "scelto=true" in q[3] and "Si rinominano anche 2 parti." in q[0], q[0] & " / " & q[2] & " / " & q[3])
          rec("AC-536", "il bottone Rinomina c'è", "acceso" in q[4], q[4])
        let lr = lanciRen(s)
        rec("AC-536", "la traccia ha l'anteprima dell'entità e poi due `--dry-run --json part lampada plafoniera`, con --csc LuceScale e --csc Corridoio; nessuna scrittura",
          lr.len == 3 and "--dry-run --json entity Lampada Plafoniera" in lr[0] and "--csc LuceScale" in lr[1] and "--dry-run --json part lampada plafoniera" in lr[1] and
          "--csc Corridoio" in lr[2] and "--dry-run --json part lampada plafoniera" in lr[2] and azioniLanci(s).count("save") == 0 and tuttoSint(d) == prima, $lr)
        s.finisci()
      # ---- AC-537, AC-545: la scrittura in fila, poi la rinomina inversa che riporta tutto com'era
      block:
        let d = copiaSint()
        let prima = tuttoSint(d)
        let codice0 = codiceCheck(d)
        var s = nuovaSessione()
        s.avviaEditor(argsEditor(d, "Lampada"), root, @[("BCDD_EDITOR_PROVA_CLIC", vaiLampada & "@rin-ok|?esito|?scheda-nome|" &
          "@b-rinomina|=f-rin-nome:Lampada|@rin-mostra|?rin-parti|?rin-sintesi|@rin-ok|?esito")])
        let fine = attendi(s.trace, "pagina 5", 60)
        sleep(500)
        raccogli(s)
        let q = sondeDi(s)
        let dopoDiretta = tuttoSint(d)
        rec("AC-537", "la sessione risponde e disegna cinque volte (apertura, anteprima, Ricarica, anteprima inversa, Ricarica)", fine and q.len >= 5 and nDisegni(s) == 5, $q.len & " " & $nDisegni(s) & " " & cut(leggiSe(s.trace), 600))
        let lr = lanciRen(s)
        rec("AC-537", "la traccia della prima rinomina: --expect dell'entità; poi per LuceScale e per Corridoio una nuova anteprima e `--expect … --text none`",
          lr.len >= 8 and "--expect sha256:" in lr[3] and " entity Lampada Plafoniera" in lr[3] and
          "--csc LuceScale" in lr[4] and "--dry-run" in lr[4] and "--csc LuceScale" in lr[5] and "--expect sha256:" in lr[5] and "--text none" in lr[5] and
          "--csc Corridoio" in lr[6] and "--dry-run" in lr[6] and "--csc Corridoio" in lr[7] and "--expect sha256:" in lr[7] and "--text none" in lr[7], $lr)
        if q.len >= 5:
          rec("AC-537", "il messaggio di stato ha «Parti rinominate: lampada → plafoniera (LuceScale), lampada → plafoniera (Corridoio).» e il suggerimento di E3",
            "Rinominato Lampada in Plafoniera" in q[0] and "Parti rinominate: lampada → plafoniera (LuceScale), lampada → plafoniera (Corridoio)." in q[0] and
            "Per tornare indietro rinomina Plafoniera in Lampada." in q[0], q[0])
          rec("AC-545", "la rinomina inversa propone plafoniera → lampada in LuceScale e in Corridoio, con il messaggio di E3 per l'andata",
            "plafoniera → lampada (LuceScale)" in q[2] and "plafoniera → lampada (Corridoio)" in q[2] and "Si rinominano anche 2 parti." in q[3], q[2] & " / " & q[3])
        rec("AC-545", "dopo la rinomina inversa tutti i file della copia sono identici byte per byte alla copia di partenza (.prima esclusi)", senzaPrima(tuttoSint(d)) == senzaPrima(prima), $nomiSint(d))
        rec("AC-545", "il messaggio di stato dell'inversa dice come tornare di nuovo", q.len >= 5 and "Rinominato Plafoniera in Lampada" in q[4] and "Parti rinominate: plafoniera → lampada" in q[4], q.join(" / "))
        s.finisci()
        # la sola andata, su una copia nuova
        let d2 = copiaSint()
        var s2 = nuovaSessione()
        s2.avviaEditor(argsEditor(d2, "Lampada"), root, @[("BCDD_EDITOR_PROVA_CLIC", vaiLampada & "@rin-ok|?esito")])
        let fine2 = attendi(s2.trace, "pagina 3", 60)
        sleep(500)
        raccogli(s2)
        let dopo = tuttoSint(d2)
        rec("AC-537", "un solo disegno in più dell'anteprima (una Ricarica): tre in tutto", fine2 and nDisegni(s2) == 3, $nDisegni(s2) & " " & cut(leggiSe(s2.trace), 400))
        rec("AC-537", "luce/Plafoniera.csc esiste e luce/Lampada.csc no; LuceScale riga 7 `    plafoniera  : Plafoniera` (spazi conservati); Corridoio riga 6 `    plafoniera : Plafoniera`",
          "luce/Plafoniera.csc" in dopo and "luce/Lampada.csc" notin dopo and rigaDi(d2, "luce/LuceScale.csc", 7) == "    plafoniera  : Plafoniera" and
          rigaDi(d2, "comuni/Corridoio.csc", 6) == "    plafoniera : Plafoniera" and rigaDi(d2, "luce/LuceScale.csc", 6) == "    pulsante : Pulsante", $nomiSint(d2))
        rec("AC-537", "nessun giornale né file di lavoro; `bcdd check --strict` dà lo stesso codice di prima", nomiSint(d2).allIt(not it.contains(".bcdd-rinomina") and not it.contains(".rinomina-")) and
          not fileExists(d2 / "luce" / ".bcdd-rinomina") and not fileExists(d2 / "comuni" / ".bcdd-rinomina") and codiceCheck(d2) == codice0, $codice0 & " " & $codiceCheck(d2))
        s2.finisci()
        discard dopoDiretta
      # ---- AC-538: si toglie la scelta di Corridoio
      block:
        let d = copiaSint()
        var s = nuovaSessione()
        s.avviaEditor(argsEditor(d, "Lampada"), root, @[("BCDD_EDITOR_PROVA_CLIC", vaiLampada & "@rin-p-Corridoio|?rin-sintesi|!rin-p-Corridoio|@rin-ok")])
        let fine = attendi(s.trace, "pagina 3", 60)
        sleep(500)
        raccogli(s)
        let q = sondeDi(s)
        rec("AC-538", "la sessione risponde", fine and q.len >= 2, $q.len & " " & cut(leggiSe(s.trace), 400))
        if q.len >= 2:
          rec("AC-538", "prima del clic su Rinomina la sintesi dice «Si rinomina anche 1 parte.» e la casella di Corridoio non è scelta", "Si rinomina anche 1 parte." in q[0] and "Si rinominano" notin q[0] and "scelto=false" in q[1], q[0] & " / " & q[1])
        rec("AC-538", "nessuna scrittura né nuova anteprima di `part` per Corridoio: solo l'anteprima di P7 (un comando con --csc Corridoio, senza --expect)", lanciPart(s).countIt("--csc Corridoio" in it) == 1 and lanciPart(s).filterIt("--csc Corridoio" in it).allIt("--expect" notin it), $lanciPart(s))
        rec("AC-538", "Corridoio riga 6 `    lampada : Plafoniera`; LuceScale come in AC-537", rigaDi(d, "comuni/Corridoio.csc", 6) == "    lampada : Plafoniera" and rigaDi(d, "luce/LuceScale.csc", 7) == "    plafoniera  : Plafoniera", rigaDi(d, "comuni/Corridoio.csc", 6))
        s.finisci()
      # ---- AC-539: solo la corrispondenza esatta (P3, P4, P6)
      block:
        let d = copiaSint()
        scriviEntita(d, "luce", "Scala", "    lampada2 : Lampada\n    faro : Lampada\n")
        scriviEntita(d, "luce", "Atrio", "    lampada : Lampada [2 .. 2]\n")
        scriviEntita(d, "luce", "Portico", "    lampada : Pulsante\n")
        var s = nuovaSessione()
        s.avviaEditor(argsEditor(d, "Lampada"), root, @[("BCDD_EDITOR_PROVA_CLIC", vaiLampada & "?rin-parti")])
        let fine = attendi(s.trace, "pagina 2", 60)
        sleep(500)
        raccogli(s)
        let q = sondeDi(s)
        rec("AC-539", "la sessione risponde", fine and q.len >= 1, $q.len & " " & cut(leggiSe(s.trace), 400))
        if q.len >= 1:
          let p = q[0]
          rec("AC-539", "le candidate sono Atrio, LuceScale e Corridoio, in quest'ordine (luce/Atrio.csc, luce/LuceScale.csc, comuni/Corridoio.csc); nessuna riga per Scala né per Portico",
            "(Atrio), luce/Atrio.csc" in p and p.find("(Atrio)") < p.find("(LuceScale)") and p.find("(LuceScale)") < p.find("(Corridoio)") and "(Scala)" notin p and "(Portico)" notin p, cut(p, 500))
        rec("AC-539", "la traccia non ha comandi `part` con --csc Scala o --csc Portico", lanciPart(s).len == 3 and lanciPart(s).allIt("--csc Scala" notin it and "--csc Portico" notin it), $lanciPart(s))
        s.finisci()
      # ---- AC-540: il nome nuovo c'è già in LuceScale: la sua candidata è in grigio, Corridoio si rinomina
      block:
        let d = copiaSint()
        let ls = readFile(d / "luce" / "LuceScale.csc").replace("    lampada  : Lampada\n", "    lampada  : Lampada\n    plafoniera : Pulsante\n")
        writeFile(d / "luce" / "LuceScale.csc", ls)
        var s = nuovaSessione()
        s.avviaEditor(argsEditor(d, "Lampada"), root, @[("BCDD_EDITOR_PROVA_CLIC", vaiLampada & "?rin-pb-LuceScale|!rin-p-LuceScale|!rin-p-Corridoio|@rin-ok|?esito")])
        let fine = attendi(s.trace, "pagina 3", 60)
        sleep(500)
        raccogli(s)
        let q = sondeDi(s)
        rec("AC-540", "la sessione risponde", fine and q.len >= 4, $q.len & " " & cut(leggiSe(s.trace), 400))
        if q.len >= 4:
          rec("AC-540", "la riga di LuceScale è in grigio, senza casella, con il messaggio di bcdd senza prefisso; Corridoio è scelta",
            "visibile" in q[0] and "plafoniera è già usato" in q[0] and "bcdd rename: " notin q[0] and "assente" in q[1] and "scelto=true" in q[2], q[0] & " / " & q[1] & " / " & q[2])
        rec("AC-540", "nessun `--expect` di parte per LuceScale; Corridoio rinominata; in LuceScale `lampada  : Plafoniera` resta col nome vecchio",
          lanciPart(s).filterIt("--expect" in it).allIt("--csc LuceScale" notin it) and rigaDi(d, "comuni/Corridoio.csc", 6) == "    plafoniera : Plafoniera" and
          rigaDi(d, "luce/LuceScale.csc", 7) == "    lampada  : Plafoniera" and fileExists(d / "luce" / "Plafoniera.csc") and not fileExists(d / "luce" / "Lampada.csc"), $lanciPart(s))
        s.finisci()
      # ---- AC-541: nessuna sezione per un connettore né per una sola maiuscola (P2)
      block:
        let d = copiaSint()
        var s = nuovaSessione()
        s.avviaEditor(argsEditor(d, "LuceScale"), root, @[("BCDD_EDITOR_PROVA_CLIC",
          "#c-Luce|@b-rinomina|=f-rin-nome:Lampadina|@rin-mostra|?rin-parti|@f-annulla|#alb:Lampada|@b-rinomina|=f-rin-nome:lampada|@rin-mostra|?rin-parti")])
        let fine = attendi(s.trace, "pagina 3", 60)
        sleep(500)
        raccogli(s)
        let q = sondeDi(s)
        rec("AC-541", "la sessione risponde", fine and q.len >= 2, $q.len & " " & cut(leggiSe(s.trace), 400))
        if q.len >= 2:
          rec("AC-541", "(a) Luce -> Lampadina e (b) Lampada -> lampada: nessuna sezione delle parti", "assente" in q[0] and "assente" in q[1], q.join(" / "))
        rec("AC-541", "(a) e (b): nessun comando `part` nella traccia; l'anteprima del connettore è quella di AC-444", lanciPart(s).len == 0 and "--dry-run --json csc Luce Lampadina" in lanciRen(s)[0], $lanciRen(s))
        s.finisci()
      # ---- AC-542: un passo di parte non riesce (involucro di prova: solo `part … --csc Corridoio --expect` parte con BCDD_RINOMINA_PROVA_ERRORE=0, ripristino riuscito)
      block:
        let d = copiaSint()
        var s = nuovaSessione()
        let w = readFile(s.bin / "bcdd_prova").replace("exec '", "case \"$*\" in *\"--csc Corridoio\"*\"--expect\"*) export BCDD_RINOMINA_PROVA_ERRORE=0;; esac\nexec '")
        writeFile(s.bin / "bcdd_prova", w)
        s.avviaEditor(argsEditor(d, "Lampada"), root, @[("BCDD_EDITOR_PROVA_CLIC", vaiLampada & "@rin-ok|?rin-esito|?rin-ricarica|!rin-ok")])
        let fine = attendi(s.trace, "pagina 3", 60)
        sleep(700)
        raccogli(s)
        let q = sondeDi(s)
        rec("AC-542", "la sessione risponde: tre disegni (apertura, anteprima, esito) e nessuna Ricarica automatica", fine and q.len >= 3 and nDisegni(s) == 3, $q.len & " " & $nDisegni(s) & " " & cut(leggiSe(s.trace), 500))
        if q.len >= 3:
          rec("AC-542", "il riquadro dice «Rinominata l'entità Lampada in Plafoniera; parti rinominate: 1 di 2. La parte lampada di Corridoio non è stata rinominata: …» e offre «Ricarica»",
            "Rinominata l'entità Lampada in Plafoniera; parti rinominate: 1 di 2. La parte lampada di Corridoio non è stata rinominata: " in q[0] and "«Rinomina la parte…»" in q[0] and "bcdd rename: " notin q[0] and "visibile Ricarica" in q[1], q[0] & " / " & q[1])
        rec("AC-542", "entità e parte di LuceScale rinominate; Corridoio riga 6 `    lampada : Plafoniera`; nessun giornale né file di lavoro",
          fileExists(d / "luce" / "Plafoniera.csc") and rigaDi(d, "luce/LuceScale.csc", 7) == "    plafoniera  : Plafoniera" and rigaDi(d, "comuni/Corridoio.csc", 6) == "    lampada : Plafoniera" and
          nomiSint(d).allIt(not it.contains(".bcdd-rinomina") and not it.contains(".rinomina-")) and not fileExists(d / "comuni" / ".bcdd-rinomina"), $nomiSint(d))
        s.finisci()
      # ---- AC-543: Corridoio cambia da fuori dopo l'anteprima: l'entità non si scrive, nessuna parte (P13, §8.5)
      block:
        let d = copiaSint()
        var s = nuovaSessione()
        let w = readFile(s.bin / "bcdd_prova").replace("exec '", "case \"$*\" in *\"--expect\"*\" entity \"*) printf '%s\\n' '-- modifica esterna' >> '" & d / "comuni" / "Corridoio.csc" & "';; esac\nexec '")
        writeFile(s.bin / "bcdd_prova", w)
        s.avviaEditor(argsEditor(d, "Lampada"), root, @[("BCDD_EDITOR_PROVA_CLIC", vaiLampada & "@rin-ok|?rin-esito|?rin-ricarica")])
        let fine = attendi(s.trace, "pagina 3", 60)
        sleep(700)
        raccogli(s)
        let q = sondeDi(s)
        rec("AC-543", "la sessione risponde", fine and q.len >= 2, $q.len & " " & cut(leggiSe(s.trace), 500))
        if q.len >= 2:
          rec("AC-543", "il riquadro ha il messaggio `cambiato` dell'entità e «Ricarica»", "cambiat" in q[0].toLowerAscii and "visibile Ricarica" in q[1], q[0] & " / " & q[1])
        rec("AC-543", "nessun comando `part` con --expect; l'entità non è rinominata (file com'erano più la modifica esterna)", lanciPart(s).filterIt("--expect" in it).len == 0 and
          fileExists(d / "luce" / "Lampada.csc") and readFile(d / "comuni" / "Corridoio.csc").endsWith("-- modifica esterna\n"), $lanciRen(s))
        s.finisci()
      # ---- AC-544: l'entità è approvata (B1 c): il riquadro di 8.3, nessuna sezione delle parti, nessun comando part
      block:
        let d = copiaSint()
        scriviEntita(d, "luce", "Atrio", "    luceScale : LuceScale\n")
        var s = nuovaSessione()
        s.avviaEditor(argsEditor(d, "LuceScale"), root, @[("BCDD_EDITOR_PROVA_CLIC", "#alb:LuceScale|@b-rinomina|=f-rin-nome:LuceScala|@rin-mostra|?rin-approvato|?rin-parti")])
        let fine = attendi(s.trace, "pagina 2", 60)
        sleep(500)
        raccogli(s)
        let q = sondeDi(s)
        rec("AC-544", "la sessione risponde", fine and q.len >= 2, $q.len & " " & cut(leggiSe(s.trace), 400))
        if q.len >= 2:
          rec("AC-544", "il riquadro è quello di 8.3 (contratto approvato) e non ha la sezione delle parti", "contratto approvato" in q[0] and "assente" in q[1], q.join(" / "))
        rec("AC-544", "nessun comando `part` nella traccia", lanciRen(s).len == 1 and lanciPart(s).len == 0, $lanciRen(s))
        s.finisci()
      # ---- AC-546: regressione dei criteri di prima (in questa suite); `src/` e le prove di `bcdd rename` non si toccano (git diff --stat, a mano)
      block:
        var tutti = true
        var quali: seq[string]
        for n in concat(toSeq(443 .. 451), toSeq(473 .. 475)):
          let a = "AC-" & $n
          if a notin acTotal or acPass[a] != acTotal[a]:
            tutti = false
            quali.add a
        rec("AC-546", "AC-443…AC-451 e AC-473…AC-475 verdi", tutti, quali.join(" "))
    # ---- il codice: nessun timer, nessuna rete, nessun innerHTML nella parte nuova; i testi nelle due lingue; la rinomina non entra in Torna indietro
    block:
      let js = readFile(root / "editor" / "pagina" / "pagina.js")
      let i0 = js.find("// ---- : «Rinomina")
      let i1 = js.find("// ---- l'ultima cosa")
      let parte = if i0 >= 0 and i1 > i0: js[i0 ..< i1] else: ""
      rec("AC-450", "la parte della pagina per la rinomina non usa innerHTML, timer, rete né il menu del tasto destro", parte.len > 3000 and "innerHTML" notin parte and "setTimeout" notin parte and
        "setInterval" notin parte and "fetch(" notin parte and "XMLHttpRequest" notin parte and "contextmenu" notin parte, $parte.len)
      let tj = readFile(root / "editor" / "pagina" / "testi.js")
      rec("AC-450", "i testi nuovi ci sono nelle due lingue", tj.count("\"rinom_approvato\"") == 2 and tj.count("\"giornale_avviso\"") == 2 and tj.count("\"b_rinomina_posto\"") == 2 and
        tj.count("\"rinom_sporco_si\"") == 2, "")
      let fin = readFile(root / "editor" / "edfinestra.nim")
      let k0 = fin.find("proc eseguiRinomina(")
      let k1 = fin.find("proc alCambioFuoco(")
      let blocchi = if k0 >= 0 and k1 > k0: fin[k0 ..< k1] else: ""
      rec("AC-445", "la rinomina non entra in «Torna indietro» (ultima e descrUltima si svuotano), non lancia save, né timer né osservatori", blocchi.len > 1500 and "ultima = @[]" in blocchi and
        "\"save\"" notin blocchi and "timeout" notin blocchi and "monitor" notin blocchi.toLowerAscii and "\"rename\"" in blocchi, $blocchi.len)

# 080:9:2 AC-547: minimo e massimo uguali si mostrano e si scrivono nella forma breve `[n]`
block:
  let raw = "ENTITY Banco VERSION 0.1\n  PURPOSE \"b\"\n  COMPOSED OF\n    a : Sensore [4 .. 4]\n    b : Sensore [1 .. 4]\n    c : Sensore [4]\nEND\n"
  let dd = newWd0()
  writeFile(dd / "Banco.csc", raw)
  let jb = jsonDi(@["Banco.csc"], dd)
  var err = ""
  let q1 = postoDiRiga("  a : B [4 .. 4]")
  let q2 = postoDiRiga("  a : B [4]")
  let q3 = postoDiRiga("  a : B [1 .. 4]")
  let q4 = postoDiRiga("  a : B [x]")
  rec("AC-547", "postoDiRiga legge `[4]` e `[4 .. 4]` con la stessa molteplicità breve `4`, `[1 .. 4]` com'è, `[x]` non la legge",
    q1.ok and q1.molt == "4" and q2.ok and q2.molt == "4" and q3.ok and q3.molt == "1 .. 4" and not q4.ok, $(q1, q2, q3, q4))
  rec("AC-547", "moltScritta: `4 .. 4` e `4` diventano `4`; `2 .. 3` resta; \"\" resta", moltScritta("4 .. 4") == "4" and moltScritta("4") == "4" and moltScritta("2 .. 3") == "2 .. 3" and moltScritta("") == "", "")
  let c1 = cambiaMolteplicita(raw, jb, "Banco", "b", "3 .. 3", err)
  rec("AC-547", "cambiaMolteplicita con minimo e massimo uguali scrive `[3]`", err == "" and c1 == raw.replace("b : Sensore [1 .. 4]", "b : Sensore [3]"), err & c1)
  let c2 = cambiaMolteplicita(raw, jb, "Banco", "a", "2 .. 3", err)
  rec("AC-547", "con minimo e massimo diversi resta `[m .. n]`", err == "" and c2 == raw.replace("a : Sensore [4 .. 4]", "a : Sensore [2 .. 3]"), err & c2)
  let ag = aggiungiParte(raw, jb, "Banco", "d", "Sensore", err, "5 .. 5")
  rec("AC-547", "aggiungiParte con copie uguali scrive `d : Sensore [5]`", err == "" and "    d : Sensore [5]\n" in ag and "[5 .. 5]" notin ag, err & ag)

block:
  let luce = root / "prove" / "f3" / "luce"
  if not xvfbOk: senzaXvfb("AC-548", "sessione con Xvfb")
  else:
    # la parte con `[4 .. 4]` nel file si mostra `[4]`; il modulo delle copie parte da 4 e 4; scrivere 2 e 2 dà `[2]`, poi 2 e 3 dà `[2 .. 3]`
    block:
      let d = copiaCartella(luce)
      writeFile(d / "LuceScale.csc", readFile(d / "LuceScale.csc").replace("lampada  : Lampada", "lampada : Lampada [4 .. 4]"))
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC",
        "@t-dentro|*.parte-et|#p-lampada|@b-copie|!f-copie-da|!f-copie-a|=f-copie-da:2|=f-copie-a:2|@f-ok|#p-lampada|@b-copie|!f-copie-da|=f-copie-a:3|@f-ok")])
      let fine = attendi(s.trace, "pagina 3", 40)
      sleep(300)
      raccogli(s)
      let q = sondeDi(s)
      rec("AC-548", "la sessione risponde e disegna tre volte", fine and q.len >= 4, $q.len & " " & cut(leggiSe(s.trace), 400))
      if q.len >= 4:
        rec("AC-548", "all'apertura la parte è `lampada [4]` (il file ha `[4 .. 4]`); il modulo parte da 4 e 4", "lampada [4]" in q[0] and "[4 .. 4]" notin q[0] and "valore=4" in q[1] and "valore=4" in q[2], $q)
      rec("AC-548", "la pagina dopo 2 e 2 mostra `lampada [2]`; dopo 2 e 3 `lampada [2 .. 3]`",
        "lampada [2]" in paginaN(s, 2) and "[2 .. 2]" notin paginaN(s, 2) and "lampada [2 .. 3]" in paginaN(s, 3), "")
      rec("AC-548", "il file ha `lampada : Lampada [2 .. 3]` dopo il secondo cambio", "    lampada : Lampada [2 .. 3]\n" in readFile(d / "LuceScale.csc"), readFile(d / "LuceScale.csc"))
      s.finisci()
    # «+ Parte» con 4 e 4 scrive `s2 : Lampada [4]`
    block:
      let d = copiaCartella(luce)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC", "@t-dentro|@b-parte|=f-parte:s2|=f-tipo:Lampada|=f-copie-da:4|=f-copie-a:4|@f-ok")])
      let fine = attendi(s.trace, "pagina 2", 30)
      sleep(300)
      raccogli(s)
      rec("AC-548", "con 4 e 4 LuceScale.csc ha `    s2 : Lampada [4]` e non `[4 .. 4]`, un solo save", fine and "    s2 : Lampada [4]\n" in readFile(d / "LuceScale.csc") and "[4 .. 4]" notin readFile(d / "LuceScale.csc") and
        azioniLanci(s).count("save") == 1, $azioniLanci(s))
      s.finisci()

# 080:9:0 AC-477 (punti 2 e 4): le copie di una parte si scrivono e si cambiano; lo stesso connettore pubblico va a più parti
block:
  let d = tmpBase / "w25"
  createDir d
  writeFile(d / "Sensore.csc", "ENTITY Sensore VERSION 0.1\n  PURPOSE \"s\"\nEND\n")
  writeFile(d / "Banco.csc", "ENTITY Banco VERSION 0.1\n  PURPOSE \"b\"\n  COMPOSED OF\n    a : Sensore [1 .. 4]\n    b:Sensore\nEND\n")
  let jb = jsonDi(@["--dir", ".", "Banco.csc"], d)
  let raw = readFile(d / "Banco.csc")
  var err = ""
  let cambiata = cambiaMolteplicita(raw, jb, "Banco", "a", "2 .. 2", err)
  rec("AC-477", "cambiare le copie riscrive solo la riga del posto, con gli spazi canonici", err == "" and cambiata == raw.replace("a : Sensore [1 .. 4]", "a : Sensore [2]"), err)
  let tolta = cambiaMolteplicita(raw, jb, "Banco", "a", "", err)
  let nuovaB = cambiaMolteplicita(raw, jb, "Banco", "b", "4 .. 4", err)
  rec("AC-477", "toglierle e scriverle dove non c'erano (b:Sensore diventa b : Sensore [4], D-430)", tolta == raw.replace(" [1 .. 4]", "") and nuovaB == raw.replace("b:Sensore", "b : Sensore [4]"), nuovaB)
  var e2 = ""
  discard cambiaMolteplicita(raw, jb, "Banco", "a", "1 .. 4", e2)
  var e3 = ""
  discard cambiaMolteplicita(raw, jb, "Banco", "zz", "1 .. 4", e3)
  rec("AC-477", "stesse copie o parte che non c'è: rifiutato e nessun testo", e2.len > 0 and e3.len > 0, e2 & " | " & e3)
  rec("AC-477", "validazione come E19: vuoti ok; uno solo, punto, segno, massimo 0, massimo < minimo rifiutati; 0..1, 4..4 ok",
    validaMolteplicita("", "") == "" and validaMolteplicita("4", "") != "" and validaMolteplicita("", "4") != "" and validaMolteplicita("1.5", "2") != "" and
    validaMolteplicita("-1", "2") != "" and validaMolteplicita("0", "0") != "" and validaMolteplicita("3", "2") != "" and validaMolteplicita("0", "1") == "" and
    validaMolteplicita("4", "4") == "", "")

block:
  let luce = root / "prove" / "f3" / "luce"
  if not xvfbOk: senzaXvfb("AC-477", "sessione con Xvfb")
  else:
    # nel modulo «+ Parte»: un solo numero e massimo minore del minimo sono rifiutati nel modulo (niente scritto); poi 2..4 scrive `s2 : Lampada [2 .. 4]`
    block:
      let d = copiaCartella(luce)
      let prima = fotografia(d)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC",
        "@t-dentro|@b-parte|=f-parte:s2|=f-tipo:Lampada|=f-copie-da:4|@f-ok|?f-err|=f-copie-a:3|@f-ok|?f-err|=f-copie-da:2|=f-copie-a:4|@f-ok")])
      let fine = attendi(s.trace, "pagina 2", 30)
      sleep(300)
      raccogli(s)
      let q = sondeDi(s)
      rec("AC-477", "un solo numero o massimo minore: il modulo lo dice e non scrive", q.len >= 2 and "per 4 copie scrivi da 4 a 4" in q[0] and "non può essere minore del minimo" in q[1], $q)
      rec("AC-477", "con 2 e 4: LuceScale.csc ha `    s2 : Lampada [2 .. 4]` e un solo save", fine and "    s2 : Lampada [2 .. 4]\n" in readFile(d / "LuceScale.csc") and
        azioniLanci(s).count("save") == 1 and readFile(d / "Lampada.csc") == readFile(luce / "Lampada.csc"), $azioniLanci(s))
      discard prima
      s.finisci()
    # sulla parte puntata: «Copie della parte…» cambia, poi toglie; Torna indietro rimette il cambio
    block:
      let d = copiaCartella(luce)
      writeFile(d / "LuceScale.csc", readFile(d / "LuceScale.csc").replace("lampada  : Lampada", "lampada : Lampada [1 .. 2]"))
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC",
        "@t-dentro|#p-lampada|@b-copie|!f-copie-da|=f-copie-da:3|=f-copie-a:5|@f-ok|#p-lampada|@b-copie|=f-copie-da:|=f-copie-a:|@f-ok|@b-annulla|@f-ok")])
      let fine = attendi(s.trace, "pagina 4", 40)
      sleep(300)
      raccogli(s)
      let q = sondeDi(s)
      rec("AC-477", "il modulo parte dalle copie di adesso (1 e 2)", q.len >= 1 and "valore=1" in q[0], $q)
      rec("AC-477", "cambiare: la pagina mostra `lampada [3 .. 5]`, togliere: non più; Torna indietro lo rimette", fine and "[3 .. 5]" in paginaN(s, 2) and "[3 .. 5]" notin paginaN(s, 3) and "[3 .. 5]" in paginaN(s, 4), "")
      rec("AC-477", "dopo Torna indietro il file ha `    lampada : Lampada [3 .. 5]`", "    lampada : Lampada [3 .. 5]\n" in readFile(d / "LuceScale.csc"), readFile(d / "LuceScale.csc"))
      s.finisci()
    # lo stesso connettore a due parti: Pressione (già a pulsante) va anche a lampada; i due fili ci sono; scollegarne uno lascia l'altro
    block:
      let d = copiaCartella(luce)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC",
        "@t-dentro|!b-passa|@b-passa|=f-passa:OFFERS Pressione|?f-parte|=f-parte:lampada|@f-ok|?pas-Pressione-pulsante|?pas-Pressione-lampada|#pas-Pressione-lampada|@b-togli|@f-ok")])
      let fine = attendi(s.trace, "pagina 3", 40)
      sleep(300)
      raccogli(s)
      let q = sondeDi(s)
      rec("AC-477", "con Pressione già affidato a pulsante il bottone è acceso e propone solo lampada", q.len >= 2 and "acceso" in q[0] and "lampada" in q[1] and "pulsante" notin q[1], $q)
      rec("AC-477", "dopo l'affido i fili per pulsante e per lampada ci sono tutti e due", q.len >= 4 and "visibile" in q[2] and "visibile" in q[3], $q)
      rec("AC-477", "scollegare lampada toglie la riga solo da Lampada.csc: Pulsante.csc ha ancora OFFERS Pressione", fine and readFile(d / "Lampada.csc") == readFile(luce / "Lampada.csc") and
        "  OFFERS Pressione\n" in readFile(d / "Pulsante.csc") and azioniLanci(s).count("save") == 2, $azioniLanci(s))
      s.finisci()

# 080:9:1 AC-478: «Sposta prima» / «Sposta dopo» scambiano la riga della parte con la vicina dello stesso gruppo
block:
  let d = tmpBase / "w25b"
  createDir d
  writeFile(d / "Sensore.csc", "ENTITY Sensore VERSION 0.1\n  PURPOSE \"s\"\nEND\n")
  const kit = "ENTITY Kit VERSION 0.1\n  PURPOSE \"k\"\n  COMPOSED OF\n    a : Sensore\n    b : Sensore [1 .. 2]\n    # nota\n    c : Sensore\n" &
    "  VARIANT D = x\n  COMPOSED OF\n    d : Sensore\n    e : Sensore\n  VARIANT D = y\n  COMPOSED OF\n    f : Sensore\nEND\n"
  writeFile(d / "Kit.csc", kit)
  let jk = jsonDi(@["--dir", ".", "Kit.csc"], d)
  proc scambia(parte: string, riga: int, prima: bool): (string, string) =
    var err = ""
    let r = scambiaParti(kit, jk, "Kit", parte, riga, prima, err)
    (r, err)
  let (r1, e1) = scambia("b", 5, true)
  rec("AC-478", "b prima: scambia con a, la molteplicità segue la sua riga, il resto non cambia",
    e1 == "" and r1 == kit.replace("    a : Sensore\n    b : Sensore [1 .. 2]\n", "    b : Sensore [1 .. 2]\n    a : Sensore\n"), r1)
  let (r2, e2) = scambia("b", 5, false)
  rec("AC-478", "b dopo: scambia con c oltre il commento, il commento resta alla riga 6",
    e2 == "" and r2.splitLines()[4] == "    c : Sensore" and r2.splitLines()[5] == "    # nota" and r2.splitLines()[6] == "    b : Sensore [1 .. 2]" and r2.len == kit.len, r2)
  let (_, e3) = scambia("a", 4, true)
  let (_, e4) = scambia("c", 7, false)
  let (_, e5) = scambia("d", 10, true)
  let (_, e6) = scambia("e", 11, false)
  let (r7, e7) = scambia("d", 10, false)
  rec("AC-478", "primo e ultimo del gruppo: rifiutati; non si passa da un segmento VARIANT all'altro; dentro il segmento si scambia",
    e3.len > 0 and e4.len > 0 and e5.len > 0 and e6.len > 0 and e7 == "" and r7 == kit.replace("    d : Sensore\n    e : Sensore\n", "    e : Sensore\n    d : Sensore\n"), $[e3, e4, e5, e6])
  let mk = buildBanco("w25b", @[("Kit.csc", jk), ("Sensore.csc", jsonDi(@["--dir", ".", "Sensore.csc"], d))])
  var segs: seq[int]
  for e in mk["entita"]:
    if e["nome"].getStr == "Kit":
      for p in e["parti"]: segs.add p["segmento"].getInt
  rec("AC-478", "il modello dà a ogni parte il suo gruppo", segs == @[0, 0, 0, 1, 1, 2], $segs)

block:
  let luce = root / "prove" / "f3" / "luce"
  if not xvfbOk: senzaXvfb("AC-478", "sessione con Xvfb")
  else:
    # nel Banco: la parte puntata resta puntata dopo lo scambio; primo/ultimo spenti; Torna indietro rimette l'ordine
    block:
      let d = copiaCartella(luce)
      let prima = readFile(d / "LuceScale.csc")
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC",
        "@t-dentro|#p-pulsante|!b-sposta-prima|!b-sposta-dopo|@b-sposta-dopo|!b-sposta-prima|!b-sposta-dopo|@b-annulla|@f-ok")])
      let fine = attendi(s.trace, "pagina 3", 40)
      sleep(300)
      raccogli(s)
      let q = sondeDi(s)
      rec("AC-478", "il primo ha «Sposta prima» spento e «Sposta dopo» acceso; dopo lo scambio è l'ultimo, e resta puntato",
        q.len >= 4 and "spento" in q[0] and "acceso" in q[1] and "acceso" in q[2] and "spento" in q[3], $q)
      rec("AC-478", "dopo Torna indietro il file è come prima, e in mezzo le due righe erano scambiate (due save per lo scambio e l'annullo)",
        fine and readFile(d / "LuceScale.csc") == prima and azioniLanci(s).count("save") == 2, $azioniLanci(s))
      s.finisci()
    block:
      let d = copiaCartella(luce)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_CLIC", "@t-dentro|#p-pulsante|@b-sposta-dopo")])
      let fine = attendi(s.trace, "pagina 2", 30)
      sleep(300)
      raccogli(s)
      let ls = readFile(d / "LuceScale.csc").splitLines()
      rec("AC-478", "Sposta dopo scambia le due righe di LuceScale.csc e nient'altro", fine and ls[5] == "    lampada  : Lampada" and ls[6] == "    pulsante : Pulsante" and
        readFile(d / "LuceScale.csc").len == readFile(luce / "LuceScale.csc").len, readFile(d / "LuceScale.csc"))
      s.finisci()
    # entità approvata: rifiutato, niente scritto
    block:
      let d = copiaCartella(luce)
      writeFile(d / "Saldata2.csc", "ENTITY Saldata2 VERSION 0.1\n  PURPOSE \"Con una promessa approvata\"\n  COMPOSED OF\n    a : Pulsante\n    b : Lampada\n" &
        "  GUARANTEE s1 STATUS RATIFIED BY D-1: VERBAL \"Fa quello che deve\"\n                VERIFY BY INSPECTION \"il rapporto\"\nEND\n")
      let prima = fotografia(d)
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "Saldata2"], root, @[("BCDD_EDITOR_PROVA_CLIC", "@t-dentro|#p-a|@b-sposta-dopo")])
      let fine = attendi(s.trace, "pagina 2", 30)
      sleep(300)
      raccogli(s)
      let pag = paginaN(s, 2)
      rec("AC-478", "entità con righe approvate: «ha righe approvate: l'ordine delle parti non si può cambiare», nessun save, file uguali",
        fine and "ha righe approvate: l'ordine delle parti non si può cambiare" in pag and azioniLanci(s).count("save") == 0 and fotografia(d) == prima, cut(pag[max(0, pag.len - 300) .. ^1]))
      s.finisci()

  # ==== AC-479: le voci degli elenchi vanno a capo e non si sovrappongono (editor 1.0-beta.4: nel modulo «+ Connettore pubblico» le descrizioni su due righe finivano le une sulle altre) ====
  # Finestra stretta (520x700, BCDD_EDITOR_PROVA_DIM): il modulo ha altezza limitata e l'elenco non entra. Caso dell'operatore congelato in editor/prove/w26/AudioMeterNet.
  # La misura è geometrica (getBoundingClientRect): nessuna voce sopra la seguente, nessun testo oltre la casella della voce; `++` scansiona tutta la pagina.
  block w26:
    proc sessioneListe(lingua, clic: string): seq[string] =
      let d = copiaCartella(root / "editor" / "prove" / "w26" / "AudioMeterNet")
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", lingua, "--dir", d, "AudioMeterNet"], root, @[("BCDD_EDITOR_PROVA_DIM", "520x700"), ("BCDD_EDITOR_PROVA_CLIC", clic)])
      discard attendi(s.trace, "sonda Q:++", 25)
      sleep(300)
      raccogli(s)
      result = leggiSe(s.trace).splitLines().filterIt("sonda Q:" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])
      s.finisci()
    for lingua in ["en", "it"]:
      let so = sessioneListe(lingua, "@b-pubblico|+.lista-csc .voce-csc|++")
      let altezze = (if so.len > 0 and "altezze=" in so[0]: so[0][so[0].find("altezze=") + 8 .. ^1].split(',').mapIt(parseInt(it)) else: @[])
      rec("AC-479", "«+ Connettore pubblico» (" & lingua & ", 520 px): 5 voci, nessuna sovrapposta né tagliata",
        so.len >= 2 and "voci=5 sovrapposte=0 tagliate=0" in so[0], $so)
      rec("AC-479", "«+ Connettore pubblico» (" & lingua & "): la voce con la descrizione lunga è più alta delle altre (va a capo, non si schiaccia)",
        altezze.len == 5 and altezze.max >= 30, $altezze)
      rec("AC-479", "«+ Connettore pubblico» (" & lingua & "): la scansione della pagina non trova voci sovrapposte né testo fuori casella", so.len >= 2 and so[^1] == "++ 0", $so)
    for (nome, clic) in [("Metti dentro", "@b-metti|++"), ("Collega a", "@b-collega|++"), ("Sposta in", "@b-sposta|++"), ("Rinomina", "@b-rinomina|++")]:
      let so = sessioneListe("en", clic)
      rec("AC-479", "«" & nome & "» (520 px): la scansione della pagina non trova voci sovrapposte né testo fuori casella", so.len == 1 and so[0] == "++ 0", $so)

  # ==== AC-480: dopo Accetta e Scarta la lista di Completa resta dov'era (con WebView2 tornava in cima a ogni scelta) ====
  # Dieci proposte (editor/prove/w26/risposte/lunga.json, LLM finto, mai il bcdd di release). `_SEL:50` scorre a metà, `<SEL>#id` legge scrollTop e la
  # posizione del bottone, `-` fa forzare il layout a ogni svuota(): è il modo di riprodurre sotto WebKitGTK il ricalcolo a metà ridisegno che
  # su WebView2 riporta il contenitore in cima. Senza `-` la prova misura il caso normale; con `-` la correzione (ricordare e rimettere lo scorrimento).
  block w25scorrimento:
    proc sessioneScorri(larghezza: int, contenitore, forza: string): seq[string] =
      let d = newWd0()
      copyFile(root / "prove" / "f2" / "refine" / "Luce.csc", d / "Luce.csc")
      writeFile(d / "Lampada.csc", "ENTITY Lampada VERSION 0.1\n  PURPOSE \"La lampada\"\n  OFFERS Luce\nEND\n")
      var s = nuovaSessione()
      createDir s.dir / "aux"
      let rf = root / "prove" / "f2" / "refine"
      let voce = contenitore & ">#c-acc-p6"
      let clic = "#c-Luce|@b-completa|_" & contenitore & ":50|<" & voce & "|" & forza & "@c-acc-p6|<" & voce & "|@c-sca-p7|<" & voce & "|_" & contenitore & ":100|<" & voce & "|@c-acc-p10|<" & voce
      s.avviaEditor(@["--dir", d, "Lampada"], root, @[("BCDD_LLM", root / "prove" / "f2" / "ULlmFinto.sh"), ("BCDD_ATTESA_LLM", "30"),
        ("BCDD_ORA", "2026-10-16T18:00:00+02:00"), ("BCDD_REGISTRO", s.dir / "chiamate.tsv"), ("BCDD_FINTO_CONTA", s.dir / "aux" / "conta"),
        ("BCDD_FINTO_RISPOSTA", root / "editor" / "prove" / "w26" / "risposte" / "lunga.json"), ("BCDD_EDITOR_PROVA_DIM", $larghezza & "x700"),
        ("BCDD_EDITOR_PROVA_CLIC", clic)])
      discard attendi(s.trace, "sonda Q:<" & voce & " scrollTop", 40)
      sleep(2500)
      raccogli(s)
      result = leggiSe(s.trace).splitLines().filterIt("sonda Q:<" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])
      s.finisci()
    proc scrollTopDi(riga: string): int =
      let a = riga.find("scrollTop=")
      if a < 0: return -1
      parseInt(riga[a + 10 .. ^1].split(' ')[0])
    for (nome, larghezza, contenitore, forza) in [("finestra larga, caso normale", 1200, "#scheda", ""), ("finestra larga, layout forzato a ogni svuota", 1200, "#scheda", "-|"),
        ("finestra stretta (800 px: scorre la fascia), layout forzato", 800, ".colonne", "-|")]:
      let so = sessioneScorri(larghezza, contenitore, forza)
      # so: [dopo lo scorrimento, dopo Accetta, dopo Scarta, dopo lo scorrimento in fondo, dopo Accetta in fondo]
      let t = so.mapIt(scrollTopDi(it))
      rec("AC-480", nome & ": la lista era scorsa a metà prima di decidere", t.len == 5 and t[0] > 100, $so)
      rec("AC-480", nome & ": Accetta e Scarta lasciano lo scorrimento com'era", t.len == 5 and t[1] == t[0] and t[2] == t[0], $so)
      rec("AC-480", nome & ": anche in fondo alla lista (Accetta)", t.len == 5 and t[3] > t[0] and t[4] == t[3], $so)

  # ==== AC-681: scegliere un elemento nella tela non riporta lo scorrimento in cima; AC-682: il riquadro «da approvare» si riduce e si riapre ====
  # Finestra bassa (330 px) sulla cartella `prove/f3/luce`: la tela di LuceScale (vista dentro) scorre. `_#tela-scroll:50` scorre a metà, `#p-pulsante` sceglie la parte.
  block w38:
    proc sessione38(altezza: int, clic, fine: string): seq[string] =
      let d = copiaCartella(root / "prove" / "f3" / "luce")
      var s = nuovaSessione()
      s.avviaEditor(@["--dir", d, "LuceScale"], root, @[("BCDD_EDITOR_PROVA_DIM", "1200x" & $altezza), ("BCDD_EDITOR_PROVA_CLIC", clic)])
      discard attendi(s.trace, "sonda Q:" & fine, 40)
      sleep(500)
      raccogli(s)
      result = leggiSe(s.trace).splitLines().filterIt("sonda Q:" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])
      s.finisci()
    proc scrollDi(riga: string): int =
      let a = riga.find("scrollTop=")
      if a < 0: return -1
      parseInt(riga[a + 10 .. ^1].split(' ')[0])
    let q = sessione38(330, "@t-dentro|_#tela-scroll:50|<#tela-scroll|#p-pulsante|<#tela-scroll|@t-fuori|<#tela-scroll|?FINE", "FINE")
    # q: [dopo lo scorrimento, prima, dopo la scelta, dopo il cambio di vista, FINE]
    rec("AC-681", "la tela era scorsa a metà prima di scegliere (scrollTop > 0)", q.len >= 4 and scrollDi(q[0]) > 20 and scrollDi(q[1]) == scrollDi(q[0]), $q)
    rec("AC-681", "scegliere una parte nella tela lascia lo scorrimento com'era", q.len >= 4 and scrollDi(q[2]) == scrollDi(q[1]), $q)
    let r = sessione38(700, "?b-approva-riduci|@b-approva-riduci|?b-approva-riduci|?scheda-approva|@b-approva-riduci|?b-approva-riduci|?scheda-approva|?FINE", "FINE")
    rec("AC-682", "il riquadro «da approvare» ha il bottone «Riduci»; premuto diventa «Riapri» e il riquadro dice «Approvazione ridotta»; premuto di nuovo torna com'era",
      r.len >= 6 and r[0].endsWith("visibile Riduci") and r[1].endsWith("visibile Riapri") and "Approvazione ridotta" in r[2] and r[3].endsWith("visibile Riduci") and "Approvazione ridotta" notin r[4], $r)

  # ==== AC-481..AC-489: l'indicatore di maturità ====
  # Il livello e i conteggi li calcola il modello (`maturita` in edmodello.nim) dai soli dati di `check --json`; la pagina mostra il segno (○ ◔ ◑ ●) dopo il nome.
  # Casi congelati in editor/prove/w25/ (copie congelate, mai casi vivi). `;SELETTORE` e `;;` sono le sonde della pagina di prova.
  block w25maturita:
    let m25 = root / "editor" / "prove" / "w25"
    proc mat(d, file, nome: string): JsonNode =
      ## il campo `maturita` del connettore o dell'entità `nome` nel modello del Banco, o nil
      let j = jsonDi(@["--dir", ".", file], d)
      if j.isNil: return nil
      let m = buildBanco("w25", @[(file, j)])
      for k in ["csc", "entita"]:
        for v in m[k]:
          if v["nome"].getStr == nome: return v["maturita"]
    proc cod(m: JsonNode): string =
      if m.isNil: "nil" else: m["livello"].getStr & " A=" & $m["A"].getInt & " D=" & $m["D"].getInt & " U=" & $m["U"].getInt & " F=" & $m["F"].getInt & " V=" & $m["V"].getInt & " X=" & $m["X"].getInt
    proc cartellaMat(sotto: string, extra: openArray[(string, string)] = []): string =
      result = copiaCartella(m25 / sotto)
      regProva(result, [5])
      for (n, c) in extra: writeFile(result / n, c)
    proc contenuti(d: string): string =
      for f in sorted(toSeq(walkFiles(d / "*.csc"))): result.add readFile(f)
    proc senzaSegno(s: string): bool = not (s.contains("○") or s.contains("◔") or s.contains("◑") or s.contains("●"))
    proc ospite(csc: string): (string, string) = ("Ospite.csc", "ENTITY Ospite VERSION 0.1\n  PURPOSE \"Ospita il connettore\"\n  OFFERS " & csc & "\nEND\n")
    proc sessMat(d: string, args: seq[string], clic, attesa: string, extra: seq[(string, string)] = @[]): (Sess, seq[string]) =
      var s = nuovaSessione()
      let (lg, resto) = (if args.len >= 2 and args[0] == "--lang": (args[0 .. 1], args[2 .. ^1]) else: (@[], args))
      s.avviaEditor(lg & @["--dir", d] & resto, root, extra & @[("BCDD_EDITOR_PROVA_CLIC", clic)])
      discard attendi(s.trace, attesa, 40)
      sleep(400)
      raccogli(s)
      result = (s, sondeDi(s))
    # --- AC-481: lo scheletro di `bcdd new` e un'entità di sola struttura sono Vuoti
    block:
      let d = newWd0()
      discard runBcdd(@["new", "Nuovo"], d)
      copyFile(m25 / "uno" / "Vuota.csc", d / "Vuota.csc")
      rec("AC-481", "modello: lo scheletro di `bcdd new Nuovo` è vuoto, A=D=U=0", cod(mat(d, "Nuovo.csc", "Nuovo")) == "vuoto A=0 D=0 U=0 F=0 V=0 X=0", cod(mat(d, "Nuovo.csc", "Nuovo")))
      rec("AC-481", "modello: l'entità con OFFERS, due parti e una storia è vuota", cod(mat(d, "Vuota.csc", "Vuota")) == "vuoto A=0 D=0 U=0 F=0 V=0 X=0", cod(mat(d, "Vuota.csc", "Vuota")))
      var (s, q) = sessMat(d, @["Vuota"], "#alb:Vuota|?scheda-mat|~scheda-mat|#c-Nuovo|?scheda-mat|;#tela .mat", "sonda Q:;#tela")
      rec("AC-481", "pagina: riepilogo dell'entità con «Nessuna promessa…» e ○; del connettore con «Nessuna riga di contratto…»",
        q.len >= 4 and "Maturità: ○ Vuota" in q[0] and "Nessuna promessa: i connettori e le parti non sono righe da approvare." in q[0] and "Maturità: ○ Vuoto" in q[2] and
        "Nessuna riga di contratto: solo l'intestazione e lo scopo." in q[2] and "Righe di contratto" notin q[2], $q)
      rec("AC-481", "pagina: sul Banco il segno ○ sta dopo il nome Nuovo, grigio (classe mat-vuoto), con il testo breve", q.len >= 4 and "Nuovo/○/vuoto/" in q[3] and "Connettore: Vuoto. Righe approvate (contratto): 0; da approvare: 0" in q[3], $q)
      s.finisci()
    # --- AC-482: bozza, due livelli di righe, promessa su due righe contata una volta
    block:
      let d = cartellaMat("bozza", [ospite("Bozza")])
      rec("AC-482", "modello: EVENT, STATE e due promesse (una su due righe) = bozza, A=0, D=4; formali 1, a parole 1", cod(mat(d, "Bozza.csc", "Bozza")) == "bozza A=0 D=4 U=0 F=1 V=1 X=0", cod(mat(d, "Bozza.csc", "Bozza")))
      var (s, q) = sessMat(d, @["Ospite"], "#c-Bozza|?scheda-mat", "sonda Q:scheda-mat")
      rec("AC-482", "pagina: «Maturità: ◔ Bozza», «0 approvate, 4 da approvare», «1 formale, 1 a parole»",
        q.len >= 1 and "Maturità: ◔ Bozza" in q[0] and "Righe di contratto: 0 approvate, 4 da approvare" in q[0] and "Promesse e presupposti: 1 formale, 1 a parole" in q[0], $q)
      s.finisci()
    # --- AC-483: STATUS RATIFIED BY con una riga da approvare: in parte approvato, A=6 D=2 (Prova.csc)
    block:
      let d = cartellaMat("parte", [ospite("Prova")])
      rec("AC-483", "modello: TYPE, STATE, EVENT, DEFINE K, storia e g1 approvati; K2 e g2 da approvare = parte, A=6, D=2", cod(mat(d, "Prova.csc", "Prova")) == "parte A=6 D=2 U=0 F=1 V=1 X=0", cod(mat(d, "Prova.csc", "Prova")))
      var (s, q) = sessMat(d, @["Ospite"], "#c-Prova|?scheda-mat|;.mat", "sonda Q:;.mat")
      rec("AC-483", "pagina (it): «Maturità: ◑ In parte approvato», «6 approvate, 2 da approvare», segno ◑ con il testo breve",
        q.len >= 2 and "Maturità: ◑ In parte approvato" in q[0] and "Righe di contratto: 6 approvate, 2 da approvare" in q[0] and "Promesse e presupposti: 1 formale, 1 a parole" in q[0] and
        "Prova/◑/parte/" in q[1] and "Connettore: In parte approvato. Righe approvate (contratto): 6; da approvare: 2" in q[1], $q)
      s.finisci()
      # AC-488: gli stessi dati in inglese, con i testi esatti della colonna English
      var (s2, q2) = sessMat(d, @["--lang", "en", "Ospite"], "#alb:Ospite|?scheda-mat|;#albero .mat|#c-Prova|?scheda-mat|;.mat", "sonda Q:;.mat")
      rec("AC-488", "en: entità vuota «Maturity: ○ Empty» e «No guarantees: connectors and parts are not lines to approve.»; testo breve «Entity: Empty. Approved lines (contract): 0; pending approval: 0»",
        q2.len >= 4 and "Maturity: ○ Empty" in q2[0] and "No guarantees: connectors and parts are not lines to approve." in q2[0] and "Entity: Empty. Approved lines (contract): 0; pending approval: 0" in q2[1], $q2)
      rec("AC-488", "en: connettore «Maturity: ◑ Partly approved», «6 approved, 2 pending approval», «1 formal, 1 verbal», testo breve «Connector: Partly approved. Approved lines (contract): 6; pending approval: 2»",
        q2.len >= 4 and "Maturity: ◑ Partly approved" in q2[2] and "Contract lines: 6 approved, 2 pending approval" in q2[2] and "Guarantees and assumptions: 1 formal, 1 verbal" in q2[2] and
        "Connector: Partly approved. Approved lines (contract): 6; pending approval: 2" in q2[3], $q2)
      s2.finisci()
    # --- AC-484 e AC-489: Approva di g2 e K2 dalla Scheda: ◑ → ●, senza riaprire la cartella
    # (con l'intestazione approvata `bcdd save` rifiuta ogni modifica: «Torna indietro» dopo Approva non è possibile su una CSC approvata; il caso con Torna indietro è sotto)
    block:
      let d = cartellaMat("parte", [ospite("Prova")])
      var (s, q) = sessMat(d, @["Ospite"], "#c-Prova|?scheda-mat|=a-num:D-5|@a-sel-g2|@a-sel-K2|@a-ok|?scheda-mat|;.mat", "sonda Q:;.mat")
      rec("AC-484", "pagina: dopo Approva di g2 e K2 (D-5) «Maturità: ● Approvato», «8 approvate, 0 da approvare»",
        q.len >= 3 and "◑" in q[0] and "6 approvate, 2 da approvare" in q[0] and "Maturità: ● Approvato" in q[1] and "8 approvate, 0 da approvare" in q[1], $q)
      rec("AC-489", "Approva da ◑ a ● senza riaprire la cartella: il segno sul Banco passa a ● e il testo breve a «Righe approvate (contratto): 8; da approvare: 0»", q.len >= 3 and "Prova/●/approvato/" in q[2] and "Righe approvate (contratto): 8; da approvare: 0" in q[2], $q)
      s.finisci()
      # il modello sui file dopo Approva: lo stesso calcolo su una copia approvata con `bcdd_prova ratify`
      let d2 = cartellaMat("parte")
      discard runExe(bcddProva, @["ratify", "Prova.csc", "--dir", ".", "--csc", "Prova", "g2", "D-5"], d2)
      discard runExe(bcddProva, @["ratify", "Prova.csc", "--dir", ".", "--csc", "Prova", "K2", "D-5"], d2)
      rec("AC-484", "modello: la CSC dopo `ratify` di g2 e K2 è «approvato», A=8, D=0", cod(mat(d2, "Prova.csc", "Prova")) == "approvato A=8 D=0 U=0 F=1 V=1 X=0", cod(mat(d2, "Prova.csc", "Prova")))
    # un'entità: Approva di p2 porta ◑ a ●; «Torna indietro di un'azione» la riporta ◑ e i file come prima
    block:
      let d = cartellaMat("ent1")
      let prima = contenuti(d)
      var (s, q) = sessMat(d, @["Ent"], "#alb:Ent|?scheda-mat|;#albero .mat|=a-num:D-5|@a-sel-p2|@a-ok|?scheda-mat|;#albero .mat|@b-annulla|@f-ok|?scheda-mat|;#albero .mat", "pagina 3")
      sleep(500)
      raccogli(s)
      q = sondeDi(s)
      rec("AC-489", "entità: Approva di p2 porta ◑ a ●; Torna indietro la riporta ◑ e i file com'erano",
        q.len >= 6 and "◑" in q[0] and "Ent/◑/parte/" in q[1] and "● Approvata" in q[2] and "Ent/●/approvato/" in q[3] and "◑" in q[4] and "Ent/◑/parte/" in q[5] and contenuti(d) == prima, $q)
      s.finisci()
    block:
      let d = cartellaMat("bozza", [ospite("Bozza")])
      let prima = contenuti(d)
      var (s, q) = sessMat(d, @["Ospite"], "#c-Bozza|;.mat|=a-num:D-5|@a-sel-g1|@a-ok|;.mat|@b-annulla|@f-ok|;.mat", "pagina 3")
      sleep(500)
      raccogli(s)
      q = sondeDi(s)
      rec("AC-489", "Approva di g1 su una bozza: il segno passa da ◔ a ◑ e, dopo Torna indietro, torna ◔",
        q.len >= 3 and "Bozza/◔/bozza/" in q[0] and "Bozza/◑/parte/" in q[1] and "Righe approvate (contratto): 1; da approvare: 3" in q[1] and "Bozza/◔/bozza/" in q[2] and contenuti(d) == prima, $q)
      s.finisci()
    block:
      let d = cartellaMat("dd", [ospite("Dd")])
      rec("AC-484", "modello: CSC HYPOTHESIS con DEFINE K e K2 DETAILS K approvato = parte, A=1 (K2), D=1 (K)", cod(mat(d, "Dd.csc", "Dd")) == "parte A=1 D=1 U=0 F=0 V=0 X=0", cod(mat(d, "Dd.csc", "Dd")))
      var (s, q) = sessMat(d, @["Ospite"], "#c-Dd|?scheda-mat", "sonda Q:scheda-mat")
      rec("AC-484", "pagina: «◑ In parte approvato», «1 approvata, 1 da approvare»; con zero promesse «0 formali, 0 a parole»",
        q.len >= 1 and "Maturità: ◑ In parte approvato" in q[0] and "Righe di contratto: 1 approvata, 1 da approvare" in q[0] and "Promesse e presupposti: 0 formali, 0 a parole" in q[0], $q)
      s.finisci()
    # --- AC-485: entità con una promessa approvata e una no; poi tutte e due
    block:
      let d1 = cartellaMat("ent1")
      let d2 = cartellaMat("ent2")
      rec("AC-485", "modello: una promessa approvata e una no = parte, A=1 D=1", cod(mat(d1, "Ent.csc", "Ent")) == "parte A=1 D=1 U=0 F=0 V=2 X=0", cod(mat(d1, "Ent.csc", "Ent")))
      rec("AC-485", "modello: tutte e due approvate = approvato, A=2 D=0", cod(mat(d2, "Ent.csc", "Ent")) == "approvato A=2 D=0 U=0 F=0 V=2 X=0", cod(mat(d2, "Ent.csc", "Ent")))
      var (s, q) = sessMat(d1, @["Ent"], "#alb:Ent|?scheda-mat|;#albero .mat", "sonda Q:;#albero")
      rec("AC-485", "pagina: «Maturità: ◑ In parte approvata», «1 approvata, 1 da approvare», «Promesse: 0 formali, 2 a parole»; il segno ◑ è nell'albero",
        q.len >= 2 and "Maturità: ◑ In parte approvata" in q[0] and "Righe di contratto: 1 approvata, 1 da approvare" in q[0] and "Promesse: 0 formali, 2 a parole" in q[0] and "Ent/◑/parte/" in q[1] and "Entità: In parte approvata." in q[1], $q)
      s.finisci()
      (s, q) = sessMat(d2, @["Ent"], "#alb:Ent|?scheda-mat|;#albero .mat", "sonda Q:;#albero")
      rec("AC-485", "pagina: tutte approvate = «Maturità: ● Approvata»", q.len >= 2 and "Maturità: ● Approvata" in q[0] and "Ent/●/approvato/" in q[1], $q)
      s.finisci()
    # --- AC-487 (connettori non usati): il segno sta anche sui connettori in fondo all'albero (dopo la revisione dei testi)
    block:
      let d = cartellaMat("dd")
      var (s, q) = sessMat(d, @[], "#tri:@csc|;#albero .mat", "sonda Q:;#albero")
      rec("AC-487", "albero: il connettore non usato Dd ha il segno ◑ dopo il nome, con il testo breve", q.len >= 1 and "Dd/◑/parte/" in q[0] and "ordine=" notin q[0] and "SOVRAPPOSTO" notin q[0] and "Connettore: In parte approvato." in q[0], $q)
      s.finisci()
    # --- AC-486: tutte le promesse approvate ma una riga non riconosciuta (`p : X [1 .. 4`, senza chiusura): in parte, non approvato
    block:
      let d = cartellaMat("nonric")
      rec("AC-486", "modello: promesse approvate e una riga non riconosciuta = parte (non approvato), A=1 U=1", cod(mat(d, "Ent.csc", "Ent")) == "parte A=1 D=0 U=1 F=0 V=1 X=0", cod(mat(d, "Ent.csc", "Ent")))
      var (s, q) = sessMat(d, @["Ent"], "#alb:Ent|?scheda-mat", "sonda Q:scheda-mat")
      rec("AC-486", "pagina: «◑ In parte approvata» e, nella riga 2, «; 1 riga non riconosciuta (da correggere prima di approvare)»",
        q.len >= 1 and "Maturità: ◑ In parte approvata" in q[0] and "; 1 riga non riconosciuta (da correggere prima di approvare)" in q[0] and "1 approvata, 0 da approvare" in q[0], $q)
      s.finisci()
    # --- AC-487: entità composta, parte mancante e connettore citato non trovato; i segni dopo il nome, il pallino prima
    block:
      let d = copiaCartella(m25 / "composta")
      var (s, q) = sessMat(d, @["Composta"], "^|;#albero .mat|@t-dentro|;#tela .mat|;;|?p-m|?l-Fantasma|?l-Servizio", "sonda Q:l-Servizio")
      rec("AC-487", "albero: tre segni (Composta ◔, Figlia ●, Altra ○), nessuno sulla parte mancante; il pallino viene prima del nome e il segno dopo il nome; nessuno sovrapposto",
        q.len >= 7 and "n=3" in q[1] and "Composta/◔/bozza/" in q[1] and "Figlia/●/approvato/" in q[1] and "Altra/○/vuoto/" in q[1] and "Mancante/" notin q[1] and
        "SOVRAPPOSTO" notin q[1] and q[1].count("ordine=ok") == 3 and "ordine=storto" notin q[1], $q[1])
      rec("AC-487", "Banco: i segni stanno sul connettore pubblico Servizio (◔), sul filo Canale (●) e nei riquadri delle parti Figlia (●) e Altra (○)",
        q.len >= 7 and "n=4" in q[2] and "Servizio/◔/bozza/" in q[2] and "Canale/●/approvato/" in q[2] and "Figlia/●/approvato/" in q[2] and "Altra/○/vuoto/" in q[2], $q[2])
      rec("AC-487", "Banco: nessun segno sulla parte mancante né sul connettore non trovato (Fantasma)", q.len >= 7 and senzaSegno(q[4]) and senzaSegno(q[5]), $q[4..^1])
      rec("AC-487", "Banco: nessun testo sovrapposto né fuori dal proprio riquadro", q.len >= 7 and "sovrapposti=0" in q[3] and "fuori=0" in q[3], q[3])
      s.finisci()
    # --- AC-487 (geometria): i segni non allargano i riquadri in modo anomalo e non coprono i nomi, in italiano e in inglese, tema notte e giorno
    block:
      for lingua in ["it", "en"]:
        let d = copiaCartella(m25 / "composta")
        var (s, q) = sessMat(d, @["--lang", lingua, "Composta"], "@t-dentro|;;|;#tela .mat|@t-fuori|;;|@b-tema|@t-dentro|;;|?scheda-nome", "sonda Q:scheda-nome", @[("BCDD_EDITOR_PROVA_DIM", "900x700")])
        rec("AC-487", "geometria (" & lingua & "): dentro, fuori e tema giorno senza testi sovrapposti né fuori riquadro", q.len >= 5 and q[0].contains("sovrapposti=0 fuori=0") and q[2].contains("sovrapposti=0 fuori=0") and q[3].contains("sovrapposti=0 fuori=0"), $q)
        s.finisci()

    # ==== AC-520: i colori calcolati dei segni di maturità, per livello, nei due temi, nell'albero, sul Banco e nella Scheda ====
    # ○ grigio del testo spento; ◔ giallo di «da approvare»; ◑ verde di «approvata (contratto)» + giallo; ● verde. Sono i token --muted, --ipob, --okb della pagina.
    block w25colori:
      const notte = [("vuoto", "rgb(157, 167, 179)"), ("bozza", "rgb(158, 138, 44)"), ("parte", "rgb(46, 139, 78)+rgb(158, 138, 44)"), ("approvato", "rgb(46, 139, 78)")]
      const giorno = [("vuoto", "rgb(74, 83, 94)"), ("bozza", "rgb(226, 198, 79)"), ("parte", "rgb(93, 168, 116)+rgb(226, 198, 79)"), ("approvato", "rgb(93, 168, 116)")]
      proc colorePer(q, livello: string): seq[string] =
        ## i colori di tutti i segni di quel livello in una riga di sonda `;SELETTORE`
        for voce in q.split(" | "):
          if ("/" & livello & "/") in voce and "/col=" in voce: result.add voce.split("/col=")[^1]
      proc tutti(q: string, atteso: openArray[(string, string)], quali: openArray[string]): bool =
        for (liv, col) in atteso:
          if liv notin quali: continue
          let c = colorePer(q, liv)
          if c.len == 0 or c.anyIt(it != col): return false
        true
      proc cartellaColori(): string =
        result = copiaCartella(m25 / "composta")
        copyFile(m25 / "parte" / "Prova.csc", result / "Prova.csc")
        writeFile(result / "Ospite.csc", "ENTITY Ospite VERSION 0.1\n  PURPOSE \"Ospita il connettore\"\n  OFFERS Prova\nEND\n")
      block:
        let d = cartellaColori()
        # Composta (dentro): albero ◔ ● ○, Banco ◔ ● ○; poi tema giorno; Ospite: ◑ nell'albero, sul Banco e nella Scheda
        var (s, q) = sessMat(d, @["Composta"], "#alb:Composta|@t-dentro|;#albero .mat|;#tela .mat|@b-tema|;#albero .mat|;#tela .mat|#alb:Ospite|#c-Prova|;#scheda-mat .mat|;#tela .mat|;#albero .mat|@b-tema|;#scheda-mat .mat|;#tela .mat", "sonda Q:;#tela", @[("BCDD_EDITOR_PROVA_DIM", "1100x760")])
        rec("AC-520", "tema notte, albero: ◔ giallo, ● verde, ○ grigio del testo spento", q.len >= 9 and tutti(q[0], notte, ["vuoto", "bozza", "approvato"]) and "/col=" in q[0], $q[0 .. min(q.high, 0)])
        rec("AC-520", "tema notte, Banco: ◔ giallo, ● verde, ○ grigio del testo spento", q.len >= 9 and tutti(q[1], notte, ["vuoto", "bozza", "approvato"]) and "/col=" in q[1], $q[0 .. min(q.high, 1)])
        rec("AC-520", "tema giorno, albero: gli stessi livelli coi colori del tema giorno", q.len >= 9 and tutti(q[2], giorno, ["vuoto", "bozza", "approvato"]) and "/col=" in q[2], $q[0 .. min(q.high, 2)])
        rec("AC-520", "tema giorno, Banco: gli stessi livelli coi colori del tema giorno", q.len >= 9 and tutti(q[3], giorno, ["vuoto", "bozza", "approvato"]) and "/col=" in q[3], $q[0 .. min(q.high, 3)])
        rec("AC-520", "tema giorno, Scheda di Prova (◑): metà verde di «approvata (contratto)» e metà gialla", q.len >= 9 and colorePer(q[4], "parte") == @[giorno[2][1]], $q)
        rec("AC-520", "tema giorno, Banco: il segno ◑ del connettore Prova con le due metà", q.len >= 9 and colorePer(q[5], "parte") == @[giorno[2][1]], $q)
        rec("AC-520", "tema giorno, albero: l'entità Ospite, che offre Prova, è ○ (il segno dell'entità non è quello del connettore)", q.len >= 9 and tutti(q[6], giorno, ["vuoto"]), $q)
        rec("AC-520", "tema notte, Scheda di Prova (◑): metà verde e metà gialla", q.len >= 9 and colorePer(q[7], "parte") == @[notte[2][1]], $q)
        rec("AC-520", "tema notte, Banco: il segno ◑ del connettore Prova con le due metà", q.len >= 9 and colorePer(q[8], "parte") == @[notte[2][1]], $q)
        rec("AC-520", "nessun segno sovrapposto al nome (albero e Scheda)", q.len >= 9 and "SOVRAPPOSTO" notin q[0] and "SOVRAPPOSTO" notin q[4] and "SOVRAPPOSTO" notin q[7], $q)
        s.finisci()
    # ==== AC-491: la versione nel titolo della finestra e nell'intestazione della pagina ====
    block w25versione:
      let ver = readFile(root / "VERSION").strip
      let d = copiaCartella(root / "editor" / "prove" / "w25" / "composta")
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", "it", "--dir", d], root)
      discard attendi(s.trace, "pagina 1", 20)
      let w = trovaFinestra(display, "BCDD editor", 10)
      let nomeFin = if w.len > 0: xdo(display, @["getwindowname", w]).strip else: ""
      rec("AC-491", "il titolo comincia con «BCDD editor » e la versione (stessa del file VERSION), poi la cartella", w.len > 0 and nomeFin.startsWith("BCDD editor " & ver & ": ") and ver.len > 0, nomeFin)
      s.finisci()
      var (s2, q2) = sessMat(d, @["--lang", "en", "Composta"], "?versione-app", "sonda Q:versione-app")
      rec("AC-491", "l'intestazione della pagina mostra la stessa versione subito dopo il nome dell'app", q2.len >= 1 and q2[0].strip.endsWith(" " & ver), $q2)
      s2.finisci()


# ====: AC-492..AC-519, AC-521..AC-535 (.., §6.7): scegliere o registrare la decisione, il registro, il file di rinvio ====
# Il modulo del registro (edrif, edreg) si prova senza finestra; la finestra, il clic e il ponte sotto Xvfb. Mai i registri vivi: copia congelata in
# editor/prove/w25_13 e registri piccoli in cartelle temporanee della prova.
block w25reg:
  let regCong = root / "editor" / "prove" / "w25_13" / "WORK_REGISTER_radice.md"
  let oggi = now().format("yyyy-MM-dd")
  const intest = "| id | tipo | oggetto | stato | fonte autoritativa | prova di chiusura | aperto | ultimo riscontro |\n|---|---|---|---|---|---|---|---|\n"
  const intestEn = "| id | type | subject | status | authoritative source | closing evidence | opened | last checked |\n|---|---|---|---|---|---|---|---|\n"
  proc scrivi(f, testo: string) =
    createDir(f.parentDir)
    writeFile(f, testo)
  proc cscNudo(nome: string, ratif = ""): string =
    "CSC " & nome & " VERSION 0.1\n  STATUS " & (if ratif.len == 0: "HYPOTHESIS" else: "RATIFIED BY " & ratif) & "\n  PURPOSE \"prova\"\nEND\n"
  proc cscLuce(intestaz = ""): string =
    intestaz & "CSC Luce VERSION 0.1\n  STATUS HYPOTHESIS\n  PURPOSE \"La luce\"\n  EVENT IN accendi()\n  GUARANTEE g1: VERBAL \"La luce si accende\"\n                VERIFY BY INSPECTION \"il registro\"\n  GUARANTEE g2: VERBAL \"La luce si spegne\"\n                VERIFY BY INSPECTION \"il registro\"\nEND\n"
  proc finDi(dir: string, files: seq[string]): seq[FileIn] =
    for f in files: result.add (f, dir, jsonDi(@["--dir", ".", f], dir))
  proc extDi(dir: string, files: seq[string]): JsonNode = (azzeraRif(); analisiRiferimenti(finDi(dir, files), paroleRiservate, principale = radiceW(dir))[0])
  proc regDi(dir: string, files: seq[string]): JsonNode = (azzeraRif(); analisiRiferimenti(finDi(dir, files), paroleRiservate, principale = radiceW(dir))[1])
  proc nu(id: string, stato = "chiuso", rinvio = ""): Nuova =
    Nuova(id: id, data: "2026-11-29", chi: "operatore", cosa: "Luce.csc, Luce: g1", perche: "provata sul banco", stato: stato, rinvio: rinvio)
  proc riga426(id = "D-426", stato = "Chiuso", tipo = "decisione", prova = "registrata da bcdd-editor"): string =
    "| " & id & " | " & tipo & " | 2026-11-29, operatore: Luce.csc, Luce: g1 | " & stato & " | provata sul banco | " & prova & " | 2026-11-29 | 2026-11-29 |"
  proc reg(fin: seq[FileIn], n: Nuova, lingEd = "it", file = "Luce.csc", atteso = "", g = Ganci(), principale = ""): EsitoReg =
    registra(fin, file, n, "2026-11-29", paroleRiservate, lingEd, atteso, g, principale = (if principale.len > 0: principale else: radiceW(fin[0].dir)))
  proc voce(x: JsonNode, k: string): JsonNode = (if k in x["voci"]: x["voci"][k] else: newJNull())
  proc cod(x: JsonNode, k: string): string = (let v = voce(x, k); if v.kind == JObject and not v["ok"].getBool: v["cod"].getStr else: "")

  # ---- AC-492 .. AC-494: il menu (M1-M7, M5 sul registro congelato)
  block:
    let d = newWd0()
    copyFile(regCong, d / "WORK_REGISTER.md")
    scrivi(d / "csc" / "A.csc", cscNudo("A", "D-424"))
    let (x, regs) = analisiRiferimenti(finDi(d / "csc", @["A.csc"]), paroleRiservate, principale = d)
    let m = regs[x["A.csc"]["chiaveReg"].getStr]["menu"]
    proc voceN(n: int): JsonNode =
      for v in m:
        if v["n"].getInt == n: return v
      newJNull()
    var decrescente = true
    for i in 1 ..< m.len:
      if m[i]["n"].getInt >= m[i - 1]["n"].getInt: decrescente = false
    rec("AC-492", "una voce per numero e nessuna `Superato` (D-27, D-86 non ci sono); la prima è il numero più alto, in ordine decrescente",
      m.len > 3 and m[0]["n"].getInt == 427 and voceN(27).kind == JNull and voceN(86).kind == JNull and decrescente, $m.len)
    rec("AC-492", "la voce di D-424 ha il titolo «operatore, su BCDD/W-25 (13): il modulo Approva di bcdd-editor offre (a) un menu a…» (M5, 90 caratteri)",
      voceN(424)["num"].getStr == "D-424" and voceN(424)["titolo"].getStr == "operatore, su BCDD/W-25 (13): il modulo Approva di bcdd-editor offre (a) un menu a…", $voceN(424))
    rec("AC-492", "la voce di D-420 ha il titolo «operatore, sui rilievi di DESIGN_RIFERIMENTI 0.1 (BCDD/W-21): (RL-2) l'editor risolve #ID…»",
      voceN(420)["titolo"].getStr == "operatore, sui rilievi di DESIGN_RIFERIMENTI 0.1 (BCDD/W-21): (RL-2) l'editor risolve #ID…", $voceN(420))
    rec("AC-492", "la voce di D-412 (stato Aperto) resta nel menu col suo stato; D-01 si mostra com'è scritto (con lo zero)",
      voceN(412)["stato"].getStr == "Aperto" and voceN(1)["num"].getStr == "D-01", $voceN(412)["stato"] & " " & $voceN(1))
  # AC-493: registro piccolo
  block:
    let d = newWd0()
    scrivi(d / "WORK_REGISTER.md", "| D-9 | prima cella senza intestazione | stato |\n\n" & intest & "| D-1 | decisione | **x** e `y` e [t](u) e a \\| b | Chiuso | f | p | 2026 | 2026 |\n" &
      "| D-2 | decisione | in lavorazione | Aperto | f | p | 2026 | 2026 |\n| D-3 | decisione | doppia uno | Chiuso | f | p | 2026 | 2026 |\n| D-3 | decisione | doppia due | Chiuso | f | p | 2026 | 2026 |\n" &
      "| D-4 | decisione | vecchia | Superato | f | p | 2026 | 2026 |\n")
    scrivi(d / "A.csc", cscNudo("A"))
    let (x, regs) = analisiRiferimenti(finDi(d, @["A.csc"]), paroleRiservate, principale = d)
    let m = regs[x["A.csc"]["chiaveReg"].getStr]["menu"]
    proc voceN(n: int): JsonNode =
      for v in m:
        if v["n"].getInt == n: return v
      newJNull()
    rec("AC-493", "senza intestazione: la prima cella dopo l'id diversa da `decisione` (D-9)", voceN(9)["titolo"].getStr == "prima cella senza intestazione", $voceN(9))
    rec("AC-493", "`(Aperto)`: lo stato si legge dalla colonna; D-2 ha lo stato come scritto, D-1 (Chiuso) nessuno", voceN(2)["stato"].getStr == "Aperto" and voceN(1)["stato"].getStr == "", $voceN(2))
    rec("AC-493", "titolo senza `**`, senza apici e con `[t](u)` reso `t`; la barra con escape senza la barra rovesciata", voceN(1)["titolo"].getStr == "x e y e t e a | b", $voceN(1))
    rec("AC-493", "D-3 compare due volte: una voce con `volte` 2 e i dati della prima riga; D-4 (Superato) non c'è", voceN(3)["volte"].getInt == 2 and voceN(3)["titolo"].getStr == "doppia uno" and voceN(4).kind == JNull, $voceN(3))
  # AC-494: il filtro è della pagina (sessione, sotto)

  # ---- AC-496, AC-497, AC-499, AC-500, AC-501 (modello): primo libero, ID usato, campi
  block:
    let d = newWd0()
    scrivi(d / "WORK_REGISTER.md", intest & "| D-419 | decisione | quattrocentodiciannove | Chiuso | f | p | 2026 | 2026 |\n| D-7 | decisione | sette | Chiuso | f | p | 2026 | 2026 |\n")
    scrivi(d / "csc" / "Luce.csc", cscLuce())
    scrivi(d / "csc" / "Altra.csc", cscNudo("Altra", "D-425"))
    let x = extDi(d / "csc", @["Luce.csc", "Altra.csc"])
    rec("AC-497", "registro con massimo D-419 e una CSC con `RATIFIED BY D-425`: primo libero D-426, `usati` con i due numeri", x["Luce.csc"]["libero"].getInt == 426 and 425 in x["Luce.csc"]["usati"].mapIt(it.getInt) and 7 in x["Luce.csc"]["usati"].mapIt(it.getInt), $x["Luce.csc"]["usati"])
    let fin = finDi(d / "csc", @["Luce.csc", "Altra.csc"])
    # AC-500: ` ` col registro che ha ` `; ` ` solo come RATIFIED BY: rifiutati, niente scritto
    let prima = readFile(d / "WORK_REGISTER.md")
    let e1 = reg(fin, nu("D-07"))
    let e2 = reg(fin, nu("D-425"))
    rec("AC-500", "`D-07` quando c'è `D-7` (K3, per valore): rifiuto con il nuovo primo libero (D-426), niente scritto", not e1.ok and e1.libero == 426 and "D-426" in e1.errore and readFile(d / "WORK_REGISTER.md") == prima, e1.errore)
    rec("AC-500", "`D-425` che c'è solo come `RATIFIED BY` nell'altra CSC: rifiutato (W5, P2); nessun `.prima`", not e2.ok and e2.libero == 426 and readFile(d / "WORK_REGISTER.md") == prima and not fileExists(d / "WORK_REGISTER.md.prima"), e2.errore)
    # AC-501: campi
    proc motivoCampi(n: Nuova): string = campiPuliti(n)[1]
    var n0 = nu("D-426")
    var vuotiRifiutati = true
    for k in ["chi", "cosa", "perche"]:
      var n = n0
      case k
      of "chi": n.chi = "  "
      of "cosa": n.cosa = ""
      else: n.perche = "\n"
      if motivoCampi(n).len == 0: vuotiRifiutati = false
    rec("AC-501", "ogni campo obbligatorio vuoto è rifiutato con il suo nome", vuotiRifiutati, "")
    var nd = n0
    nd.data = "2026-02-30"
    rec("AC-501", "data `2026-02-30` non valida; `2024-02-29` valida (bisestile)", motivoCampi(nd).len > 0 and dataValida("2024-02-29") and not dataValida("2026-02-29"), motivoCampi(nd))
    var nc = n0
    nc.chi = 'x'.repeat(61)
    var nc60 = n0
    nc60.chi = 'x'.repeat(60)
    rec("AC-501", "Chi decide di 61 caratteri rifiutato; di 60 ammesso (W3)", motivoCampi(nc).len > 0 and motivoCampi(nc60).len == 0, motivoCampi(nc))
    var nb = n0
    nb.perche = "a\x07b"
    var ns = n0
    ns.stato = "superato"
    rec("AC-501", "un carattere U+0007 in Perché è rifiutato (W2); lo stato `superato` non si offre", motivoCampi(nb).len > 0 and motivoCampi(ns).len > 0, motivoCampi(nb))
    # AC-502: barra verticale e a capo
    var np = n0
    np.perche = "a | b\nc"
    np.cosa = "Luce.csc, Luce: x | y"
    let (pul, _) = campiPuliti(np)
    let r = rigaDecisioneNuova(pul, "it")
    let e3 = reg(fin, np)
    let dopo = readFile(d / "WORK_REGISTER.md")
    let cel = (block: (var l = ""; (for ln in dopo.splitLines: (if ln.startsWith("| D-426"): l = ln)); l))
    rec("AC-502", "la riga nuova ha la barra verticale con escape, l'a capo diventato spazio, una sola riga e 8 celle (7 separatori ` | `)", e3.ok and "a \\| b c" in cel and "x \\| y" in cel and r.count(" | ") == 7, cel)
    azzeraRif()
    let regsDopo = regDi(d / "csc", @["Luce.csc"])
    rec("AC-502", "§6.4 legge la riga scritta: l'anteprima mostra la barra senza la barra rovesciata (`a | b c`) e il primo libero è D-427", "a | b c" in $regsDopo and extDi(d / "csc", @["Altra.csc"])["Altra.csc"]["libero"].getInt == 427, $regsDopo)
    # AC-503: registro cambiato fra la rilettura e la scrittura
    let g = Ganci(dopoRilettura: proc (dove: string) = (let f = open(dove, fmAppend); f.write "| D-427 | decisione | altra sessione |\n"; f.close()))
    let prima3 = readFile(d / "WORK_REGISTER.md")
    let e4 = reg(fin, nu("D-428"), g = g)
    rec("AC-503", "se il registro cambia fra la rilettura e la sostituzione non si scrive (W6): messaggio «il registro è cambiato…» e nessuna riga D-428",
      not e4.ok and "il registro è cambiato" in e4.errore and "D-428" notin readFile(d / "WORK_REGISTER.md") and readFile(d / "WORK_REGISTER.md") == prima3 & "| D-427 | decisione | altra sessione |\n", e4.errore)
    # AC-498 (modello, riga F4) e AC-505 sotto, AC-509
    let eE = reg(finDi(d / "csc", @["Luce.csc", "Altra.csc"]), nu("D-428"), "en")
    let tuttoE = readFile(d / "WORK_REGISTER.md")
    rec("AC-509", "registro italiano, editor in inglese: la riga è scritta in italiano (`decisione`, `Chiuso`, `registrata da bcdd-editor`; Q3)", eE.ok and riga426("D-428") in tuttoE, eE.errore)
    rec("AC-498", "la riga nuova va subito dopo l'ultima riga di decisione ed è uguale a F2 (esempio F4)", eE.ok and tuttoE.endsWith(riga426("D-428") & "\n"), tuttoE[max(0, tuttoE.len - 300) .. ^1])

  # ---- AC-498 (conteggi, .prima, byte per byte) sul registro congelato
  block:
    let d = newWd0()
    copyFile(regCong, d / "WORK_REGISTER.md")
    scrivi(d / "csc" / "Luce.csc", cscLuce())
    let orig = readFile(d / "WORK_REGISTER.md")
    let e = reg(finDi(d / "csc", @["Luce.csc"]), nu("D-428"))
    let nuovo = readFile(d / "WORK_REGISTER.md")
    var attesa = orig.split('\n')
    var ult = -1
    for i, l in attesa:
      if l.startsWith("| D-"): ult = i
    attesa.insert(riga426("D-428"), ult + 1)
    for i, l in attesa:
      if l == "| 4 | 0 | 464 | 18 | 486 |": attesa[i] = "| 4 | 0 | 465 | 18 | 487 |"
    rec("AC-498", "su una copia del registro di flotta: una riga in più dopo l'ultima di decisione, Conteggi +1 in `Chiuso` e in Totale, nessun'altra differenza", e.ok and nuovo == attesa.join("\n"), e.errore)
    rec("AC-498", "`WORK_REGISTER.md.prima` è uguale al file di prima (W7)", readFile(d / "WORK_REGISTER.md.prima") == orig, "")
    rec("AC-498", "dopo la scrittura la decisione si risolve (nessun RF-7) e il primo libero è D-429 (W12)", (block:
      azzeraRif()
      scrivi(d / "csc" / "B.csc", cscNudo("B", "D-428"))
      let x = extDi(d / "csc", @["B.csc"])
      cod(x["B.csc"], "d:428") == "" and x["B.csc"]["libero"].getInt == 429), "")
    # stato Aperto: +1 in Aperto e in Totale
    let e2 = reg(finDi(d / "csc", @["Luce.csc"]), nu("D-429", "aperto"))
    rec("AC-498", "con lo stato `aperto`: +1 nella colonna Aperto e in Totale; la riga porta `Aperto`", e2.ok and "| 5 | 0 | 465 | 18 | 488 |" in readFile(d / "WORK_REGISTER.md") and riga426("D-429", "Aperto") in readFile(d / "WORK_REGISTER.md"), e2.errore)

  # ---- AC-499, AC-507: nessun registro: lo si crea (U3, U5), nelle due lingue
  for (lg, tipo) in [("it", "decisione"), ("en", "decision")]:
    let d = newWd0()
    scrivi(d / "csc" / "Luce.csc", cscLuce())
    scrivi(d / "csc" / "Altra.csc", cscNudo("Altra", "D-3"))
    let fin = finDi(d / "csc", @["Luce.csc", "Altra.csc"])
    let x = extDi(d / "csc", @["Luce.csc"])
    rec(if lg == "it": "AC-499" else: "AC-507", "senza alcun registro salendo: RF-8 sulle decisioni, `scrive` dice «crea» (WORK_REGISTER.md nella cartella del `.csc`), primo libero D-1 con una CSC sola",
      x["Luce.csc"]["scrive"]["stato"].getStr == "crea" and x["Luce.csc"]["scrive"]["mostra"].getStr == "WORK_REGISTER.md" and x["Luce.csc"]["scrive"]["offriRinvio"].getBool and
      x["Luce.csc"]["libero"].getInt == 1, $x["Luce.csc"]["scrive"])
    let xs = extDi(d / "csc", @["Luce.csc", "Altra.csc"])
    rec("AC-499", "con `RATIFIED BY D-3` in un'altra CSC della stessa cartella il primo libero è D-4 (P2)", xs["Luce.csc"]["libero"].getInt == 4, $xs["Luce.csc"]["libero"])
    let e = reg(fin, nu("D-4"), lg)
    let atteso = (if lg == "it":
      "# WORK_REGISTER — registro delle decisioni\n\nCreato da bcdd-editor il 2026-11-29. Ogni riga che comincia con «| D-» è una decisione (BcddTool/DESIGN_RIFERIMENTI.md §6.4).\n\n" & intest & riga426("D-4") & "\n"
      else:
      "# WORK_REGISTER — decision register\n\nCreated by bcdd-editor on 2026-11-29. Every row that starts with «| D-» is a decision (BcddTool/DESIGN_RIFERIMENTI.md §6.4).\n\n" & intestEn & riga426("D-4", "Closed", tipo, "recorded by bcdd-editor") & "\n")
    rec(if lg == "it": "AC-499" else: "AC-507", "il registro nuovo è esattamente il testo di U5 (" & lg & ", colonne di F1, riga F2) e non c'è `.prima`", e.ok and e.creato and readFile(d / "csc" / "WORK_REGISTER.md") == atteso and not fileExists(d / "csc" / "WORK_REGISTER.md.prima"), e.errore & " / " & readFile(d / "csc" / "WORK_REGISTER.md"))
    azzeraRif()
    let x2 = extDi(d / "csc", @["Luce.csc", "Altra.csc"])
    rec(if lg == "it": "AC-499" else: "AC-507", "dopo la creazione RF-8 sparisce: `RATIFIED BY D-3` è RF-7 (non c'è) e il primo libero è D-5", x2["Altra.csc"]["scrive"]["stato"].getStr == "ok" and cod(x2["Altra.csc"], "d:3") == "RF-7" and x2["Altra.csc"]["libero"].getInt == 5, $x2["Altra.csc"])

  # ---- AC-504: U4, U2, creazione con G1
  block:
    let d = newWd0()
    let lavori = "# lavori\n\n| id | tipo |\n|---|---|\n| W-01 | work item |\n"
    scrivi(d / "csc" / "WORK_REGISTER.md", lavori)
    scrivi(d / "csc" / "Luce.csc", cscLuce())
    let e = reg(finDi(d / "csc", @["Luce.csc"]), nu("D-1"))
    rec("AC-504", "un WORK_REGISTER.md senza decisioni nella cartella: rifiuto U4 e il file non è toccato (byte per byte)", not e.ok and "senza decisioni" in e.errore and readFile(d / "csc" / "WORK_REGISTER.md") == lavori and not fileExists(d / "csc" / "WORK_REGISTER.md.prima"), e.errore)
    let d2 = newWd0()
    scrivi(d2 / "Luce.csc", cscLuce("-- [Registro delle decisioni]: manca/REG.md\n"))
    let e2 = reg(finDi(d2, @["Luce.csc"]), nu("D-1"))
    rec("AC-504", "G1 verso una cartella che non esiste: rifiuto U2 con il percorso, niente creato", not e2.ok and "la cartella del registro non esiste: manca/REG.md" in e2.errore and not dirExists(d2 / "manca"), e2.errore)
    let d3 = newWd0()
    createDir(d3 / "altro")
    scrivi(d3 / "Luce.csc", cscLuce("-- [Registro delle decisioni]: altro/REG.md\n"))
    let x3 = extDi(d3, @["Luce.csc"])
    let e3 = reg(finDi(d3, @["Luce.csc"]), nu("D-1"))
    rec("AC-504", "G1 verso un file assente in una cartella che c'è: `scrive` dice «crea» senza offrire il rinvio; il file è creato con il testo di U5", x3["Luce.csc"]["scrive"]["stato"].getStr == "crea" and not x3["Luce.csc"]["scrive"]["offriRinvio"].getBool and
      e3.ok and readFile(d3 / "altro" / "REG.md").startsWith("# WORK_REGISTER — registro delle decisioni\n") and readFile(d3 / "altro" / "REG.md").endsWith(riga426("D-1") & "\n"), e3.errore)
    # una cartella senza decisioni e un registro valido sopra: il sopra non si usa (G2 salta il file senza decisioni né rinvio)
    # AC-505: CR LF
    let d4 = newWd0()
    scrivi(d4 / "WORK_REGISTER.md", (intest & "| D-1 | decisione | uno | Chiuso | f | p | 2026 | 2026 |\n").replace("\n", "\r\n"))
    scrivi(d4 / "Luce.csc", cscLuce())
    let e4 = reg(finDi(d4, @["Luce.csc"]), nu("D-2"))
    rec("AC-505", "registro con fine riga CR LF: la riga nuova ha CR LF e nient'altro cambia", e4.ok and readFile(d4 / "WORK_REGISTER.md") == (intest & "| D-1 | decisione | uno | Chiuso | f | p | 2026 | 2026 |\n" & riga426("D-2") & "\n").replace("\n", "\r\n"), e4.errore)
    # il file senza fine riga finale
    let d5 = newWd0()
    scrivi(d5 / "WORK_REGISTER.md", intest & "| D-1 | decisione | uno | Chiuso | f | p | 2026 | 2026 |")
    scrivi(d5 / "Luce.csc", cscLuce())
    let e5 = reg(finDi(d5, @["Luce.csc"]), nu("D-2"))
    rec("AC-505", "l'ultima riga del file senza fine riga: se ne aggiunge uno prima e la nuova non ne ha (W4)", e5.ok and readFile(d5 / "WORK_REGISTER.md") == intest & "| D-1 | decisione | uno | Chiuso | f | p | 2026 | 2026 |\n" & riga426("D-2"), e5.errore)

  # ---- AC-508: registro inglese
  block:
    let d = newWd0()
    let en = "# Register\n\n| Open | In progress | Closed | Superseded | Total |\n|---|---|---|---|---|\n| 1 | 0 | 1 | 1 | 3 |\n\n" & intestEn &
      "| D-1 | decision | one | Closed | f | p | 2026 | 2026 |\n| D-2 | decision | gone | Superseded | f | p | 2026 | 2026 |\n| D-3 | decision | working | Open | f | p | 2026 | 2026 |\n"
    scrivi(d / "WORK_REGISTER.md", en)
    scrivi(d / "csc" / "Luce.csc", cscLuce())
    let (x, regs) = analisiRiferimenti(finDi(d / "csc", @["Luce.csc"]), paroleRiservate, principale = d)
    let m = regs[x["Luce.csc"]["chiaveReg"].getStr]["menu"]
    rec("AC-508", "registro inglese: la lingua è `en` (la terza colonna è `subject`), il menu non ha D-2 (`Superseded`), D-3 ha `(Open)` e il titolo dalla colonna `subject`",
      regs[x["Luce.csc"]["chiaveReg"].getStr]["lingua"].getStr == "en" and m.len == 2 and m[0]["n"].getInt == 3 and m[0]["stato"].getStr == "Open" and m[1]["titolo"].getStr == "one", $m)
    let e = reg(finDi(d / "csc", @["Luce.csc"]), nu("D-4"), "it")
    let dopo = readFile(d / "WORK_REGISTER.md")
    rec("AC-508", "editor in italiano: «Chiuso» è scritto `Closed`, `decision`, `recorded by bcdd-editor`; conteggi inglesi +1 (Closed e Total)",
      e.ok and riga426("D-4", "Closed", "decision", "recorded by bcdd-editor") in dopo and "| 1 | 0 | 2 | 1 | 4 |" in dopo, e.errore & dopo)

  # ---- AC-510, AC-511, AC-512, AC-513, AC-514, AC-515, AC-516, AC-517, AC-519: il file di rinvio
  block:
    let d = newWd0()
    let regDocs = intest & "| D-7 | decisione | sette | Chiuso | f | p | 2026 | 2026 |\n"
    scrivi(d / "docs" / "WORK_REGISTER.md", regDocs)
    let ptr1 = "# rinvio\n\n[Registro delle decisioni]: ../docs/WORK_REGISTER.md\n"
    scrivi(d / "csc" / "WORK_REGISTER.md", ptr1)
    scrivi(d / "csc" / "Luce.csc", cscLuce("-- D-7 e D-9\n"))
    let x = extDi(d / "csc", @["Luce.csc"])
    rec("AC-510", "rinvio a `../docs/WORK_REGISTER.md`: D-7 si risolve nel registro di `docs/`, anteprima con «registro: ../docs/WORK_REGISTER.md» e «tramite il rinvio in WORK_REGISTER.md»",
      voce(x["Luce.csc"], "d:7")["ok"].getBool and voce(x["Luce.csc"], "d:7")["reg"].getStr == "../docs/WORK_REGISTER.md" and voce(x["Luce.csc"], "d:7")["rinvio"].getStr == "WORK_REGISTER.md" and
      x["Luce.csc"]["reg"].getStr == "../docs/WORK_REGISTER.md" and x["Luce.csc"]["rinvio"].getStr == "WORK_REGISTER.md" and cod(x["Luce.csc"], "d:9") == "RF-7", $x["Luce.csc"]["voci"])
    let e = reg(finDi(d / "csc", @["Luce.csc"]), nu("D-8"), atteso = x["Luce.csc"]["scrive"]["dove"].getStr)
    rec("AC-510", "«Nuova decisione» scrive in `docs/WORK_REGISTER.md`, `.prima` accanto a quello, `csc/WORK_REGISTER.md` invariato (V8)",
      e.ok and readFile(d / "docs" / "WORK_REGISTER.md") == regDocs & riga426("D-8") & "\n" and readFile(d / "docs" / "WORK_REGISTER.md.prima") == regDocs and
      readFile(d / "csc" / "WORK_REGISTER.md") == ptr1 and not fileExists(d / "csc" / "WORK_REGISTER.md.prima"), e.errore)
    # AC-511: etichetta inglese, rientro di tre spazi, riga in un blocco di codice
    for (k, testo, atteso) in [("en", "[Decision register]: ../docs/WORK_REGISTER.md\n", true), ("rientro", "   [Registro delle decisioni]: ../docs/WORK_REGISTER.md\n", true),
        ("codice", "```\n[Registro delle decisioni]: ../docs/WORK_REGISTER.md\n```\n", false)]:
      let dd = newWd0()
      scrivi(dd / "docs" / "WORK_REGISTER.md", regDocs)
      scrivi(dd / "csc" / "WORK_REGISTER.md", testo)
      scrivi(dd / "csc" / "Luce.csc", cscLuce("-- D-7\n"))
      let xx = extDi(dd / "csc", @["Luce.csc"])
      rec("AC-511", "rinvio con " & k & ": " & (if atteso: "risolto come AC-510" else: "non è un rinvio, il file si salta (G2): RF-8"), (if atteso: voce(xx["Luce.csc"], "d:7")["ok"].getBool else: cod(xx["Luce.csc"], "d:7") == "RF-8"), $xx["Luce.csc"]["voci"])
    # AC-512: destinazione assente con un registro valido sopra
    let d2 = newWd0()
    scrivi(d2 / "WORK_REGISTER.md", regDocs)
    scrivi(d2 / "csc" / "WORK_REGISTER.md", "[Registro delle decisioni]: ../manca.md\n")
    scrivi(d2 / "csc" / "Luce.csc", cscLuce("-- D-7\n"))
    let x2 = extDi(d2 / "csc", @["Luce.csc"])
    let e2 = reg(finDi(d2 / "csc", @["Luce.csc"]), nu("D-8"))
    rec("AC-512", "rinvio a un file assente: RF-11 con il motivo, non il registro più in alto (V6); menu e «Nuova decisione» spenti, nessun file creato (V9)",
      cod(x2["Luce.csc"], "d:7") == "RF-11" and voce(x2["Luce.csc"], "d:7")["a"].getStr == "assente" and x2["Luce.csc"]["scrive"]["stato"].getStr == "rifiuto" and not x2["Luce.csc"]["scrive"]["offriRinvio"].getBool and
      not e2.ok and not fileExists(d2 / "manca.md") and readFile(d2 / "WORK_REGISTER.md") == regDocs, $x2["Luce.csc"]["voci"] & e2.errore)
    # AC-513: rinvio a un rinvio; a sé stesso
    let d3 = newWd0()
    scrivi(d3 / "csc" / "WORK_REGISTER.md", "[Registro delle decisioni]: ../altro/WORK_REGISTER.md\n")
    scrivi(d3 / "altro" / "WORK_REGISTER.md", "[Registro delle decisioni]: ../docs/WORK_REGISTER.md\n")
    scrivi(d3 / "docs" / "WORK_REGISTER.md", regDocs)
    scrivi(d3 / "csc" / "Luce.csc", cscLuce("-- D-7\n"))
    scrivi(d3 / "csc2" / "WORK_REGISTER.md", "[Registro delle decisioni]: WORK_REGISTER.md\n")
    scrivi(d3 / "csc2" / "Luce.csc", cscLuce("-- D-7\n"))
    rec("AC-513", "rinvio a un rinvio, e a sé stesso: RF-12 in tutti e due i casi", cod(extDi(d3 / "csc", @["Luce.csc"])["Luce.csc"], "d:7") == "RF-12" and cod(extDi(d3 / "csc2", @["Luce.csc"])["Luce.csc"], "d:7") == "RF-12", "")
    # AC-514: due destinazioni diverse / due righe uguali
    let d4 = newWd0()
    scrivi(d4 / "docs" / "WORK_REGISTER.md", regDocs)
    scrivi(d4 / "csc" / "Luce.csc", cscLuce("-- D-7\n"))
    scrivi(d4 / "csc" / "WORK_REGISTER.md", "[Registro delle decisioni]: ../docs/WORK_REGISTER.md\n[Decision register]: ../altro.md\n")
    let c1 = cod(extDi(d4 / "csc", @["Luce.csc"])["Luce.csc"], "d:7")
    scrivi(d4 / "csc" / "WORK_REGISTER.md", "[Registro delle decisioni]: ../docs/WORK_REGISTER.md\n[Decision register]: ../docs/WORK_REGISTER.md\n")
    rec("AC-514", "due righe di rinvio con destinazioni diverse: RF-11; due righe uguali: risolto", c1 == "RF-11" and voce(extDi(d4 / "csc", @["Luce.csc"])["Luce.csc"], "d:7")["ok"].getBool, c1)
    # AC-515: decisioni e rinvio nello stesso file
    scrivi(d4 / "csc" / "WORK_REGISTER.md", regDocs & "[Registro delle decisioni]: ../docs/WORK_REGISTER.md\n")
    rec("AC-515", "un file con righe di decisione e una riga di rinvio: RF-11 (V3a), nessun ricadere su G2", cod(extDi(d4 / "csc", @["Luce.csc"])["Luce.csc"], "d:7") == "RF-11", "")
    # AC-516: destinazioni non valide
    let d5 = newWd0()
    scrivi(d5 / "docs" / "WORK_REGISTER.md", regDocs)
    scrivi(d5 / "docs" / "vuoto.md", "niente decisioni\n")
    scrivi(d5 / "csc" / "Luce.csc", cscLuce("-- D-7\n"))
    var tutti = true
    var cattivi = ""
    for (dest, motivo) in [("/abs/REG.md", "assente"), ("..\\REG.md", "barra"), ("../docs/WORK_REGISTER.md#x", "id"), ("https://x/REG.md", "schema"), ("../docs/vuoto.md", "senza_decisioni")]:
      scrivi(d5 / "csc" / "WORK_REGISTER.md", "[Registro delle decisioni]: " & dest & "\n")
      let xx = extDi(d5 / "csc", @["Luce.csc"])
      if cod(xx["Luce.csc"], "d:7") != "RF-11" or voce(xx["Luce.csc"], "d:7")["a"].getStr != motivo:
        tutti = false
        cattivi.add dest & "→" & $voce(xx["Luce.csc"], "d:7") & " "
    rec("AC-516", "destinazioni `/abs/REG.md` (assente), `..\\REG.md`, `REG.md#x`, `https://…`, un file senza decisioni: RF-11 con il motivo di ciascuno", tutti, cattivi)
    # AC-517: G1 prima del rinvio
    let d6 = newWd0()
    scrivi(d6 / "altro" / "REG.md", intest & "| D-7 | decisione | in altro | Chiuso | f | p | 2026 | 2026 |\n")
    scrivi(d6 / "docs" / "WORK_REGISTER.md", intest & "| D-7 | decisione | in docs | Chiuso | f | p | 2026 | 2026 |\n")
    scrivi(d6 / "csc" / "WORK_REGISTER.md", "[Registro delle decisioni]: ../docs/WORK_REGISTER.md\n")
    scrivi(d6 / "csc" / "Luce.csc", cscLuce("-- [Registro delle decisioni]: ../altro/REG.md\n-- D-7\n"))
    let r1 = voce(extDi(d6 / "csc", @["Luce.csc"])["Luce.csc"], "d:7")
    scrivi(d6 / "csc" / "Luce.csc", cscLuce("-- [Registro delle decisioni]: WORK_REGISTER.md\n-- D-7\n"))
    let r2 = voce(extDi(d6 / "csc", @["Luce.csc"])["Luce.csc"], "d:7")
    rec("AC-517", "G1 verso `altro/REG.md`: vale quello, anche con un rinvio nella cartella (V5 punto 1); G1 verso il file di rinvio: il registro di `docs/` per il rinvio",
      r1["ok"].getBool and r1["testo"].getStr.contains("in altro") and r2["ok"].getBool and r2["testo"].getStr.contains("in docs") and r2["rinvio"].getStr == "WORK_REGISTER.md", $r1 & $r2)
    # AC-518: il rinvio cambiato fra la finestra e la scrittura
    let d7 = newWd0()
    scrivi(d7 / "docs" / "WORK_REGISTER.md", regDocs)
    scrivi(d7 / "docs2" / "WORK_REGISTER.md", regDocs)
    scrivi(d7 / "csc" / "WORK_REGISTER.md", "[Registro delle decisioni]: ../docs/WORK_REGISTER.md\n")
    scrivi(d7 / "csc" / "Luce.csc", cscLuce())
    let x7 = extDi(d7 / "csc", @["Luce.csc"])
    let visto = x7["Luce.csc"]["scrive"]["dove"].getStr
    scrivi(d7 / "csc" / "WORK_REGISTER.md", "[Registro delle decisioni]: ../docs2/WORK_REGISTER.md\n")
    let e7 = reg(finDi(d7 / "csc", @["Luce.csc"]), nu("D-8"), atteso = visto)
    rec("AC-518", "rinvio cambiato fra l'apertura della finestra e la scrittura: nessuna scrittura, messaggio «il registro è cambiato…» (V10)", not e7.ok and "il registro è cambiato" in e7.errore and readFile(d7 / "docs" / "WORK_REGISTER.md") == regDocs and readFile(d7 / "docs2" / "WORK_REGISTER.md") == regDocs, e7.errore)
    # AC-519: due cartelle con rinvii allo stesso registro
    let d8 = newWd0()
    scrivi(d8 / "reg" / "WORK_REGISTER.md", intest & "| D-30 | decisione | trenta | Chiuso | f | p | 2026 | 2026 |\n")
    scrivi(d8 / "a" / "WORK_REGISTER.md", "[Registro delle decisioni]: ../reg/WORK_REGISTER.md\n")
    scrivi(d8 / "b" / "WORK_REGISTER.md", "[Registro delle decisioni]: ../reg/WORK_REGISTER.md\n")
    scrivi(d8 / "a" / "A.csc", cscNudo("A"))
    scrivi(d8 / "b" / "B.csc", cscNudo("B", "D-31"))
    let (xa, _) = analisiRiferimenti(finDi(d8 / "a", @["A.csc"]) & finDi(d8 / "b", @["B.csc"]), paroleRiservate, principale = d8 / "a")
    rec("AC-519", "due cartelle con rinvii allo stesso registro (massimo D-30) e `RATIFIED BY D-31` nella seconda: il primo libero è D-32 per tutte e due (V11)", xa["A.csc"]["libero"].getInt == 32 and xa["B.csc"]["libero"].getInt == 32, $xa["A.csc"]["libero"])

  # ---- AC-521 .. AC-523, AC-526, AC-531, AC-532, AC-534, AC-535: i percorsi del rinvio (funzioni pure sul sistema)
  block:
    proc mot(d: string, sis: SistemaRif): string = (let c = classificaPercorsoRinvio(d, sis); if c.ok: "ok" else: c.motivo)
    rec("AC-521", "Windows: `D:\\reg\\WORK_REGISTER.md`, `D:/reg/WORK_REGISTER.md`, `d:/reg\\WORK_REGISTER.md` sono la stessa destinazione (lettera maiuscola, componenti uguali)",
      (block:
        let a = classificaPercorsoRinvio("D:\\reg\\WORK_REGISTER.md", srWindows)
        let b = classificaPercorsoRinvio("D:/reg/WORK_REGISTER.md", srWindows)
        let c = classificaPercorsoRinvio("d:/reg\\WORK_REGISTER.md", srWindows)
        a.ok and b.ok and c.ok and a.tipo == tpDisco and a.radice == "D:" and a.comps == @["reg", "WORK_REGISTER.md"] and b.comps == a.comps and c.comps == a.comps and c.radice == "D:"), "")
    nonEsercitato("AC-521", "la risoluzione sul disco dei tre percorsi e l'anteprima col percorso scritto", "serve Windows: qui è provata la classificazione, non l'accesso al disco")
    let dA = newWd0()
    scrivi(dA / "reg" / "WORK_REGISTER.md", intest & "| D-7 | decisione | sette | Chiuso | f | p | 2026 | 2026 |\n")
    scrivi(dA / "csc" / "WORK_REGISTER.md", "[Registro delle decisioni]: " & dA / "reg" / "WORK_REGISTER.md" & "\n")
    scrivi(dA / "csc" / "Luce.csc", cscLuce("-- D-7\n"))
    let xA = extDi(dA / "csc", @["Luce.csc"])
    rec("AC-522", "Linux: rinvio con un percorso assoluto `/…/reg/WORK_REGISTER.md`: risolto, anteprima con il percorso intero come scritto", voce(xA["Luce.csc"], "d:7")["ok"].getBool and voce(xA["Luce.csc"], "d:7")["reg"].getStr == dA / "reg" / "WORK_REGISTER.md" and xA["Luce.csc"]["reg"].getStr == dA / "reg" / "WORK_REGISTER.md", $xA["Luce.csc"]["voci"])
    var ok523 = true
    var cattivi523 = ""
    for (dest, sis, motivo) in [("D:/reg.md", srLinux, "windows_su_linux"), ("/reg.md", srWindows, "posix_su_windows"), ("\\\\srv\\sh\\reg.md", srLinux, "rete_su_linux"),
        ("//srv/sh/reg.md", srLinux, "rete_su_linux"), ("D:reg.md", srLinux, "senza_barra"), ("D:reg.md", srWindows, "senza_barra"), ("/a/../reg.md", srLinux, "punti"),
        ("~/reg.md", srLinux, "tilde"), ("\\reg.md", srWindows, "senza_lettera"), ("D:\\a\\..\\reg.md", srWindows, "punti")]:
      if mot(dest, sis) != motivo:
        ok523 = false
        cattivi523.add dest & " " & $sis & "→" & mot(dest, sis) & " "
    rec("AC-523", "i percorsi che non si riconoscono: `D:/reg.md` su Linux, `/reg.md` su Windows, `\\\\srv\\sh\\reg.md` e `//srv/sh/reg.md` su Linux, `D:reg.md`, `/a/../reg.md`, `~/reg.md`: RF-11 con il motivo di ciascuno", ok523, cattivi523)
    scrivi(dA / "csc" / "Luce.csc", cscLuce("-- [Registro delle decisioni]: /abs/REG.md\n-- D-7\n"))
    scrivi(dA / "csc" / "WORK_REGISTER.md", "")
    let xB = extDi(dA / "csc", @["Luce.csc"])
    rec("AC-523", "nel `.csc` un percorso assoluto in G1 resta RF-6 (D6 invariato)", cod(xB["Luce.csc"], "d:7") == "RF-6", $xB["Luce.csc"]["voci"])
    # rete (0.7)
    let r531 = [classificaPercorsoRinvio("\\\\srv\\sh\\reg\\WORK_REGISTER.md", srWindows), classificaPercorsoRinvio("//srv/sh/reg/WORK_REGISTER.md", srWindows), classificaPercorsoRinvio("\\\\SRV\\sh/reg\\WORK_REGISTER.md", srWindows)]
    rec("AC-531", "Windows: `\\\\srv\\sh\\reg\\WORK_REGISTER.md`, `//srv/sh/reg/WORK_REGISTER.md`, `\\\\SRV\\sh/reg\\WORK_REGISTER.md` hanno forma di rete con server `srv`/`SRV`, share `sh`, componenti `reg`, `WORK_REGISTER.md` (V2e, separatori mescolati)",
      r531.allIt(it.ok and it.tipo == tpRete and it.comps == @["reg", "WORK_REGISTER.md"]) and r531[0].radice.toLowerAscii == r531[2].radice.toLowerAscii, $r531.mapIt(it.radice))
    nonEsercitato("AC-531", "i tre percorsi di rete risolti sullo stesso registro e l'anteprima col percorso scritto", "serve Windows e una condivisione di rete: qui è provata la classificazione")
    var ok532 = true
    var cattivi532 = ""
    for (dest, motivo) in [("\\\\?\\D:\\reg.md", "prefisso"), ("\\\\.\\x\\reg.md", "prefisso"), ("\\\\?\\UNC\\srv\\sh\\reg.md", "prefisso"), ("\\\\srv\\reg.md", "rete_forma"), ("\\\\srv\\sh", "rete_forma"), ("//srv/sh/../reg.md", "punti")]:
      if mot(dest, srWindows) != motivo:
        ok532 = false
        cattivi532.add dest & "→" & mot(dest, srWindows) & " "
    rec("AC-532", "Windows: `\\\\?\\D:\\reg.md`, `\\\\.\\x\\reg.md`, `\\\\?\\UNC\\srv\\sh\\reg.md` (prefisso), `\\\\srv\\reg.md` e `\\\\srv\\sh` (senza condivisione o senza file), `//srv/sh/../reg.md` (punti): RF-11 con il motivo di ciascuno", ok532, cattivi532)
    nonEsercitato("AC-533", "rinvio di rete verso una condivisione non raggiungibile con un registro valido più in alto", "serve Windows e la rete: la logica è la stessa di AC-512 (destinazione assente = RF-11, mai un ricadere), provata su Linux")
    # AC-526, AC-534, AC-535: il percorso scritto (V15)
    let (o1, p1, _) = percorsoRinvioScritto("C:\\lavoro\\csc", "D:\\reg\\WORK_REGISTER.md", srWindows)
    let (o2, p2, _) = percorsoRinvioScritto("C:\\lavoro\\csc", "C:\\lavoro\\reg\\WORK_REGISTER.md", srWindows)
    let (o3, p3, _) = percorsoRinvioScritto("C:\\lavoro\\csc", "\\\\srv\\sh\\reg\\WORK_REGISTER.md", srWindows)
    let (o4, p4, _) = percorsoRinvioScritto("\\\\srv\\sh\\lavoro\\csc", "\\\\SRV\\SH\\reg\\WORK_REGISTER.md", srWindows)
    let (o5, p5, _) = percorsoRinvioScritto("\\\\srv\\sh\\lavoro\\csc", "\\\\srv\\altra\\reg\\WORK_REGISTER.md", srWindows)
    rec("AC-526", "Windows: `.csc` su C:, registro su D: → `D:/reg/WORK_REGISTER.md` (lettera maiuscola, `/`); sullo stesso disco → percorso relativo `../reg/WORK_REGISTER.md`", o1 and p1 == "D:/reg/WORK_REGISTER.md" and o2 and p2 == "../reg/WORK_REGISTER.md", p1 & " " & p2)
    rec("AC-534", "Windows: `.csc` su C:, registro su `\\\\srv\\sh\\…` → `//srv/sh/reg/WORK_REGISTER.md`; stessa condivisione (server e share senza maiuscole) → relativo; altra condivisione → `//srv/altra/…`",
      o3 and p3 == "//srv/sh/reg/WORK_REGISTER.md" and o4 and p4 == "../../reg/WORK_REGISTER.md" and o5 and p5 == "//srv/altra/reg/WORK_REGISTER.md", p3 & " " & p4 & " " & p5)
    nonEsercitato("AC-526", "la finestra di scelta del file e la scrittura del rinvio su Windows (IFileOpenDialog)", "serve Windows: qui la logica del percorso, e la compilazione con `nim check --os:windows`")
    nonEsercitato("AC-534", "la scelta di un file su una condivisione di rete con la finestra di Esplora file", "serve Windows e una condivisione di rete")
    let (o6, p6, _) = percorsoRinvioScritto("/mnt/nas/lavoro/csc", "/mnt/nas/reg/WORK_REGISTER.md", srLinux)
    let (o7, p7, _) = percorsoRinvioScritto("/run/user/1000/gvfs/smb-share:server=srv,share=sh/csc", "/mnt/altra/reg/WORK_REGISTER.md", srLinux)
    rec("AC-535", "Linux: cartella su una condivisione montata e registro sulla stessa o su un'altra montata: sempre un percorso relativo, mai una forma `//server/…`", o6 and p6 == "../../reg/WORK_REGISTER.md" and o7 and not p7.startsWith("/") and not p7.startsWith("//") and p7.endsWith("mnt/altra/reg/WORK_REGISTER.md"), p6 & " " & p7)

  # ---- AC-524, AC-525, AC-527, AC-528, AC-529, AC-530: «Il registro è in un'altra cartella…» (modello)
  block:
    let regOk = intest & "| D-30 | decisione | trenta | Chiuso | f | p | 2026 | 2026 |\n"
    for lg in ["it", "en"]:
      let d = newWd0()
      scrivi(d / "reg" / "WORK_REGISTER.md", regOk)
      scrivi(d / "csc" / "Luce.csc", cscLuce("-- D-30\n"))
      let fin = finDi(d / "csc", @["Luce.csc"])
      let e = reg(fin, nu("D-31", rinvio = d / "reg" / "WORK_REGISTER.md"), lg)
      let rinvio = readFile(d / "csc" / "WORK_REGISTER.md")
      let atteso = if lg == "it":
        "# WORK_REGISTER — rinvio\n\nIl registro delle decisioni di questa cartella è ../reg/WORK_REGISTER.md (BcddTool/DESIGN_RIFERIMENTI.md §6.7).\n\n[Registro delle decisioni]: ../reg/WORK_REGISTER.md\n"
        else: "# WORK_REGISTER — pointer\n\nThe decision register of this folder is ../reg/WORK_REGISTER.md (BcddTool/DESIGN_RIFERIMENTI.md §6.7).\n\n[Decision register]: ../reg/WORK_REGISTER.md\n"
      let ac = if lg == "it": "AC-524" else: "AC-525"
      rec(ac, "(" & lg & ") il rinvio nella cartella del `.csc` è il testo di V16 con `../reg/WORK_REGISTER.md`; la riga è in `reg/WORK_REGISTER.md`; `.prima` accanto al registro",
        e.ok and e.rinvioFatto and rinvio == atteso and readFile(d / "reg" / "WORK_REGISTER.md") == regOk & riga426("D-31", (if lg == "it": "Chiuso" else: "Chiuso")) & "\n" and
        readFile(d / "reg" / "WORK_REGISTER.md.prima") == regOk, e.errore & rinvio)
      azzeraRif()
      let x = extDi(d / "csc", @["Luce.csc"])
      rec(ac, "(" & lg & ") dopo, la decisione si risolve sul registro scelto, con «registro: ../reg/WORK_REGISTER.md» e «tramite il rinvio in WORK_REGISTER.md»", voce(x["Luce.csc"], "d:30")["ok"].getBool and x["Luce.csc"]["reg"].getStr == "../reg/WORK_REGISTER.md" and x["Luce.csc"]["rinvio"].getStr == "WORK_REGISTER.md", $x["Luce.csc"]["voci"])
    # AC-527: file non adatti
    let d2 = newWd0()
    scrivi(d2 / "csc" / "Luce.csc", cscLuce())
    scrivi(d2 / "s" / "vuoto.md", "senza decisioni\n")
    scrivi(d2 / "s" / "ptr.md", "[Registro delle decisioni]: vuoto.md\n")
    scrivi(d2 / "s" / "nota.txt", "| D-1 | decisione |\n")
    scrivi(d2 / "s" / "buono.md", regOk)
    let fin2 = finDi(d2 / "csc", @["Luce.csc"])
    var ok527 = true
    var perche527 = ""
    for (f, c) in [("vuoto.md", "senza_decisioni"), ("ptr.md", "a_rinvio"), ("nota.txt", "non_md"), ("manca.md", "assente"), ("buono.md", "")]:
      let r = controllaRinvioScelto(d2 / "s" / f, d2 / "csc")
      if r != c:
        ok527 = false
        perche527.add f & "→" & r & " "
    rec("AC-527", "un `.md` senza decisioni, un file di rinvio, un `.txt`, un file assente: il codice di V14; quello buono: nessuno", ok527, perche527)
    let e527 = reg(fin2, nu("D-1", rinvio = d2 / "s" / "vuoto.md"))
    rec("AC-527", "con il file scelto non adatto la scrittura è rifiutata e non si scrive niente (né rinvio né registro)", not e527.ok and not fileExists(d2 / "csc" / "WORK_REGISTER.md") and not fileExists(d2 / "s" / "WORK_REGISTER.md"), e527.errore)
    # AC-528: un WORK_REGISTER.md di soli lavori
    let d3 = newWd0()
    let lavori = "# lavori\n\n| id | tipo | oggetto |\n|---|---|---|\n| W-01 | work item | uno |\n"
    scrivi(d3 / "csc" / "WORK_REGISTER.md", lavori)
    scrivi(d3 / "reg" / "WORK_REGISTER.md", regOk)
    scrivi(d3 / "csc" / "Luce.csc", cscLuce("-- D-30\n"))
    let e3 = reg(finDi(d3 / "csc", @["Luce.csc"]), nu("D-31", rinvio = d3 / "reg" / "WORK_REGISTER.md"))
    rec("AC-528", "in fondo al file di lavori: riga vuota, la frase, riga vuota, la riga di rinvio; `.prima` uguale a prima; il resto uguale byte per byte",
      e3.ok and readFile(d3 / "csc" / "WORK_REGISTER.md") == lavori & "\nIl registro delle decisioni di questa cartella è ../reg/WORK_REGISTER.md (BcddTool/DESIGN_RIFERIMENTI.md §6.7).\n\n[Registro delle decisioni]: ../reg/WORK_REGISTER.md\n" and
      readFile(d3 / "csc" / "WORK_REGISTER.md.prima") == lavori, e3.errore & readFile(d3 / "csc" / "WORK_REGISTER.md"))
    azzeraRif()
    rec("AC-528", "le decisioni del `.csc` si risolvono sul registro scelto", voce(extDi(d3 / "csc", @["Luce.csc"])["Luce.csc"], "d:30")["ok"].getBool, "")
    # AC-529: un rinvio verso un file assente: la scelta non c'è
    let d4 = newWd0()
    scrivi(d4 / "csc" / "WORK_REGISTER.md", "[Registro delle decisioni]: ../manca.md\n")
    scrivi(d4 / "csc" / "Luce.csc", cscLuce("-- D-30\n"))
    let x4 = extDi(d4 / "csc", @["Luce.csc"])
    rec("AC-529", "rinvio verso un file assente: «Il registro è in un'altra cartella…» non si offre (`offriRinvio` falso), RF-11 visibile", not x4["Luce.csc"]["scrive"]["offriRinvio"].getBool and cod(x4["Luce.csc"], "d:30") == "RF-11", $x4["Luce.csc"]["scrive"])
    scrivi(d4 / "s" / "WORK_REGISTER.md", regOk)
    let e4 = reg(finDi(d4 / "csc", @["Luce.csc"]), nu("D-31", rinvio = d4 / "s" / "WORK_REGISTER.md"))
    rec("AC-529", "e se la scelta arriva lo stesso, la scrittura è rifiutata senza toccare niente", not e4.ok and readFile(d4 / "csc" / "WORK_REGISTER.md") == "[Registro delle decisioni]: ../manca.md\n", e4.errore)
    # AC-530: la riga fallisce dopo il rinvio
    let d5 = newWd0()
    scrivi(d5 / "reg" / "WORK_REGISTER.md", regOk)
    scrivi(d5 / "csc" / "Luce.csc", cscLuce("-- D-30\n"))
    let e5 = reg(finDi(d5 / "csc", @["Luce.csc"]), nu("D-31", rinvio = d5 / "reg" / "WORK_REGISTER.md"), g = Ganci(falliscaRiga: true))
    azzeraRif()
    rec("AC-530", "la riga nel registro scelto fallisce dopo il rinvio: il rinvio resta ed è valido, nessuna riga nuova, messaggio «Ho scritto il rinvio a …; la decisione non è stata registrata: …»",
      not e5.ok and e5.rinvioFatto and "Ho scritto il rinvio a ../reg/WORK_REGISTER.md; la decisione non è stata registrata:" in e5.errore and readFile(d5 / "reg" / "WORK_REGISTER.md") == regOk and
      voce(extDi(d5 / "csc", @["Luce.csc"])["Luce.csc"], "d:30")["ok"].getBool, e5.errore)
    # U6: dopo la creazione, le altre cartelle che non trovano il registro
    let d6 = newWd0()
    scrivi(d6 / "a" / "Luce.csc", cscLuce())
    scrivi(d6 / "b" / "Altra.csc", cscNudo("Altra"))
    let fin6 = finDi(d6 / "a", @["Luce.csc"]) & finDi(d6 / "b", @["Altra.csc"])
    let e6 = reg(fin6, nu("D-1"), principale = d6 / "a")
    rec("AC-499", "dopo la creazione in una cartella, un'altra cartella aperta che non trova il registro lo fa sapere (U6, S18)", e6.ok and e6.creato and altreSenzaRegistro(fin6, "Luce.csc", paroleRiservate, principale = d6 / "a"), e6.errore)
  # i testi nuovi dell'editor ci sono nelle due lingue (pagina e Nim)
  block:
    let tj = readFile(root / "editor" / "pagina" / "testi.js")
    var tutti = true
    var mancano = ""
    for k in ["ap_menu", "ap_nuova", "nd_titolo", "nd_ok", "nd_altra", "nd_aggiungo", "rf11", "rf12", "rf11_rete_su_linux", "rf11_rete_forma", "ap_non_nel_registro", "nd_crea_registro", "nd_dove_rinvio"]:
      if tj.count("\"" & k & "\"") != 2:
        tutti = false
        mancano.add k & " "
    rec("AC-496", "i testi del menu, di «Nuova decisione», del rinvio e dei codici RF-11 e RF-12 ci sono in italiano e in inglese", tutti, mancano)
    rec("AC-492", "il registro si scrive solo con la scrittura sicura di bcdd (`safeReplace`) e il codice non usa timer né rete", "safeReplace(" in readFile(root / "editor" / "edreg.nim") and "g_timeout" notin readFile(root / "editor" / "edreg.nim") and
      not readFile(root / "editor" / "edreg.nim").contains("httpclient"), "")


block w25chi:
  let cfg = tmpBase / "cfgchi"
  createDir(cfg)
  putEnv("XDG_CONFIG_HOME", cfg)
  rec("AC-497", "«Chi decide» si ricorda nel file `chi` della configurazione: assente dà vuoto, dopo `ricordaChi` si rilegge", leggiChi() == "" and ricordaChi("operatore") and leggiChi() == "operatore" and readFile(cfg / "bcdd-editor" / "chi") == "operatore\n", "")
  delEnv("XDG_CONFIG_HOME")

# ---- la finestra: il menu, «Nuova decisione», «Registra e approva» (sotto Xvfb)
block w25regfin:
  let oggi = now().format("yyyy-MM-dd")
  const intest = "| id | tipo | oggetto | stato | fonte autoritativa | prova di chiusura | aperto | ultimo riscontro |\n|---|---|---|---|---|---|---|---|\n"
  proc scrivi(f, testo: string) =
    createDir(f.parentDir)
    writeFile(f, testo)
  proc cscNudo(nome: string, ratif = ""): string =
    "CSC " & nome & " VERSION 0.1\n  STATUS " & (if ratif.len == 0: "HYPOTHESIS" else: "RATIFIED BY " & ratif) & "\n  PURPOSE \"prova\"\nEND\n"
  let luce = "CSC Luce VERSION 0.1\n  STATUS HYPOTHESIS\n  PURPOSE \"La luce\"\n  EVENT IN accendi()\n  GUARANTEE g1: VERBAL \"La luce si accende\"\n                VERIFY BY INSPECTION \"il registro\"\n  GUARANTEE g2: VERBAL \"La luce si spegne\"\n                VERIFY BY INSPECTION \"il registro\"\nEND\n"
  let lampada = "ENTITY Lampada VERSION 0.1\n  PURPOSE \"La lampada\"\n  OFFERS Luce\nEND\n"
  let regPiccolo = intest & "| D-419 | decisione | quattrocentodiciannove | Chiuso | f | p | 2026 | 2026 |\n| D-420 | decisione | Ventesima Decisione | Chiuso | f | p | 2026 | 2026 |\n| D-7 | decisione | vecchia | Superato | f | p | 2026 | 2026 |\n"
  proc cartellaReg(registro: string): string =
    result = newWd0()
    if registro.len > 0: scrivi(result / "WORK_REGISTER.md", registro)
    scrivi(result / "Luce.csc", luce)
    scrivi(result / "Lampada.csc", lampada)
    scrivi(result / "Altra.csc", cscNudo("Altra", "D-425"))
  proc sessReg(d: string, clic: string, extra: seq[(string, string)] = @[], lang = "it"): (Sess, seq[string]) =
    var s = nuovaSessione()
    s.avviaEditor(@["--lang", lang, "--dir", d, "Lampada"], root, extra & @[("BCDD_EDITOR_PROVA_CLIC", clic & "|?FINE")])
    discard attendi(s.trace, "sonda Q:FINE", 40)
    sleep(300)
    raccogli(s)
    result = (s, sondeDi(s))
  proc rigaNuova(id: string, cosa = "Luce.csc, Luce: connettore intero", chi = "operatore", perche = "provata sul banco", stato = "Chiuso"): string =
    "| " & id & " | decisione | " & oggi & ", " & chi & ": " & cosa & " | " & stato & " | " & perche & " | registrata da bcdd-editor | " & oggi & " | " & oggi & " |"
  if not xvfbOk:
    for ac in ["AC-494", "AC-495", "AC-496", "AC-497", "AC-498", "AC-499", "AC-501", "AC-503", "AC-506", "AC-518", "AC-524", "AC-527"]: senzaXvfb(ac, "sessione con Xvfb")
  else:
    # ---- AC-494, AC-496: il menu e il campo scritto a mano
    block:
      let d = cartellaReg(regPiccolo)
      var (s, q) = sessReg(d, "#c-Luce|@b-approva-intero|?a-reg|?a-menu|=a-menu-cerca:419|?a-voce-419|?a-voce-420|=a-menu-cerca:ventesima|?a-voce-419|?a-voce-420|=a-menu-cerca:|?a-voce-419|@a-voce-420|!a-num|?a-num-reg|=a-num:D-500|?a-num-reg|!a-ok|?a-menu-nota")
      rec("AC-494", "la pagina risponde a tutte le sonde del menu", q.len >= 12, $q.len & " " & cut(leggiSe(s.trace)))
      if q.len >= 12:
        rec("AC-492", "il modulo dice il registro del progetto (G4)", "Registro delle decisioni: WORK_REGISTER.md" in q[0], q[0])
        rec("AC-492", "il menu ha D-420 e D-419 (non D-7, `Superato`), D-420 sopra D-419", "D-420 — Ventesima Decisione" in q[1] and "D-419 — quattrocentodiciannove" in q[1] and "D-7" notin q[1] and q[1].find("D-420") < q[1].find("D-419"), q[1])
        rec("AC-494", "nel campo di ricerca `419`: resta la voce col numero, l'altra è nascosta; poi `ventesima` (maiuscole diverse): solo D-420; campo vuoto: tutte",
          "a-voce-419 visibile" in q[2] and "a-voce-420 nascosto" in q[3] and "a-voce-419 nascosto" in q[4] and "a-voce-420 visibile" in q[5] and "a-voce-419 visibile" in q[6], cut(q.join(" / "), 700))
        rec("AC-495", "scegliere una voce scrive il suo numero nel campo e mostra la riga del registro (P4)", "valore=D-420" in q[7] and "D-420 è già nel registro" in q[8] and "Ventesima Decisione" in q[8], q[7] & " / " & q[8])
        rec("AC-496", "un numero scritto a mano che non c'è nel registro: l'avviso di A2 con «Nuova decisione D-500» e Approva spento (D-435)", "D-500 non è nel registro: sceglilo dal menu o registralo con «Nuova decisione D-500»" in q[9] and "spento" in q[10], q[9] & " / " & q[10])
      s.finisci()
    # ---- AC-495: scegliere dal menu e approvare: `ratify` parte con quel numero e il registro non cambia
    block:
      let d = cartellaReg(regPiccolo)
      let prima = readFile(d / "WORK_REGISTER.md")
      var (s, q) = sessReg(d, "#c-Luce|@b-approva-intero|@a-voce-420|@a-ok")
      rec("AC-495", "`ratify` parte con D-420; la CSC ha `RATIFIED BY D-420`; il registro è uguale byte per byte e non c'è `.prima`",
        righe(s.lanci).anyIt(it.startsWith("ratify") and it.endsWith("D-420")) and "RATIFIED BY D-420" in readFile(d / "Luce.csc") and readFile(d / "WORK_REGISTER.md") == prima and not fileExists(d / "WORK_REGISTER.md.prima"),
        cut(leggiSe(s.lanci)))
      s.finisci()
    # ---- AC-497, AC-501: «Nuova decisione» dalle tre strade, i campi e gli errori
    block:
      let d = cartellaReg(regPiccolo)
      var (s, q) = sessReg(d, "#c-Luce|@a-sel-g1|@a-nuova|!nd-id|!nd-data|!nd-chi|!nd-cosa|?nd-stato|!nd-stato|?a-num|!a-num|@nd-annulla|@a-sel-g2|@a-nuova|!nd-cosa|@nd-annulla|@b-approva-intero|@a-nuova|!nd-cosa|!nd-ok|" &
        "=nd-chi:|?nd-err-chi|=nd-chi:" & 'x'.repeat(61) & "|?nd-err-chi|=nd-chi:operatore|=nd-data:2026-02-30|?nd-err-data|=nd-data:2026-11-29|=nd-perche:|?nd-err-perche|!nd-ok|=nd-perche:p|!nd-ok|=nd-id:D-07|?nd-err-id|!nd-ok|=nd-id:D-425|?nd-err-id|=nd-id:Dx|?nd-err-id|?nd-motivo")
      rec("AC-497", "la pagina risponde a tutte le sonde di «Nuova decisione»", q.len >= 22, $q.len & " " & cut(leggiSe(s.trace)))
      if q.len >= 22:
        rec("AC-497", "da una riga (g1): ID D-426 (massimo D-420, e `RATIFIED BY D-425` di un'altra CSC), data di oggi, Chi decide vuoto la prima volta, «Cosa approva» `Luce.csc, Luce: g1`, Stato Chiuso; il campo del modulo resta vuoto (P3)",
          "valore=D-426" in q[0] and ("valore=" & oggi) in q[1] and q[2].endsWith("valore=") and "valore=Luce.csc, Luce: g1" in q[3] and "valore=chiuso" in q[5] and "valore=" in q[7] and "valore=D" notin q[7], cut(q.join(" / "), 600))
        rec("AC-501", "il menu Stato ha solo Chiuso, Aperto, In corso", "ChiusoApertoIn corso" in q[4], q[4])
        rec("AC-497", "dalle righe scelte g1, g2: `Luce.csc, Luce: g1, g2`; dal connettore intero: `Luce.csc, Luce: connettore intero`", "valore=Luce.csc, Luce: g1, g2" in q[8] and "valore=Luce.csc, Luce: connettore intero" in q[9], q[8] & " / " & q[9])
        rec("AC-501", "senza Chi decide: errore e «Registra e approva» spento; con 61 caratteri: «troppo lungo»; data 2026-02-30: «Data non valida»; senza Perché: spento",
          "Compila il campo «Chi decide»" in q[11] and "troppo lungo" in q[12] and "Data non valida" in q[13] and "Compila il campo «Perché»" in q[14] and "spento" in q[10] and "spento" in q[15], cut(q.join(" / "), 900))
        rec("AC-501", "con tutti i campi buoni «Registra e approva» è acceso", "acceso" in q[16], q[16])
        rec("AC-500", "`D-07` quando c'è D-7 (K3, per valore) e `D-425` (solo come RATIFIED BY in un'altra CSC): bottone spento con il motivo; `Dx` non è un ID",
          "il numero c'è già nel registro" in q[17] and "spento" in q[18] and "D-425 è già usato" in q[19] and "Scrivilo così" in q[20], cut(q.join(" / "), 900))
      rec("AC-497", "aprire e chiudere la finestra non scrive niente: nessun save, nessun ratify, registro uguale", not righe(s.lanci).anyIt(it.startsWith("ratify") or it.startsWith("save")) and readFile(d / "WORK_REGISTER.md") == regPiccolo, cut(leggiSe(s.lanci)))
      s.finisci()
    # ---- AC-498: «Registra e approva» sul banco
    block:
      let d = cartellaReg(regPiccolo)
      var (s, q) = sessReg(d, "#c-Luce|@b-approva-intero|@a-nuova|=nd-chi:operatore|=nd-perche:provata sul banco|!nd-ok|@nd-ok|?nd-motivo|?esito")
      rec("AC-498", "con «Registra e approva»: una riga in più dopo l'ultima di decisione, uguale a F2 (data di oggi); la CSC ha `RATIFIED BY D-426`",
        readFile(d / "WORK_REGISTER.md") == regPiccolo & rigaNuova("D-426") & "\n" and "RATIFIED BY D-426" in readFile(d / "Luce.csc") and righe(s.lanci).anyIt(it.startsWith("ratify") and it.endsWith("D-426")),
        readFile(d / "WORK_REGISTER.md"))
      rec("AC-498", "`WORK_REGISTER.md.prima` è il registro di prima; «Chi decide» è ricordato nel file `chi` della configurazione", readFile(d / "WORK_REGISTER.md.prima") == regPiccolo and
        leggiSe(s.dir / "xdg_config" / "bcdd-editor" / "chi").strip == "operatore", "")
      rec("AC-498", "la finestra si chiude e lo Stato dice la decisione registrata", q.len >= 3 and "decisione D-426 registrata" in q[2], q.join(" / "))
      s.finisci()
    # ---- AC-499: nessun registro: «Il registro non c'è: lo creo in …»
    block:
      let d = cartellaReg("")
      var (s, q) = sessReg(d, "#c-Luce|@b-approva-intero|?a-menu-nota|!a-nuova|!a-num-libero|@a-nuova|?nd-dove|!nd-id|=nd-chi:operatore|=nd-perche:provata sul banco|@nd-ok|?nd-motivo")
      rec("AC-499", "senza registro: menu spento con «nessun registro delle decisioni trovato»; «Nuova decisione» acceso; propone D-426 (D-425 è RATIFIED BY) e «Il registro non c'è: lo creo in WORK_REGISTER.md»",
        q.len >= 5 and "nessun registro delle decisioni trovato" in q[0] and "acceso" in q[1] and "Il registro non c'è: lo creo in WORK_REGISTER.md" in q[3] and "valore=D-426" in q[4], q.join(" / "))
      let atteso = "# WORK_REGISTER — registro delle decisioni\n\nCreato da bcdd-editor il " & oggi & ". Ogni riga che comincia con «| D-» è una decisione (BcddTool/DESIGN_RIFERIMENTI.md §6.4).\n\n" & intest & rigaNuova("D-426") & "\n"
      rec("AC-499", "dopo: `WORK_REGISTER.md` nella cartella della CSC con esattamente il testo di U5; nessun `.prima`; la CSC è approvata",
        readFile(d / "WORK_REGISTER.md") == atteso and not fileExists(d / "WORK_REGISTER.md.prima") and "RATIFIED BY D-426" in readFile(d / "Luce.csc"), cut(leggiSe(d / "WORK_REGISTER.md"), 500))
      s.finisci()
    # ---- AC-503: il registro cambia fra la rilettura e la scrittura; la finestra resta aperta con l'ID ricalcolato
    block:
      let d = cartellaReg(regPiccolo)
      var (s, q) = sessReg(d, "#c-Luce|@b-approva-intero|@a-nuova|=nd-chi:operatore|=nd-perche:provata sul banco|@nd-ok|?nd-esito|!nd-id|!nd-chi|!nd-perche|!nd-ok",
        @[("BCDD_EDITOR_PROVA_REG", "riga:| D-426 | decisione | altra sessione |\\n")])
      rec("AC-503", "nessuna scrittura (W6): il registro ha solo la riga dell'altra sessione e la CSC non è approvata",
        readFile(d / "WORK_REGISTER.md") == regPiccolo & "| D-426 | decisione | altra sessione |\n" and "RATIFIED BY" notin readFile(d / "Luce.csc"), readFile(d / "WORK_REGISTER.md"))
      rec("AC-503", "la finestra resta aperta con il messaggio «il registro è cambiato…», l'ID ricalcolato D-427 e gli altri campi intatti",
        q.len >= 4 and "il registro è cambiato" in q[0] and "valore=D-427" in q[1] and "valore=operatore" in q[2] and "valore=provata sul banco" in q[3], q.join(" / "))
      s.finisci()
    # ---- AC-506: Torna indietro non toglie la riga; l'impronta cambiata non scrive niente
    block:
      let d = cartellaReg(regPiccolo)
      var (s, q) = sessReg(d, "#c-Luce|@b-approva-intero|@a-nuova|=nd-chi:operatore|=nd-perche:provata sul banco|@nd-ok|@b-annulla|@f-ok|?esito")
      rec("AC-506", "«Torna indietro» riporta la CSC com'era (nessun `RATIFIED BY`), la riga resta nel registro, e il messaggio lo dice (W11)",
        "RATIFIED BY" notin readFile(d / "Luce.csc") and rigaNuova("D-426") in readFile(d / "WORK_REGISTER.md") and q.len >= 1 and "la decisione D-426 resta nel registro" in q[0], q.join(" / "))
      s.finisci()
      let d2 = cartellaReg(regPiccolo)
      var (s2, q2) = sessReg(d2, "#c-Luce|@b-approva-intero|@a-nuova|=nd-chi:operatore|=nd-perche:provata sul banco|@nd-ok|?nd-esito|!nd-ok",
        @[("BCDD_EDITOR_PROVA_PRIMA", d2 / "Luce.csc" & "|" & luce & "-- cambiato fuori\\n")])
      rec("AC-506", "con l'impronta della CSC cambiata dopo la lettura: nessuna scrittura, né registro né CSC (W10); la finestra resta aperta con il messaggio",
        readFile(d2 / "WORK_REGISTER.md") == regPiccolo and "RATIFIED BY" notin readFile(d2 / "Luce.csc") and q2.len >= 1 and "è cambiato dopo che l'hai letto" in q2[0], q2.join(" / "))
      s2.finisci()
    # ---- AC-524, AC-525: «Il registro è in un'altra cartella…» (versione di prova: BCDD_EDITOR_PROVA_RINVIO)
    for lg in ["it", "en"]:
      let d = newWd0()
      let regOk = intest & "| D-30 | decisione | trenta | Chiuso | f | p | 2026 | 2026 |\n"
      scrivi(d / "reg" / "WORK_REGISTER.md", regOk)
      scrivi(d / "csc" / "Luce.csc", luce)
      scrivi(d / "csc" / "Lampada.csc", lampada)
      let ac = if lg == "it": "AC-524" else: "AC-525"
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", lg, "--dir", d / "csc", "Lampada"], root, @[("BCDD_EDITOR_PROVA_RINVIO", d / "reg" / "WORK_REGISTER.md"),
        ("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|@b-approva-intero|@a-nuova|?nd-dove|!nd-ok|@nd-modo-rinvio|!nd-ok|@nd-scegli|?nd-scelto|?nd-dove|=nd-chi:operatore|=nd-perche:provata sul banco|!nd-ok|@nd-ok|?FINE")])
      discard attendi(s.trace, "sonda Q:FINE", 40)
      sleep(300)
      let q = sondeDi(s)
      rec(ac, "(" & lg & ") la scelta c'è se non c'è registro; con «" & (if lg == "it": "Il registro è in un'altra cartella…" else: "The register is in another folder…") & "» e il file scelto la finestra mostra il percorso che si scrive",
        q.len >= 6 and "../reg/WORK_REGISTER.md" in q[4], q.join(" / "))
      let rinvio = leggiSe(d / "csc" / "WORK_REGISTER.md")
      rec(ac, "(" & lg & ") il rinvio è nella cartella del `.csc`, la riga è nel registro scelto, la CSC è approvata",
        "../reg/WORK_REGISTER.md" in rinvio and (if lg == "it": "[Registro delle decisioni]: ../reg/WORK_REGISTER.md" else: "[Decision register]: ../reg/WORK_REGISTER.md") in rinvio and
        readFile(d / "reg" / "WORK_REGISTER.md").endsWith("\n" & rigaNuova("D-31", cosa = (if lg == "it": "Luce.csc, Luce: connettore intero" else: "Luce.csc, Luce: whole connector")) & "\n") and "RATIFIED BY D-31" in readFile(d / "csc" / "Luce.csc"), cut(rinvio, 300) & " / " & cut(readFile(d / "reg" / "WORK_REGISTER.md"), 400))
      s.finisci()
    # ---- AC-527: un file scelto non adatto: bottone spento con il motivo, nessun file scritto
    block:
      let d = newWd0()
      scrivi(d / "csc" / "Luce.csc", luce)
      scrivi(d / "csc" / "Lampada.csc", lampada)
      scrivi(d / "s" / "vuoto.md", "senza decisioni\n")
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", "it", "--dir", d / "csc", "Lampada"], root, @[("BCDD_EDITOR_PROVA_RINVIO", d / "s" / "vuoto.md"),
        ("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|@b-approva-intero|@a-nuova|@nd-modo-rinvio|@nd-scegli|?nd-motivo|!nd-ok|?FINE")])
      discard attendi(s.trace, "sonda Q:FINE", 40)
      sleep(300)
      let q = sondeDi(s)
      rec("AC-527", "un `.md` senza decisioni: «Registra e approva» spento con «il file scelto non ha decisioni»; nessun file scritto",
        q.len >= 3 and "il file scelto non ha decisioni" in q[0] and "spento" in q[1] and not fileExists(d / "csc" / "WORK_REGISTER.md"), q.join(" / "))
      s.finisci()

# 080:7:20 AC-575..AC-580 (BCDD/ «La vista da dentro con le varianti»): un composto con VARIANT. Fixture sintetica (nomi neutri):
# due parti comuni (cattura, modulo) e tre varianti di «modo» che ridichiarano `master` e `firmware` con entità diverse (la `c` ha anche `ponte`).
# Prima della correzione: 12 linee «Rete» (3 master x 4 che usano Rete) invece di 1, 1 e 2; ora una configurazione per scelta.
block:
  proc fxVarianti(conProblema = false): string =
    let d = newWd0()
    for (n, t) in [("Orologio", "CSC Orologio VERSION 0.1\n  PURPOSE \"Il tempo di riferimento\"\nEND\n"),
        ("Rete", "CSC Rete VERSION 0.1\n  PURPOSE \"Il canale fra master e firmware\"\nEND\n"),
        ("Misura", "CSC Misura VERSION 0.1\n  PURPOSE \"La misura che il sistema offre\"\nEND\n"),
        ("Segnale", "CSC Segnale VERSION 0.1\n  PURPOSE \"Un segnale che nessuno usa\"\nEND\n"),
        ("Cattura", "ENTITY Cattura VERSION 0.1\n  PURPOSE \"Fornisce il tempo\"\n  OFFERS Orologio\nEND\n"),
        ("Modulo", "ENTITY Modulo VERSION 0.1\n  PURPOSE \"Produce la misura\"\n  OFFERS Misura\nEND\n"),
        ("PonteC", "ENTITY PonteC VERSION 0.1\n  PURPOSE \"Il ponte della variante c\"\n  USES Rete\n" & (if conProblema: "  OFFERS Segnale\n" else: "") & "END\n"),
        ("Sistema", "ENTITY Sistema VERSION 0.1\n  PURPOSE \"Un composto con tre varianti\"\n  OFFERS Misura\n  COMPOSED OF\n    cattura : Cattura\n    modulo  : Modulo\n" &
          "  VARIANT modo = a\n    master   : MasterA\n    firmware : FirmwareA\n  VARIANT modo = b\n    master   : MasterB\n    firmware : FirmwareB\n" &
          "  VARIANT modo = c\n    master   : MasterC\n    ponte    : PonteC\n    firmware : FirmwareC\nEND\n")]:
      writeFile(d / (n & ".csc"), t)
    for x in ["A", "B", "C"]:
      writeFile(d / ("Master" & x & ".csc"), "ENTITY Master" & x & " VERSION 0.1\n  PURPOSE \"Il master della variante " & x.toLowerAscii & "\"\n  OFFERS Rete\n  USES Orologio\nEND\n")
      writeFile(d / ("Firmware" & x & ".csc"), "ENTITY Firmware" & x & " VERSION 0.1\n  PURPOSE \"Il firmware della variante " & x.toLowerAscii & "\"\n  USES Rete\nEND\n")
    d
  proc modelloVarianti(d: string): (JsonNode, seq[(string, JsonNode)]) =
    var caricati: seq[(string, JsonNode)]
    var nomi: seq[string]
    for f in walkFiles(d / "*.csc"): nomi.add f.extractFilename
    nomi.sort()
    for f in nomi:
      let j = jsonDi(@["--dir", ".", f], d)
      if j != nil: caricati.add (f, j)
    (buildBanco("var", caricati), caricati)
  proc entV(m: JsonNode, n: string): JsonNode =
    for e in m["entita"]:
      if e["nome"].getStr == n: return e
    newJNull()
  proc contaAcc(c: JsonNode, csc: string): int =
    for a in c["accoppiamenti"]:
      if a["csc"].getStr == csc: inc result
  block:
    let d = fxVarianti()
    let (m, caricati) = modelloVarianti(d)
    let e = entV(m, "Sistema")
    var jS: JsonNode
    for (f, j) in caricati:
      if f == "Sistema.csc": jS = j
    rec("AC-575", "il modello di Sistema porta la dimensione «modo» con a, b, c e tre configurazioni; il check è senza errori",
      e.kind == JObject and e["varianti"].len == 1 and e["varianti"][0]["scelte"].mapIt(it.getStr) == @["a", "b", "c"] and e["configurazioni"].len == 3 and
      jS["rapporto"]["errori"].len == 0, cut($e["varianti"] & $jS["rapporto"]["errori"], 300))
    var righeCfg: seq[string]
    var coerenti = true
    for i, c in e["configurazioni"].getElems:
      let sc = c["scelte"][0].getStr
      let rete = contaAcc(c, "Rete")
      let tot = c["accoppiamenti"].len
      # lo stesso conto di `bcdd check`: gli usi della variante `modo = x` che hanno un'offerta
      var usi = 0
      for u in jS["rapporto"]["usi"]:
        if u["in"].kind == JString and u["in"].getStr == "modo = " & sc and u["esito"].getStr == "offerta": inc usi
      righeCfg.add sc & ": Rete=" & $rete & " tot=" & $tot & " usi=" & $usi
      if tot != usi: coerenti = false
    rec("AC-575", "linee «Rete» per variante: a=1, b=1, c=2 (non 12); gli accoppiamenti di ogni scelta sono tanti quanti gli usi con offerta di `bcdd check` in quella variante",
      e["configurazioni"].mapIt(contaAcc(it, "Rete")) == @[1, 1, 2] and coerenti, righeCfg.join("; "))
    rec("AC-575", "i campi di primo livello sono quelli della prima scelta (a)", e["accoppiamenti"] == e["configurazioni"][0]["accoppiamenti"] and e["stato"].getStr == "chiusa", $e["stato"])
    # AC-576: nessun accoppiamento fra parti di varianti diverse; ogni parte porta la sua variante
    var comuni, invariante = 0
    for p in e["parti"]:
      if p["variante"].kind == JNull: inc comuni else: inc invariante
    var fuori = 0
    for c in e["configurazioni"]:
      let sc = c["scelte"][0].getStr
      proc inConf(p: JsonNode): bool = p["variante"].kind == JNull or p["variante"]["scelta"].getStr == sc
      for a in c["accoppiamenti"]:
        var pa, pb: JsonNode
        for p in e["parti"]:
          if p["parte"].getStr == a["da"].getStr and inConf(p): pa = p
          if p["parte"].getStr == a["a"].getStr and inConf(p): pb = p
        if pa == nil or pb == nil or not (a["csc"].getStr in pa["offre"].mapIt(it.getStr)) or not (a["csc"].getStr in pb["usa"].mapIt(it.getStr)): inc fuori
    rec("AC-576", "9 parti: 2 comuni e 7 di variante, ognuna con (dimensione, scelta); ogni accoppiamento di una scelta lega due parti di quella scelta (o comuni)",
      comuni == 2 and invariante == 7 and fuori == 0, "comuni=" & $comuni & " variante=" & $invariante & " fuori=" & $fuori)
    # senza VARIANT: nessuna dimensione, nessuna configurazione, parti senza variante
    let dA = cartellaAlbero()
    let (mA, _) = modelloVarianti(dA)
    var semplice = true
    for x in mA["entita"]:
      if x["varianti"].len != 0 or x["configurazioni"].len != 0: semplice = false
      for p in x["parti"]:
        if p["variante"].kind != JNull: semplice = false
    rec("AC-579", "senza VARIANT: `varianti` e `configurazioni` vuote, nessuna parte con variante (modello come prima)", semplice and mA["entita"].len >= 8, $mA["entita"].len)
  block:
    # AC-577: problemi e stato per configurazione: un'offerta che nessuno usa nella sola variante c
    let d = fxVarianti(conProblema = true)
    let (m, _) = modelloVarianti(d)
    let e = entV(m, "Sistema")
    let st = e["configurazioni"].mapIt(it["stato"].getStr)
    let pr = e["configurazioni"].mapIt(it["problemi"].len)
    rec("AC-577", "con un problema solo nella variante c: stato chiusa, chiusa, zoppa; problemi 0, 0, 1 (E17); il primo livello (a) è chiusa",
      st == @["chiusa", "chiusa", "zoppa"] and pr == @[0, 0, 1] and e["configurazioni"][2]["problemi"][0]["codice"].getStr == "E17" and e["stato"].getStr == "chiusa", $st & $pr)
  block:
    # AC-581: «Nuova parte» su un composto con VARIANT scrive fra le parti comuni, mai dentro una VARIANT
    let d = fxVarianti()
    let (_, caricati) = modelloVarianti(d)
    var jS: JsonNode
    for (f, j) in caricati:
      if f == "Sistema.csc": jS = j
    var err = ""
    let nuovo = aggiungiParte(readFile(d / "Sistema.csc"), jS, "Sistema", "extra", "Modulo", err)
    let rr = nuovo.splitLines()
    rec("AC-581", "la parte nuova sta subito dopo l'ultima parte comune, prima della prima VARIANT",
      err == "" and rr.len > 8 and rr[6].strip == "extra : Modulo" and rr[7].strip.startsWith("VARIANT modo = a"), err & " " & cut(nuovo, 400))
  # AC-578, AC-580 (finestra): il selettore, il cambio di variante, i comandi spenti sulle parti di variante
  block:
    let d = fxVarianti()
    let prima = fotografia(d)
    let acc = "*[data-id=\"acc-Rete\"]"
    let ps = "*[data-id^=\"p-\"]"
    var s = sessAlbero(d, "#alb:Sistema|@t-dentro|?sel-variante|" & acc & "|" & ps & "|?p-master|?p-firmware|@sv-modo-c|" & acc & "|" & ps & "|?p-master|?p-ponte|" &
      "@t-fuori|@t-dentro|?p-ponte|@sv-modo-b|" & acc & "|" & ps & "|?p-master|?p-ponte|@sv-modo-a|?sv-modo-a|" & "?FINE", "sonda Q:FINE")
    let q = sondeDi(s)
    let ok = q.len >= 16
    rec("AC-578", "la sessione risponde a tutte le sonde", ok, cut($q, 900))
    if ok:
      rec("AC-578", "all'apertura: il selettore «Variante «modo»:» con a, b, c; scelta a: 1 linea Rete, 4 parti, master = MasterA, firmware = FirmwareA",
        "visibile" in q[0] and "Variante «modo»:" in q[0] and q[1].startsWith(acc & " 1 ") and q[2].startsWith(ps & " 4 ") and "MasterA" in q[3] and "FirmwareA" in q[4], cut($q[0 .. 4], 700))
      rec("AC-578", "variante c: 2 linee Rete, 5 parti, master = MasterC, ponte = PonteC",
        q[5].startsWith(acc & " 2 ") and q[6].startsWith(ps & " 5 ") and "MasterC" in q[7] and "PonteC" in q[8], cut($q[5 .. 8], 700))
      rec("AC-578", "la scelta si ricorda per entità: fuori e di nuovo dentro, il ponte c'è ancora; variante b: 1 linea, 4 parti, MasterB, niente ponte",
        "PonteC" in q[9] and q[10].startsWith(acc & " 1 ") and q[11].startsWith(ps & " 4 ") and "MasterB" in q[12] and "assente" in q[13], cut($q[9 .. 13], 700))
    rec("AC-578", "niente scritto: nessun file cambia, nessun save", fotografia(d) == prima and azioniLanci(s).count("save") == 0, $azioniLanci(s))
    s.finisci()
  block:
    let d = fxVarianti()
    let prima = fotografia(d)
    var s = sessAlbero(d, "#alb:Sistema|@t-dentro|@sv-modo-c|#p-master|!b-togli|!b-rinomina-posto|!b-copie|~b-rinomina-posto|#p-cattura|!b-togli|!b-rinomina-posto|!b-copie|" &
      "?b-passa|!b-connettore|~b-connettore|?FINE", "sonda Q:FINE")
    let q = sondeDi(s)
    let ok = q.len >= 11
    rec("AC-580", "la sessione risponde a tutte le sonde", ok, cut($q, 900))
    if ok:
      # per riga, Togli e Copie sono accesi anche su una parte di variante; Rinomina resta spento, con il motivo nel titolo
      rec("AC-580", "una parte dentro una VARIANT (master, scelta c): Togli e Copie accesi (scrittura per riga); Rinomina spento, con il motivo nel titolo",
        "acceso" in q[0] and "spento" in q[1] and "acceso" in q[2] and "dentro una variante" in q[3], cut($q[0 .. 3], 700))
      rec("AC-580", "una parte comune (cattura): Togli, Rinomina e Copie accesi",
        "acceso" in q[4] and "acceso" in q[5] and "acceso" in q[6], cut($q[4 .. 6], 500))
      rec("AC-580", "Nuovo connettore fra due parti: acceso, senza più la frase «solo le parti comuni»",
        "acceso" in q[8] and "solo le parti comuni" notin q[9], cut($q[7 .. 9], 500))
    rec("AC-580", "niente scritto", fotografia(d) == prima and azioniLanci(s).count("save") == 0, $azioniLanci(s))
    s.finisci()
  block:
    # AC-579: un'entità senza VARIANT non ha il selettore
    let d = cartellaAlbero()
    var s = sessAlbero(d, "#alb:Ascensore|@t-dentro|?sel-variante|?FINE", "sonda Q:FINE")
    let q = sondeDi(s)
    rec("AC-579", "senza VARIANT il selettore resta nascosto", q.len >= 2 and "nascosto" in q[0], cut($q, 300))
    s.finisci()
  block:
    # AC-582: Togli l'entità di un'entità usata dentro una VARIANT non scrive (toglierebbe per nome anche i posti omonimi delle altre varianti)
    let d = fxVarianti()
    let prima = fotografia(d)
    var s = sessAlbero(d, "#alb:Sistema/master|@b-togli-entita|@f-ok|?esito|?FINE", "sonda Q:FINE")
    let q = sondeDi(s)
    rec("AC-582", "Togli l'entità MasterA (posto `master` dentro una VARIANT): rifiuto che lo dice, nessun file cambia",
      q.len >= 2 and "dentro una variante" in q[0] and fotografia(d) == prima and azioniLanci(s).count("save") == 0, cut($q, 600) & $azioniLanci(s))
    s.finisci()
  block:
    # AC-583: il connettore scelto si evidenzia nel disegno (classe `evid`: fili, etichette, prese, passaggi); gli altri no; la scelta si sposta; niente scritto
    let d = fxVarianti()
    let prima = fotografia(d)
    let evR = "*[data-csc=\"Rete\"].evid"
    let evM = "*[data-csc=\"Misura\"].evid"
    let tuttiEv = "*.tela .evid"
    let fuoriR = "*.tela [data-csc]:not([data-csc=\"Rete\"]).evid, .tela .evid.attenua"
    let atten = "*.tela .attenua"
    var s = sessAlbero(d, "#alb:Sistema|@t-dentro|" & tuttiEv & "|#l-Rete|" & evR & "|" & tuttiEv & "|" & atten & "|" & fuoriR & "|" &
      "@sv-modo-c|" & evR & "|#l-Misura|" & evR & "|" & evM & "|" & tuttiEv & "|#alb:Sistema/cattura|" & tuttiEv & "|" &
      "#alb:Sistema|@t-fuori|#l-Misura|" & evM & "|" & tuttiEv & "|" & atten & "|#l-Misura|?FINE", "sonda Q:FINE")
    let q = sondeDi(s)
    let ok = q.len >= 13
    rec("AC-583", "la sessione risponde a tutte le sonde", ok, cut($q, 1200))
    if ok:
      # «Q:*SELETTORE N | ...»: N elementi (il selettore può contenere spazi, quindi si toglie a parte)
      let sels = @[tuttiEv, evR, tuttiEv, atten, fuoriR, evR, evR, evM, tuttiEv, tuttiEv, evM, tuttiEv, atten]
      let n = proc(x: string): int =
        for i, sl in sels:
          if q[i] == x:
            if x.startsWith(sl & " "):
              let k = x[sl.len + 1 .. ^1].split(" ")[0]
              return (if k.allCharsInSet({'0'..'9'}): parseInt(k) else: -1)
        -1
      rec("AC-583", "senza connettore scelto, niente evidenziato; scelto Rete (dentro): ha elementi evidenziati, tutti e soli di Rete; i fili degli altri si attenuano",
        n(q[0]) == 0 and n(q[1]) >= 4 and n(q[2]) == n(q[1]) and n(q[4]) == 0, cut($q[0 .. 4], 700))
      rec("AC-583", "i fili degli altri connettori sono attenuati, mai quelli evidenziati (nessun elemento è insieme evidenziato e attenuato)",
        n(q[3]) >= 1 and n(q[4]) == 0, cut($q[3 .. 3], 300))
      rec("AC-583", "variante c: gli elementi di Rete evidenziati sono quelli della configurazione mostrata (più linee di prima)",
        n(q[5]) > n(q[1]), cut($(@[q[1], q[5]]), 500))
      rec("AC-583", "cambio di scelta (Misura): l'evidenziazione segue, Rete non lo è più",
        n(q[6]) == 0 and n(q[7]) >= 2 and n(q[8]) == n(q[7]), cut($q[6 .. 8], 500))
      rec("AC-583", "scelta un'entità: niente più evidenziato",
        n(q[9]) == 0, cut($q[9 .. 9], 300))
      rec("AC-583", "vista da fuori: il connettore Misura è evidenziato (presa e nome)",
        n(q[10]) >= 2 and n(q[11]) == n(q[10]), cut($q[10 .. 11], 500))
    rec("AC-583", "niente scritto: nessun file cambia, nessun save", fotografia(d) == prima and azioniLanci(s).count("save") == 0, $azioniLanci(s))
    s.finisci()

# 080:7:21 AC-584 (BCDD/): in un connettore con l'intestazione da approvare, le dichiarazioni che ne ereditano lo stato
# (EVENT, STATE, ...) e la riga STATUS sono gialle, e il riquadro «Da approvare» le nomina rimandando a «Approva il connettore intero»,
# anche se tutte le promesse sono già approvate. Dopo l'approvazione dell'intero: verdi, nessun riquadro. Fixture sintetica (nomi neutri).
block:
  let d = newWd0()
  let csc = "CSC Sensore VERSION 0.1\n  STATUS HYPOTHESIS\n  PURPOSE \"Un sensore di prova\"\n  EVENT OUT allarme\n  STATE attivo : Boolean INITIAL false\n" &
    "  GUARANTEE s1 STATUS RATIFIED BY D-3: VERBAL \"Il sensore segnala\"\n    VERIFY BY INSPECTION \"la scheda tecnica\"\nEND\n"
  writeFile(d / "Sensore.csc", csc)
  writeFile(d / "Ospite.csc", "ENTITY Ospite VERSION 0.1\n  PURPOSE \"Ospita il sensore\"\n  OFFERS Sensore\nEND\n")
  regProva(d, [9])
  let j = jsonDi(@["--dir", ".", "Sensore.csc"], d)
  var mdl: JsonNode = nil
  if j != nil:
    let m = buildBanco("d163", @[("Sensore.csc", j)])
    for v in m["csc"]:
      if v["nome"].getStr == "Sensore": mdl = v
  rec("AC-584", "modello: il connettore ha D = 2 (evento e stato da approvare) e A = 1 (la promessa)", mdl != nil and mdl["maturita"]["D"].getInt == 2 and mdl["maturita"]["A"].getInt == 1, if mdl == nil: "nil" else: $mdl["maturita"])
  let gialle = "*#scheda-righe .ipo"
  let verdi = "*#scheda-righe .verde"
  var s = nuovaSessione()
  s.avviaEditor(@["--dir", d, "Ospite"], root, @[("BCDD_EDITOR_PROVA_CLIC",
    "#c-Sensore|" & gialle & "|" & verdi & "|?scheda-approva|?scheda-mat|@b-approva-intero|=a-num:D-9|@a-ok|" & gialle & "|" & verdi & "|?scheda-approva|!b-approva-intero|?FINE")])
  discard attendi(s.trace, "sonda Q:FINE", 40)
  sleep(500)
  raccogli(s)
  let q = sondeDi(s)
  let ok = q.len >= 9
  rec("AC-584", "la sessione risponde a tutte le sonde", ok, cut($q, 1200))
  if ok:
    proc cont(x, sel: string): int =
      if not x.startsWith(sel & " "): return -1
      let k = x[sel.len + 1 .. ^1].split(" ")[0]
      if k.allCharsInSet({'0'..'9'}): parseInt(k) else: -1
    rec("AC-584", "prima: gialle STATUS, EVENT e STATE (3 righe, cioè D = 2 più l'intestazione); verdi la promessa e il suo VERIFY (2 righe)",
      cont(q[0], gialle) == 3 and cont(q[1], verdi) == 2, cut($q[0 .. 1], 400))
    rec("AC-584", "prima: il riquadro «Da approvare» compare, nomina evento allarme e stato attivo, rimanda a «Approva il connettore intero», senza caselle",
      "Da approvare" in q[2] and "evento allarme" in q[2] and "stato attivo" in q[2] and "Approva il connettore intero" in q[2] and "Approva le righe scelte" notin q[2], cut(q[2], 500))
    rec("AC-584", "dopo l'approvazione dell'intero: nessuna riga gialla, verdi STATUS, EVENT, STATE, promessa e VERIFY (5 righe), nessun riquadro",
      cont(q[4], gialle) == 0 and cont(q[5], verdi) == 5 and "ap-dip" notin q[6] and "evento allarme" notin q[6], cut($q[4 .. 6], 500))
    rec("AC-584", "Sensore.csc dopo: STATUS RATIFIED BY D-9 (un ratify)", leggiSe(d / "Sensore.csc").contains("STATUS RATIFIED BY D-9") and azioniLanci(s).count("ratify") == 1, cut(leggiSe(d / "Sensore.csc"), 300))
  s.finisci()

# 080:7:22 AC-585: la memoria delle cartelle per cartella principale e le sottocartelle automatiche.
# Prima senza finestra (la ricerca, la memoria), poi con la finestra (sessioni che condividono la stessa configurazione). Fixture sintetiche, nomi neutri.
block w28cartelle:
  let base = tmpBase / "w28"
  let cA = base / "Alfa"
  let cB = base / "Beta"
  proc cscMin(nome: string): string = "CSC " & nome & " VERSION 0.1\n  STATUS HYPOTHESIS\n  PURPOSE \"prova\"\nEND\n"
  proc metti(f, t: string) =
    createDir(f.parentDir)
    writeFile(f, t)
  metti(cA / "Radice.csc", cscMin("Radice"))
  metti(cA / "sub2" / "profonda" / "Due.csc", cscMin("Due"))
  metti(cA / "sub1" / "Uno.csc", cscMin("Uno"))
  metti(cA / ".nascosta" / "Hid.csc", cscMin("Hid"))
  metti(cA / "nimcache" / "Nim.csc", cscMin("Nim"))
  metti(cA / "senzacsc" / "nota.txt", "niente\n")
  createDir(cA / "senzacsc" / "vuota")
  metti(cA / "d1" / "d2" / "d3" / "d4" / "Quattro.csc", cscMin("Quattro"))        # profondità 4: dentro
  metti(cA / "d1" / "d2" / "d3" / "d4" / "d5" / "Cinque.csc", cscMin("Cinque"))   # profondità 5: fuori
  metti(cB / "Bi.csc", cscMin("Bi"))
  let attese = @[cA / "d1" / "d2" / "d3" / "d4", cA / "sub1", cA / "sub2" / "profonda"]
  let sotto = trovaSottocartelle(cA)
  rec("AC-585", "la ricerca: solo le sottocartelle con un .csc dentro, fino a profondità 4, senza nascoste né nimcache, in ordine alfabetico", sotto == attese, $sotto)
  rec("AC-585", "...e senza sottocartelle: nessuna", trovaSottocartelle(cB).len == 0, $trovaSottocartelle(cB))
  let cfgU = base / "cfg_unit"
  putEnv("XDG_CONFIG_HOME", cfgU)
  var trovata = true
  discard leggiMemoriaCartelle(cA, trovata)
  rec("AC-585", "memoria assente: nessun insieme ricordato", not trovata, "")
  let okA = ricordaMemoriaCartelle(cA, @[cA, cA / "sub1"])
  let okB = ricordaMemoriaCartelle(cB, @[cB])
  let mA = leggiMemoriaCartelle(cA, trovata)
  rec("AC-585", "l'insieme si ricorda per cartella principale: A e B stanno insieme nel file e si rileggono ognuno il suo",
    okA and okB and trovata and mA == @[cA, cA / "sub1"] and leggiMemoriaCartelle(cB, trovata) == @[cB], $mA)
  discard ricordaMemoriaCartelle(cA, @[cA, cA / "sub2" / "profonda"])
  rec("AC-585", "ricordare di nuovo A sostituisce la sua riga e lascia quella di B; nessun file temporaneo resta",
    leggiMemoriaCartelle(cA, trovata) == @[cA, cA / "sub2" / "profonda"] and leggiMemoriaCartelle(cB, trovata) == @[cB] and not fileExists(fileMemoriaCartelle() & ".tmp") and
    readFile(fileMemoriaCartelle()).splitLines().filterIt(it.len > 0).len == 2, readFile(fileMemoriaCartelle()))
  let prima = readFile(fileMemoriaCartelle())
  rec("AC-585", "un percorso con TAB o a capo non si ricorda (il formato è a righe e colonne): il file resta com'era", not ricordaMemoriaCartelle(cA, @[cA, base / "con\ttab"]) and readFile(fileMemoriaCartelle()) == prima, "")
  delEnv("XDG_CONFIG_HOME")
  if not xvfbOk:
    senzaXvfb("AC-585", "sessione con Xvfb")
  else:
    let cfg = base / "cfg_sessioni"
    let ex = @[("XDG_CONFIG_HOME", cfg)]
    proc elencoFile(d: string): seq[string] =
      for f in walkDirRec(d): result.add f
      result.sort()
    let primaA = elencoFile(cA)
    let memo = cfg / "bcdd-editor" / "cartelle-memoria"
    proc giro(args: seq[string], clic: string, attesaTraccia: string): (Sess, seq[string]) =
      var ss = nuovaSessione()
      ss.avviaEditor(args, root, ex & @[("BCDD_EDITOR_PROVA_CLIC", clic & "|?FINE")])
      discard attendi(ss.trace, "sonda Q:FINE", 40)
      sleep(300)
      result = (ss, sondeDi(ss))
    block:
      # prima apertura di A: A + sottocartelle (3), il messaggio dice quante; si toglie sub1 (la si sceglie, poi «Togli cartella»)
      var (s, q) = giro(@["--lang", "it", "--dir", cA], "?esito|@b-cartelle|?cartelle-elenco|#car:2|@b-cartella-togli|?cartelle-elenco|?esito", "")
      rec("AC-585", "prima apertura senza memoria: la principale più le sottocartelle con .csc (4 cartelle) e il messaggio dice quante", q.len >= 5 and "apertura cartelle=4" in leggiSe(s.trace) and "Prima apertura di questa cartella: aggiunte 3 sottocartelle con file .csc" in q[0], cut(q.join(" / "), 500))
      rec("AC-585", "l'elenco «Cartelle» ha le sottocartelle trovate, dopo la principale", q.len >= 5 and "sub1" in q[1] and "profonda" in q[1] and "d4" in q[1], if q.len > 1: cut(q[1], 400) else: "")
      rec("AC-585", "togliendo una sottocartella (sub1) l'elenco non l'ha più e il messaggio lo dice", q.len >= 5 and "sub1" notin q[2] and "tolta la cartella" in q[3], if q.len > 3: cut(q[2] & " / " & q[3], 400) else: "")
      let lanciCheck = leggiSe(s.lanci)
      rec("AC-585", "`bcdd check` riceve tutte le cartelle (la propria come `.` e le altre per percorso)", lanciCheck.count("--dir") >= 4 and lanciCheck.contains("--dir " & cA / "sub1"), cut(lanciCheck, 400))
      s.finisci()
      let righeM = leggiSe(memo).splitLines().filterIt(it.len > 0)
      rec("AC-585", "la memoria è nel file di configurazione (una riga per cartella principale) e ha l'insieme dopo la rimozione", righeM.len == 1 and righeM[0] == [cA, cA / "d1" / "d2" / "d3" / "d4", cA / "sub2" / "profonda"].join("\t"), cut(leggiSe(memo), 300))
    block:
      # un altro progetto (B) non perde niente
      var (s, q) = giro(@["--lang", "it", "--dir", cB], "?esito", "")
      rec("AC-585", "B, senza sottocartelle: una sola cartella e nessun messaggio di prima apertura", "apertura cartelle=1" in leggiSe(s.trace) and q.len >= 1 and "Prima apertura" notin q[0], cut(q.join(" / "), 300))
      s.finisci()
    block:
      # si riapre A con --dir: lo stesso insieme, comprese le esclusioni, senza messaggio
      var (s, q) = giro(@["--lang", "it", "--dir", cA], "?esito|@b-cartelle|?cartelle-elenco", "")
      rec("AC-585", "riaprendo A con --dir dopo aver aperto B: ritrova l'insieme (3 cartelle, senza sub1), nessun messaggio", "apertura cartelle=3" in leggiSe(s.trace) and q.len >= 3 and "Prima apertura" notin q[0] and "sub1" notin q[1] and "profonda" in q[1], cut(q.join(" / "), 500))
      s.finisci()
    block:
      # una sottocartella nuova creata dopo: «Aggiungi le sottocartelle» aggiunge sub1 (tolta) e la nuova
      metti(cA / "sub3" / "Tre.csc", cscMin("Tre"))
      var (s, q) = giro(@["--lang", "it", "--dir", cA], "@b-cartelle|@b-cartella-sotto|?esito|?cartelle-elenco|@b-cartella-sotto|?esito", "")
      rec("AC-585", "«Aggiungi le sottocartelle» aggiunge quelle nuove (sub1 e sub3) e lo dice", q.len >= 4 and "aggiunte 2 sottocartelle con file .csc" in q[0] and "sub1" in q[1] and "sub3" in q[1], cut(q.join(" / "), 600))
      rec("AC-585", "...rifatto subito: «nessuna sottocartella nuova»", q.len >= 4 and "nessuna sottocartella nuova con file .csc" in q[2], cut(q.join(" / "), 600))
      s.finisci()
      rec("AC-585", "la memoria ha ora anche le due sottocartelle aggiunte", leggiSe(memo).contains(cA / "sub1") and leggiSe(memo).contains(cA / "sub3"), cut(leggiSe(memo), 400))
    block:
      # più --dir esplicite: valgono quelle e si ricordano per la prima
      var (s, q) = giro(@["--lang", "it", "--dir", cA, "--dir", cB], "?esito", "")
      rec("AC-585", "più --dir esplicite: valgono quelle (2 cartelle), senza ricerca delle sottocartelle", "apertura cartelle=2" in leggiSe(s.trace) and q.len >= 1 and "Prima apertura" notin q[0], cut(q.join(" / "), 300))
      s.finisci()
      let rr = leggiSe(memo).splitLines().filterIt(it.startsWith(cA & "\t"))
      rec("AC-585", "...e si ricordano per la prima: A ricorda A + B", rr.len == 1 and rr[0] == cA & "\t" & cB, cut(leggiSe(memo), 400))
      var (s2, q2) = giro(@["--lang", "it", "--dir", cA], "?esito", "")
      rec("AC-585", "riaprendo A con una sola --dir: A + B (l'ultimo insieme ricordato)", "apertura cartelle=2" in leggiSe(s2.trace), leggiSe(s2.trace))
      s2.finisci()
    rec("AC-585", "niente scritto nelle cartelle del progetto: stessi file di prima", elencoFile(cA).filterIt("sub3" notin it) == primaA, "")

# 080:7:23 AC-586: la Scheda non perde il testo del file, e la decisione del registro si sceglie da
# una tendina con ricerca. Un connettore con 30 promesse da approvare e un registro con 50 decisioni; misure geometriche sotto Xvfb.
block w29scheda:
  if not xvfbOk:
    senzaXvfb("AC-586", "sessione con Xvfb")
  else:
    let d = newWd0()
    var reg = "| id | tipo | oggetto | stato | fonte autoritativa | prova di chiusura | aperto | ultimo riscontro |\n|---|---|---|---|---|---|---|---|\n"
    for n in 1 .. 50: reg.add "| D-" & $n & " | decisione | Titolo numero " & $n & " di prova | " & (if n mod 7 == 0: "Aperto" else: "Chiuso") & " | f | p | 2026 | 2026 |\n"
    writeFile(d / "WORK_REGISTER.md", reg)
    var g = "CSC Grande VERSION 0.1\n  STATUS RATIFIED BY D-3\n  PURPOSE \"Un connettore di prova\"\n"
    for n in 1 .. 30: g.add "  GUARANTEE g" & $n & " STATUS HYPOTHESIS: VERBAL \"La promessa numero " & $n & " vale\"\n                VERIFY BY INSPECTION \"la scheda " & $n & "\"\n"
    g.add "END\n"
    writeFile(d / "Grande.csc", g)
    proc cifra(x, k: string): int =
      let i = x.find(" " & k & "=")
      if i < 0: return -9999
      var j = i + k.len + 2
      var t = ""
      while j < x.len and (x[j].isDigit or (x[j] == '-' and t.len == 0)):
        t.add x[j]
        inc j
      if t.len == 0: -9999 else: parseInt(t)
    proc sess(clic: string, tema = ""): (Sess, seq[string]) =
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", "it", "--dir", d], root, @[("BCDD_EDITOR_PROVA_CLIC", "#alb:@csc|#alb:@csc/Grande|" & tema & clic & "|?FINE")])
      discard attendi(s.trace, "sonda Q:FINE", 40)
      sleep(300)
      result = (s, sondeDi(s))
    block:
      var (s, q) = sess("}#scheda-approva|}#scheda-righe|?scheda-approva|_#scheda-approva:100|}#a-menu-cerca|?a-menu|!a-menu-cerca|@a-menu-freccia|?a-menu|}#a-menu|=a-menu-cerca:titolo numero 3|+#a-menu .ap-voce-menu:not([hidden])|?a-menu|" &
        ":a-menu-cerca:ArrowDown|:a-menu-cerca:ArrowDown|:a-menu-cerca:Enter|!a-num|?a-menu|!a-menu-cerca|:a-menu-cerca:ArrowDown|?a-menu|:a-menu-cerca:Escape|?a-menu|@a-menu-freccia|@a-voce-42|!a-num|?a-menu")
      let ok = q.len >= 18
      rec("AC-586", "la sessione risponde a tutte le sonde", ok, $q.len & " " & cut($q, 800))
      if ok:
        rec("AC-586", "«Da approvare» ha 30 righe ma sta in una zona alta al più il 40 % della finestra (con un margine), e scorre al suo interno",
          cifra(q[0], "h") > 0 and cifra(q[0], "h") <= cifra(q[0], "finestra_h") * 40 div 100 + 2 and q[0].contains("scorre=true") and "Promessa g30" in q[2], q[0])
        rec("AC-586", "il testo del file resta visibile: il suo alto è dentro l'area visibile della Scheda e ha almeno 10 rem",
          q[1].contains("visibile=true") and cifra(q[1], "top") < cifra(q[1], "scheda_bottom") - 20 and cifra(q[1], "scheda_scroll") == 0 and cifra(q[1], "h") >= 160, q[1])
        rec("AC-586", "la tendina chiusa è una riga: il campo alto al più 40 px, l'elenco nascosto, nessun valore scelto", cifra(q[4], "h") in 10 .. 40 and "a-menu nascosto" in q[5] and q[6].endsWith("valore="), cut(q[4] & " / " & q[5] & " / " & q[6], 300))
        rec("AC-586", "aperta con la freccia: l'elenco compare, ha le 50 decisioni nell'ordine del menu (D-50 sopra D-1), sta in un riquadro che scorre e non esce dalla finestra",
          "a-menu visibile" in q[7] and q[7].find("D-50") < q[7].find("D-49") and q[7].find("D-2 ") < q[7].find("D-1 ") and "(Aperto)" in q[7] and q[8].contains("scorre=true") and cifra(q[8], "bottom") <= cifra(q[8], "finestra_h"), cut(q[8], 300))
        rec("AC-586", "scrivendo `titolo numero 3` l'elenco si restringe a 11 voci e resta aperto", cifra(q[9], "voci") == 11 and "a-menu visibile" in q[10], cut(q[9] & " / " & q[10], 200))
        rec("AC-586", "con la tastiera: due frecce e Invio scelgono la seconda voce (D-38), che va nel campo del numero; la tendina si chiude e il campo mostra la voce",
          "valore=D-38" in q[11] and "a-menu nascosto" in q[12] and "valore=D-38 — Titolo numero 38 di prova" in q[13], cut(q[11] & " / " & q[12] & " / " & q[13], 400))
        rec("AC-586", "una freccia giù riapre l'elenco; Esc lo chiude senza cambiare la scelta", "a-menu visibile" in q[14] and "a-menu nascosto" in q[15], cut(q[14], 60) & " / " & q[15])
        rec("AC-586", "col mouse (freccia, voce D-42): il numero è D-42 e la tendina si chiude", "valore=D-42" in q[16] and "a-menu nascosto" in q[17], cut(q[16] & " / " & q[17], 300))
      s.finisci()
    block:
      # la scelta dalla tendina approva come prima: `ratify` con quel numero, sulle righe scelte; il registro non cambia
      let regPrima = readFile(d / "WORK_REGISTER.md")
      var (s, q) = sess("@a-sel-g1|@a-sel-g2|_#scheda-approva:100|@a-menu-freccia|@a-voce-42|!a-num|!a-ok|@a-ok")
      rec("AC-586", "scelto D-42 dalla tendina e approvato: `ratify` parte con D-42, le promesse g1 e g2 sono `RATIFIED BY D-42`, il registro è uguale",
        q.len >= 2 and righe(s.lanci).anyIt(it.startsWith("ratify") and it.endsWith("D-42")) and readFile(d / "Grande.csc").count("RATIFIED BY D-42") >= 2 and readFile(d / "WORK_REGISTER.md") == regPrima,
        cut(leggiSe(s.lanci), 400) & " " & cut(q.join(" / "), 200))
      s.finisci()

# 080:7:24 AC-587: «↑ Contenitore» nella barra del Banco, solo navigazione. Fixture sintetiche (nomi neutri).
block:
  proc fxSu(righe: openArray[(string, string, string)]): string =
    # (nome, righe COMPOSED OF, altro) -> un'entità per riga
    let d = newWd0()
    for (n, parti, altro) in righe:
      writeFile(d / (n & ".csc"), "ENTITY " & n & " VERSION 0.1\n  PURPOSE \"Entità di prova " & n & "\"\n" & altro & (if parti.len > 0: "  COMPOSED OF\n" & parti else: "") & "END\n")
    d
  block:
    # tre livelli A > B > C, via albero (con catena) e senza catena
    let d = fxSu([("A", "    b : B\n", ""), ("B", "    c : C\n", ""), ("C", "", "")])
    let prima = fotografia(d)
    var s = sessAlbero(d, "#tri:A/b|#alb:A/b/c|@b-apri|?percorso|!b-su|~b-su|@b-su|?percorso|?b-togli|@b-su|?percorso|!b-su|~b-su|?b-togli|" &
      "{C|?percorso|!b-su|@b-su|?percorso|?b-togli|@b-su|?percorso|!b-su|?FINE", "sonda Q:FINE")
    let q = sondeDi(s)
    let ok = q.len >= 17
    rec("AC-587", "la sessione risponde a tutte le sonde", ok, cut($q, 900))
    if ok:
      rec("AC-587", "C scelto dall'albero (Apri C dal posto A/b/c): il percorso è «A / B / C», «↑» acceso e dice che sale a B",
        q[0].endsWith("A / B / C") and "acceso" in q[1] and "Sali a B" in q[2], cut($q[0 .. 2], 400))
      rec("AC-587", "un clic su «↑»: si sale a B (percorso «A / B»), da dentro, con la parte c puntata",
        q[3].endsWith("A / B") and "Togli la parte c" in q[4], cut($q[3 .. 4], 300))
      rec("AC-587", "un secondo clic: si sale ad A (percorso «… / A»), con la parte b puntata; poi «↑» è spento e dice che A è di primo livello",
        q[5].endsWith("/ A") and "spento" in q[6] and "primo livello" in q[7] and "Togli la parte b" in q[8], cut($q[5 .. 8], 500))
      rec("AC-587", "senza catena (Banco portato su C senza passare dall'albero): il percorso si ricostruisce, «A / B / C», e «↑» sale a B e poi ad A",
        q[10].endsWith("A / B / C") and "acceso" in q[11] and q[12].endsWith("A / B") and "Togli la parte c" in q[13] and q[14].endsWith("/ A") and "spento" in q[15], cut($q[10 .. 15], 700))
    rec("AC-587", "niente scritto: nessun file cambia, nessun save", fotografia(d) == prima and azioniLanci(s).count("save") == 0, $azioniLanci(s))
    s.finisci()
  block:
    # C usato in due contenitori: il menu con «Contenitore — parte»
    let d = fxSu([("X", "    c1 : C\n", ""), ("Y", "    c2 : C\n", ""), ("C", "", "")])
    let prima = fotografia(d)
    var s = sessAlbero(d, "{C|!b-su|~b-su|@b-su|?menu-su|*#menu-su .btn|@su-voce-1|?menu-su|?percorso|?b-togli|?FINE", "sonda Q:FINE")
    let q = sondeDi(s)
    let ok = q.len >= 9
    rec("AC-587", "la sessione risponde a tutte le sonde (due contenitori)", ok, cut($q, 900))
    if ok:
      rec("AC-587", "C sta in X (c1) e in Y (c2): «↑» acceso, il titolo dice di scegliere; il clic apre un menu con due voci «X — c1» e «Y — c2»",
        "acceso" in q[1] and "scegli a quale salire" in q[2] and "visibile" in q[3] and "X — c1" in q[4] and "Y — c2" in q[4] and q[4].startsWith("*#menu-su .btn 2"), cut($q[1 .. 4], 500))
      rec("AC-587", "la seconda voce (Y — c2) porta a Y da dentro con c2 puntata; il menu si chiude",
        "assente" in q[5] and q[6].endsWith("/ Y") and "Togli la parte c2" in q[7], cut($q[5 .. 7], 400))
    rec("AC-587", "niente scritto (due contenitori)", fotografia(d) == prima and azioniLanci(s).count("save") == 0, $azioniLanci(s))
    s.finisci()
  block:
    # una parte dentro una VARIANT: si seleziona la variante giusta del composto
    let d = fxSu([("K", "", ""), ("Xa", "", ""), ("Xb", "", ""), ("Yb", "", ""),
      ("Comp", "    k : K\n  VARIANT m = a\n    x : Xa\n  VARIANT m = b\n    x : Xb\n    y : Yb\n", "")])
    let prima = fotografia(d)
    var s = sessAlbero(d, "{Xa|@b-su|?p-x|?p-y|{Yb|!b-su|@b-su|?p-x|?p-y|?percorso|?b-togli|{Xb|@b-su|?p-x|?p-y|{Xa|@b-su|?p-x|?p-y|?FINE", "sonda Q:FINE")
    let q = sondeDi(s)
    let ok = q.len >= 16
    rec("AC-587", "la sessione risponde a tutte le sonde (varianti)", ok, cut($q, 900))
    if ok:
      rec("AC-587", "Xa sta nella variante a (la mostrata): si sale a Comp, p-x è Xa, niente p-y",
        "Xa" in q[1] and "assente" in q[2], cut($q[1 .. 2], 300))
      rec("AC-587", "Yb sta solo nella variante b: «↑» sale a Comp e sceglie la variante b (x = Xb, y = Yb), con y puntata",
        "acceso" in q[4] and "Xb" in q[5] and "Yb" in q[6] and q[7].endsWith("/ Comp") and "Togli la parte y" in q[8], cut($q[4 .. 8], 500))
      rec("AC-587", "Xb (variante b): resta la b; poi Xa (variante a): si torna alla a",
        "Xb" in q[10] and "Yb" in q[11] and "Xa" in q[13] and "assente" in q[14], cut($q[10 .. 14], 500))
    rec("AC-587", "niente scritto (varianti)", fotografia(d) == prima and azioniLanci(s).count("save") == 0, $azioniLanci(s))
    s.finisci()

# ==== (AC-588..AC-603): il registro nella cartella del progetto, gli usi di una decisione, il registro candidato ====
# Il modulo (edrif, edreg) si prova senza finestra con copie in cartelle temporanee; la finestra, il passaggio del mouse e «Registra e approva» sotto Xvfb.
block w31reg:
  const intest = "| id | tipo | oggetto | stato | fonte autoritativa | prova di chiusura | aperto | ultimo riscontro |\n|---|---|---|---|---|---|---|---|\n"
  const oggiP = "2026-11-29"
  proc scrivi(f, testo: string) =
    createDir(f.parentDir)
    writeFile(f, testo)
  proc cscNudo(nome: string, ratif = ""): string =
    "CSC " & nome & " VERSION 0.1\n  STATUS " & (if ratif.len == 0: "HYPOTHESIS" else: "RATIFIED BY " & ratif) & "\n  PURPOSE \"prova\"\nEND\n"
  proc cscRighe(nome: string, testa: string, righe: openArray[(string, string)]): string =
    ## una CSC con righe `GUARANTEE id [STATUS RATIFIED BY D-n]`; `testa` è HYPOTHESIS o il numero della decisione dell'intestazione
    result = "CSC " & nome & " VERSION 0.1\n  STATUS " & (if testa == "HYPOTHESIS": testa else: "RATIFIED BY " & testa) & "\n  PURPOSE \"p\"\n  EVENT IN accendi()\n"
    for (id, d) in righe:
      result.add "  GUARANTEE " & id & (if d.len > 0: " STATUS RATIFIED BY " & d else: "") & ": VERBAL \"uno\"\n                VERIFY BY INSPECTION \"x\"\n"
    result.add "END\n"
  proc regCon(ns: openArray[int]): string =
    result = intest
    for n in ns: result.add "| D-" & $n & " | decisione | titolo " & $n & " | Chiuso | f | p | 2026 | 2026 |\n"
  proc finM(l: openArray[(string, string)]): seq[FileIn] =
    for (d, f) in l: result.add (f, d, jsonDi(@["--dir", ".", f], d))
  proc extR(fin: seq[FileIn], principale: string): (JsonNode, JsonNode) =
    azzeraRif()
    analisiRiferimenti(fin, paroleRiservate, principale = principale)
  proc nu(id: string, rinvio = ""): Nuova =
    Nuova(id: id, data: oggiP, chi: "operatore", cosa: "Luce.csc, Luce: g1", perche: "provata sul banco", stato: "chiuso", rinvio: rinvio)
  proc riga426(id: string): string =
    "| " & id & " | decisione | 2026-11-29, operatore: Luce.csc, Luce: g1 | Chiuso | provata sul banco | registrata da bcdd-editor | 2026-11-29 | 2026-11-29 |"
  proc regM(fin: seq[FileIn], n: Nuova, file: string, principale: string, lg = "it"): EsitoReg =
    azzeraRif()
    registra(fin, file, n, oggiP, paroleRiservate, lg, "", principale = principale)
  proc testoU5(riga: string): string =
    "# WORK_REGISTER — registro delle decisioni\n\nCreato da bcdd-editor il " & oggiP & ". Ogni riga che comincia con «| D-» è una decisione (BcddTool/DESIGN_RIFERIMENTI.md §6.4).\n\n" & intest & riga & "\n"
  proc voce(x: JsonNode, k: string): JsonNode = (if k in x["voci"]: x["voci"][k] else: newJNull())
  proc cod(x: JsonNode, k: string): string = (let v = voce(x, k); if v.kind == JObject and not v["ok"].getBool: v["cod"].getStr else: "")
  proc menuDa(regs: JsonNode): JsonNode =
    for k, v in regs: return v["menu"]
    newJArray()

  # ---- AC-588, AC-589: il registro nasce nella cartella principale (U3, U3a, U6)
  block:
    let d = newWd0()
    let m = d / "m"
    scrivi(m / "a" / "X.csc", cscNudo("X"))
    scrivi(m / "b" / "Y.csc", "-- D-1\n" & cscNudo("Y"))
    let fin = finM([(m / "a", "X.csc"), (m / "b", "Y.csc")])
    let (x0, _) = extR(fin, m)
    rec("AC-588", "senza registro, con la principale `m/` e il `.csc` in `m/a`: si crea in `m/WORK_REGISTER.md`, mostrato come `../WORK_REGISTER.md` (U3, U5)",
      x0["X.csc"]["scrive"]["stato"].getStr == "crea" and x0["X.csc"]["scrive"]["mostra"].getStr == "../WORK_REGISTER.md" and x0["X.csc"]["scrive"]["dove"].getStr == m / "WORK_REGISTER.md", $x0["X.csc"]["scrive"])
    let e = regM(fin, nu("D-1"), "X.csc", m)
    rec("AC-588", "dopo la scrittura `m/WORK_REGISTER.md` è il testo di U5 con D-1 e nessun `WORK_REGISTER.md` in `m/a` né in `m/b`",
      e.ok and e.creato and readFile(m / "WORK_REGISTER.md") == testoU5(riga426("D-1")) and not fileExists(m / "a" / "WORK_REGISTER.md") and not fileExists(m / "b" / "WORK_REGISTER.md"), e.errore)
    let (x1, r1) = extR(fin, m)
    var menuD1 = false
    for v in menuDa(r1): (if v["n"].getInt == 1: menuD1 = true)
    rec("AC-588", "il menu di `Y.csc` mostra D-1, l'anteprima dice «registro: ../WORK_REGISTER.md», il primo libero è D-2, nessun avviso U7",
      menuD1 and cod(x1["Y.csc"], "d:1") == "" and x1["Y.csc"]["reg"].getStr == "../WORK_REGISTER.md" and x1["Y.csc"]["libero"].getInt == 2 and
      not altreSenzaRegistro(fin, "X.csc", paroleRiservate, principale = m), $x1["Y.csc"]["libero"] & " " & x1["Y.csc"]["reg"].getStr)
    # AC-589: un `RATIFIED BY ` scritto a mano in `Y.csc` prima della creazione
    let d2 = newWd0()
    let m2 = d2 / "m"
    scrivi(m2 / "a" / "X.csc", cscNudo("X"))
    scrivi(m2 / "b" / "Y.csc", cscNudo("Y", "D-4"))
    let fin2 = finM([(m2 / "a", "X.csc"), (m2 / "b", "Y.csc")])
    let (x2, _) = extR(fin2, m2)
    let e2 = regM(fin2, nu("D-4"), "X.csc", m2)
    rec("AC-589", "prima della creazione, `RATIFIED BY D-4` in `m/b/Y.csc`: l'ID iniziale su `X.csc` è D-5 e D-4 è rifiutato (U6, P2 sul registro da creare)",
      x2["X.csc"]["libero"].getInt == 5 and not e2.ok and e2.libero == 5 and not fileExists(m2 / "WORK_REGISTER.md"), $x2["X.csc"]["libero"] & " " & e2.errore)

  # ---- AC-590, AC-591: fuori dalla principale, o principale tolta o spostata
  block:
    let d = newWd0()
    let p = d / "p"
    let q = d / "q"
    scrivi(p / "W.csc", cscNudo("W"))
    scrivi(q / "Z.csc", cscNudo("Z"))
    let fin = finM([(p, "W.csc"), (q, "Z.csc")])
    let e1 = regM(fin, nu("D-1"), "Z.csc", p)
    rec("AC-590", "`q/` aperta fuori dalla principale `p/`: il registro si crea in `q/` (U3a punto 3, come nella 0.7), non in `p/`",
      e1.ok and fileExists(q / "WORK_REGISTER.md") and not fileExists(p / "WORK_REGISTER.md") and e1.mostra == "WORK_REGISTER.md", e1.errore)
    removeFile(q / "WORK_REGISTER.md")
    let e2 = regM(fin, nu("D-1"), "W.csc", p)
    let avviso = altreSenzaRegistro(fin, "W.csc", paroleRiservate, principale = p)
    let cart = cartellaDelRegistro(fin, "W.csc", principale = p)
    rec("AC-590", "poi da `p/W.csc`: `p/WORK_REGISTER.md` creato, `q/` ancora senza registro, avviso U7 con CARTELLA = `.`",
      e2.ok and fileExists(p / "WORK_REGISTER.md") and not fileExists(q / "WORK_REGISTER.md") and avviso and cart == ".", e2.errore & " " & cart)
    let itT = tx(kRegAltreCartelle, cart)
    lingua = lgEn
    let enT = tx(kRegAltreCartelle, cart)
    lingua = lgIt
    rec("AC-590", "il testo di U7, in italiano e in inglese",
      itT == "le cartelle aperte fuori da . non trovano questo registro: per usarlo anche lì scegli «Il registro è in un'altra cartella…» alla prossima Nuova decisione, o indica il registro con [Registro delle decisioni]" and
      enT == "open folders outside . do not find this register: to use it there too, choose “The register is in another folder…” at the next New decision, or name the register with [Decision register]", itT & " / " & enT)
    # AC-591
    let d3 = newWd0()
    let m3 = d3 / "m"
    scrivi(m3 / "a" / "X.csc", cscNudo("X"))
    let fin3 = finM([(m3 / "a", "X.csc")])
    let e3 = regM(fin3, nu("D-1"), "X.csc", m3)        # la principale non è più nell'elenco ma c'è sul disco: vale lo stesso (la pagina passa la principale, non l'elenco)
    rec("AC-591", "principale tolta dall'elenco ma presente sul disco: il registro si crea in `m/` (U3a punto 1)", e3.ok and fileExists(m3 / "WORK_REGISTER.md") and not fileExists(m3 / "a" / "WORK_REGISTER.md"), e3.errore)
    let d4 = newWd0()
    scrivi(d4 / "m" / "a" / "X.csc", cscNudo("X"))
    let fin4 = finM([(d4 / "m" / "a", "X.csc")])
    let e4 = regM(fin4, nu("D-1"), "X.csc", d4 / "m_vecchia")          # `m/` rinominata sul disco: la principale non c'è più
    rec("AC-591", "principale rinominata sul disco: nella cartella del `.csc` (punto 3), senza errori", e4.ok and fileExists(d4 / "m" / "a" / "WORK_REGISTER.md") and not fileExists(d4 / "m_vecchia" / "WORK_REGISTER.md"), e4.errore)

  # ---- AC-592, AC-593: un `WORK_REGISTER.md` di soli lavori nella principale, e il rinvio nella principale
  block:
    let lavori = "# lavori\n\n| id | tipo | oggetto |\n|---|---|---|\n| W-01 | work item | uno |\n"
    let d = newWd0()
    let m = d / "m"
    scrivi(m / "WORK_REGISTER.md", lavori)
    scrivi(m / "a" / "X.csc", "-- D-30\n" & cscNudo("X"))
    scrivi(m / "b" / "Y.csc", "-- D-30\n" & cscNudo("Y"))
    scrivi(d / "reg" / "WORK_REGISTER.md", regCon([30]))
    let fin = finM([(m / "a", "X.csc"), (m / "b", "Y.csc")])
    let (x0, _) = extR(fin, m)
    let mot = x0["X.csc"]["scrive"]
    rec("AC-592", "rifiuto U4 con il percorso di `m/WORK_REGISTER.md`, file non toccato, «Il registro è in un'altra cartella…» offerta",
      mot["stato"].getStr == "rifiuto" and mot["motivo"]["cod"].getStr == "u4" and mot["motivo"]["a"].getStr == m / "WORK_REGISTER.md" and mot["offriRinvio"].getBool and readFile(m / "WORK_REGISTER.md") == lavori, $mot)
    let e = regM(fin, nu("D-31", rinvio = d / "reg" / "WORK_REGISTER.md"), "X.csc", m)
    let attesoR = lavori & "\nIl registro delle decisioni di questa cartella è ../reg/WORK_REGISTER.md (BcddTool/DESIGN_RIFERIMENTI.md §6.7).\n\n[Registro delle decisioni]: ../reg/WORK_REGISTER.md\n"
    let (x1, _) = extR(fin, m)
    rec("AC-592", "scelto `reg/WORK_REGISTER.md` (fratello di `m/`): le righe di V17 in fondo a `m/WORK_REGISTER.md` con `../reg/WORK_REGISTER.md`; `X.csc` e `Y.csc` si risolvono su `reg/`",
      e.ok and readFile(m / "WORK_REGISTER.md") == attesoR and readFile(m / "WORK_REGISTER.md.prima") == lavori and cod(x1["X.csc"], "d:30") == "" and cod(x1["Y.csc"], "d:30") == "" and not fileExists(m / "a" / "WORK_REGISTER.md"), e.errore)
    # AC-593: nessun registro, rinvio verso `reg/` fratello di `m/`
    let d2 = newWd0()
    let m2 = d2 / "m"
    scrivi(m2 / "a" / "X.csc", cscNudo("X"))
    scrivi(m2 / "b" / "Y.csc", "-- D-30\n" & cscNudo("Y"))
    scrivi(d2 / "reg" / "WORK_REGISTER.md", regCon([30]))
    let fin2 = finM([(m2 / "a", "X.csc"), (m2 / "b", "Y.csc")])
    let e2 = regM(fin2, nu("D-31", rinvio = d2 / "reg" / "WORK_REGISTER.md"), "X.csc", m2)
    let (x2, _) = extR(fin2, m2)
    rec("AC-593", "file di rinvio nuovo in `m/` (non in `m/a`) con `../reg/WORK_REGISTER.md`",
      e2.ok and e2.rinvioFatto and readFile(m2 / "WORK_REGISTER.md") == "# WORK_REGISTER — rinvio\n\nIl registro delle decisioni di questa cartella è ../reg/WORK_REGISTER.md (BcddTool/DESIGN_RIFERIMENTI.md §6.7).\n\n[Registro delle decisioni]: ../reg/WORK_REGISTER.md\n" and
      not fileExists(m2 / "a" / "WORK_REGISTER.md") and not fileExists(m2 / "b" / "WORK_REGISTER.md"), e2.errore)
    rec("AC-593", "`Y.csc` risolve su `reg/`: «registro: ../../reg/WORK_REGISTER.md (per il rinvio in ../WORK_REGISTER.md)»",
      cod(x2["Y.csc"], "d:30") == "" and x2["Y.csc"]["reg"].getStr == "../../reg/WORK_REGISTER.md" and x2["Y.csc"]["rinvio"].getStr == "../WORK_REGISTER.md", $x2["Y.csc"]["reg"] & " " & $x2["Y.csc"]["rinvio"])

  # ---- AC-594: i confini di «sta sotto»
  block:
    let d = newWd0()
    createDir(d / "b")
    createDir(d / "bc")
    rec("AC-594", "principale `/…/b` e `.csc` in `/…/bc`: non sta sotto, vale la cartella del `.csc`", cartellaProgetto(d / "b", d / "bc") == d / "bc", cartellaProgetto(d / "b", d / "bc"))
    createDir(d / "m" / "a" / "z")
    createSymlink(d / "m", d / "link")
    let viaLink = cartellaProgetto(d / "link", d / "m" / "a")
    let viaLink2 = cartellaProgetto(d / "m", d / "link" / "a" / "z")
    rec("AC-594", "principale raggiunta per un collegamento simbolico (e `.csc` raggiunto per il collegamento): la principale",
      expandFilename(viaLink) == expandFilename(d / "m") and expandFilename(viaLink2) == expandFilename(d / "m"), viaLink & " " & viaLink2)
    rec("AC-594", "la principale stessa; una cartella sopra la principale; una principale che non esiste: nell'ordine la principale, la cartella del `.csc`, la cartella del `.csc`",
      cartellaProgetto(d / "m", d / "m") == d / "m" and cartellaProgetto(d / "m" / "a", d / "m") == d / "m" and cartellaProgetto(d / "assente", d / "m" / "a") == d / "m" / "a" and cartellaProgetto("", d / "m" / "a") == d / "m" / "a", "")
    nonEsercitato("AC-594", "(Windows) principale `C:\\M`, `.csc` in `c:\\m\\a`: la principale (senza maiuscole)", "serve Windows: qui il confronto per componenti è provato su Linux")
    # regressione: una cartella sola (la principale è la cartella del `.csc`): come prima
    let d2 = newWd0()
    scrivi(d2 / "csc" / "Luce.csc", cscNudo("Luce"))
    let fin = finM([(d2 / "csc", "Luce.csc")])
    let (x, _) = extR(fin, d2 / "csc")
    let e = regM(fin, nu("D-1"), "Luce.csc", d2 / "csc")
    rec("AC-594", "con una cartella sola, la principale uguale alla cartella del `.csc`: `WORK_REGISTER.md` nella cartella, mostrato `WORK_REGISTER.md` (esito di AC-499)",
      x["Luce.csc"]["scrive"]["mostra"].getStr == "WORK_REGISTER.md" and e.ok and readFile(d2 / "csc" / "WORK_REGISTER.md") == testoU5(riga426("D-1")), e.errore)

  # ---- AC-595, AC-596, AC-597, AC-598 (dati), AC-599 (dati): gli usi di una decisione (K5)
  block:
    let d = newWd0()
    scrivi(d / "WORK_REGISTER.md", regCon([1, 2, 3]))
    scrivi(d / "a.csc", cscRighe("A", "D-1", [("g1", ""), ("g2", "D-1")]))
    scrivi(d / "b.csc", cscRighe("B", "HYPOTHESIS", [("g1", "D-1"), ("g3", "")]))
    scrivi(d / "c.csc", cscNudo("C", "D-2"))
    let fin = finM([(d, "a.csc"), (d, "b.csc"), (d, "c.csc")])
    let prima = readFile(d / "WORK_REGISTER.md")
    let cscPrima = readFile(d / "a.csc") & readFile(d / "b.csc") & readFile(d / "c.csc")
    let (x, regs) = extR(fin, "")
    var usi: JsonNode = newJObject()
    for k, v in regs: usi = v["usi"]
    rec("AC-595", "D-1: 3 righe in 2 file; `a.csc, A: intestazione, g2` (l'intestazione è \"\") e `b.csc, B: g1`, nell'ordine dei file",
      usi.hasKey("1") and usi["1"]["righe"].getInt == 3 and usi["1"]["file"].getInt == 2 and $usi["1"]["elenco"] == """[["a.csc","A",["","g2"]],["b.csc","B",["g1"]]]""", $usi)
    rec("AC-595", "D-2: 1 riga in 1 file (`c.csc, C: intestazione`)", usi.hasKey("2") and usi["2"]["righe"].getInt == 1 and usi["2"]["file"].getInt == 1 and $usi["2"]["elenco"] == """[["c.csc","C",[""]]]""", $usi)
    var righeMenu: seq[string]
    for v in menuDa(regs): righeMenu.add $v["n"].getInt & ":" & $v["righe"].getInt & "/" & $v["file"].getInt
    rec("AC-596", "il menu porta il conteggio per voce (M10): D-3 senza usi, D-2 una riga in un file, D-1 tre righe in due file", righeMenu == @["3:0/0", "2:1/1", "1:3/2"], righeMenu.join(" "))
    rec("AC-598", "il calcolo non scrive niente: registro e CSC uguali byte per byte, nessun `.prima`",
      readFile(d / "WORK_REGISTER.md") == prima and readFile(d / "a.csc") & readFile(d / "b.csc") & readFile(d / "c.csc") == cscPrima and not fileExists(d / "WORK_REGISTER.md.prima"), "")
    rec("AC-603", "il caricamento di un modello con usi non scrive niente (K5)", readFile(d / "WORK_REGISTER.md") == prima and x["a.csc"]["scrive"]["stato"].getStr == "ok", "")
    # AC-597: i confini di K5
    let d2 = newWd0()
    scrivi(d2 / "r" / "WORK_REGISTER.md", regCon([1, 10]))
    scrivi(d2 / "r" / "a.csc", cscRighe("A", "HYPOTHESIS", [("g1", "D-1")]))
    scrivi(d2 / "r" / "r2.csc", cscNudo("R2", "D-01"))
    scrivi(d2 / "r" / "r3.csc", cscNudo("R3", "D-10"))
    scrivi(d2 / "r" / "r4.csc", cscRighe("R4", "D-1", [("g1", ""), ("g2", "")]))
    scrivi(d2 / "s" / "WORK_REGISTER.md", regCon([1]))
    scrivi(d2 / "s" / "s1.csc", cscNudo("S1", "D-1"))
    scrivi(d2 / "fuori" / "WORK_REGISTER.md", regCon([1]))
    scrivi(d2 / "fuori" / "f.csc", cscNudo("F", "D-1"))
    let fin2 = finM([(d2 / "r", "a.csc"), (d2 / "r", "r2.csc"), (d2 / "r", "r3.csc"), (d2 / "r", "r4.csc"), (d2 / "s", "s1.csc")])
    let (_, regs2) = extR(fin2, "")
    var uR, uS: JsonNode = newJObject()
    for k, v in regs2:
      if v["nome"].getStr == "r": uR = v["usi"]
      if v["nome"].getStr == "s": uS = v["usi"]
    rec("AC-597", "contano solo `D-01` (K3) e le occorrenze scritte (`a.csc` g1, `r2.csc` intestazione, `r4.csc` intestazione); non contano l'altro registro (G2 di `s/`), il file fuori dalle cartelle aperte, `D-10`, la riga che eredita l'intestazione (`r4.csc` g1, g2)",
      uR.hasKey("1") and uR["1"]["righe"].getInt == 3 and uR["1"]["file"].getInt == 3 and $uR["1"]["elenco"] == """[["a.csc","A",["g1"]],["r2.csc","R2",[""]],["r4.csc","R4",[""]]]""" and
      uR.hasKey("10") and uR["10"]["righe"].getInt == 1 and uS.hasKey("1") and uS["1"]["righe"].getInt == 1 and uS["1"]["file"].getInt == 1, $uR & " | " & $uS)
    # AC-599: 60 file citano (dati)
    let d3 = newWd0()
    scrivi(d3 / "WORK_REGISTER.md", regCon([1]))
    var l60: seq[(string, string)]
    for i in 1 .. 60:
      let nome = "f" & align($i, 2, '0')
      scrivi(d3 / (nome & ".csc"), cscNudo("F" & align($i, 2, '0'), "D-1"))
      l60.add (d3, nome & ".csc")
    let (_, regs3) = extR(finM(l60), "")
    var u3: JsonNode = newJObject()
    for k, v in regs3: u3 = v["usi"]
    rec("AC-599", "60 file citano D-1: il modello dice 60 righe in 60 file, con l'elenco intero (la pagina lo tronca a T5)", u3.hasKey("1") and u3["1"]["righe"].getInt == 60 and u3["1"]["file"].getInt == 60 and u3["1"]["elenco"].len == 60, $u3["1"]["righe"])

  # ---- AC-600, AC-601, AC-602 (dati): il registro candidato (V19-V22)
  block:
    let d = newWd0()
    let m = d / "m"
    let q = d / "q"
    scrivi(m / "WORK_REGISTER.md", regCon([1, 2, 3]))
    scrivi(m / "W.csc", cscNudo("W"))
    scrivi(q / "Z.csc", cscNudo("Z"))
    let fin = finM([(m, "W.csc"), (q, "Z.csc")])
    let (x, _) = extR(fin, m)
    let c = x["Z.csc"]["scrive"]{"candidato"}
    rec("AC-600", "`q/` fuori dalla principale `m/`, senza registro: candidato = il registro di `m/`, mostrato `../m/WORK_REGISTER.md`, primo libero D-4",
      c != nil and c["percorso"].getStr == m / "WORK_REGISTER.md" and c["mostra"].getStr == "../m/WORK_REGISTER.md" and c["libero"].getInt == 4, $x["Z.csc"]["scrive"])
    rec("AC-600", "per `W.csc` (registro presente) nessun candidato", x["W.csc"]["scrive"]{"candidato"} == nil, "")
    let prima = readFile(m / "WORK_REGISTER.md")
    let e = regM(fin, nu("D-4", rinvio = c["percorso"].getStr), "Z.csc", m)
    rec("AC-600", "«Registra e approva» col candidato: `q/WORK_REGISTER.md` è un rinvio a `../m/WORK_REGISTER.md` (V16), D-4 è nel registro di `m/`, nessun registro nuovo",
      e.ok and e.rinvioFatto and readFile(q / "WORK_REGISTER.md") == "# WORK_REGISTER — rinvio\n\nIl registro delle decisioni di questa cartella è ../m/WORK_REGISTER.md (BcddTool/DESIGN_RIFERIMENTI.md §6.7).\n\n[Registro delle decisioni]: ../m/WORK_REGISTER.md\n" and
      readFile(m / "WORK_REGISTER.md") == prima & riga426("D-4") & "\n", e.errore)
    # AC-601: creare resta possibile (nessun blocco), ID dal registro da creare
    let d2 = newWd0()
    scrivi(d2 / "m" / "WORK_REGISTER.md", regCon([1, 2, 3]))
    scrivi(d2 / "m" / "W.csc", cscNudo("W"))
    scrivi(d2 / "q" / "Z.csc", cscNudo("Z"))
    let fin2 = finM([(d2 / "m", "W.csc"), (d2 / "q", "Z.csc")])
    let (x2, _) = extR(fin2, d2 / "m")
    let e2 = regM(fin2, nu("D-1"), "Z.csc", d2 / "m")
    rec("AC-601", "scelta «lo creo in WORK_REGISTER.md» col candidato presente: il primo libero della creazione è D-1 (`libero`), `q/WORK_REGISTER.md` è creato con U5 e D-1, il registro di `m/` non cambia",
      x2["Z.csc"]["libero"].getInt == 1 and e2.ok and e2.creato and readFile(d2 / "q" / "WORK_REGISTER.md") == testoU5(riga426("D-1")) and readFile(d2 / "m" / "WORK_REGISTER.md") == regCon([1, 2, 3]), e2.errore)
    # AC-602: dove non c'è preselezione
    let d3 = newWd0()
    scrivi(d3 / "p" / "P.csc", cscNudo("P"))
    scrivi(d3 / "q" / "Z.csc", cscNudo("Z"))
    let (x3, _) = extR(finM([(d3 / "p", "P.csc"), (d3 / "q", "Z.csc")]), d3 / "p")
    rec("AC-602", "nessun registro nelle altre cartelle aperte: nessun candidato", x3["Z.csc"]["scrive"]{"candidato"} == nil and x3["P.csc"]["scrive"]{"candidato"} == nil, "")
    let d4 = newWd0()
    scrivi(d4 / "a" / "WORK_REGISTER.md", "[Registro delle decisioni]: manca.md\n")
    scrivi(d4 / "a" / "A.csc", cscNudo("A"))
    scrivi(d4 / "q" / "Z.csc", cscNudo("Z"))
    let (x4, _) = extR(finM([(d4 / "a", "A.csc"), (d4 / "q", "Z.csc")]), d4 / "q")
    rec("AC-602", "solo un rinvio sbagliato (RF-11) in un'altra cartella: nessun candidato (e A non ne offre)", x4["Z.csc"]["scrive"]{"candidato"} == nil and x4["A.csc"]["scrive"]["stato"].getStr == "rifiuto", $x4["Z.csc"]["scrive"])
    let d5 = newWd0()
    let lavori = "# lavori\n\n| id | tipo |\n|---|---|\n| W-01 | work item |\n"
    scrivi(d5 / "m" / "WORK_REGISTER.md", lavori)
    scrivi(d5 / "m" / "X.csc", cscNudo("X"))
    scrivi(d5 / "r" / "WORK_REGISTER.md", regCon([1]))
    scrivi(d5 / "r" / "R.csc", cscNudo("R"))
    let (x5, _) = extR(finM([(d5 / "m", "X.csc"), (d5 / "r", "R.csc")]), d5 / "m")
    rec("AC-602", "`WORK_REGISTER.md` di soli lavori nella cartella del progetto (U4): rifiuto di U4, nessuna preselezione (resta la scelta a mano)", x5["X.csc"]["scrive"]["stato"].getStr == "rifiuto" and x5["X.csc"]["scrive"]{"candidato"} == nil, $x5["X.csc"]["scrive"])
    let d6 = newWd0()
    scrivi(d6 / "q" / "Z.csc", cscNudo("Z"))
    scrivi(d6 / "p1" / "WORK_REGISTER.md", regCon([1, 2]))
    scrivi(d6 / "p1" / "P1.csc", cscNudo("P1"))
    scrivi(d6 / "p2" / "WORK_REGISTER.md", regCon([50]))
    scrivi(d6 / "p2" / "P2.csc", cscNudo("P2"))
    let (x6, _) = extR(finM([(d6 / "q", "Z.csc"), (d6 / "p1", "P1.csc"), (d6 / "p2", "P2.csc")]), d6 / "q")
    let c6 = x6["Z.csc"]["scrive"]{"candidato"}
    rec("AC-602", "due cartelle con due registri diversi: si preseleziona il registro della prima cartella dell'elenco (V20)", c6 != nil and c6["percorso"].getStr == d6 / "p1" / "WORK_REGISTER.md" and c6["libero"].getInt == 3, $x6["Z.csc"]["scrive"])
    # AC-602: il registro candidato è il finale, mai il file di rinvio che vi porta (V20)
    let d7 = newWd0()
    scrivi(d7 / "reg" / "WORK_REGISTER.md", regCon([7]))
    scrivi(d7 / "a" / "WORK_REGISTER.md", "[Registro delle decisioni]: ../reg/WORK_REGISTER.md\n")
    scrivi(d7 / "a" / "A.csc", cscNudo("A"))
    scrivi(d7 / "q" / "Z.csc", cscNudo("Z"))
    let (x7, _) = extR(finM([(d7 / "q", "Z.csc"), (d7 / "a", "A.csc")]), d7 / "q")
    let c7 = x7["Z.csc"]["scrive"]{"candidato"}
    rec("AC-602", "se l'altra cartella ha un rinvio, il candidato è il registro finale, mai il file di rinvio", c7 != nil and c7["percorso"].getStr == d7 / "reg" / "WORK_REGISTER.md" and c7["libero"].getInt == 8, $x7["Z.csc"]["scrive"])

  # ---- AC-603: testi nuovi in due lingue
  block:
    let tj = readFile(root / "editor" / "pagina" / "testi.js")
    var mancano = ""
    for k in ["usi_riga_1", "usi_riga_n", "usi_file_1", "usi_file_n", "usi_approva", "usi_nessuna", "usi_intestazione", "usi_altri", "usi_voce", "usi_voce_nessuna", "nd_candidato", "usi_altro_1", "avvio_licenze", "avvio_file"]:
      if tj.count("\"" & k & "\"") != 2: mancano.add k & " "
    rec("AC-603", "i testi di K6, M10 e V21 ci sono in italiano e in inglese", mancano.len == 0, mancano)
    rec("AC-603", "il calcolo degli usi e il candidato non usano timer né rete", "g_timeout" notin readFile(root / "editor" / "edrif.nim") and not readFile(root / "editor" / "edrif.nim").contains("httpclient"), "")

# ---- la finestra: l'anteprima, il menu e il modulo con gli usi; «Nuova decisione» con il registro nella principale e con il candidato (sotto Xvfb)
block w31fin:
  const intest = "| id | tipo | oggetto | stato | fonte autoritativa | prova di chiusura | aperto | ultimo riscontro |\n|---|---|---|---|---|---|---|---|\n"
  let oggi = now().format("yyyy-MM-dd")
  proc scrivi(f, testo: string) =
    createDir(f.parentDir)
    writeFile(f, testo)
  proc cscNudo(nome: string, ratif = ""): string =
    "CSC " & nome & " VERSION 0.1\n  STATUS " & (if ratif.len == 0: "HYPOTHESIS" else: "RATIFIED BY " & ratif) & "\n  PURPOSE \"prova\"\nEND\n"
  proc cscRighe(nome: string, testa: string, righe: openArray[(string, string)]): string =
    result = "CSC " & nome & " VERSION 0.1\n  STATUS " & (if testa == "HYPOTHESIS": testa else: "RATIFIED BY " & testa) & "\n  PURPOSE \"p\"\n  EVENT IN accendi()\n"
    for (id, d) in righe:
      result.add "  GUARANTEE " & id & (if d.len > 0: " STATUS RATIFIED BY " & d else: "") & ": VERBAL \"uno\"\n                VERIFY BY INSPECTION \"x\"\n"
    result.add "END\n"
  proc regCon(ns: openArray[int]): string =
    result = intest
    for n in ns: result.add "| D-" & $n & " | decisione | titolo " & $n & " | Chiuso | f | p | 2026 | 2026 |\n"
  proc entita(nome, offre: string): string = "ENTITY " & nome & " VERSION 0.1\n  PURPOSE \"e\"\n  OFFERS " & offre & "\nEND\n"
  proc sess(dirs: seq[string], clic: string, lang = "it"): (Sess, seq[string]) =
    var s = nuovaSessione()
    var args = @["--lang", lang]
    for x in dirs: args.add @["--dir", x]
    s.avviaEditor(args, root, @[("BCDD_EDITOR_PROVA_CLIC", clic & "|?FINE")])
    discard attendi(s.trace, "sonda Q:FINE", 60)
    sleep(300)
    raccogli(s)
    result = (s, sondeDi(s))
  proc cartellaUsi(): string =
    ## registro..; `Altra` e `Terza` con intestazioni approvate (e); `Luce` con g1 e g2 approvate con e g3 da approvare; `Lampada` offre Luce
    result = newWd0()
    scrivi(result / "WORK_REGISTER.md", regCon([1, 2, 3]))
    scrivi(result / "Luce.csc", cscRighe("Luce", "HYPOTHESIS", [("g1", "D-1"), ("g2", "D-1"), ("g3", "")]))
    scrivi(result / "Lampada.csc", entita("Lampada", "Luce"))
    scrivi(result / "Altra.csc", cscNudo("Altra", "D-1"))
    scrivi(result / "Terza.csc", cscNudo("Terza", "D-2"))
  if not xvfbOk:
    for ac in ["AC-588", "AC-595", "AC-596", "AC-598", "AC-599", "AC-600", "AC-601"]: senzaXvfb(ac, "sessione con Xvfb")
  else:
    # ---- AC-595: l'anteprima di (italiano e inglese)
    for lg in ["it", "en"]:
      let d = cartellaUsi()
      var (s, q) = sess(@[d], "#c-Luce|(d:1", lg)
      rec("AC-595", "(" & lg & ") la pagina risponde alla sonda dell'anteprima", q.len >= 1, $q)
      if q.len >= 1:
        if lg == "it":
          rec("AC-595", "(it) l'anteprima di D-1: riga del registro, «approva 3 righe in 2 file delle cartelle aperte», `Altra.csc, Altra: intestazione`, `Luce.csc, Luce: g1, g2`",
            "approva 3 righe in 2 file delle cartelle aperte" in q[0] and "Altra.csc, Altra: intestazione" in q[0] and "Luce.csc, Luce: g1, g2" in q[0] and "titolo 1" in q[0], q[0])
        else:
          rec("AC-595", "(en) «approves 3 lines in 2 files of the open folders» e `header`",
            "approves 3 lines in 2 files of the open folders" in q[0] and "Altra.csc, Altra: header" in q[0] and "Luce.csc, Luce: g1, g2" in q[0], q[0])
      s.finisci()
    # ---- AC-596: la voce del menu con il conteggio; il filtro non cerca nel conteggio
    for lg in ["it", "en"]:
      let d = cartellaUsi()
      var (s, q) = sess(@[d], "#c-Luce|@b-approva-intero|?a-menu|=a-menu-cerca:" & (if lg == "it": "riga" else: "line") & "|?a-voce-1|=a-menu-cerca:titolo 1|?a-voce-1", lg)
      rec("AC-596", "(" & lg & ") la pagina risponde alle sonde del menu", q.len >= 3, $q)
      if q.len >= 3:
        let atteso = if lg == "it": @["titolo 3 · nessuna riga", "titolo 2 · 1 riga in 1 file", "titolo 1 · 3 righe in 2 file"]
                     else: @["titolo 3 · no lines", "titolo 2 · 1 line in 1 file", "titolo 1 · 3 lines in 2 files"]
        rec("AC-596", "(" & lg & ") le tre voci col conteggio, D-3 sopra D-1", atteso.allIt(it in q[0]) and q[0].find("D-3") < q[0].find("D-1"), q[0])
        rec("AC-596", "(" & lg & ") cercando `" & (if lg == "it": "riga" else: "line") & "` nessuna voce resta; cercando `titolo 1` D-1 resta", "a-voce-1 nascosto" in q[1] and "a-voce-1 visibile" in q[2], q[1] & " / " & q[2])
      s.finisci()
    # ---- AC-598: scelta dal menu e approvazione: gli usi nel modulo, poi aggiornati senza Ricarica; il registro non cambia
    block:
      let d = cartellaUsi()
      let regPrima = readFile(d / "WORK_REGISTER.md")
      var (s, q) = sess(@[d], "#c-Luce|@b-approva-intero|@a-voce-1|?a-num-usi|@a-ok|(d:1")
      rec("AC-598", "la pagina risponde alle sonde", q.len >= 2, $q)
      if q.len >= 2:
        rec("AC-598", "nel modulo, sotto la riga di P4, D-1 dice «approva 3 righe in 2 file delle cartelle aperte» con i due file", "approva 3 righe in 2 file delle cartelle aperte" in q[0] and "Luce.csc, Luce: g1, g2" in q[0], q[0])
        var n = 0
        for f in ["Luce.csc", "Altra.csc", "Terza.csc"]:
          for l in readFile(d / f).splitLines:
            if "RATIFIED BY D-1" in l: inc n
        rec("AC-598", "dopo `ratify`, senza Ricarica, il conteggio è quello dei file (" & $n & " righe)", n > 3 and ("approva " & $n & " righe in 2 file delle cartelle aperte") in q[1], $n & " " & q[1])
      rec("AC-598", "`ratify` è partito con D-1; il registro è uguale byte per byte e non c'è `.prima` nuovo (D-432)",
        righe(s.lanci).anyIt(it.startsWith("ratify") and it.endsWith("D-1")) and readFile(d / "WORK_REGISTER.md") == regPrima and not fileExists(d / "WORK_REGISTER.md.prima"), cut(leggiSe(s.lanci)))
      s.finisci()
    # ---- AC-599: 60 file citano: l'anteprima resta dentro T5
    block:
      let d = newWd0()
      scrivi(d / "WORK_REGISTER.md", regCon([1]))
      scrivi(d / "Lampada.csc", entita("Lampada", "F01"))
      for i in 1 .. 60:
        let nome = "F" & align($i, 2, '0')
        scrivi(d / (nome & ".csc"), cscNudo(nome, "D-1"))
      var (s, q) = sess(@[d], "#c-F01|(d:1|*#rif-tip .rif-riga")
      rec("AC-599", "la pagina risponde alle sonde", q.len >= 2, cut($q, 300))
      if q.len >= 2:
        rec("AC-599", "il conteggio dice «60 righe in 60 file»; con la riga del registro e il conteggio le righe sono 40 al più (39 `.rif-riga` + il conteggio), e l'ultima è «… e altri 23 file» (K esatto)",
          "approva 60 righe in 60 file delle cartelle aperte" in q[0] and q[1].startsWith("*#rif-tip .rif-riga 39 |") and q[1].strip.endsWith("… e altri 23 file =>"), cut(q[1], 200) & " ... " & q[1][max(0, q[1].len - 80) .. ^1])
      s.finisci()
    # ---- AC-588: «Nuova decisione» con la principale sopra il `.csc`
    block:
      let d = newWd0()
      let m = d / "m"
      scrivi(m / "a" / "X.csc", cscRighe("X", "HYPOTHESIS", [("g1", "")]))
      scrivi(m / "a" / "EX.csc", entita("EX", "X"))
      scrivi(m / "b" / "Y.csc", cscNudo("Y"))
      var (s, q) = sess(@[m], "#c-X|@b-approva-intero|@a-nuova|?nd-dove|!nd-id|=nd-chi:operatore|=nd-perche:provata sul banco|@nd-ok")
      rec("AC-588", "la finestra dice «Il registro non c'è: lo creo in ../WORK_REGISTER.md» e propone D-1", q.len >= 2 and "lo creo in ../WORK_REGISTER.md" in q[0] and "valore=D-1" in q[1], $q)
      rec("AC-588", "dopo: `m/WORK_REGISTER.md` con il testo di U5 e D-1, nessun `WORK_REGISTER.md` in `m/a` né in `m/b`; la CSC è approvata",
        fileExists(m / "WORK_REGISTER.md") and readFile(m / "WORK_REGISTER.md").startsWith("# WORK_REGISTER — registro delle decisioni") and "| D-1 |" in readFile(m / "WORK_REGISTER.md") and
        not fileExists(m / "a" / "WORK_REGISTER.md") and not fileExists(m / "b" / "WORK_REGISTER.md") and "RATIFIED BY D-1" in readFile(m / "a" / "X.csc"), cut(leggiSe(m / "WORK_REGISTER.md"), 300))
      s.finisci()
    # ---- AC-600: il registro di `m/` è già aperto, `q/` no: preselezione, avviso, ID dal candidato; «Registra e approva»
    for lg in ["it", "en"]:
      let d = newWd0()
      let m = d / "m"
      let qd = d / "q"
      scrivi(m / "WORK_REGISTER.md", regCon([1, 2, 3]))
      scrivi(m / "W.csc", cscNudo("W"))
      scrivi(qd / "Z.csc", cscRighe("Z", "HYPOTHESIS", [("g1", "")]))
      scrivi(qd / "EZ.csc", entita("EZ", "Z"))
      let regPrima = readFile(m / "WORK_REGISTER.md")
      var (s, q) = sess(@[m, qd], "#c-Z|@b-approva-intero|@a-nuova|?nd-scelto|?nd-candidato|!nd-id|=nd-chi:operatore|=nd-perche:provata sul banco|!nd-ok|@nd-ok", lg)
      rec("AC-600", "(" & lg & ") la pagina risponde alle sonde della finestra", q.len >= 4, $q)
      if q.len >= 4:
        rec("AC-600", "(" & lg & ") «Il registro è in un'altra cartella…» è selezionata col registro di `m/`, senza finestra di scelta; l'avviso di V21 con `../m/WORK_REGISTER.md`; ID D-4",
          (m / "WORK_REGISTER.md") in q[0] and "nessun file" notin q[0].toLowerAscii and "no file" notin q[0].toLowerAscii and (
            if lg == "it": "nelle cartelle aperte c'è già il registro ../m/WORK_REGISTER.md: un registro nuovo ricomincerebbe da D-1" in q[1]
            else: "the open folders already have the register ../m/WORK_REGISTER.md: a new register would start again from D-1" in q[1]) and "valore=D-4" in q[2] and "acceso" in q[3], $q)
      rec("AC-600", "(" & lg & ") dopo: `q/WORK_REGISTER.md` è un rinvio a `../m/WORK_REGISTER.md`, D-4 è nel registro di `m/`, la CSC è approvata, nessun registro nuovo",
        (if lg == "it": "[Registro delle decisioni]: ../m/WORK_REGISTER.md" else: "[Decision register]: ../m/WORK_REGISTER.md") in leggiSe(qd / "WORK_REGISTER.md") and "| D-4 |" in readFile(m / "WORK_REGISTER.md") and
        readFile(m / "WORK_REGISTER.md").startsWith(regPrima) and "RATIFIED BY D-4" in readFile(qd / "Z.csc") and not fileExists(qd / "WORK_REGISTER.md.prima"), cut(leggiSe(qd / "WORK_REGISTER.md"), 300))
      s.finisci()
    # ---- AC-601: dalla preselezione a «lo creo in …»: ID ricalcolato, avviso ancora visibile; con un ID scritto a mano resta
    block:
      let d = newWd0()
      let m = d / "m"
      let qd = d / "q"
      scrivi(m / "WORK_REGISTER.md", regCon([1, 2, 3]))
      scrivi(m / "W.csc", cscNudo("W"))
      scrivi(qd / "Z.csc", cscRighe("Z", "HYPOTHESIS", [("g1", "")]))
      scrivi(qd / "EZ.csc", entita("EZ", "Z"))
      var (s, q) = sess(@[m, qd], "#c-Z|@b-approva-intero|@a-nuova|!nd-id|@nd-modo-crea|!nd-id|?nd-candidato|?nd-dove|=nd-chi:operatore|=nd-perche:provata sul banco|@nd-ok")
      rec("AC-601", "la pagina risponde alle sonde", q.len >= 4, $q)
      if q.len >= 4:
        rec("AC-601", "dopo la scelta «lo creo in WORK_REGISTER.md»: ID ricalcolato D-1, avviso ancora visibile, il dove dice «lo creo in WORK_REGISTER.md»",
          "valore=D-4" in q[0] and "valore=D-1" in q[1] and "ricomincerebbe da D-1" in q[2] and "lo creo in WORK_REGISTER.md" in q[3], $q)
      rec("AC-601", "`q/WORK_REGISTER.md` è creato con U5 e D-1 (nessun blocco); il registro di `m/` non cambia",
        readFile(qd / "WORK_REGISTER.md").startsWith("# WORK_REGISTER — registro delle decisioni") and "| D-1 |" in readFile(qd / "WORK_REGISTER.md") and readFile(m / "WORK_REGISTER.md") == regCon([1, 2, 3]), cut(leggiSe(qd / "WORK_REGISTER.md"), 300))
      s.finisci()
      let d2 = newWd0()
      scrivi(d2 / "m" / "WORK_REGISTER.md", regCon([1, 2, 3]))
      scrivi(d2 / "m" / "W.csc", cscNudo("W"))
      scrivi(d2 / "q" / "Z.csc", cscRighe("Z", "HYPOTHESIS", [("g1", "")]))
      scrivi(d2 / "q" / "EZ.csc", entita("EZ", "Z"))
      var (s2, q2) = sess(@[d2 / "m", d2 / "q"], "#c-Z|@b-approva-intero|@a-nuova|=nd-id:D-9|@nd-modo-crea|!nd-id|@nd-modo-rinvio|!nd-id")
      rec("AC-601", "con l'ID scritto a mano (D-9) il cambio di scelta non lo tocca (V22), in tutte e due le direzioni", q2.len >= 2 and "valore=D-9" in q2[0] and "valore=D-9" in q2[1], $q2)
      s2.finisci()
    # ---- AC-602: senza candidato la finestra è quella di prima (creazione selezionata, nessun avviso)
    block:
      let d = newWd0()
      scrivi(d / "q" / "Z.csc", cscRighe("Z", "HYPOTHESIS", [("g1", "")]))
      scrivi(d / "q" / "EZ.csc", entita("EZ", "Z"))
      var (s, q) = sess(@[d / "q"], "#c-Z|@b-approva-intero|@a-nuova|?nd-dove|?nd-candidato|!nd-id")
      rec("AC-602", "senza altre cartelle con registro: «Il registro non c'è: lo creo in WORK_REGISTER.md», nessun avviso, ID D-1", q.len >= 3 and "lo creo in WORK_REGISTER.md" in q[0] and "nd-candidato assente" in q[1] and "valore=D-1" in q[2], $q)
      s.finisci()

# ==== (richiesta dell'operatore 2026-11-30): la schermata di avvio con il logo, i dati del programma e la barra di avanzamento; AC-604..AC-608 ====
# La barra avanza per passi veri (un file letto, poi il controllo torna al ciclo degli eventi): si misura con due catture sotto Xvfb durante un caricamento lungo.
block w34avvio:
  let cattureDir = getHomeDir() / "bcdd-work" / "W-34"
  proc scrivi(f, testo: string) =
    createDir(f.parentDir)
    writeFile(f, testo)
  proc cscNudo(nome: string, ratif = ""): string =
    "CSC " & nome & " VERSION 0.1\n  STATUS " & (if ratif.len == 0: "HYPOTHESIS" else: "RATIFIED BY " & ratif) & "\n  PURPOSE \"prova\"\nEND\n"
  proc pixelBlu(f: string): int =
    ## i pixel del colore della barra (azzurro sfumato: blu forte, rosso basso, verde medio): il logo e lo sfondo sono uguali in tutte le catture
    let (o, _) = execCmdEx("convert " & quoteShell(f) & " -fx \"(b>0.68&&r<0.45&&g>0.28&&g<0.72)?1:0\" -format \"%[fx:mean*w*h]\" info:")
    try: result = int(parseFloat(o.strip.splitLines[^1].strip))
    except ValueError: result = -1
  # ---- AC-604: la pagina ha la schermata di avvio, con le sue parole nelle due lingue
  block:
    let html = readFile(root / "editor" / "pagina" / "pagina.html")
    let tj = readFile(root / "editor" / "pagina" / "testi.js")
    rec("AC-604", "la pagina ha la schermata di avvio: logo come immagine `data:`, nome «BCDD Editor», versione, «© 2026 Noli Paolo», barra e conto",
      "id=\"avvio\"" in html and "src=\"data:image/png;base64,/*LOGO*/\"" in html and "BCDD Editor" in html and "/*VERSIONE*/" in html and "&copy; 2026 Noli Paolo" in html and "id=\"avvio-riempi\"" in html and "id=\"avvio-conto\"" in html, "")
    rec("AC-604", "il logo è l'icona dell'editor (una PNG ricavata da `windows/edicona.ico`) e la CSP aggiunge solo `img-src data:`",
      fileExists(root / "editor" / "pagina" / "logo.png") and readFile(root / "editor" / "pagina" / "logo.png").startsWith("\x89PNG") and "img-src data:" in html and "img-src data:;" notin html, "")
    rec("AC-604", "licenze e conto in italiano e in inglese: «programma: BSD-3-Clause · documentazione: CC BY 4.0», «{1} di {2} file», e le forme inglesi",
      "\"avvio_licenze\": \"programma: BSD-3-Clause · documentazione: CC BY 4.0\"" in tj and "\"avvio_licenze\": \"program: BSD-3-Clause · documentation: CC BY 4.0\"" in tj and
      "\"avvio_file\": \"{1} di {2} file\"" in tj and "\"avvio_file\": \"{1} of {2} files\"" in tj, "")
    let css = readFile(root / "editor" / "pagina" / "pagina.css")
    let a = css.find("la schermata di avvio. Niente animazioni")   # non il marcatore: l'export pubblico lo toglie dai commenti
    let cssAvvio = if a >= 0: css[a .. ^1] else: ""
    rec("AC-604", "la barra è azzurra sfumata e senza animazioni né transizioni (l'inoltro X di SSH ridisegna a ogni passo)", "linear-gradient" in cssAvvio and "animation" notin cssAvvio.replace("animazioni", "") and "transition" notin cssAvvio, "")
    let ed = readFile(root / "editor" / "edfinestra.nim")
    rec("AC-604", "il caricamento è a passi: `passoAvvio` legge un file e chiede `prossimoPasso` (nessun timer), e ogni piattaforma lo offre",
      "prossimoPasso(passoAvvio)" in ed and "g_timeout" notin ed and "proc prossimoPasso*" in readFile(root / "editor" / "edgtkfin.nim") and "proc prossimoPasso*" in readFile(root / "editor" / "edwebview2.nim"), "")
  if not xvfbOk:
    for ac in ["AC-605", "AC-606", "AC-608"]: senzaXvfb(ac, "sessione con Xvfb")
  else:
    # ---- AC-605: la barra avanza durante un caricamento lungo (70 file, 150 ms di attesa per passo nella versione di prova): due catture, due posizioni
    block:
      let d = newWd0()
      for i in 1 .. 70: scrivi(d / ("F" & align($i, 2, '0') & ".csc"), cscNudo("F" & align($i, 2, '0')))
      createDir(cattureDir)
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", "it", "--dir", d], root, @[("BCDD_EDITOR_PROVA_RALLENTA", "150"), ("BCDD_EDITOR_PROVA_CLIC", "?avvio|!avvio-conto|?FINE")])
      let k1 = attendi(s.trace, "avvio 8/70", 60)
      sleep(600)
      let f1 = cattureDir / "cattura-1.xwd"
      discard execCmdEx("xwd -display " & display & " -root -silent -out " & quoteShell(f1))
      let k2 = attendi(s.trace, "avvio 40/70", 60)
      sleep(600)
      let f2 = cattureDir / "cattura-2.xwd"
      discard execCmdEx("xwd -display " & display & " -root -silent -out " & quoteShell(f2))
      discard attendi(s.trace, "sonda Q:FINE", 90)
      sleep(300)
      let q = sondeDi(s)
      for (f, n) in [(f1, "cattura-1"), (f2, "cattura-2")]:
        discard execCmdEx("convert " & quoteShell(f) & " " & quoteShell(cattureDir / (n & ".png")))
      let p1 = pixelBlu(f1)
      let p2 = pixelBlu(f2)
      removeFile(f1)
      removeFile(f2)
      rec("AC-605", "la finestra è viva a metà caricamento (le tracce «avvio 8/70» e «avvio 40/70» arrivano) e le due catture sono state fatte", k1 and k2, "")
      rec("AC-605", "la barra è in due posizioni diverse: i pixel della barra nella cattura a 8 file (" & $p1 & ") sono meno di quelli a 40 file (" & $p2 & "), almeno il 40 % in più",
        p1 >= 0 and p2 > p1 and p2 * 10 >= p1 * 14 + 1, $p1 & " " & $p2)
      rec("AC-605", "a caricamento finito la schermata è sparita (nessun tempo minimo) e il conto finale era N di N", q.len >= 1 and "avvio nascosto" in q[0], $q)
      rec("AC-605", "la traccia ha un passo per file: da «avvio 1/70» (il primo file si legge prima della finestra) a «avvio 70/70», prima del primo disegno",
        (block:
          let t = leggiSe(s.trace)
          t.find("avvio 1/70") >= 0 and t.find("avvio 70/70") > t.find("avvio 1/70") and t.find("avvio 70/70") < t.find(" disegno 1 ") and t.count("/70") == 70), $(leggiSe(s.trace).count("avvio ")) & " " & $(leggiSe(s.trace).find(" disegno 1 ")))
      s.finisci()
    # ---- AC-606: il testo della schermata a metà caricamento, nelle due lingue
    for lg in ["it", "en"]:
      let d = newWd0()
      for i in 1 .. 30: scrivi(d / ("F" & align($i, 2, '0') & ".csc"), cscNudo("F" & align($i, 2, '0')))
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", lg, "--dir", d], root, @[("BCDD_EDITOR_PROVA_RALLENTA", "200"), ("BCDD_EDITOR_PROVA_CLIC", "?FINE")])
      discard attendi(s.trace, "avvio 6/30", 60)
      sleep(700)
      let f = cattureDir / ("testo-" & lg & ".xwd")
      createDir(cattureDir)
      discard execCmdEx("xwd -display " & display & " -root -silent -out " & quoteShell(f))
      discard execCmdEx("convert " & quoteShell(f) & " " & quoteShell(cattureDir / ("testo-" & lg & ".png")))
      removeFile(f)
      discard attendi(s.trace, "sonda Q:FINE", 90)
      s.finisci()
      rec("AC-606", "(" & lg & ") cattura a 6 file su 30 salvata: " & ("testo-" & lg & ".png"), fileExists(cattureDir / ("testo-" & lg & ".png")), "")
    # ---- AC-608: K = 1 nell'anteprima degli usi: «… e un altro file» / «… and 1 more file»
    for lg in ["it", "en"]:
      let d = newWd0()
      scrivi(d / "WORK_REGISTER.md", "| id | tipo | oggetto | stato | fonte autoritativa | prova di chiusura | aperto | ultimo riscontro |\n|---|---|---|---|---|---|---|---|\n| D-1 | decisione | titolo 1 | Chiuso | f | p | 2026 | 2026 |\n")
      for i in 1 .. 36: scrivi(d / ("F" & align($i, 2, '0') & ".csc"), cscNudo("F" & align($i, 2, '0'), "D-1"))
      scrivi(d / "G.csc", cscNudo("G1", "D-1") & cscNudo("G2", "D-1") & cscNudo("G3", "D-1"))
      scrivi(d / "Lampada.csc", "ENTITY Lampada VERSION 0.1\n  PURPOSE \"e\"\n  OFFERS F01\nEND\n")
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", lg, "--dir", d], root, @[("BCDD_EDITOR_PROVA_CLIC", "#c-F01|(d:1|*#rif-tip .rif-riga|?FINE")])
      discard attendi(s.trace, "sonda Q:FINE", 60)
      sleep(300)
      let q = sondeDi(s)
      s.finisci()
      rec("AC-608", "(" & lg & ") con un solo file nascosto: l'ultima riga è «" & (if lg == "it": "… e un altro file" else: "… and 1 more file") & "» (non «… e altri 1 file»)",
        q.len >= 2 and q[1].strip.endsWith((if lg == "it": "… e un altro file" else: "… and 1 more file") & " =>") and "1 file" notin q[1].split(" | ")[^1], cut($q, 300))
  # ---- AC-607: Windows
  block:
    let (o, c) = execCmdEx("nim check --os:windows --hints:off --verbosity:0 --nimcache:" & quoteShell(tmpBase / "ncw") & " " & quoteShell(root / "editor" / "bcddeditor.nim"))
    rec("AC-607", "il livello Windows compila con `prossimoPasso` (nim check --os:windows)", c == 0, cut(o, 300))
    nonEsercitato("AC-607", "la schermata di avvio su Windows (WebView2: `webview_dispatch` per il passo successivo)", "serve Windows: qui la compilazione per Windows e la prova su Linux, che condivide pagina e logica")


# ==== (x §17, AC-620..AC-652): il registro dentro il limite (G5, G6, A1-A8), il tempo massimo dei comandi (TM),
# i file non controllati (FS), le azioni a più scritture (RS), il tema ricordato (TE), il file cambiato fuori (CF) ====
# Il modello (edrif) si prova senza finestra; il resto sotto Xvfb con `tests/bcdd_prova` e un `bcdd` finto che aspetta, rifiuta o risponde male (script nella sessione: `bcdd` non cambia).
# BCDD_EDITOR_PROVA_VECCHIO_W35 = un editor di prova di 4d1eeda5: le «Sonda» devono cambiare esito.
block w35:
  const intest = "| id | tipo | oggetto | stato | fonte autoritativa | prova di chiusura | aperto | ultimo riscontro |\n|---|---|---|---|---|---|---|---|\n"
  let vecchioW35 = getEnv("BCDD_EDITOR_PROVA_VECCHIO_W35")
  if vecchioW35.len > 0: edProvaCorrente = vecchioW35
  proc scrivi(f, testo: string) =
    createDir(f.parentDir)
    writeFile(f, testo)
  proc cscNudo(nome: string, ratif = ""): string =
    "CSC " & nome & " VERSION 0.1\n  STATUS " & (if ratif.len == 0: "HYPOTHESIS" else: "RATIFIED BY " & ratif) & "\n  PURPOSE \"prova\"\nEND\n"
  proc entNudo(nome: string, righe = ""): string =
    "ENTITY " & nome & " VERSION 0.1\n  PURPOSE \"prova\"\n" & righe & "END\n"
  proc regCon(ns: openArray[int]): string =
    result = intest
    for n in ns: result.add "| D-" & $n & " | decisione | titolo " & $n & " | Chiuso | f | p | 2026 | 2026 |\n"
  proc finM(l: openArray[(string, string)]): seq[FileIn] =
    for (d, f) in l: result.add (f, d, jsonDi(@["--dir", ".", f], d))
  proc extR(fin: seq[FileIn], principale: string): (JsonNode, JsonNode) =
    azzeraRif()
    analisiRiferimenti(fin, paroleRiservate, principale = principale)
  proc voce(x: JsonNode, k: string): JsonNode = (if k in x["voci"]: x["voci"][k] else: newJNull())
  proc cod(x: JsonNode, k: string): string = (let v = voce(x, k); if v.kind == JObject and not v["ok"].getBool: v["cod"].getStr else: "")

  # ---- AC-620..AC-626: il limite della ricerca (G5) e il registro illeggibile (G6), senza finestra
  block:
    # AC-620: un registro sopra la principale non si trova più; la creazione è dove la cerca G2
    let d = newWd0()
    let p = d / "p"
    scrivi(p / "WORK_REGISTER.md", regCon([1]))
    scrivi(p / "m" / "s" / "a.csc", "-- D-1\n" & cscNudo("A"))
    let prima = readFile(p / "WORK_REGISTER.md")
    let fin = finM([(p / "m" / "s", "a.csc")])
    let (x, regs) = extR(fin, p / "m")
    let v = voce(x["a.csc"], "d:1")
    rec("AC-620", "principale `p/m/`, `a.csc` in `p/m/s`, registro solo in `p/` (sopra la principale): D-1 è RF-8 «per a.csc (cercato fino a ..)»",
      cod(x["a.csc"], "d:1") == "RF-8" and v["a"].getStr == "a.csc" and v["b"].getStr == "..", $v)
    rec("AC-620", "nessun registro nel modello (il menu è spento); «Nuova decisione» propone di creare `../WORK_REGISTER.md` in `p/m/`",
      regs.len == 0 and x["a.csc"]["chiaveReg"].getStr == "" and x["a.csc"]["scrive"]["stato"].getStr == "crea" and x["a.csc"]["scrive"]["dove"].getStr == p / "m" / "WORK_REGISTER.md" and
      x["a.csc"]["scrive"]["mostra"].getStr == "../WORK_REGISTER.md", $x["a.csc"]["scrive"])
    rec("AC-620", "`p/WORK_REGISTER.md` uguale byte per byte", readFile(p / "WORK_REGISTER.md") == prima, "")
    let tj = readFile(root / "editor" / "pagina" / "testi.js")
    rec("AC-620", "il testo di RF-8 ha il limite, in italiano e in inglese", "\"rf8\": \"nessun registro delle decisioni trovato per {1} (cercato fino a {2})\"" in tj and
      "\"rf8\": \"no decision register found for {1} (searched up to {2})\"" in tj, "")
  block:
    # AC-621: il registro dentro il limite si trova
    let d = newWd0()
    let p = d / "p"
    scrivi(p / "WORK_REGISTER.md", regCon([1]))
    scrivi(p / "m" / "WORK_REGISTER.md", regCon([1, 2]))
    scrivi(p / "m" / "s" / "a.csc", "-- D-2\n" & cscNudo("A"))
    let fin = finM([(p / "m" / "s", "a.csc")])
    let (x, _) = extR(fin, p / "m")
    rec("AC-621", "da `p/m/s/a.csc` il registro è `../WORK_REGISTER.md` (dentro il limite): D-2 si trova, la creazione (U6) è invariata",
      x["a.csc"]["reg"].getStr == "../WORK_REGISTER.md" and cod(x["a.csc"], "d:2") == "" and x["a.csc"]["scrive"]["stato"].getStr == "ok", $x["a.csc"]["reg"] & " " & $voce(x["a.csc"], "d:2"))
  block:
    # AC-622: file fuori dalla principale: solo la cartella del `.csc`
    let d = newWd0()
    let m = d / "m"
    let q = d / "q"
    scrivi(m / "Y.csc", cscNudo("Y"))
    scrivi(q / "Z.csc", "-- D-1\n" & cscNudo("Z"))
    scrivi(d / "WORK_REGISTER.md", regCon([1]))
    let fin = finM([(m, "Y.csc"), (q, "Z.csc")])
    let (x, _) = extR(fin, m)
    let v = voce(x["Z.csc"], "d:1")
    rec("AC-622", "`q/` fuori dalla principale, registro solo in `parent(q)/`: RF-8 «(cercato fino a .)»", cod(x["Z.csc"], "d:1") == "RF-8" and v["b"].getStr == ".", $v)
    scrivi(q / "WORK_REGISTER.md", regCon([2]))
    scrivi(q / "Z.csc", "-- D-2\n" & cscNudo("Z"))
    let fin2 = finM([(m, "Y.csc"), (q, "Z.csc")])
    let (x2, _) = extR(fin2, m)
    rec("AC-622", "con `q/WORK_REGISTER.md` (D-2): trovato", cod(x2["Z.csc"], "d:2") == "" and x2["Z.csc"]["reg"].getStr == "WORK_REGISTER.md", $voce(x2["Z.csc"], "d:2"))
  block:
    # AC-623: un registro fuori dal limite si raggiunge di proposito: rinvio dentro il limite, o G1 nel `.csc`
    let d = newWd0()
    let p = d / "p"
    scrivi(p / "WORK_REGISTER.md", regCon([1]))
    scrivi(p / "m" / "WORK_REGISTER.md", "[Registro delle decisioni]: ../WORK_REGISTER.md\n")
    scrivi(p / "m" / "s" / "a.csc", "-- D-1\n" & cscNudo("A"))
    let (xa, _) = extR(finM([(p / "m" / "s", "a.csc")]), p / "m")
    rec("AC-623", "(a) rinvio in `p/m/WORK_REGISTER.md` verso `../WORK_REGISTER.md`: il registro è `p/WORK_REGISTER.md`, G4 dice il rinvio",
      cod(xa["a.csc"], "d:1") == "" and xa["a.csc"]["chiaveReg"].getStr.endsWith("p/WORK_REGISTER.md") and xa["a.csc"]["rinvio"].getStr.endsWith("WORK_REGISTER.md"), $xa["a.csc"]["reg"] & " " & $xa["a.csc"]["rinvio"])
    removeFile(p / "m" / "WORK_REGISTER.md")
    scrivi(p / "m" / "s" / "a.csc", "-- [Registro delle decisioni]: ../../WORK_REGISTER.md\n-- D-1\n" & cscNudo("A"))
    let (xb, _) = extR(finM([(p / "m" / "s", "a.csc")]), p / "m")
    rec("AC-623", "(b) G1 in `a.csc` verso `../../WORK_REGISTER.md`: lo stesso registro, senza rinvio",
      cod(xb["a.csc"], "d:1") == "" and xb["a.csc"]["chiaveReg"].getStr.endsWith("p/WORK_REGISTER.md") and xb["a.csc"]["rinvio"].getStr == "", $xb["a.csc"]["reg"])
  block:
    # AC-624: la principale ricordata non esiste più
    let d = newWd0()
    let q = d / "q"
    scrivi(d / "WORK_REGISTER.md", regCon([1]))
    scrivi(q / "a.csc", "-- D-1\n" & cscNudo("A"))
    let (x, _) = extR(finM([(q, "a.csc")]), d / "sparita")
    rec("AC-624", "principale che non c'è più: G2 guarda solo `q/`, il registro in `parent(q)/` non si trova (RF-8, fino a .)",
      cod(x["a.csc"], "d:1") == "RF-8" and voce(x["a.csc"], "d:1")["b"].getStr == ".", $voce(x["a.csc"], "d:1"))
  block:
    # AC-625: V19 col limite: il registro sopra la principale non è un candidato
    let d = newWd0()
    let p = d / "p"
    scrivi(p / "WORK_REGISTER.md", regCon([1, 2, 3]))
    scrivi(p / "m" / "a.csc", cscNudo("A"))
    let (x, _) = extR(finM([(p / "m", "a.csc")]), p / "m")
    let sc = x["a.csc"]["scrive"]
    rec("AC-625", "nessuna preselezione (il registro sopra la principale non è un candidato): si crea in `p/m/WORK_REGISTER.md` con ID D-1",
      sc["stato"].getStr == "crea" and not sc.hasKey("candidato") and sc["dove"].getStr == p / "m" / "WORK_REGISTER.md" and x["a.csc"]["libero"].getInt == 1, $sc)
  block:
    # AC-626: registro illeggibile su G2: RF-13, nessun ricadere
    for (variante, contenuto) in [("5 MB", "x".repeat(5 * 1024 * 1024 + 1)), ("non UTF-8", "\xff\xfe\x00 D-1 non utf8\n")]:
      let d = newWd0()
      let p = d / "p"
      scrivi(p / "m" / "WORK_REGISTER.md", regCon([1]))
      scrivi(p / "m" / "s" / "WORK_REGISTER.md", contenuto)
      scrivi(p / "m" / "s" / "a.csc", "-- D-1\n" & cscNudo("A"))
      let (x, _) = extR(finM([(p / "m" / "s", "a.csc")]), p / "m")
      let v = voce(x["a.csc"], "d:1")
      rec("AC-626", "(" & variante & ") `p/m/s/WORK_REGISTER.md` illeggibile: RF-13 col motivo, nessun ricadere su `p/m/WORK_REGISTER.md`",
        cod(x["a.csc"], "d:1") == "RF-13" and v["b"].getStr == (if variante == "5 MB": "grande" else: "utf8") and x["a.csc"].hasKey("regErrore") and x["a.csc"]["chiaveReg"].getStr == "", $v)
    let tj = readFile(root / "editor" / "pagina" / "testi.js")
    rec("AC-626", "i testi di RF-13 e dei suoi motivi in italiano e in inglese", tj.count("\"rf13\"") == 2 and tj.count("\"rf13_grande\"") == 2 and tj.count("\"rf13_utf8\"") == 2 and tj.count("\"rf13_lettura\"") == 2, "")

  if not xvfbOk:
    for ac in ["AC-627", "AC-628", "AC-629", "AC-630", "AC-631", "AC-632", "AC-633", "AC-635", "AC-636", "AC-637", "AC-638", "AC-639", "AC-640", "AC-641", "AC-643", "AC-645", "AC-646", "AC-647", "AC-648", "AC-650", "AC-651"]:
      senzaXvfb(ac, "sessione con Xvfb")
  else:
    let luce = "CSC Luce VERSION 0.1\n  STATUS HYPOTHESIS\n  PURPOSE \"La luce\"\n  EVENT IN accendi()\n  GUARANTEE g1: VERBAL \"La luce si accende\"\n                VERIFY BY INSPECTION \"il registro\"\n  GUARANTEE g2: VERBAL \"La luce si spegne\"\n                VERIFY BY INSPECTION \"il registro\"\nEND\n"
    let lampada = "ENTITY Lampada VERSION 0.1\n  PURPOSE \"La lampada\"\n  OFFERS Luce\nEND\n"
    proc cartellaReg(registro: string, lucePrefisso = ""): string =
      result = newWd0()
      if registro.len > 0: scrivi(result / "WORK_REGISTER.md", registro)
      scrivi(result / "Luce.csc", lucePrefisso & luce)
      scrivi(result / "Lampada.csc", lampada)
    proc sessReg(d: string, clic: string, extra: seq[(string, string)] = @[], lang = "it"): (Sess, seq[string]) =
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", lang, "--dir", d, "Lampada"], root, extra & @[("BCDD_EDITOR_PROVA_CLIC", clic & "|?FINE")])
      discard attendi(s.trace, "sonda Q:FINE", 40)
      sleep(300)
      raccogli(s)
      result = (s, sondeDi(s))

    # ---- AC-627: un numero scritto a mano che non c'è nel registro: Approva spento, «Nuova decisione » con l'ID
    for lg in ["it", "en"]:
      let d = cartellaReg(regCon([1, 2, 3]))
      var (s, q) = sessReg(d, "#c-Luce|@b-approva-intero|=a-num:D-9|?a-num-reg|!a-ok|?a-nuova-num|@a-nuova-num|!nd-id|=nd-chi:operatore|=nd-perche:provata sul banco|@nd-ok", lang = lg)
      rec("AC-627", "(" & lg & ") `D-9` assente da un registro con D-1..D-3: il testo, Approva spento, il bottone «" & (if lg == "it": "Nuova decisione D-9" else: "New decision D-9") & "»",
        q.len >= 3 and (if lg == "it": "D-9 non è nel registro: sceglilo dal menu o registralo con «Nuova decisione D-9». Se l'hai appena scritto nel registro a mano, premi Ricarica." in q[0]
                        else: "D-9 is not in the register: choose it from the menu or record it with “New decision D-9”. If you have just written it in the register by hand, press Reload." in q[0]) and
        "spento" in q[1] and "visibile" in q[2] and (if lg == "it": "Nuova decisione D-9" in q[2] else: "New decision D-9" in q[2]), cut($q, 500))
      rec("AC-627", "(" & lg & ") la finestra si apre con l'ID `D-9` (non D-4); «Registra e approva» scrive la riga D-9 e approva",
        q.len >= 4 and "valore=D-9" in q[3] and "| D-9 |" in readFile(d / "WORK_REGISTER.md") and "RATIFIED BY D-9" in readFile(d / "Luce.csc"), cut($q, 300) & " " & cut(readFile(d / "WORK_REGISTER.md"), 200))
      s.finisci()
    block:
      # V22: cambiando scelta del registro l'ID scritto da «Nuova decisione D-n» resta (senza registro, con la scelta «Il registro è in un'altra cartella…»)
      let d = cartellaReg("")
      var (s, q) = sessReg(d, "#c-Luce|@b-approva-intero|=a-num:D-9|@a-nuova-num|!nd-id|@nd-modo-rinvio|!nd-id|@nd-modo-crea|!nd-id")
      rec("AC-627", "cambiando la scelta del registro (V22) l'ID resta `D-9`", q.len >= 3 and "valore=D-9" in q[0] and "valore=D-9" in q[1] and "valore=D-9" in q[2], cut($q, 300))
      s.finisci()

    # ---- AC-628: A1: ` ` (come scritto), una voce del menu, una decisione `Superato` scritta a mano
    block:
      let reg = intest & "| D-7 | decisione | sette | Chiuso | f | p | 2026 | 2026 |\n| D-2 | decisione | due | Superato | f | p | 2026 | 2026 |\n"
      let d = cartellaReg(reg)
      var (s, q) = sessReg(d, "#c-Luce|@b-approva-intero|=a-num:D-07|!a-ok|=a-menu-cerca:|@a-voce-7|!a-num|!a-ok|=a-num:D-2|?a-num-reg|!a-ok")
      rec("AC-628", "registro con D-7 e D-2 (`Superato`): `D-07` scritto a mano, la voce D-7 del menu, `D-2` scritto a mano: Approva è acceso nei tre casi (A8)",
        q.len >= 5 and "acceso" in q[0] and "valore=D-7" in q[1] and "acceso" in q[2] and "D-2 è già nel registro" in q[3] and "acceso" in q[4], cut($q, 500))
      s.finisci()
      let d2 = cartellaReg(reg)
      var (s2, q2) = sessReg(d2, "#c-Luce|@b-approva-intero|=a-num:D-07|@a-ok")
      raccogli(s2)
      rec("AC-628", "`ratify` riceve `D-07` come è scritto nel campo", righe(s2.lanci).anyIt(it.startsWith("ratify") and it.endsWith(" D-07")), $righe(s2.lanci))
      s2.finisci()

    # ---- AC-629: A4: nessun registro
    block:
      let d = cartellaReg("")
      var (s, q) = sessReg(d, "#c-Luce|@b-approva-intero|?a-num-reg|!a-ok|!a-menu-cerca|?a-nuova-num|?a-nuova|=a-num:D-1|?a-num-reg|!a-ok|?a-nuova-num|@a-nuova-num|!nd-id")
      rec("AC-629", "senza registro e campo vuoto: il testo `ap_senza_registro`, Approva spento, menu spento, solo «Nuova decisione» (nessuna «Nuova decisione D-n»)",
        q.len >= 5 and "Nessun registro delle decisioni: per approvare, registra la decisione con «Nuova decisione»." in q[0] and "spento" in q[1] and "spento" in q[2] and "nascosto" in q[3] and "visibile" in q[4], cut($q, 500))
      rec("AC-629", "con `D-1` nel campo: Approva spento, si offre «Nuova decisione D-1» e la finestra si apre con l'ID `D-1`",
        q.len >= 9 and "spento" in q[6] and "visibile" in q[7] and "Nuova decisione D-1" in q[7] and "valore=D-1" in q[8], cut($q, 500))
      s.finisci()

    # ---- AC-630: A5: un registro che non si può usare; Approva spento, nessun «Nuova decisione D-n», nessun file scritto
    block:
      let casi: seq[(string, string, string)] = @[
        ("rinvio sbagliato (RF-11)", "RINVIO", "[Registro delle decisioni]: non_esiste.md\n"),
        ("rinvio a rinvio (RF-12)", "RINVIO2", ""),
        ("G1 con due destinazioni diverse", "G1DUE", ""),
        ("registro illeggibile (RF-13)", "ILLEGGIBILE", ""),
        ("G1 verso una cartella che non c'è (U2)", "G1DIR", "")]
      for (nome, tipo, rinvio) in casi:
        let d = newWd0()
        var prefisso = ""
        case tipo
        of "RINVIO": scrivi(d / "WORK_REGISTER.md", rinvio)
        of "RINVIO2":
          scrivi(d / "WORK_REGISTER.md", "[Registro delle decisioni]: altro.md\n")
          scrivi(d / "altro.md", "[Registro delle decisioni]: ancora.md\n")
        of "G1DUE": prefisso = "-- [Registro delle decisioni]: a.md\n-- [Registro delle decisioni]: b.md\n"
        of "ILLEGGIBILE": scrivi(d / "WORK_REGISTER.md", "\xff\xfe\x00 D-1\n")
        else: prefisso = "-- [Registro delle decisioni]: manca/WORK_REGISTER.md\n"
        scrivi(d / "Luce.csc", prefisso & luce)
        scrivi(d / "Lampada.csc", lampada)
        let prima = fotografia(d)
        var (s, q) = sessReg(d, "#c-Luce|@b-approva-intero|=a-num:D-1|?a-num-reg|!a-ok|?a-nuova-num")
        rec("AC-630", nome & ": Approva spento con `ap_registro_errore`, nessun «Nuova decisione D-n», nessun file scritto",
          q.len >= 3 and "Il registro delle decisioni non si può usare (" in q[0] and "Approva resta spento finché non viene corretto." in q[0] and "spento" in q[1] and "nascosto" in q[2] and
          fotografia(d) == prima, cut($q, 500))
        s.finisci()

    # ---- AC-631: A3: un numero già usato e mai registrato
    block:
      let d = cartellaReg(regCon([1]))
      scrivi(d / "B.csc", cscNudo("B", "D-5"))
      var (s, q) = sessReg(d, "#c-Luce|@b-approva-intero|=a-num:D-5|?a-num-reg|!a-ok|?a-nuova-num")
      rec("AC-631", "`D-5` usato in `B.csc` ma non nel registro: Approva spento, `ap_usato_non_registrato` con `B.csc`, nessun «Nuova decisione D-5»",
        q.len >= 3 and "D-5 è già usato in B.csc ma non è nel registro" in q[0] and "spento" in q[1] and "nascosto" in q[2], cut($q, 500))
      s.finisci()

    # ---- AC-632: A6: il controllo al clic rilegge il registro dal disco. Sonda: con la 0.9 la stessa sequenza approva
    block:
      let d = cartellaReg(regCon([1, 5]))
      var (s, q) = sessReg(d, "#c-Luce|@b-approva-intero|=a-num:D-5|!a-ok|@a-ok|?esito", @[("BCDD_EDITOR_PROVA_PRIMA", (d / "WORK_REGISTER.md") & "|" & regCon([1]).replace("\n", "\\n"))])
      raccogli(s)
      rec("AC-632", "il registro perde D-5 dopo il caricamento: risposta `ap_non_piu_nel_registro`, `ratify` non lanciato, la CSC uguale byte per byte",
        q.len >= 2 and "acceso" in q[0] and "D-5 non è più nel registro WORK_REGISTER.md: non approvo. Premi Ricarica." in q[1] and not righe(s.lanci).anyIt(it.startsWith("ratify")) and readFile(d / "Luce.csc") == luce,
        cut($q, 400) & " " & $righe(s.lanci))
      s.finisci()

    # ---- AC-633: A1 sulle forme di Approva (righe scelte, una riga, connettore intero) con assente; le forme concrete e il profilo usano lo stesso campo
    block:
      let d = cartellaReg(regCon([1, 2, 3]))
      var (s, q) = sessReg(d, "#c-Luce|@a-sel-g1|=a-num:D-9|?a-num-reg|!a-ok|?a-nuova-num|@b-approva-intero|=a-num:D-9|?a-num-reg|!a-ok|?a-nuova-num")
      rec("AC-633", "righe scelte e connettore intero con `D-9` assente: lo stesso testo, Approva spento, lo stesso bottone",
        q.len >= 6 and "D-9 non è nel registro" in q[0] and "spento" in q[1] and "visibile" in q[2] and "D-9 non è nel registro" in q[3] and "spento" in q[4] and "visibile" in q[5], cut($q, 500))
      s.finisci()
      let pj = readFile(root / "editor" / "pagina" / "pagina.js")
      rec("AC-633", "ogni forma di Approva (righe, intero, forme concrete, profilo) accende il bottone solo con `numeroApprovabile()` e passa dal campo del numero comune",
        pj.count("ok.disabled = !numeroApprovabile()") >= 2 and pj.count("rn = campoNumero(box, aggiorna") >= 2 and "function numeroApprovabile()" in pj, "")

    # ---- AC-635..AC-641: il tempo massimo dei comandi (TM)
    proc wrapper(s: Sess, corpo: string) =
      ## sostituisce `bcdd_prova` della sessione: registra il lancio, poi `corpo` (aspetta, rifiuta, risponde male), poi esegue `tests/bcdd_prova`. L'attesa non tiene aperte le pipe.
      writeFile(s.bin / "bcdd_prova", "#!/bin/sh\nprintf '%s\\n' \"$*\" >> '" & s.lanci & ".completi'\nif [ \"$1\" = \"--lang\" ]; then A=\"$2\"; shift 2; fi\nprintf '%s\\n' \"$*\" >> '" & s.lanci & "'\n" &
        corpo & "\nexec '" & bcddProva & "' ${A:+--lang \"$A\"} \"$@\"\n")
      setFilePermissions(s.bin / "bcdd_prova", {fpUserExec, fpUserRead, fpUserWrite})
    const dorme = " >/dev/null 2>&1 </dev/null"
    proc nProcessi(s: Sess): int =
      ## i processi vivi che sono lo script `bcdd_prova` di questa sessione
      let (o, _) = execCmdEx("ps -eo args")
      for l in o.splitLines():
        if (s.bin / "bcdd_prova") in l: inc result
    proc cartellaTre(): string =
      result = newWd0()
      for n in ["F01", "F02", "F03"]: scrivi(result / (n & ".csc"), entNudo(n))
    for lg in ["it", "en"]:
      let d = cartellaTre()
      var s = nuovaSessione()
      wrapper(s, "case \"$1\" in check) sleep 10" & dorme & ";; esac")
      let t0 = epochTime()
      s.avviaEditor(@["--lang", lg, "--dir", d], root, @[("BCDD_EDITOR_PROVA_LIMITE", "1000"), ("BCDD_EDITOR_PROVA_ATTESA", "I")])
      let comparsa = attendi(s.trace, "attesa finestra", 15)
      let tComparsa = epochTime() - t0
      let codice = s.p.waitForExit(20000)
      let tFine = epochTime() - t0
      let tr = leggiSe(s.trace)
      let err = leggiSe(s.dir / "errori")
      rec("AC-635", "(" & lg & ") all'apertura, con `check` lento e limite di 1 s: la finestra compare dopo circa 1 s con il testo e «bcdd check F01.csc»",
        comparsa and tComparsa < 6.0 and (if lg == "it": "bcdd non risponde | Il comando «bcdd check F01.csc» non ha risposto entro 1 secondi. / Riprova: aspetto altri 1 secondi. / Interrompi: fermo il comando e chiudo l'editor." in tr
          else: "bcdd is not responding | The command “bcdd check F01.csc” did not respond within 1 seconds. / Retry: I wait another 1 seconds. / Stop: I stop the command and close the editor." in tr), cut(tr, 500) & " " & $tComparsa)
      rec("AC-635", "(" & lg & ") l'editor esce con codice 2 e `kAvvioInterrotto` sullo standard error, senza aspettare i 10 s del comando; nessun processo `bcdd` vivo",
        codice == 2 and tFine < 9.0 and (if lg == "it": "bcdd-editor: avvio interrotto: «bcdd check F01.csc» non ha risposto entro 1 secondi" in err else: "bcdd-editor: start-up stopped: “bcdd check F01.csc” did not respond within 1 seconds" in err) and nProcessi(s) == 0,
        $codice & " " & $tFine & " " & cut(err, 200) & " " & $nProcessi(s))
      s.finisci()
    block:
      # AC-636: «Riprova» aspetta lo stesso processo, senza rilanciarlo
      let d = cartellaTre()
      var s = nuovaSessione()
      wrapper(s, "if [ \"$1\" = check ]; then n=$(cat '" & s.dir / "cnt" & "' 2>/dev/null || echo 0); n=$((n+1)); echo $n > '" & s.dir / "cnt" & "'; [ $n -eq 2 ] && sleep 1.5" & dorme & "; fi")
      s.avviaEditor(@["--lang", "it", "--dir", d], root, @[("BCDD_EDITOR_PROVA_LIMITE", "1000"), ("BCDD_EDITOR_PROVA_ATTESA", "R"), ("BCDD_EDITOR_PROVA_CLIC", "?albero|?FINE")])
      discard attendi(s.trace, "sonda Q:FINE", 40)
      sleep(300)
      let tr = leggiSe(s.trace)
      let q = sondeDi(s)
      rec("AC-636", "`check` di 1,5 s con limite 1 s e «Riprova»: una sola finestra, poi il modello si apre con i tre file",
        tr.count("attesa finestra") == 1 and tr.count("attesa riprova") == 1 and q.len >= 1 and "F01" in q[0] and "F02" in q[0] and "F03" in q[0], cut(tr, 500) & " " & $q)
      rec("AC-636", "un solo processo `bcdd check` per file: il comando non è rilanciato", righe(s.lanci).countIt(it.startsWith("check")) == 3, $righe(s.lanci))
      s.finisci()
    block:
      # AC-637: un'azione di una scrittura con `save` lento e «Interrompi»: kComandoInterrotto, il file com'era, le cartelle rilette
      let d = newWd0()
      scrivi(d / "A.csc", entNudo("A"))
      scrivi(d / "Luce.csc", cscNudo("Luce"))
      let prima = readFile(d / "A.csc")
      var s = nuovaSessione()
      wrapper(s, "case \"$1\" in save) sleep 10" & dorme & ";; esac")
      s.avviaEditor(@["--lang", "it", "--dir", d], root, @[("BCDD_EDITOR_PROVA_LIMITE", "1000"), ("BCDD_EDITOR_PROVA_ATTESA", "I"),
        ("BCDD_EDITOR_PROVA_CLIC", "`{\"azione\":\"pubblico\",\"entita\":\"A\",\"csc\":\"Luce\",\"lato\":\"OFFERS\"}|?esito|?FINE")])
      discard attendi(s.trace, "sonda Q:FINE", 40)
      sleep(300)
      let q = sondeDi(s)
      rec("AC-637", "`pubblico` con `save` lento e «Interrompi»: il messaggio «Ho interrotto «bcdd save A.csc», che non rispondeva: l'azione non è completata.»",
        q.len >= 1 and "Ho interrotto «bcdd save A.csc», che non rispondeva: l'azione non è completata." in q[0], cut($q, 400))
      rec("AC-637", "`A.csc` è uguale byte per byte a prima (mai a metà), le cartelle sono state rilette (due disegni), nessun processo vivo",
        readFile(d / "A.csc") == prima and nDisegni(s) >= 2 and nProcessi(s) == 0, $nDisegni(s) & " " & $nProcessi(s))
      s.finisci()
    block:
      # AC-638: Nuovo connettore fra due parti, il secondo `save` lento: la prima entità rimessa, X.csc resta
      let d = newWd0()
      scrivi(d / "E.csc", "ENTITY E VERSION 0.1\n  PURPOSE \"e\"\n  COMPOSED OF\n    pa : A\n    pb : B\nEND\n")
      scrivi(d / "A.csc", entNudo("A"))
      scrivi(d / "B.csc", entNudo("B"))
      let prima = fotografia(d)
      var s = nuovaSessione()
      wrapper(s, "if [ \"$1\" = save ] && [ \"$2\" = B.csc ]; then sleep 10" & dorme & "; fi")
      s.avviaEditor(@["--lang", "it", "--dir", d], root, @[("BCDD_EDITOR_PROVA_LIMITE", "1000"), ("BCDD_EDITOR_PROVA_ATTESA", "I"),
        ("BCDD_EDITOR_PROVA_CLIC", "`{\"azione\":\"connettore\",\"entita\":\"E\",\"csc\":\"X\",\"offre\":\"pa\",\"usa\":\"pb\",\"riga_offre\":\"4\",\"riga_usa\":\"5\"}|?esito|?FINE")])
      discard attendi(s.trace, "sonda Q:FINE", 40)
      sleep(300)
      let q = sondeDi(s)
      rec("AC-638", "`A.csc` uguale byte per byte a prima; `B.csc` mai toccato; il messaggio ha l'interruzione, «Ho rimesso com'erano i file già scritti» e che X.csc resta",
        readFile(d / "A.csc") == prima["A.csc"][0] and readFile(d / "B.csc") == prima["B.csc"][0] and q.len >= 1 and "Ho interrotto «bcdd save B.csc»" in q[0] and "Ho rimesso com'erano i file già scritti" in q[0] and "il file X.csc resta" in q[0], cut($q, 500))
      rec("AC-638", "`X.csc`, creata dall'azione, resta (un `.csc` non si cancella)", fileExists(d / "X.csc"), "")
      s.finisci()
    block:
      # AC-639: `refine` oltre il limite di prova: nessuna finestra
      let d = newWd0()
      scrivi(d / "A.csc", entNudo("A"))
      var s = nuovaSessione()
      wrapper(s, "case \"$1\" in refine) sleep 3" & dorme & ";; esac")
      s.avviaEditor(@["--lang", "it", "--dir", d], root, @[("BCDD_EDITOR_PROVA_LIMITE", "1000"), ("BCDD_EDITOR_PROVA_ATTESA", "I"),
        ("BCDD_EDITOR_PROVA_CLIC", "`{\"azione\":\"completa_chiudi\",\"tipo\":\"entita\",\"nome\":\"A\"}|?FINE")])
      discard attendi(s.trace, "sonda Q:FINE", 40)
      sleep(300)
      raccogli(s)
      rec("AC-639", "`refine` lento (3 s, limite di prova 1 s): nessuna finestra del tempo massimo, il comando è partito e finito", "attesa finestra" notin leggiSe(s.trace) and "refine" in azioniLanci(s), cut(leggiSe(s.trace), 400) & $azioniLanci(s))
      s.finisci()
    block:
      # AC-640: durante la finestra un messaggio della pagina non si esegue, e non parte un secondo `bcdd`
      let d = cartellaTre()
      var s = nuovaSessione()
      wrapper(s, "if [ \"$1\" = check ]; then n=$(cat '" & s.dir / "cnt" & "' 2>/dev/null || echo 0); n=$((n+1)); echo $n > '" & s.dir / "cnt" & "'; [ $n -eq 2 ] && sleep 1.5" & dorme & "; fi")
      s.avviaEditor(@["--lang", "it", "--dir", d], root, @[("BCDD_EDITOR_PROVA_LIMITE", "1000"), ("BCDD_EDITOR_PROVA_ATTESA", "R"), ("BCDD_EDITOR_PROVA_MSG_ATTESA", "{\"azione\":\"ricarica\"}"), ("BCDD_EDITOR_PROVA_CLIC", "?FINE")])
      discard attendi(s.trace, "sonda Q:FINE", 40)
      sleep(300)
      let tr = leggiSe(s.trace)
      rec("AC-640", "il messaggio `ricarica` consegnato con la finestra aperta è nella traccia come ignorato; nessun secondo `bcdd check` lanciato nell'attesa (tre in tutto)",
        "attesa messaggio consegnato" in tr and "messaggio_ignorato_attesa ricarica" in tr and righe(s.lanci).countIt(it.startsWith("check")) == 3, cut(tr, 500) & $righe(s.lanci))
      s.finisci()
    block:
      # AC-641: un `bcdd` che ignora SIGINT: SIGKILL dopo 5 s, l'editor non resta fermo oltre circa 8 s
      let d = cartellaTre()
      var s = nuovaSessione()
      wrapper(s, "case \"$1\" in check) trap '' INT; sleep 20" & dorme & ";; esac")
      s.avviaEditor(@["--lang", "it", "--dir", d], root, @[("BCDD_EDITOR_PROVA_LIMITE", "1000"), ("BCDD_EDITOR_PROVA_ATTESA", "I")])
      discard attendi(s.trace, "attesa risposta", 15)
      let t0 = epochTime()
      let codice = s.p.waitForExit(20000)
      let dopo = epochTime() - t0
      let tr = leggiSe(s.trace)
      rec("AC-641", "`trap '' INT`: dopo l'interruzione il processo è terminato (SIGKILL) entro circa 5 s e l'editor è fermo non oltre circa 8 s; nessun processo vivo",
        codice == 2 and "interruzione: SIGKILL" in tr and "abbandonato" notin tr and dopo >= 4.0 and dopo < 8.5 and nProcessi(s) == 0, $codice & " " & $dopo & " " & cut(tr, 300))
      s.finisci()
    nonEsercitato("AC-642", "i bottoni «Riprova» e «Interrompi» di TaskDialogIndirect su Windows con una cartella di rete staccata", "serve Windows: qui la compilazione per Windows (nim check --os:windows)")
    rec("AC-642", "il livello Windows ha la finestra con bottoni propri (TaskDialogIndirect) e l'attesa con limite e interruzione",
      "TaskDialogIndirect" in readFile(root / "editor" / "edprocwin.nim") and "aspettaFino" in readFile(root / "editor" / "edwebview2.nim") and "TerminateProcess" in readFile(root / "editor" / "edwebview2.nim").replace("termina()", "TerminateProcess") and
      "interrompi(l.pid" in readFile(root / "editor" / "edwebview2.nim"), "")

    # ---- AC-643..AC-645: i file che bcdd non controlla non fermano l'avvio (FS)
    block:
      let d = newWd0()
      scrivi(d / "F01.csc", entNudo("F01"))
      scrivi(d / "F02.csc", entNudo("F02"))
      scrivi(d / "Guasto.csc", "\xff\xfe\x00 non utf8\n")
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", "it", "--dir", d], root, @[("BCDD_EDITOR_PROVA_CLIC", "?saltati-box|?saltati-elenco|?albero|@saltati-chiudi|@b-cartelle|*.car-file|?FINE")])
      let ok = attendi(s.trace, "sonda Q:FINE", 40)
      sleep(300)
      let q = sondeDi(s)
      rec("AC-643", "tre file, uno non UTF-8: l'editor si apre (non esce con 2), la finestra «File non controllati» elenca `Guasto.csc — ` e la prima riga dell'errore",
        ok and s.p.running and q.len >= 4 and "visibile" in q[0] and "Guasto.csc — " in q[1] and q[1].find("Guasto.csc — ") + 14 < q[1].len, cut($q, 500) & " " & cut(leggiSe(s.dir / "errori"), 200))
      rec("AC-643", "il modello ha due file (F01 e F02, non Guasto); nel riquadro «Cartelle» il file ha «non controllato» e l'errore nel `title`",
        q.len >= 4 and "F01" in q[2] and "F02" in q[2] and "Guasto" notin q[2] and "Guasto.csc — non controllato => " in q[3], cut($q, 500))
      s.finisci()
    block:
      # AC-644: `bcdd` che risponde 0 con un JSON di forma diversa: il comportamento di prima (avvio fermato, nessun file saltato)
      let d = cartellaTre()
      var s = nuovaSessione()
      wrapper(s, "case \"$1\" in check) echo '{\"x\":1}'; exit 0;; esac")
      s.avviaEditor(@["--lang", "it", "--dir", d], root, @[])
      let codice = s.p.waitForExit(20000)
      rec("AC-644", "uscita 0 con un JSON di forma sbagliata: l'avvio si ferma con il messaggio (codice 2), nessuna pagina, non è un file saltato",
        codice == 2 and "pagina 1" notin leggiSe(s.trace) and leggiSe(s.dir / "errori").len > 0 and "saltat" notin leggiSe(s.dir / "errori"), $codice & " " & cut(leggiSe(s.dir / "errori"), 200))
      s.finisci()
    block:
      # AC-645: Ricarica senza cambiare niente: nessuna finestra; il file corretto rientra; un secondo file guastato: la finestra col solo file nuovo
      let d = newWd0()
      scrivi(d / "F01.csc", entNudo("F01"))
      scrivi(d / "F02.csc", entNudo("F02"))
      scrivi(d / "Guasto.csc", "\xff\xfe\x00 non utf8\n")
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", "it", "--dir", d], root, @[("BCDD_EDITOR_PROVA_CLIC", "?saltati-box|@saltati-chiudi|@b-ricarica|?saltati-box|~|?saltati-box|?albero|~|?saltati-box|?saltati-elenco|@saltati-chiudi|@b-ricarica|?saltati-box|?FINE")])
      var w = ""
      let p1 = attendi(s.trace, "attesa_fuoco", 40)
      if p1:
        w = trovaFinestra(display, "BCDD editor")
        writeFile(d / "Guasto.csc", entNudo("Guasto"))
        focusAltrove(display, w)
      proc pause(n: int): bool =
        let fine = epochTime() + 40
        while epochTime() < fine:
          if righe(s.trace).countIt("attesa_fuoco" in it) >= n: return true
          sleep(100)
      let p2 = p1 and pause(2)
      if p2:
        writeFile(d / "F02.csc", "\xff\xfe\x00 guasto dopo\n")
        focusAltrove(display, w)
      discard attendi(s.trace, "sonda Q:FINE", 40)
      sleep(300)
      let q = sondeDi(s)
      rec("AC-645", "Ricarica senza cambiare niente: nessuna finestra (`Guasto.csc` resta saltato)", p1 and q.len >= 2 and "visibile" in q[0] and "visibile" notin q[1], cut($q, 400))
      rec("AC-645", "il file corretto (`Guasto.csc`) rientra nel modello senza finestre", q.len >= 4 and "visibile" notin q[2] and "Guasto" in q[3], cut($q, 400))
      rec("AC-645", "un secondo file guastato (`F02.csc`): la finestra ricompare con il file nuovo (non con `Guasto.csc`, tornato buono)",
        q.len >= 6 and "visibile" in q[4] and "F02.csc — " in q[5] and "Guasto" notin q[5], cut($q, 500))
      rec("AC-645", "poi Ricarica senza cambiare niente: nessuna finestra nuova", q.len >= 7 and "visibile" notin q[6], cut($q, 500))
      s.finisci()

    # ---- AC-646, AC-647, AC-651: le azioni a più scritture rimettono i file già scritti (RS)
    proc rifiutaSave(s: Sess, file: string) =
      wrapper(s, "if [ \"$1\" = save ] && [ \"$2\" = " & file & " ]; then echo 'rifiutato dal bcdd di prova' >&2; exit 1; fi")
    block:
      let d = newWd0()
      scrivi(d / "E1.csc", entNudo("E1", "  OFFERS Altro\n"))
      scrivi(d / "E2.csc", entNudo("E2"))
      scrivi(d / "X.csc", cscNudo("X"))
      scrivi(d / "Altro.csc", cscNudo("Altro"))
      let prima = fotografia(d)
      var s = nuovaSessione()
      rifiutaSave(s, "E2.csc")
      s.avviaEditor(@["--lang", "it", "--dir", d], root, @[("BCDD_EDITOR_PROVA_CLIC", "`{\"azione\":\"collega\",\"entita\":\"E1\",\"altra\":\"E2\",\"csc\":\"X\",\"offre\":\"E1\"}|?esito|?FINE")])
      discard attendi(s.trace, "sonda Q:FINE", 40)
      sleep(300)
      let q = sondeDi(s)
      rec("AC-646", "Collega con due righe: la seconda `save` è rifiutata; `E1.csc` è uguale byte per byte a prima e il messaggio finisce con «Ho rimesso com'erano i file già scritti.»",
        readFile(d / "E1.csc") == prima["E1.csc"][0] and q.len >= 1 and "rifiutato dal bcdd di prova" in q[0] and "Ho rimesso com'erano i file già scritti." in q[0], cut($q, 500))
      s.finisci()
    block:
      let d = newWd0()
      scrivi(d / "E.csc", "ENTITY E VERSION 0.1\n  PURPOSE \"e\"\n  COMPOSED OF\n    pa : A\n    pb : B\nEND\n")
      scrivi(d / "A.csc", entNudo("A", "  OFFERS X\n"))
      scrivi(d / "B.csc", entNudo("B", "  USES X\n"))
      scrivi(d / "X.csc", cscNudo("X"))
      let prima = fotografia(d)
      var s = nuovaSessione()
      rifiutaSave(s, "B.csc")
      s.avviaEditor(@["--lang", "it", "--dir", d], root, @[("BCDD_EDITOR_PROVA_CLIC", "`{\"azione\":\"scollega_accoppiamento\",\"entita\":\"E\",\"csc\":\"X\",\"offre\":\"pa\",\"usa\":\"pb\",\"riga_offre\":\"4\",\"riga_usa\":\"5\"}|?esito|?FINE")])
      discard attendi(s.trace, "sonda Q:FINE", 40)
      sleep(300)
      let q = sondeDi(s)
      rec("AC-646", "Scollega fra due parti con la seconda scrittura rifiutata: `A.csc` uguale byte per byte a prima e il messaggio finisce con «Ho rimesso com'erano i file già scritti.»",
        readFile(d / "A.csc") == prima["A.csc"][0] and q.len >= 1 and "rifiutato dal bcdd di prova" in q[0] and "Ho rimesso com'erano i file già scritti." in q[0], cut($q, 500))
      s.finisci()
    block:
      # AC-647: Torna indietro dopo una rimessa riguarda l'azione riuscita di prima
      let d = newWd0()
      scrivi(d / "E1.csc", entNudo("E1", "  OFFERS Altro\n"))
      scrivi(d / "E2.csc", entNudo("E2"))
      scrivi(d / "E3.csc", entNudo("E3"))
      scrivi(d / "X.csc", cscNudo("X"))
      scrivi(d / "Altro.csc", cscNudo("Altro"))
      let prima = fotografia(d)
      var s = nuovaSessione()
      rifiutaSave(s, "E2.csc")
      s.avviaEditor(@["--lang", "it", "--dir", d], root, @[("BCDD_EDITOR_PROVA_CLIC", "`{\"azione\":\"scheda_scopo\",\"tipo\":\"entita\",\"nome\":\"E3\",\"frase\":\"un altro scopo\"}|" &
        "`{\"azione\":\"collega\",\"entita\":\"E1\",\"altra\":\"E2\",\"csc\":\"X\",\"offre\":\"E1\"}|!b-annulla|@b-annulla|@f-ok|?FINE")])
      discard attendi(s.trace, "sonda Q:FINE", 40)
      sleep(300)
      let q = sondeDi(s)
      rec("AC-647", "dopo l'azione riuscita (scopo di E3) e Collega rimesso, «Torna indietro» è acceso e riporta E3 com'era; E1 e E2 intatti",
        q.len >= 1 and "acceso" in q[0] and readFile(d / "E3.csc") == prima["E3.csc"][0] and readFile(d / "E1.csc") == prima["E1.csc"][0] and readFile(d / "E2.csc") == prima["E2.csc"][0], cut($q, 400) & " " & readFile(d / "E3.csc"))
      s.finisci()
    block:
      # AC-651: Nuovo connettore fra due parti: il gancio cambia la seconda entità: la seconda non si scrive, la prima è rimessa
      let d = newWd0()
      scrivi(d / "E.csc", "ENTITY E VERSION 0.1\n  PURPOSE \"e\"\n  COMPOSED OF\n    pa : A\n    pb : B\nEND\n")
      scrivi(d / "A.csc", entNudo("A"))
      scrivi(d / "B.csc", entNudo("B"))
      scrivi(d / "X.csc", cscNudo("X"))
      let prima = fotografia(d)
      let cambiato = prima["B.csc"][0] & "-- cambiato fuori\n"
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", "it", "--dir", d], root, @[("BCDD_EDITOR_PROVA_PRIMA", (d / "B.csc") & "|" & cambiato.replace("\n", "\\n")),
        ("BCDD_EDITOR_PROVA_CLIC", "`{\"azione\":\"connettore\",\"entita\":\"E\",\"csc\":\"X\",\"offre\":\"pa\",\"usa\":\"pb\",\"riga_offre\":\"4\",\"riga_usa\":\"5\"}|?esito|?FINE")])
      discard attendi(s.trace, "sonda Q:FINE", 40)
      sleep(300)
      let q = sondeDi(s)
      raccogli(s)
      rec("AC-651", "la seconda entità non si scrive (`B.csc` com'è dopo il cambiamento fuori), la prima è rimessa (`A.csc` byte per byte a prima), il messaggio ha le due frasi",
        readFile(d / "B.csc") == cambiato and readFile(d / "A.csc") == prima["A.csc"][0] and q.len >= 1 and "B.csc è cambiato dopo che l'hai letto" in q[0] and "Ho rimesso com'erano i file già scritti." in q[0], cut($q, 500))
      s.finisci()

    # ---- AC-648: il tema si ricorda (TE)
    block:
      let d = newWd0()
      scrivi(d / "F01.csc", entNudo("F01"))
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", "it", "--dir", d], root, @[("BCDD_EDITOR_PROVA_CLIC", "@b-tema|`{\"azione\":\"tema\",\"tema\":\"xyz\"}|?FINE")])
      discard attendi(s.trace, "sonda Q:FINE", 40)
      sleep(500)
      let fTema = s.dir / "xdg_config" / "bcdd-editor" / "tema"
      rec("AC-648", "clic sull'interruttore (giorno): il file `tema` è `giorno` + LF; il valore `xyz` è rifiutato come un messaggio malformato (il file non cambia)", fileExists(fTema) and readFile(fTema) == "giorno\n", leggiSe(fTema))
      s.finisci()
      # un nuovo avvio con quella configurazione: il primo fotogramma della schermata di avvio ha il fondo del giorno (#F1F2EE), mai quello della notte
      let d2 = newWd0()
      for i in 1 .. 40: scrivi(d2 / ("F" & align($i, 2, '0') & ".csc"), entNudo("F" & align($i, 2, '0')))
      var s2 = nuovaSessione()
      createDir(s2.dir / "xdg_config" / "bcdd-editor")
      if fileExists(fTema): copyFile(fTema, s2.dir / "xdg_config" / "bcdd-editor" / "tema")
      else: writeFile(s2.dir / "xdg_config" / "bcdd-editor" / "tema", "giorno\n")         # (un editor che non ricorda il tema: la sonda guarda comunque cosa ne fa)
      let cattureDir = tmpBase / ("tema" & $contaSess)
      createDir(cattureDir)
      s2.avviaEditor(@["--lang", "it", "--dir", d2], root, @[("BCDD_EDITOR_PROVA_RALLENTA", "250"), ("BCDD_EDITOR_PROVA_CLIC", "?FINE")])
      var frame: seq[string]
      for i in 1 .. 14:
        let f = cattureDir / ("f" & $i & ".xwd")
        discard execCmdEx("xwd -display " & display & " -root -silent -out " & quoteShell(f))
        frame.add f
        sleep(150)
      proc mediaCentro(f: string): seq[int] =
        # il colore medio di un riquadro al centro dello schermo (la finestra è 1200x800 in 1280x900)
        let (o, _) = execCmdEx("convert " & quoteShell(f) & " -crop 300x120+80+60 +repage -scale 1x1! -depth 8 -format '%[fx:int(255*r)],%[fx:int(255*g)],%[fx:int(255*b)]' info:")
        for x in o.strip(chars = {'\'', ' ', '\n'}).split(','):
          try: result.add parseInt(x) except ValueError: discard
      var giorno, notte = 0
      var visti: seq[seq[int]]
      for f in frame:
        let m = mediaCentro(f)
        visti.add m
        if m.len == 3:
          if m[0] > 225 and m[1] > 225 and m[2] > 220: inc giorno
          elif m[2] > 10 and m[0] < 40 and m[1] < 45: inc notte
      s2.finisci()
      rec("AC-648", "al nuovo avvio con `tema` = `giorno`, tra le catture della schermata di avvio quelle col fondo `#F1F2EE` ci sono e nessuna ha il fondo della notte (`#0D1117`)",
        giorno >= 1 and notte == 0, $visti)
    block:
      let cfg = tmpBase / "cfgtema"
      createDir(cfg / "bcdd-editor")
      putEnv("XDG_CONFIG_HOME", cfg)
      rec("AC-648", "senza file `tema` il tema è `notte`; `giorno` si ricorda; `xyz` o un file illeggibile valgono `notte`; `ricordaTema` rifiuta ogni altro valore",
        leggiTema() == "notte" and ricordaTema("giorno") and leggiTema() == "giorno" and not ricordaTema("xyz") and (writeFile(cfg / "bcdd-editor" / "tema", "xyz\n"); leggiTema() == "notte"), "")
      delEnv("XDG_CONFIG_HOME")
    rec("AC-648", "il fondo della vista prima del disegno segue il tema: `#F1F2EE` (giorno) o `#0D1117` (notte) su Linux e su Windows",
      "241.0 / 255, green: 242.0 / 255, blue: 238.0 / 255" in readFile(root / "editor" / "edgtkfin.nim") and "bcdd_wv2_sfondo" in readFile(root / "editor" / "edwebview2.nim") and "0xF1" in readFile(root / "editor" / "windows" / "edwv2.cc"), "")
    block:
      let pj = readFile(root / "editor" / "pagina" / "pagina.js")
      rec("AC-649", "`pagina.js` non usa `localStorage` per il tema (né altrove): il tema lo ricorda il programma", "localStorage" notin pj and "sessionStorage" notin pj and "bcdd-tema" notin pj, "")

    # ---- AC-650: il file cambiato fuori non si scrive (CF). Sonda: con la 0.9 la riga si aggiunge al file cambiato
    block:
      let d = newWd0()
      scrivi(d / "A.csc", entNudo("A"))
      let cambiato = readFile(d / "A.csc") & "-- cambiato fuori\n"
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", "it", "--dir", d], root, @[("BCDD_EDITOR_PROVA_PRIMA", (d / "A.csc") & "|" & cambiato.replace("\n", "\\n")),
        ("BCDD_EDITOR_PROVA_CLIC", "`{\"azione\":\"scheda_aggiungi\",\"tipo\":\"entita\",\"nome\":\"A\",\"genere\":\"promessa\",\"riga\":\"\",\"vecchio\":\"\",\"frase\":\"Il pulsante risponde subito\",\"come\":\"INSPECTION\",\"chi\":\"l'operatore\",\"nomeD\":\"\",\"verso\":\"\",\"tipoD\":\"\",\"valore\":\"\",\"unita\":\"\"}|?esito|?FINE")])
      discard attendi(s.trace, "sonda Q:FINE", 40)
      sleep(300)
      let q = sondeDi(s)
      raccogli(s)
      rec("AC-650", "`scheda_aggiungi` su un file cambiato dopo che la pagina l'ha mostrato: risposta «A.csc è cambiato dopo che l'hai letto…», nessuna `save`, il file uguale al contenuto del gancio, la pagina ridisegnata",
        q.len >= 1 and "A.csc è cambiato dopo che l'hai letto: guarda com'è adesso e riprova" in q[0] and "save" notin azioniLanci(s) and readFile(d / "A.csc") == cambiato and nDisegni(s) >= 2, cut($q, 400) & $azioniLanci(s))
      s.finisci()

  # ---- AC-652: la regressione è la suite stessa; qui le sole tracce statiche di W-35 che non hanno un criterio proprio
  block:
    let ed = readFile(root / "editor" / "edfinestra.nim")
    rec("AC-652", "il limite si applica a ogni lancio di `bcdd` tranne `refine` (TM1) e il livello di piattaforma lo riceve dal programma", "args[0] != \"refine\"" in ed and "lanciaSincrono(v, input, descr" in ed, "")
    rec("AC-652", "nessun timer nella pagina per il limite (e-8): la scadenza sta nel programma (`g_timeout_source_new` in un contesto privato)", "setTimeout" notin readFile(root / "editor" / "pagina" / "pagina.js") and "g_timeout_source_new" in readFile(root / "editor" / "edgtkfin.nim"), "")
    let (o, c) = execCmdEx("nim check --os:windows --hints:off --verbosity:0 --nimcache:" & quoteShell(tmpBase / "ncw35") & " " & quoteShell(root / "editor" / "bcddeditor.nim"))
    rec("AC-652", "il livello Windows compila con il limite, la finestra di dialogo e il tema (nim check --os:windows)", c == 0, cut(o, 400))
    nonEsercitato("AC-652", "il limite, la finestra di dialogo, il fondo e il tema su Windows (WebView2, TaskDialogIndirect)", "serve Windows: qui la compilazione per Windows, e la prova su Linux che condivide pagina e logica")


# ==== parte A (§8.2, AC-669..AC-680): le note di riscontro col codice nella Scheda, sotto Xvfb ====
# Il controllo è il modulo comune `src/bcddnote.nim` (le sue prove sono AC-653..AC-668 in tbcdd); qui si prova ciò che l'editor ne fa: etichetta, bordo, anteprima, riquadro, contatore,
# firma delle cartelle, sola lettura, testo e mai HTML. Ogni prova lavora su una copia nuova (`csc/` e `src/`), mai su un caso vivo.
block w37:
  const
    luceCsc37 = """-- Prova d'uso di bcdd refine su un caso vero (D-132): la luce delle scale, scritta volutamente vaga.

CSC LuceScale VERSION 0.1
  STATUS HYPOTHESIS
  PURPOSE "Accende la luce delle scale quando qualcuno preme un pulsante, e la spegne da sola"

  EVENT IN  pressione
  STATE     accesa : Boolean INITIAL false

  GUARANTEE g1: VERBAL "Una pressione accende la luce"
                VERIFY BY JUDGEMENT "l'operatore, premendo il pulsante"
  GUARANTEE g2: VERBAL "La luce si spegne da sola dopo un po'"
                VERIFY BY JUDGEMENT "l'operatore, con un orologio"
  GUARANTEE g3: VERBAL "Chi è ancora sulle scale non resta al buio"
                VERIFY BY JUDGEMENT "l'operatore"
  ASSUME    a1: VERBAL "Il pulsante funziona"
                VERIFY BY JUDGEMENT "l'elettricista"
END
"""
    g3Testo37 = "GUARANTEE g3: VERBAL \"Chi è ancora sulle scale non resta al buio\"\nVERIFY BY JUDGEMENT \"l'operatore\""
    codice17 = "if {$accesa} { return }"
    apri37 = "#alb:@csc|#alb:@csc/LuceScale|"
  proc luceTcl37(riga17 = codice17): string =
    var ls: seq[string]
    for i in 1 .. 60: ls.add (if i == 17: "    " & riga17 else: "# riga " & $i)
    ls.join("\n") & "\n"
  proc nota37(id = "g3", esito = "smentita", riga = 17, testo = codice17, motivo = "una pressione a luce accesa non fa ripartire il tempo", tcsc = g3Testo37, fonte = "revisore-csc"): JsonNode =
    result = %*{"blocco": "LuceScale", "id": id, "esito": esito, "prove": [{"file": "luce.tcl", "riga": riga, "testo": testo}], "motivo": motivo,
      "proposta": "far ripartire il tempo a ogni pressione", "fonte": fonte, "data": "2026-11-30"}
    if tcsc.len > 0: result["testo_csc"] = %tcsc
  proc caso37(conNote = true, note: seq[JsonNode] = @[], csc = luceCsc37): string =
    ## la cartella di una prova: `csc/LuceScale.csc`, `src/luce.tcl` e, se si vuole, `csc/LuceScale.csc.notes.json`
    let w = newWd0()
    createDir(w / "csc")
    createDir(w / "src")
    writeFile(w / "csc" / "LuceScale.csc", csc)
    writeFile(w / "src" / "luce.tcl", luceTcl37())
    if conNote:
      let nn = if note.len == 0: @[nota37()] else: note
      writeFile(w / "csc" / "LuceScale.csc.notes.json", $(%*{"forma": "bcdd-note", "versione": 1, "sorgenti": "../src", "note": nn}))
    w
  proc sess37(w, clic: string, lingua = "it", extra: seq[(string, string)] = @[], tema = "", attesa = "sonda Q:FINE"): Sess =
    result = nuovaSessione()
    if tema.len > 0:
      createDir(result.dir / "xdg_config" / "bcdd-editor")
      writeFile(result.dir / "xdg_config" / "bcdd-editor" / "tema", tema & "\n")
    result.avviaEditor(@["--lang", lingua, "--dir", w / "csc"], root, @[("BCDD_EDITOR_PROVA_CLIC", clic)] & extra)
    discard attendi(result.trace, attesa, 40)
    sleep(400)
    raccogli(result)
  proc campo37(q, nome: string): string =
    ## il valore di `nome=...` in una sonda (fino al primo spazio)
    let i = q.find(nome & "=")
    if i < 0: return ""
    let t = q[i + nome.len + 1 .. ^1]
    let j = t.find(' ')
    if j < 0: t else: t[0 ..< j]
  proc rettangolo37(q, nome: string): seq[int] = campo37(q, nome).split(',').mapIt(parseInt(it))
  proc pixel37(xwdFile: string, x, y: int): string =
    let (o, _) = execCmdEx("convert " & quoteShell(xwdFile) & " -crop 1x1+" & $x & "+" & $y & " +repage -format '%[hex:u.p{0,0}]' info:")
    "#" & o.strip.toUpperAscii[0 ..< 6]
  proc rgb37(h: string): (int, int, int) = (parseHexInt(h[1 .. 2]), parseHexInt(h[3 .. 4]), parseHexInt(h[5 .. 6]))
  proc dist37(a, b: string): float =
    let (x, y) = (rgb37(a), rgb37(b))
    sqrt(float((x[0] - y[0]) * (x[0] - y[0]) + (x[1] - y[1]) * (x[1] - y[1]) + (x[2] - y[2]) * (x[2] - y[2])))

  if not xvfbOk:
    for ac in ["AC-669", "AC-670", "AC-671", "AC-672", "AC-673", "AC-674", "AC-675", "AC-676", "AC-677", "AC-678", "AC-679"]: senzaXvfb(ac, "sessione con Xvfb")
  else:
    # ---- AC-669: il caso di base: etichetta, bordo destro, lo sfondo resta quello di «da approvare», il contatore (singolare), «Cartelle»
    block:
      let w = caso37()
      let w0 = caso37(false)
      var s = sess37(w, apri37 & "*.nota-et|?scheda-note|Nr:14|Nr:8|Ns:0|@b-cartelle|?cartelle-elenco|?FINE")
      var s0 = sess37(w0, apri37 & "*.nota-et|?scheda-note|Nr:14|Nr:8|?FINE")
      let q = sondeDi(s)
      let q0 = sondeDi(s0)
      rec("AC-669", "la sessione risponde a tutte le sonde (con e senza file di note)", q.len >= 7 and q0.len >= 4, $q.len & "/" & $q0.len & " " & cut(leggiSe(s.dir / "errori")) & cut(leggiSe(s.trace), 400))
      if q.len >= 7 and q0.len >= 4:
        rec("AC-669", "sulla riga di `g3` una sola etichetta «smentita dal codice»", "*.nota-et 1 | smentita dal codice" in q[0], q[0])
        rec("AC-669", "il contatore è «note: 1 smentita» (singolare)", "visibile note: 1 smentita" in q[1] and not ("smentite" in q[1]), q[1])
        rec("AC-669", "la riga di `g3` ha il bordo destro pieno di 3 px; la riga 8 (senza nota) no", campo37(q[2], "bordo_destro") == "3px" and campo37(q[3], "bordo_destro") == "0px", q[2] & " / " & q[3])
        rec("AC-669", "lo sfondo della riga è quello di «da approvare» ed è lo stesso di prima di aggiungere il file di note; il bordo sinistro non cambia",
          "classe=ipo" in q[2] and q[2].split("sfondo=")[1].split(" bordo_destro")[0] == q0[2].split("sfondo=")[1].split(" bordo_destro")[0] and campo37(q[2], "bordo_sinistro") == campo37(q0[2], "bordo_sinistro"), q[2] & " / " & q0[2])
        rec("AC-669", "nel riquadro «Cartelle» accanto al file: «1 nota (1 smentita)»", "LuceScale.csc · 1 nota (1 smentita)" in q[5], q[5])
        rec("AC-669", "senza file di note: né etichetta né contatore", "*.nota-et 0" in q0[0] and "nascosto" in q0[1], q0[0] & " / " & q0[1])
      s0.finisci()
      s.finisci()
    # ---- AC-669 (ED10): i colori. Il viola non è rosso, giallo, verde né `--offer`; il contrasto sui quattro sfondi; misurati sulla cattura xwd, tema notte e tema giorno
    block:
      let css = readFile(root / "editor" / "pagina" / "pagina.css")
      proc variabili(tema: string): Table[string, string] =
        for l in css.splitLines():
          if l.startsWith("." & tema & "{"):
            for parte in l[l.find('{') + 1 ..< l.rfind('}')].split(';'):
              let kv = parte.split(':', 1)
              if kv.len == 2: result[kv[0].strip] = kv[1].strip
      proc lum(h: string): float =
        proc f(c: float): float = (if c <= 0.03928: c / 12.92 else: pow((c + 0.055) / 1.055, 2.4))
        let (r, g, b) = rgb37(h)
        0.2126 * f(r.float / 255) + 0.7152 * f(g.float / 255) + 0.0722 * f(b.float / 255)
      proc contrasto(a, b: string): float =
        let (x, y) = (lum(a), lum(b))
        (max(x, y) + 0.05) / (min(x, y) + 0.05)
      for tema in ["tema-notte", "tema-giorno"]:
        let v = variabili(tema)
        var peggio = 99.0
        for sfondo in ["--code", "--ipo", "--ok", "--badbg"]:
          peggio = min(peggio, min(contrasto(v["--nota-forte"], v[sfondo]), contrasto(v["--nota-debole"], v[sfondo])))
        var lontano = 999.0
        for rif in ["--bad", "--ipob", "--okb", "--offer", "--okt", "--badt"]: lontano = min(lontano, dist37(v["--nota-forte"], v[rif]))
        rec("AC-669", tema & ": il colore forte e il debole hanno almeno 4,5:1 sui quattro sfondi, il testo sull'etichetta piena almeno 4,5:1",
          peggio >= 4.5 and contrasto(v["--nota-su"], v["--nota-forte"]) >= 4.5, formatFloat(peggio, ffDecimal, 2) & " " & formatFloat(contrasto(v["--nota-su"], v["--nota-forte"]), ffDecimal, 2))
        rec("AC-669", tema & ": il colore forte dista almeno 100 (RGB) da rosso, giallo, verde e `--offer`", lontano >= 100, formatFloat(lontano, ffDecimal, 1))
      for (tema, nomeTema) in [("notte", "tema-notte"), ("giorno", "tema-giorno")]:
        let v = variabili(nomeTema)
        let w = caso37()
        var s = sess37(w, apri37 & "Ns:0|?FINE", tema = tema)
        let q = sondeDi(s)
        let xw = s.dir / "cattura.xwd"
        discard execCmdEx("xwd -root -silent -display " & display & " -out " & quoteShell(xw))
        s.finisci()
        if q.len < 1 or "lab=" notin q[0]:
          rec("AC-669", "misura xwd, " & tema & ": la sonda risponde", false, $q)
          continue
        let lab = rettangolo37(q[0], "lab")
        let riga = rettangolo37(q[0], "rigarc")
        let pe = pixel37(xw, lab[0] + 2, (lab[1] + lab[3]) div 2)         # l'etichetta piena: il suo colore
        let pb = pixel37(xw, riga[2] - 2, (riga[1] + riga[3]) div 2)        # il bordo destro della riga (3 px)
        var minimo = 999.0
        var chi = ""
        for (nome, c) in [("--bad", v["--bad"]), ("--ipob", v["--ipob"]), ("--okb", v["--okb"]), ("--offer", v["--offer"])]:
          for (cosa, px) in [("etichetta", pe), ("bordo", pb)]:
            let d = dist37(px, c)
            if d < minimo:
              minimo = d
              chi = cosa & " vs " & nome
        rec("AC-669", "misura xwd, " & tema & ": etichetta " & pe & " e bordo destro " & pb & " sono il colore forte (" & v["--nota-forte"] & "), mai rosso, giallo, verde né `--offer` (distanza minima " & formatFloat(minimo, ffDecimal, 0) & ", " & chi & ")",
          pe == v["--nota-forte"].toUpperAscii and pb == v["--nota-forte"].toUpperAscii and minimo >= 100, pe & " " & pb & " " & q[0])
    # ---- AC-670: l'anteprima sull'etichetta; «Apri il file» manda `apri_nota` col percorso assoluto di `src/luce.tcl`, la versione di prova non lancia niente
    block:
      let w = caso37()
      var s = sess37(w, apri37 & "Nh:0|Nc:0|>nota-apri-1-1|?FINE")
      let q = sondeDi(s)
      rec("AC-670", "la sessione risponde a tutte le sonde", q.len >= 3, $q.len & " " & cut(leggiSe(s.trace), 400))
      if q.len >= 3:
        rec("AC-670", "al passaggio del mouse: stato, fonte e data, motivo, proposta, `luce.tcl:17`, «testo trovato alla riga 17», righe 15-19 con la 17 evidenziata, dentro la finestra, senza il bottone",
          "visibile" in q[0] and "dentro=true" in q[0] and "fissa=false" in q[0] and "smentita dal codice" in q[0] and "revisore-csc · 2026-11-30" in q[0] and "una pressione a luce accesa non fa ripartire il tempo" in q[0] and
          "Proposta: far ripartire il tempo a ogni pressione" in q[0] and "luce.tcl:17" in q[0] and "testo trovato alla riga 17" in q[0] and "15  # riga 15" in q[0] and "19  # riga 19" in q[0] and
          "16  # riga 16" in q[0] and "18  # riga 18" in q[0] and "14  # riga 14" notin q[0] and "20  # riga 20" notin q[0] and "evid=17      if {$accesa} { return }" in q[0] and "pulsanti= |" in q[0], cut(q[0], 700))
        rec("AC-670", "al clic la finestrella resta fissa e ha il bottone «Apri il file»", "fissa=true" in q[1] and "pulsanti=nota-apri-1-1" in q[1] and "Apri il file" in q[1] and "Controllo fatto all'ultimo caricamento: dopo aver cambiato il codice, premi Ricarica" in q[1], cut(q[1], 600))
      rec("AC-670", "il clic su «Apri il file» scrive nella traccia il percorso assoluto di `src/luce.tcl` e non lancia niente",
        leggiSe(s.trace).contains("apri_nota " & (w / "src" / "luce.tcl")) and azioniLanci(s).count("save") == 0, cut(leggiSe(s.trace), 500))
      s.finisci()
    # ---- AC-670 (testi): cinque note sulla stessa riga: la finestrella ne mostra quattro e «… e un'altra nota» (singolare), non «e altre 1 note»
    block:
      let w = caso37(note = @[nota37(), nota37(), nota37(), nota37(), nota37()])
      var s = sess37(w, apri37 & "Nh:0|?FINE")
      let q = sondeDi(s)
      rec("AC-670", "con cinque note sulla riga: «… e un'altra nota: vedi l'elenco», mai «altre 1 note»",
        q.len >= 1 and "… e un'altra nota: vedi l'elenco" in q[0] and "altre 1" notin q[0], cut($q, 600))
      s.finisci()
    # ---- AC-671: il caso di AC-654 (`riga` 40): «prova non trovata», tratteggiata, nessun bordo destro, «(la nota dice: smentita dal codice)». Sonda: mai «smentita» su questa riga
    block:
      let w = caso37(note = @[nota37(riga = 40)])
      var s = sess37(w, apri37 & "*.nota-et|Ns:0|Nr:14|Nh:0|?scheda-note|?FINE")
      let q = sondeDi(s)
      rec("AC-671", "la sessione risponde a tutte le sonde", q.len >= 5, $q.len & " " & cut(leggiSe(s.trace), 400))
      if q.len >= 5:
        rec("AC-671", "l'etichetta è «prova non trovata», tratteggiata, e non è mai «smentita dal codice»", "*.nota-et 1 | prova non trovata" in q[0] and "smentita dal codice" notin q[0] and "bordo=1px/dashed/" in q[1], q[0] & " / " & q[1])
        rec("AC-671", "nessun bordo destro sulla riga; il contatore dice «1 da rivedere» e non «smentita»", campo37(q[2], "bordo_destro") == "0px" and "note: 1 da rivedere" in q[4] and "smentit" notin q[4], q[2] & " / " & q[4])
        rec("AC-671", "l'anteprima ha «(la nota dice: smentita dal codice)», il motivo e dove compare il testo (riga 17)",
          "prova non trovata (la nota dice: smentita dal codice)" in q[3] and "una pressione a luce accesa non fa ripartire il tempo" in q[3] and "testo non trovato fra le righe 30 e 50; compare alla riga 17" in q[3], cut(q[3], 600))
      s.finisci()
    # ---- AC-672: il caso di AC-658: la riga è cambiata dopo la nota
    block:
      let w = caso37(csc = luceCsc37.replace("Chi è ancora sulle scale non resta al buio", "Chi è sulle scale non resta mai al buio"))
      var s = sess37(w, apri37 & "*.nota-et|Nr:14|?scheda-note|?FINE")
      let q = sondeDi(s)
      rec("AC-672", "con `g3` cambiata dopo la nota: etichetta «nota superata: la riga è cambiata», nessun bordo destro",
        q.len >= 3 and "*.nota-et 1 | nota superata: la riga è cambiata" in q[0] and campo37(q[1], "bordo_destro") == "0px" and "1 da rivedere" in q[2], $q)
      s.finisci()
    # ---- AC-673: una nota orfana e una non valida: nessuna etichetta; «Note da rivedere nel file (2)» col motivo di ciascuna nella Scheda del primo blocco
    block:
      var nv = nota37()
      nv["esito"] = %"falsa"
      let w = caso37(note = @[nota37(id = "g9"), nv])
      var s = sess37(w, apri37 & "*.nota-et|?rq-note|?scheda-note|?FINE")
      let q = sondeDi(s)
      rec("AC-673", "nessuna etichetta; il riquadro ha «Note da rivedere nel file (2)» con il motivo dell'orfana (nota 1) e quello della non valida (nota 2); nessun «Note di riscontro»",
        q.len >= 3 and "*.nota-et 0" in q[0] and "Note da rivedere nel file (2)" in q[1] and "nota 1: g9 non trovato in LuceScale" in q[1] and "nota 2: " in q[1] and "Note di riscontro" notin q[1], $q)
      rec("AC-673", "il contatore conta le due da rivedere", q.len >= 3 and "note: 2 da rivedere" in q[2], $q)
      s.finisci()
    # ---- AC-674: il file di note con JSON non valido: nessuna etichetta, un solo avviso nel riquadro del primo blocco, l'editor si apre come senza note
    block:
      let w = caso37()
      writeFile(w / "csc" / "LuceScale.csc.notes.json", "{\"forma\": \"bcdd-note\", \"versione\": 1, \"note\": [")
      var s = sess37(w, apri37 & "*.nota-et|?rq-note|?scheda-nome|?FINE")
      let q = sondeDi(s)
      rec("AC-674", "nessuna etichetta; un solo avviso «file di note non usato» in «Note da rivedere nel file (1)»; la Scheda si apre",
        q.len >= 3 and "*.nota-et 0" in q[0] and "Note da rivedere nel file (1)" in q[1] and "file di note non usato" in q[1] and "visibile LuceScale" in q[2], $q)
      s.finisci()
    # ---- AC-675 (ED2): un processo esterno scrive il file di note a finestra aperta; al ritorno del fuoco le etichette compaiono senza Ricarica. Sonda: senza i file di note nella firma no
    for conFirma in [true, false]:
      let w = caso37(false)
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", "it", "--dir", w / "csc"], root, @[("BCDD_EDITOR_PROVA_CLIC", apri37 & "*.nota-et|~|*.nota-et|?FINE")] & (if conFirma: @[] else: @[("BCDD_EDITOR_PROVA_SENZA_FIRMA_NOTE", "1")]))
      let pronto = attendi(s.trace, "attesa_fuoco", 40)
      if pronto:
        let wn = trovaFinestra(display, "BCDD editor")
        writeFile(w / "csc" / "LuceScale.csc.notes.json", $(%*{"forma": "bcdd-note", "versione": 1, "sorgenti": "../src", "note": [nota37()]}))
        focusAltrove(display, wn)
        discard attendi(s.trace, "sonda Q:FINE", 40)
      sleep(400)
      raccogli(s)
      let q = sondeDi(s)
      if conFirma:
        rec("AC-675", "prima del file nessuna etichetta; dopo il ritorno del fuoco la finestra ridisegna e l'etichetta «smentita dal codice» compare senza Ricarica",
          pronto and q.len >= 2 and "*.nota-et 0" in q[0] and "*.nota-et 1 | smentita dal codice" in q[1] and nDisegni(s) >= 2, $q & " " & $nDisegni(s))
      else:
        rec("AC-675", "Sonda: con la firma di prima (senza i file di note) il file scritto fuori non si vede al ritorno del fuoco: nessuna etichetta e nessun ridisegno",
          pronto and q.len >= 2 and "*.nota-et 0" in q[1] and nDisegni(s) == 1, $q & " " & $nDisegni(s))
      s.finisci()
    # ---- AC-676 (ED3): il sorgente cambia a finestra aperta: dopo il ritorno ancora «smentita» (il sorgente non è nella firma); dopo Ricarica «prova non trovata»
    block:
      let w = caso37()
      var s = nuovaSessione()
      s.avviaEditor(@["--lang", "it", "--dir", w / "csc"], root, @[("BCDD_EDITOR_PROVA_CLIC", apri37 & "*.nota-et|~|*.nota-et|@b-ricarica|*.nota-et|?FINE")])
      let pronto = attendi(s.trace, "attesa_fuoco", 40)
      if pronto:
        let wn = trovaFinestra(display, "BCDD editor")
        writeFile(w / "src" / "luce.tcl", luceTcl37("return"))             # la riga 17 non c'è più
        focusAltrove(display, wn)
        discard attendi(s.trace, "sonda Q:FINE", 40)
      sleep(400)
      raccogli(s)
      let q = sondeDi(s)
      rec("AC-676", "dopo il ritorno del fuoco l'etichetta è ancora «smentita dal codice» (il sorgente non è nella firma); dopo Ricarica è «prova non trovata»",
        pronto and q.len >= 4 and "*.nota-et 1 | smentita dal codice" in q[0] and "*.nota-et 1 | smentita dal codice" in q[1] and "*.nota-et 1 | prova non trovata" in q[2], $q)
      s.finisci()
    # ---- AC-677 (ED21, ED6): con la nota smentita su `g3`, Approva e una modifica riescono come senza note; maturità e pallino uguali; i file di note non si toccano
    block:
      var risultati: array[2, seq[string]]
      var csc2: array[2, string]
      for k in 0 .. 1:
        let w = caso37(k == 0)
        writeFile(w / "csc" / "WORK_REGISTER.md", "| id | tipo | oggetto | stato | fonte autoritativa | prova di chiusura | aperto | ultimo riscontro |\n|---|---|---|---|---|---|---|---|\n| D-9 | decisione | decisione 9 | Chiuso | f | p | 2026 | 2026 |\n")
        let prima = if k == 0: readFile(w / "csc" / "LuceScale.csc.notes.json") else: ""
        let tprima = if k == 0: getLastModificationTime(w / "csc" / "LuceScale.csc.notes.json") else: Time()
        var s = sess37(w, apri37 & "`{\"azione\":\"scheda_aggiungi\",\"tipo\":\"csc\",\"nome\":\"LuceScale\",\"genere\":\"promessa\",\"riga\":\"\",\"vecchio\":\"\",\"frase\":\"Il pulsante risponde subito\",\"come\":\"INSPECTION\",\"chi\":\"l'operatore\",\"nomeD\":\"\",\"verso\":\"\",\"tipoD\":\"\",\"valore\":\"\",\"unita\":\"\"}|?esito|" &
          "@b-approva-intero|=a-num:D-9|@a-ok|?esito|?scheda-mat|^|?FINE")
        risultati[k] = sondeDi(s)
        csc2[k] = readFile(w / "csc" / "LuceScale.csc")
        if k == 0:
          rec("AC-677", "il file di note non è toccato: stesso contenuto e stessa data di modifica dopo Approva e la modifica (sola lettura, ED6)",
            readFile(w / "csc" / "LuceScale.csc.notes.json") == prima and getLastModificationTime(w / "csc" / "LuceScale.csc.notes.json") == tprima, "")
        rec("AC-677", "la modifica (`save`) e Approva (`ratify`) sono stati lanciati da `bcdd`" & (if k == 0: " (con le note)" else: " (senza le note)"), "ratify" in azioniLanci(s) and "save" in azioniLanci(s), $azioniLanci(s))
        s.finisci()
      let (qn, qs) = (risultati[0], risultati[1])
      rec("AC-677", "la sessione risponde a tutte le sonde", qn.len >= 5 and qs.len >= 5, $qn.len & "/" & $qs.len & " " & cut($qn, 500))
      if qn.len >= 5 and qs.len >= 5:
        rec("AC-677", "la modifica (promessa nuova) e Approva riescono in tutte e due le sessioni, con la nota smentita e senza", "Scritti i file: LuceScale.csc" in qn[0] and "Scritti i file: LuceScale.csc" in qn[1] and "Scritti i file: LuceScale.csc" in qs[0] and "Scritti i file: LuceScale.csc" in qs[1], $qn & " / " & $qs)
        rec("AC-677", "con la nota smentita: frasi di esito, maturità e albero (pallino) uguali a quelli dello stesso caso senza file di note, dopo la modifica e dopo Approva",
          qn[0] == qs[0] and qn[1] == qs[1] and qn[2] == qs[2] and qn[3] == qs[3], $qn & " <> " & $qs)
        rec("AC-677", "i due `.csc` scritti sono uguali, con la promessa nuova", csc2[0] == csc2[1] and "Il pulsante risponde subito" in csc2[0], "")
    # ---- AC-678 (ED15): motivo con `<img onerror>`, sorgente con `<script>`: testo, nessun elemento nuovo nella pagina
    block:
      let w = caso37(note = @[nota37(motivo = "una <img src=x onerror=alert(1)> pressione <b>qui</b>", testo = "if {$accesa} { <script>alert(1)</script> }")])
      writeFile(w / "src" / "luce.tcl", luceTcl37("if {$accesa} { <script>alert(1)</script> }"))
      var s = sess37(w, apri37 & "+img,script|Nc:0|+img,script|?rq-note|?FINE")
      let q = sondeDi(s)
      rec("AC-678", "il motivo e la riga del sorgente si vedono come testo; nessun `img`, `script`, `iframe`, `a` o `b` nella finestrella; il numero di `img` e `script` della pagina non cambia",
        q.len >= 4 and "<img src=x onerror=alert(1)>" in q[1] and "<script>alert(1)</script>" in q[1] and "[elementi=0]" in q[1] and q[0].split(" sovrapposte")[0] == q[2].split(" sovrapposte")[0] and "<img src=x onerror=alert(1)>" in q[3], cut($q, 700))
      s.finisci()
    # ---- AC-679: due note su `g3` (`confermata` e `smentita`): «smentita dal codice +1», il riquadro elenca prima la smentita; in inglese i testi della colonna English
    block:
      let w = caso37(note = @[nota37(esito = "confermata", motivo = "il codice conferma", fonte = "agente-b"), nota37()])
      for (lingua, atteso) in [("it", @["smentita dal codice +1", "Note di riscontro (2)", "note: 1 smentita"]), ("en", @["contradicted by the code +1", "Code review notes (2)", "notes: 1 contradicted"])]:
        var s = sess37(w, apri37 & "*.nota-et|?rq-note|?scheda-note|?FINE", lingua)
        let q = sondeDi(s)
        let ok = q.len >= 3
        rec("AC-679", "lingua " & lingua & ": etichetta «" & atteso[0] & "», riquadro «" & atteso[1] & "», contatore «" & atteso[2] & "»",
          ok and atteso[0] in q[0] and atteso[1] in q[1] and atteso[2] in q[2], $q)
        if ok and lingua == "it":
          let i1 = q[1].find("smentita dal codice")
          let i2 = q[1].find("confermata dal codice")
          rec("AC-679", "il riquadro elenca prima la smentita, poi la confermata", i1 >= 0 and i2 > i1, q[1])
        s.finisci()
    # ---- AC-669 (ED11): nell'albero nessun segno delle note (solo la Scheda, più «Cartelle»)
    block:
      let w = caso37()
      var s = sess37(w, apri37 & "^|?FINE")
      let q = sondeDi(s)
      rec("AC-669", "nell'albero non c'è nessun segno delle note", q.len >= 1 and "smentit" notin q[0] and "nota" notin q[0].toLowerAscii, $q)
      s.finisci()

  # ---- AC-677/AC-678/AC-679: il testo delle note entra nella pagina solo come testo, l'editor non scrive, i testi sono nei due cataloghi con le stesse chiavi
  block:
    let js = readFile(root / "editor" / "pagina" / "pagina.js")
    let i1 = js.find("var schedaNote = null;")   # non il marcatore: l'export pubblico lo toglie dai commenti
    let i2 = js.find("function creaRiga(")
    let parte = if i1 > 0 and i2 > i1: js[i1 ..< i2] else: ""
    rec("AC-678", "il codice delle note non usa `innerHTML`, `insertAdjacentHTML`, `document.write`, timer, rete né il menu del tasto destro",
      parte.len > 3000 and "innerHTML" notin parte and "insertAdjacentHTML" notin parte and "document.write" notin parte and "setTimeout" notin parte and "setInterval" notin parte and "fetch" notin parte and "contextmenu" notin parte, $parte.len)
    let ed = readFile(root / "editor" / "edfinestra.nim")
    let a = ed.find("proc noteJson()")
    let b = ed.find("proc modelloTesto()")
    rec("AC-677", "l'editor non scrive i file di note né i sorgenti: `noteJson` non chiama nessuna scrittura (ED6)",
      a > 0 and b > a and "writeFile" notin ed[a ..< b] and "open(" notin ed[a ..< b] and "moveFile" notin ed[a ..< b] and "removeFile" notin ed[a ..< b], "")
    var chiaviIt, chiaviEn: seq[string]
    var lingTesti = ""
    for l in readFile(root / "editor" / "pagina" / "testi.js").splitLines:
      if l.startsWith("  \"it\": {"): lingTesti = "it"
      elif l.startsWith("  \"en\": {"): lingTesti = "en"
      let t = l.strip
      if t.startsWith("\"nota_"):
        let k = t[1 ..< t.find('"', 1)]
        if lingTesti == "it": chiaviIt.add k else: chiaviEn.add k
    rec("AC-679", "le chiavi `nota_*` di `testi.js` sono le stesse in italiano e in inglese (almeno trenta)", chiaviIt.len >= 30 and chiaviIt.sorted == chiaviEn.sorted, $chiaviIt.len & "/" & $chiaviEn.len)
    rec("AC-677", "il controllo è il modulo comune `src/bcddnote.nim`, importato dall'editor, non riscritto", fileExists(root / "src" / "bcddnote.nim") and "import ../src/bcddnote" in ed and "controllaNote(" in ed, "")


# ==== AC-683..AC-694 (nuova variante nel Banco): il segmento `VARIANT gruppo = scelta` scritto dal Banco, e la scrittura per riga delle azioni sulle parti dentro una variante ====
# Fixture sintetica (nomi neutri) come quella delle varianti: `Sistema` con due parti comuni (cattura, modulo) e il gruppo `modo` = a, b, c che ridichiara `master` e `firmware`.
# Le prove sul testo chiamano le funzioni di composizione con il JSON di `bcdd check`; le prove con la finestra girano sotto Xvfb con `tests/bcdd_prova`, su copie nuove (mai casi vivi).
block w39:
  proc scrivi39(f, testo: string) =
    createDir(f.parentDir)
    writeFile(f, testo)
  const
    testa39 = "ENTITY Sistema VERSION 0.1\n  PURPOSE \"Un composto con tre varianti\"\n  OFFERS Misura\n"
    parti39 = "  COMPOSED OF\n    cattura : Cattura\n    modulo  : Modulo\n"
    modoABC = "  VARIANT modo = a\n    master   : MasterA\n    firmware : FirmwareA\n  VARIANT modo = b\n    master   : MasterB\n    firmware : FirmwareB\n" &
      "  VARIANT modo = c\n    master   : MasterC\n    ponte    : PonteC\n    firmware : FirmwareC\n"
  proc sistema39(forma: string): string =
    case forma
    of "senza": testa39 & parti39 & "END\n"
    of "base": testa39 & parti39 & modoABC & "END\n"
    of "pass": testa39 & "  USES Orologio\n" & parti39 & modoABC & "END\n"
    of "due": testa39 & parti39 & modoABC & "  -- il gruppo mem\n  VARIANT mem = x\n    cache : CacheX\n  VARIANT mem = y\n    cache : CacheY\nEND\n"
    of "singola": testa39 & parti39 & "  VARIANT modo = a\n    master   : MasterA\n  VARIANT modo = b\n    master   : MasterB\n    firmware : FirmwareB\nEND\n"
    of "mal": testa39 & parti39 & "  VARIANT modo\n    master   : MasterA\nEND\n"
    else: ""
  proc fx39(forma: string, crlf = false): string =
    ## Una cartella nuova con le entità e le CSC della fixture e `Sistema.csc` nella forma chiesta.
    result = newWd0()
    for (n, t) in [("Orologio", "CSC Orologio VERSION 0.1\n  PURPOSE \"Il tempo di riferimento\"\nEND\n"),
        ("Rete", "CSC Rete VERSION 0.1\n  PURPOSE \"Il canale fra master e firmware\"\nEND\n"),
        ("Misura", "CSC Misura VERSION 0.1\n  PURPOSE \"La misura che il sistema offre\"\nEND\n"),
        ("Segnale", "CSC Segnale VERSION 0.1\n  PURPOSE \"Un segnale che nessuno usa\"\nEND\n"),
        ("Cattura", "ENTITY Cattura VERSION 0.1\n  PURPOSE \"Fornisce il tempo\"\n  OFFERS Orologio\nEND\n"),
        ("Modulo", "ENTITY Modulo VERSION 0.1\n  PURPOSE \"Produce la misura\"\n  OFFERS Misura\nEND\n"),
        ("PonteC", "ENTITY PonteC VERSION 0.1\n  PURPOSE \"Il ponte della variante c\"\n  USES Rete\nEND\n"),
        ("CacheX", "ENTITY CacheX VERSION 0.1\n  PURPOSE \"La cache x\"\nEND\n"),
        ("CacheY", "ENTITY CacheY VERSION 0.1\n  PURPOSE \"La cache y\"\nEND\n")]:
      writeFile(result / (n & ".csc"), t)
    for x in ["A", "B", "C"]:
      writeFile(result / ("Master" & x & ".csc"), "ENTITY Master" & x & " VERSION 0.1\n  PURPOSE \"Il master della variante " & x.toLowerAscii & "\"\n  OFFERS Rete\n  USES Orologio\nEND\n")
      writeFile(result / ("Firmware" & x & ".csc"), "ENTITY Firmware" & x & " VERSION 0.1\n  PURPOSE \"Il firmware della variante " & x.toLowerAscii & "\"\n  USES Rete\nEND\n")
    let t = sistema39(forma)
    writeFile(result / "Sistema.csc", if crlf: t.replace("\n", "\r\n") else: t)
  proc json39(d: string, file = "Sistema.csc"): JsonNode = jsonDi(@["--dir", ".", file], d)
  proc modello39(d: string): JsonNode =
    var caricati: seq[(string, JsonNode)]
    var nomi: seq[string]
    for f in walkFiles(d / "*.csc"): nomi.add f.extractFilename
    nomi.sort()
    for f in nomi:
      let j = jsonDi(@["--dir", ".", f], d)
      if j != nil: caricati.add (f, j)
    buildBanco("w39", caricati)
  proc ent39(m: JsonNode, n: string): JsonNode =
    for e in m["entita"]:
      if e["nome"].getStr == n: return e
    newJNull()
  proc codici39(d: string, file = "Sistema.csc"): seq[string] =
    let j = json39(d, file)
    if j == nil: return @["nil"]
    for e in j["rapporto"]["errori"]: result.add e["codice"].getStr
  proc nRiga(testo, riga: string): int =
    var i = 0
    for l in testo.splitLines():
      inc i
      if l.strip == riga: return i
  proc sess39(d, clic: string, extra: openArray[(string, string)] = []): Sess =
    result = nuovaSessione()
    result.avviaEditor(@["--lang", "it", "--dir", d], root, @[("BCDD_EDITOR_PROVA_CLIC", clic)] & @extra)
    discard attendi(result.trace, "sonda Q:FINE", 40)
    sleep(400)
    raccogli(result)
  proc salvataggi(s: Sess): int = azioniLanci(s).count("save")
  proc vsel(scelta, parte, tipo: string, molt = ""): SceltaNuova = SceltaNuova(scelta: scelta, parte: parte, tipo: tipo, molt: molt)
  proc msgVar(modo, gruppo: string, scelte: string, molt = ""): string =
    "`{\"azione\":\"variante\",\"entita\":\"Sistema\",\"modo\":\"" & modo & "\",\"gruppo\":\"" & gruppo & "\",\"scelte\":[" & scelte & "],\"molt\":\"" & molt & "\"}"
  proc sc39(scelta, parte, tipo: string, scopo = ""): string =
    "{\"scelta\":\"" & scelta & "\",\"parte\":\"" & parte & "\",\"tipo\":\"" & tipo & "\",\"scopo\":\"" & scopo & "\"}"

  # ---- AC-683: gruppo nuovo su un'entità senza varianti
  block:
    let d = fx39("senza")
    let raw = readFile(d / "Sistema.csc")
    let j = json39(d)
    var err = ""
    let nuovo = aggiungiVariante(raw, j, "Sistema", "gruppo", "g", @[vsel("x", "p", "MasterA"), vsel("y", "p", "MasterB")], err)
    let atteso = raw[0 ..< raw.len - 4] & "  VARIANT g = x\n    p : MasterA\n  VARIANT g = y\n    p : MasterB\nEND\n"
    rec("AC-683", "la composizione: il testo di prima con, subito prima di `END`, le quattro righe nuove; le righe di prima invariate byte per byte", err == "" and nuovo == atteso, err & " " & cut(nuovo, 400))
    let d2 = fx39("senza")
    var s = sess39(d2, "#alb:Sistema|@t-dentro|?sel-variante|@b-variante|!v-modo-scelta|!v-modo-gruppo|=f-gruppo:g|=f-sc1:x|=f-sc2:y|=f-p1:p|=f-t1:MasterA|=f-t2:MasterB|!f-p2|@f-ok|*.sel-var-gruppo .on|?FINE")
    let q = sondeDi(s)
    rec("AC-683", "dalla finestra: una sola save, il file è quello composto, `bcdd check` senza E01, E21, E22",
      salvataggi(s) == 1 and readFile(d2 / "Sistema.csc") == atteso and codici39(d2).allIt(it notin ["E01", "E21", "E22"]), $azioniLanci(s) & " " & cut(readFile(d2 / "Sistema.csc"), 400) & $codici39(d2))
    let m = modello39(d2)
    let e = ent39(m, "Sistema")
    rec("AC-683", "nel modello `varianti` = [g: x, y] e le parti comuni restano con `variante` null",
      e.kind == JObject and e["varianti"].len == 1 and e["varianti"][0]["dimensione"].getStr == "g" and e["varianti"][0]["scelte"].mapIt(it.getStr) == @["x", "y"] and
      e["parti"].getElems.filterIt(it["parte"].getStr in ["cattura", "modulo"]).allIt(it["variante"].kind == JNull), cut($e["varianti"], 300))
    rec("AC-683", "senza varianti il modulo parte da «Gruppo nuovo» (acceso) e «Scelta nuova» è spento; la seconda parte è precompilata con il nome della prima",
      q.len >= 5 and "nascosto" in q[0] and "spento" in q[1] and "acceso" in q[2] and "valore=p" in q[3], cut($q, 500))
    # AC-689: dopo la scrittura il selettore mostra la scelta nuova (in gruppo nuovo la prima)
    rec("AC-689", "gruppo nuovo: dopo la scrittura il bottone attivo del selettore è `x` (la prima scelta del gruppo `g`)", q.len >= 5 and q[4].startsWith("*.sel-var-gruppo .on 1 | x"), cut($q, 400))
    s.finisci()

  # ---- AC-684: gruppo nuovo su un'entità che ha già un gruppo
  block:
    let d = fx39("base")
    let raw = readFile(d / "Sistema.csc")
    var err = ""
    let nuovo = aggiungiVariante(raw, json39(d), "Sistema", "gruppo", "g", @[vsel("x", "p", "Cattura"), vsel("y", "p", "Modulo", "0 .. 1")], err)
    let atteso = raw[0 ..< raw.len - 4] & "  VARIANT g = x\n    p : Cattura\n  VARIANT g = y\n    p : Modulo [0 .. 1]\nEND\n"
    rec("AC-684", "le righe nuove sono dopo il segmento `modo = c` e prima di `END`; i segmenti di `modo` invariati; le copie scritte come in «+ Parte»", err == "" and nuovo == atteso, err & " " & cut(nuovo, 500))
    writeFile(d / "Sistema.csc", nuovo)
    let e = ent39(modello39(d), "Sistema")
    rec("AC-684", "`varianti` = [modo, g] in quest'ordine e le configurazioni passano da 3 a 6",
      e.kind == JObject and e["varianti"].mapIt(it["dimensione"].getStr) == @["modo", "g"] and e["configurazioni"].len == 6 and codici39(d).allIt(it notin ["E01", "E21", "E22"]), cut($e["varianti"], 300) & $codici39(d))

  # ---- AC-685: scelta nuova in un gruppo esistente, prima del commento che precede il gruppo seguente
  block:
    let d = fx39("due")
    let raw = readFile(d / "Sistema.csc")
    var err = ""
    let nuovo = aggiungiVariante(raw, json39(d), "Sistema", "scelta", "modo", @[vsel("d", "master", "MasterA")], err)
    let atteso = raw.replace("    firmware : FirmwareC\n  -- il gruppo mem\n", "    firmware : FirmwareC\n  VARIANT modo = d\n    master : MasterA\n  -- il gruppo mem\n")
    rec("AC-685", "la scelta nuova sta dopo l'ultima riga di `modo = c` e prima del commento del gruppo `mem`; il resto invariato byte per byte", err == "" and nuovo == atteso and nuovo != raw, err & " " & cut(nuovo, 600))
    writeFile(d / "Sistema.csc", nuovo)
    let e = ent39(modello39(d), "Sistema")
    var scelteModo: seq[string]
    for v in e["varianti"]:
      if v["dimensione"].getStr == "modo": scelteModo = v["scelte"].mapIt(it.getStr)
    rec("AC-685", "le scelte di `modo` sono a, b, c, d; `bcdd check` senza E01 né E22 (`master` è già in altre scelte dello stesso gruppo)",
      scelteModo == @["a", "b", "c", "d"] and codici39(d).allIt(it notin ["E01", "E22"]), $scelteModo & $codici39(d))
    # entità senza il gruppo `mem`: la scelta nuova dopo l'ultima riga del segmento, anche senza commento
    let d3 = fx39("base")
    let raw3 = readFile(d3 / "Sistema.csc")
    var err3 = ""
    let nuovo3 = aggiungiVariante(raw3, json39(d3), "Sistema", "scelta", "modo", @[vsel("d", "firmware", "FirmwareA", "2")], err3)
    rec("AC-685", "senza un gruppo dopo, la scelta nuova va prima di `END`, con le parti all'indentazione di quelle del gruppo e le copie in forma breve",
      err3 == "" and nuovo3 == raw3[0 ..< raw3.len - 4] & "  VARIANT modo = d\n    firmware : FirmwareA [2]\nEND\n", err3 & " " & cut(nuovo3, 500))

  # ---- AC-686: i rifiuti non scrivono; è accettato il nome di una parte di un'altra scelta dello stesso gruppo
  block:
    let d = fx39("due")
    let prima = fotografia(d)
    let mA = sc39("x", "p", "MasterA")
    let mB = sc39("y", "p", "MasterB")
    var clic = "#alb:Sistema|@t-dentro|"
    for m in [msgVar("gruppo", "modo", mA & "," & mB),                                  # il gruppo c'è già
        msgVar("scelta", "modo", sc39("a", "p", "MasterA")),                              # la scelta c'è già
        msgVar("gruppo", "g", sc39("x", "p", "MasterA") & "," & sc39("x", "q", "MasterB")),   # due scelte uguali
        msgVar("gruppo", "g", sc39("x", "cattura", "MasterA") & "," & mB),                  # nome di una parte comune
        msgVar("scelta", "mem", sc39("z", "master", "MasterA")),                            # nome di una parte di un altro gruppo
        msgVar("gruppo", "g", sc39("x", "p", "Sistema") & "," & mB),                        # l'entità stessa
        msgVar("gruppo", "g", sc39("x", "p", "Nonce") & "," & mB)]:                         # un'entità che non c'è
      clic.add m & "|?esito|"
    clic.add "?FINE"
    var s = sess39(d, clic)
    let q = sondeDi(s)
    rec("AC-686", "sette rifiuti: nessuna save, nessun file cambia", q.len >= 8 and salvataggi(s) == 0 and fotografia(d) == prima, $azioniLanci(s) & cut($q, 300))
    if q.len >= 8:
      rec("AC-686", "i messaggi dicono il motivo: gruppo già c'è, scelta già c'è, scelte uguali, nome di parte già usato (riga), parte di sé stessa, entità che non c'è",
        "ha già un gruppo di scelte modo" in q[0] and "ha già la scelta a" in q[1] and "due scelte devono avere nomi diversi" in q[2] and
        "già usato alla riga" in q[3] and "già usato alla riga" in q[4] and "non può essere parte di se stessa" in q[5] and "non c'è un'entità Nonce" in q[6], cut($q, 1200))
    s.finisci()
    # un nome non valido è rifiutato dal modulo, prima di ogni messaggio
    var s4 = sess39(d, "#alb:Sistema|@t-dentro|@b-variante|=f-gruppo:g|=f-sc1:1x|=f-sc2:y|=f-p1:p|=f-t1:MasterA|=f-t2:MasterB|@f-ok|?f-err|?FINE")
    let q4 = sondeDi(s4)
    rec("AC-686", "un nome di scelta non valido: il modulo lo rifiuta con il suo messaggio, nessuna save", q4.len >= 1 and "non è valido" in q4[0] and salvataggi(s4) == 0 and fotografia(d) == prima, cut($q4, 300))
    s4.finisci()
    # una riga VARIANT scritta male (NV8)
    let dm = fx39("mal")
    let primaM = fotografia(dm)
    var s2 = sess39(dm, "#alb:Sistema|@t-dentro|" & msgVar("gruppo", "g", mA & "," & mB) & "|?esito|?FINE")
    let q2 = sondeDi(s2)
    rec("AC-686", "un'entità con una riga `VARIANT` scritta male (E21): rifiuto con la riga, nessuna save, nessun file cambia",
      q2.len >= 1 and "ha una riga VARIANT scritta male, alla riga 7" in q2[0] and salvataggi(s2) == 0 and fotografia(dm) == primaM, cut($q2, 300) & $azioniLanci(s2))
    s2.finisci()
    # accettato: `master` in `modo = d` (stesso nome di altre scelte dello stesso gruppo)
    let dk = fx39("base")
    let rawK = readFile(dk / "Sistema.csc")
    var s3 = sess39(dk, "#alb:Sistema|@t-dentro|" & msgVar("scelta", "modo", sc39("d", "master", "MasterA")) & "|?FINE")
    rec("AC-686", "accettato: `master` nella scelta nuova `modo = d`, una save",
      salvataggi(s3) == 1 and readFile(dk / "Sistema.csc") == rawK[0 ..< rawK.len - 4] & "  VARIANT modo = d\n    master : MasterA\nEND\n", $azioniLanci(s3) & cut(readFile(dk / "Sistema.csc"), 500))
    s3.finisci()

  # ---- AC-687: entità nuova con scopo: la `.csc` si crea, poi la save; con la save rifiutata l'azione rimette i file scritti e la `.csc` nuova resta
  block:
    let d = fx39("senza")
    var s = sess39(d, "#alb:Sistema|@t-dentro|" & msgVar("gruppo", "g", sc39("x", "p", "Nuova1", "Una entità nuova di prova") & "," & sc39("y", "p", "MasterB")) & "|?FINE")
    rec("AC-687", "la `Nuova1.csc` si crea con lo scopo, poi una save sul file dell'entità: `Sistema.csc` ha le righe nuove",
      fileExists(d / "Nuova1.csc") and "Una entità nuova di prova" in readFile(d / "Nuova1.csc") and "    p : Nuova1\n" in readFile(d / "Sistema.csc") and salvataggi(s) == 2, $azioniLanci(s))
    s.finisci()
    let d2 = fx39("senza")
    let cambiato = readFile(d2 / "Sistema.csc") & "-- cambiato fuori\n"
    var s2 = sess39(d2, "#alb:Sistema|@t-dentro|" & msgVar("gruppo", "g", sc39("x", "p", "Nuova1", "Una entità nuova di prova") & "," & sc39("y", "p", "MasterB")) & "|?esito|?FINE",
      [("BCDD_EDITOR_PROVA_PRIMA", (d2 / "Sistema.csc") & "|" & cambiato.replace("\n", "\\n"))])
    let q = sondeDi(s2)
    rec("AC-687", "il file cambiato fuori non si scrive (resta quello del gancio), il messaggio lo dice, e la `Nuova1.csc` creata resta",
      q.len >= 1 and "cambiato dopo che l'hai letto" in q[0] and readFile(d2 / "Sistema.csc") == cambiato and fileExists(d2 / "Nuova1.csc"), cut($q, 400))
    s2.finisci()

  # ---- AC-688: fine riga CRLF mantenuta; «Torna indietro» rimette il file di prima
  block:
    let d = fx39("senza", crlf = true)
    let prima = readFile(d / "Sistema.csc")
    var s = sess39(d, "#alb:Sistema|@t-dentro|" & msgVar("gruppo", "g", sc39("x", "p", "MasterA") & "," & sc39("y", "p", "MasterB")) & "|?esito|@b-annulla|@f-ok|?FINE")
    let dopo = leggiSe(d / "Sistema.csc")
    s.finisci()
    let d2 = fx39("senza", crlf = true)
    var s2 = sess39(d2, "#alb:Sistema|@t-dentro|" & msgVar("gruppo", "g", sc39("x", "p", "MasterA") & "," & sc39("y", "p", "MasterB")) & "|?FINE")
    let scritto = readFile(d2 / "Sistema.csc")
    s2.finisci()
    rec("AC-688", "con un file CRLF le righe nuove hanno CRLF: ogni LF è preceduto da CR e c'è `VARIANT g = x\\r\\n`", "VARIANT g = x\r\n" in scritto and scritto.count('\n') == scritto.count("\r\n") and scritto.count('\n') == prima.count('\n') + 4, cut(scritto.replace("\r", "<CR>"), 400))
    rec("AC-688", "«Torna indietro» rimette il file di prima byte per byte", dopo == prima, cut(dopo.replace("\r", "<CR>"), 400))

  # ---- AC-689: dopo la scrittura il selettore mostra la scelta nuova; il modulo propone i nomi delle parti delle altre scelte
  block:
    let d = fx39("base")
    var s = sess39(d, "#alb:Sistema|@t-dentro|@b-variante|!v-modo-scelta|*#f-p1-nomi option|=f-sc1:d|=f-p1:master|=f-t1:MasterA|@f-ok|*.sel-var-gruppo .on|?sv-modo-d|?FINE")
    let q = sondeDi(s)
    rec("AC-689", "con varianti il modulo parte da «Scelta nuova» (acceso) e il nome della parte propone i nomi delle altre scelte (master, firmware, ponte)",
      q.len >= 2 and "acceso" in q[0] and q[1].startsWith("*#f-p1-nomi option 3 "), cut($q, 400))
    rec("AC-689", "scelta nuova: dopo la scrittura il bottone attivo è `modo = d` (`sv-modo-d`), una sola save",
      q.len >= 4 and q[2].startsWith("*.sel-var-gruppo .on 1 | d") and "visibile d" in q[3] and salvataggi(s) == 1, cut($q, 500) & $azioniLanci(s))
    s.finisci()

  # ---- AC-690: Togli la parte per riga
  block:
    let d = fx39("base")
    let raw = readFile(d / "Sistema.csc")
    var s = sess39(d, "#alb:Sistema|@t-dentro|@sv-modo-c|#p-ponte|!b-togli|@b-togli|@f-ok|?FINE")
    let q = sondeDi(s)
    rec("AC-690", "«Togli la parte» su `ponte` (solo in `modo = c`): acceso; toglie solo la sua riga, una save",
      q.len >= 1 and "acceso" in q[0] and readFile(d / "Sistema.csc") == raw.replace("    ponte    : PonteC\n", "") and salvataggi(s) == 1, cut($q, 300) & $azioniLanci(s))
    s.finisci()
    let d2 = fx39("base")
    let raw2 = readFile(d2 / "Sistema.csc")
    var s2 = sess39(d2, "#alb:Sistema|@t-dentro|@sv-modo-b|#p-master|@b-togli|@f-ok|?FINE")
    rec("AC-690", "su `master` con `modo = b` mostrato toglie la riga di `modo = b`, non quelle di a e c",
      readFile(d2 / "Sistema.csc") == raw2.replace("    master   : MasterB\n", "") and readFile(d2 / "Sistema.csc").count("master") == 2 and salvataggi(s2) == 1, $azioniLanci(s2))
    s2.finisci()
    let d3 = fx39("singola")
    let prima3 = fotografia(d3)
    var s3 = sess39(d3, "#alb:Sistema|@t-dentro|@sv-modo-a|#p-master|@b-togli|@f-ok|?esito|?FINE")
    let q3 = sondeDi(s3)
    rec("AC-690", "su `master` dell'unica riga di `modo = a`: rifiuto con la frase della scelta rimasta vuota e le copie [0 .. 1], nessuna save, nessun file cambia",
      q3.len >= 1 and "è l'unica riga della scelta modo = a" in q3[0] and "[0 .. 1]" in q3[0] and salvataggi(s3) == 0 and fotografia(d3) == prima3, cut($q3, 400))
    s3.finisci()

  # ---- AC-691: Copie per riga
  block:
    let d = fx39("base")
    let raw = readFile(d / "Sistema.csc")
    var s = sess39(d, "#alb:Sistema|@t-dentro|@sv-modo-b|#p-firmware|@b-copie|=f-copie-da:0|=f-copie-a:1|@f-ok|?FINE")
    rec("AC-691", "«Copie…» su `firmware` con `modo = b` cambia solo la riga di `modo = b`",
      readFile(d / "Sistema.csc") == raw.replace("    firmware : FirmwareB\n", "    firmware : FirmwareB [0 .. 1]\n") and salvataggi(s) == 1, cut(readFile(d / "Sistema.csc"), 500) & $azioniLanci(s))
    s.finisci()

  # ---- AC-692: Scollega, Affida e Nuovo connettore per riga: si scrive nel file dell'entità della scelta mostrata
  block:
    let d = fx39("pass")
    let prima = fotografia(d)
    let testo = readFile(d / "Sistema.csc")
    let rB = $nRiga(testo, "master   : MasterB")
    var s = sess39(d, "`{\"azione\":\"scollega_passaggio\",\"entita\":\"Sistema\",\"csc\":\"Orologio\",\"lato\":\"USES\",\"parte\":\"master\",\"riga\":\"" & rB & "\"}|?esito|?FINE")
    let q = sondeDi(s)
    let dopo = fotografia(d)
    rec("AC-692", "«Scollega» del passaggio di `master` con `modo = b`: una save su `MasterB.csc` (senza `USES Orologio`); `MasterA.csc` e `MasterC.csc` invariati",
      q.len >= 1 and salvataggi(s) == 1 and "USES Orologio" notin dopo["MasterB.csc"][0] and dopo["MasterA.csc"][0] == prima["MasterA.csc"][0] and dopo["MasterC.csc"][0] == prima["MasterC.csc"][0] and
      dopo["Sistema.csc"][0] == prima["Sistema.csc"][0], cut($q, 300) & $azioniLanci(s))
    s.finisci()
    let d2 = fx39("base")
    let prima2 = fotografia(d2)
    let t2 = readFile(d2 / "Sistema.csc")
    let m2 = "`{\"azione\":\"connettore\",\"entita\":\"Sistema\",\"csc\":\"Filo\",\"offre\":\"master\",\"usa\":\"firmware\",\"riga_offre\":\"" & $nRiga(t2, "master   : MasterB") & "\",\"riga_usa\":\"" & $nRiga(t2, "firmware : FirmwareB") & "\"}"
    var s2 = sess39(d2, m2 & "|?esito|?FINE")
    let q2 = sondeDi(s2)
    let dopo2 = fotografia(d2)
    rec("AC-692", "«Nuovo connettore fra due parti» fra `master` e `firmware` della scelta b: `OFFERS Filo` in `MasterB.csc`, `USES Filo` in `FirmwareB.csc`; le altre scelte invariate",
      "OFFERS Filo" in dopo2["MasterB.csc"][0] and "USES Filo" in dopo2["FirmwareB.csc"][0] and dopo2["MasterA.csc"][0] == prima2["MasterA.csc"][0] and dopo2["FirmwareA.csc"][0] == prima2["FirmwareA.csc"][0] and
      dopo2["MasterC.csc"][0] == prima2["MasterC.csc"][0] and dopo2["FirmwareC.csc"][0] == prima2["FirmwareC.csc"][0], cut($q2, 300) & $azioniLanci(s2))
    s2.finisci()
    let d3 = fx39("base")
    var s3 = sess39(d3, "#alb:Sistema|@t-dentro|@sv-modo-b|~b-passa|@b-passa|*#f-parte option|@f-annulla|~b-connettore|@b-connettore|*#f-offre option|?FINE")
    let q3 = sondeDi(s3)
    rec("AC-692", "«Affida» e «Nuovo connettore fra due parti» propongono le parti della scelta mostrata (master, firmware di b: non quelle di a) e non dicono più «solo le parti comuni»",
      q3.len >= 5 and "solo le parti comuni" notin q3[0] and "master : MasterB" in q3[1] and "firmware : FirmwareB" in q3[1] and "MasterA" notin q3[1] and "solo le parti comuni" notin q3[2] and "master : MasterB" in q3[3] and "MasterA" notin q3[3], cut($q3, 900))
    s3.finisci()
    let tj = readFile(root / "editor" / "pagina" / "testi.js")
    rec("AC-692", "il titolo `b_variante_solo_comuni` non c'è più nei cataloghi", "b_variante_solo_comuni" notin tj, "")

  # ---- AC-693: i campi del messaggio, la riga che non porta quel nome, Rinomina ancora spento
  block:
    let d = fx39("base")
    let prima = fotografia(d)
    # un messaggio malformato non ottiene risposta dal programma (la sequenza non va oltre): si guarda la traccia dopo un'attesa
    for m in ["`{\"azione\":\"togli_parte\",\"entita\":\"Sistema\",\"parte\":\"master\"}", "`{\"azione\":\"togli_parte\",\"entita\":\"Sistema\",\"parte\":\"master\",\"riga\":\"x1\"}"]:
      var sm = nuovaSessione()
      sm.avviaEditor(@["--lang", "it", "--dir", d], root, @[("BCDD_EDITOR_PROVA_CLIC", "#alb:Sistema|@t-dentro|" & m & "|?FINE")])
      discard attendi(sm.trace, "clic `", 40)
      sleep(1500)
      raccogli(sm)
      rec("AC-693", "un `togli_parte` " & (if "x1" in m: "con una riga non numerica" else: "senza `riga`") & " è rifiutato dal controllo dei campi: nessuna azione, nessuna save, nessun file cambia",
        "azione togli_parte" notin leggiSe(sm.trace) and salvataggi(sm) == 0 and fotografia(d) == prima, $azioniLanci(sm))
      sm.finisci()
    var s = sess39(d, "`{\"azione\":\"togli_parte\",\"entita\":\"Sistema\",\"parte\":\"master\",\"riga\":\"1\"}|?esito|?FINE")
    let q = sondeDi(s)
    rec("AC-693", "con una riga che non porta quel nome il programma rifiuta con «non trovo la parte master in Sistema», senza scrivere",
      q.len >= 1 and "non trovo la parte master in Sistema" in q[0] and salvataggi(s) == 0 and fotografia(d) == prima, cut($q, 400) & $azioniLanci(s))
    s.finisci()
    var s2 = sess39(d, "#alb:Sistema|@t-dentro|@sv-modo-b|#p-master|!b-rinomina-posto|~b-rinomina-posto|?FINE")
    let q2 = sondeDi(s2)
    rec("AC-693", "«Rinomina la parte…» resta spento su una parte di variante, con il titolo `b_variante_non_qui`", q2.len >= 2 and "spento" in q2[0] and "dentro una variante" in q2[1], cut($q2, 400))
    s2.finisci()

  # ---- AC-694: i testi di 19.7 esistono in italiano e in inglese; la suite resta tutta PASS (giudicata dalla riga «controlli:»)
  block:
    var chiaviIt, chiaviEn: seq[string]
    var lingTesti = ""
    for l in readFile(root / "editor" / "pagina" / "testi.js").splitLines:
      if l.startsWith("  \"it\": {"): lingTesti = "it"
      elif l.startsWith("  \"en\": {"): lingTesti = "en"
      let t = l.strip
      if t.startsWith("\"v_") or t.startsWith("\"b_variante\"") or t.startsWith("\"b_variante_aiuto\""):
        let k = t[1 ..< t.find('"', 1)]
        if lingTesti == "it": chiaviIt.add k else: chiaviEn.add k
    let attese = @["b_variante", "b_variante_aiuto", "v_titolo", "v_modo_gruppo", "v_modo_scelta", "v_nome_gruppo", "v_gruppo", "v_prima_scelta", "v_seconda_scelta", "v_scelta",
      "v_parte_di", "v_nome_parte", "v_entita", "v_nota_comuni", "v_aiuto_vuota", "v_aggiungi"]
    rec("AC-694", "le chiavi della pagina (`b_variante`, `v_*`) sono in `testi.js` in italiano e in inglese, le stesse", attese.allIt(it in chiaviIt and it in chiaviEn) and chiaviIt.sorted == chiaviEn.sorted, $chiaviIt.len & "/" & $chiaviEn.len)
    let tn = readFile(root / "editor" / "edtesti.nim")
    rec("AC-694", "le chiavi del programma (`kGruppoGiaUsato`, `kSceltaGiaUsata`, `kScelteUguali`, `kNomeParteCompatibile`, `kVarianteScrittaMale`, `kUltimaDelSegmento`) sono nel catalogo, che esige italiano e inglese a compilazione",
      ["kGruppoGiaUsato", "kSceltaGiaUsata", "kScelteUguali", "kNomeParteCompatibile", "kVarianteScrittaMale", "kUltimaDelSegmento"].allIt("voce " & it & "," in tn), "")
    for l in [lgIt, lgEn]:
      lingua = l
      rec("AC-694", "(" & $l & ") i testi del programma si compongono con i segnaposto: `kUltimaDelSegmento` porta la parte, il gruppo e la scelta",
        "master" in tx(kUltimaDelSegmento, "master", "modo", "a") and "modo" in tx(kUltimaDelSegmento, "master", "modo", "a") and "$" notin tx(kUltimaDelSegmento, "master", "modo", "a"), "")
    lingua = lgIt


# ==== AC-695..AC-706 (copia per una nuova progettazione): il testo della copia (senza finestra) e la copia vera dalla finestra, sotto Xvfb con `tests/bcdd_prova` ====
# Mai casi vivi: ogni prova lavora su una cartella nuova con la copia di `prove/f6/kit` (30 `.csc`) e un registro di prova con; il registro vero non si tocca mai.
block w40:
  let oggi40 = now().format("yyyy-MM-dd")
  proc kit40(conReg = true): string =
    ## Una cartella di lavoro nuova con `kit/`: i `.csc` di `prove/f6/kit` e, se si vuole, il registro di prova.
    result = newWd0()
    createDir(result / "kit")
    for f in walkFiles(root / "prove" / "f6" / "kit" / "*.csc"): copyFile(f, result / "kit" / f.extractFilename)
    if conReg: regProva(result / "kit", [338, 340, 341])
  proc sess40(dirs: seq[string], clic: string, extra: openArray[(string, string)] = [], chi = "Anna"): Sess =
    result = nuovaSessione()
    if chi.len > 0:
      createDir(result.dir / "xdg_config" / "bcdd-editor")
      writeFile(result.dir / "xdg_config" / "bcdd-editor" / "chi", chi & "\n")
    var a = @["--lang", "it"]
    for d in dirs: a.add @["--dir", d]
    result.avviaEditor(a, root, @[("BCDD_EDITOR_PROVA_CLIC", clic)] & @extra)
    discard attendi(result.trace, "sonda Q:FINE", 60)
    sleep(400)
    raccogli(result)
  proc msgCopia(dove, nome, frase: string, chi = "Anna"): string =
    "`" & $(%*{"azione": "copia", "dove": dove, "nome": nome, "frase": frase, "chi": chi})
  proc risposte40(s: Sess): seq[JsonNode] =
    for l in leggiSe(s.trace).splitLines():
      let k = l.find("risposta copia ")
      if k >= 0:
        try: result.add parseJson(l[k + 15 .. ^1])
        except CatchableError: discard
  proc solo(d, filtro: string): Table[string, string] =
    for f in walkFiles(d / filtro): result[f.extractFilename] = readFile(f)
  proc codici40(d, file: string): string =
    let j = jsonDi(@["--dir", ".", file], d)
    if j == nil: return "nil"
    var c: seq[string]
    for e in j["rapporto"]["errori"]: c.add e["codice"].getStr
    c.sort()
    c.join(",")
  proc contratti40(d, file: string): int =
    ## righe e blocchi che sono contratto (approvati) in un file
    let j = jsonDi(@["--dir", ".", file], d)
    if j == nil: return -1
    for b in j["blocchi"]:
      if b["stato"].getStr == "contratto": inc result
      for g in b["garanzie"]:
        if g["stato"].getStr == "contratto": inc result
  proc elenco(d: string): seq[string] =
    for k, p in walkDir(d, relative = true): result.add p
    result.sort()
  proc primoLiberoReg(kit: string): int =
    ## il primo numero libero: il più alto fra le righe del registro e i `RATIFIED BY D-n` dei `.csc`, più uno
    var m = 0
    var t = readFile(kit / "WORK_REGISTER.md")
    for f in walkFiles(kit / "*.csc"): t.add "\n" & readFile(f)
    var i = 0
    while true:
      let k = t.find("RATIFIED BY D-", i)
      if k < 0: break
      var a = k + 14
      var n = ""
      while a < t.len and t[a] in {'0' .. '9'}:
        n.add t[a]
        inc a
      if n.len > 0: m = max(m, parseInt(n))
      i = k + 14
    for l in readFile(kit / "WORK_REGISTER.md").splitLines:
      if l.startsWith("| D-"): m = max(m, parseInt(l[4 ..< l.find(' ', 4)]))
    m + 1

  # ---- AC-695, AC-696, AC-702: la copia vera dalla finestra, con un registro
  block:
    let wd = kit40()
    let kit = wd / "kit"
    let prima = solo(kit, "*.csc")
    let regPrima = readFile(kit / "WORK_REGISTER.md")
    let c = primoLiberoReg(kit)
    var s = sess40(@[kit], msgCopia(wd, "copia1", "revisione dopo la prova al banco.") & "|?FINE")
    let r = risposte40(s)
    let dest = wd / "copia1"
    rec("AC-695", "la finestra risponde «fatto»: «Copia creata in … File copiati: 30. Righe da approvare di nuovo: 56. Decisione registrata: D-" & $c & ".»",
      r.len == 1 and r[0]["fase"].getStr == "fatto" and "File copiati: 30. Righe da approvare di nuovo: 56. Decisione registrata: D-" & $c & "." in r[0]["testo"].getStr, cut($r, 400))
    let dopo = solo(dest, "*.csc")
    var stessiCodici = true
    var senzaContratto = true
    var perso = ""
    for n in prima.keys:
      if n notin dopo: perso = n
      elif codici40(dest, n) != codici40(kit, n): stessiCodici = false
      elif contratti40(dest, n) != 0: senzaContratto = false
    rec("AC-695", "la destinazione ha un `.csc` per ogni `.csc` dell'origine (30)", prima.len == 30 and dopo.len == 30 and perso == "", perso & " " & $dopo.len)
    rec("AC-695", "in ogni file della copia `bcdd check --json` dà 0 righe e 0 blocchi contratto", senzaContratto and dopo.len == 30, "")
    rec("AC-695", "i codici d'errore di `check` sono gli stessi dell'origine, file per file", stessiCodici, "")
    rec("AC-695", "l'origine è invariata byte per byte (i `.csc`) e nessun `.csc.prima` è comparso", solo(kit, "*.csc") == prima and solo(kit, "*.csc.prima").len == 0, "")
    # AC-696: Misura.csc è quello dell'esempio
    let orig = prima["Misura.csc"]
    var attesoM = ""
    block:
      let ll = orig.split('\n')
      var out0: seq[string]
      for i, l in ll:
        if i == 4: out0.add @["-- Copia per una nuova progettazione da ../kit/Misura.csc VERSION 0.1 (D-" & $c & ", " & oggi40 & "): revisione dopo la prova al banco.",
          "-- Righe approvate nell'originale con D-338: mi1, mi2, mi-a1.", "-- Righe approvate nell'originale con D-341: mi3."]
        out0.add l.replace("STATUS RATIFIED BY D-338", "STATUS HYPOTHESIS").replace("STATUS RATIFIED BY D-341", "STATUS HYPOTHESIS")
      attesoM = out0.join("\n")
    rec("AC-696", "`Misura.csc` della copia è l'originale con le tre righe di commento sopra `CSC Misura` e `STATUS HYPOTHESIS` sulle quattro righe che erano approvate", dopo.getOrDefault("Misura.csc") == attesoM, cut(dopo.getOrDefault("Misura.csc"), 600))
    var parole = false
    for l in dopo["Misura.csc"].splitLines:
      if l.startsWith("-- Copia") or l.startsWith("-- Righe approvate"):
        if "STATUS" in l or "RATIFIED" in l or "HYPOTHESIS" in l: parole = true
    rec("AC-696", "nei commenti aggiunti non compaiono STATUS, RATIFIED, HYPOTHESIS", not parole, "")
    # AC-702: il registro
    let regDopo = readFile(kit / "WORK_REGISTER.md")
    let nuoveRighe = regDopo[regPrima.len .. ^1].splitLines.filterIt(it.len > 0)
    rec("AC-702", "il registro d'origine ha una sola riga in più, `D-" & $c & "`, in fondo; le righe di prima invariate, con `WORK_REGISTER.md.prima` accanto",
      regDopo.startsWith(regPrima) and nuoveRighe.len == 1 and nuoveRighe[0].startsWith("| D-" & $c & " | decisione | " & oggi40 & ", Anna: copia per una nuova progettazione di . in ../copia1 | Chiuso | revisione dopo la prova al banco. |") and
      fileExists(kit / "WORK_REGISTER.md.prima") and readFile(kit / "WORK_REGISTER.md.prima") == regPrima, cut(regDopo[regPrima.len .. ^1], 400))
    rec("AC-702", "la destinazione ha un `WORK_REGISTER.md` che è un file di rinvio verso il registro d'origine (forma V3)",
      fileExists(dest / "WORK_REGISTER.md") and readFile(dest / "WORK_REGISTER.md") == testoRinvio("../kit/WORK_REGISTER.md", "it"), cut(leggiSe(dest / "WORK_REGISTER.md"), 300))
    # aprendo la copia: il menu di Approva e il primo numero libero
    var fin: seq[FileIn]
    for n in dopo.keys: fin.add (n, dest, jsonDi(@["--dir", ".", n], dest))
    azzeraRif()
    let (ext, registri) = analisiRiferimenti(fin, paroleRiservate, principale = dest)
    let fx = ext["Misura.csc"]
    var menuOk = false
    for k, v in registri:
      if v["righe"].hasKey("338") and v["righe"].hasKey("340") and v["righe"].hasKey("341") and v["righe"].hasKey($c): menuOk = true
    rec("AC-702", "aprendo la copia: le decisioni d'origine sono nel registro che la copia usa e il primo numero libero è D-" & $(c + 1), menuOk and fx["libero"].getInt == c + 1, cut($fx, 300))
    s.finisci()

  # ---- AC-697, AC-703: una CSC con l'intestazione approvata; senza registro niente riga e niente rinvio
  block:
    let wd = newWd0()
    createDir(wd / "csc")
    for f in walkFiles(root / "csc" / "*.csc"): copyFile(f, wd / "csc" / f.extractFilename)
    let prima = fotografia(wd / "csc")
    var s = sess40(@[wd / "csc"], msgCopia(wd, "copia2", "nuova progettazione di BcddTool") & "|@b-cartelle|@b-copia|?cp-anteprima|?FINE")
    let r = risposte40(s)
    let q = sondeDi(s)
    let dest = wd / "copia2"
    let dopo = solo(dest, "*.csc")
    rec("AC-697", "la copia riesce senza registro: «Copia creata in … File copiati: 8» senza decisione", r.len >= 1 and r[0]["fase"].getStr == "fatto" and "File copiati: 8." in r[0]["testo"].getStr and "Decisione registrata" notin r[0]["testo"].getStr, cut($r, 300))
    let bt = dopo.getOrDefault("BcddTool.csc")
    let orb = readFile(root / "csc" / "BcddTool.csc")
    let (nb, nr) = testoCopia(orb, jsonDi(@["--dir", ".", "BcddTool.csc"], wd / "csc"), "../csc/BcddTool.csc", "", oggi40, "nuova progettazione di BcddTool", lgIt)
    rec("AC-697", "l'intestazione approvata torna `STATUS HYPOTHESIS`: la copia di `BcddTool.csc` è quella composta dalla procedura, con il commento che elenca `intestazione`",
      bt == nb and nr >= 1 and "-- Righe approvate nell'originale con D-" in bt and "intestazione" in bt and bt.splitLines.filterIt(it.strip == "STATUS RATIFIED BY D-162").len == 0 and "Righe approvate nell'originale con D-162: intestazione." in bt and
      bt.splitLines.anyIt(it.strip == "STATUS HYPOTHESIS"), cut(bt, 500))
    var senzaAppr = ""
    for n, t in prima:
      if n.endsWith(".csc") and "RATIFIED BY" notin t[0]: senzaAppr = n
    rec("AC-697", "un file senza approvazioni (" & senzaAppr & ") è copiato byte per byte, senza commento", senzaAppr.len > 0 and dopo.getOrDefault(senzaAppr) == prima[senzaAppr][0], senzaAppr)
    rec("AC-703", "senza registro: niente `WORK_REGISTER.md` nella copia, niente riga né rinvio; l'origine invariata; i commenti hanno la sola data",
      not fileExists(dest / "WORK_REGISTER.md") and fotografia(wd / "csc") == prima and
      bt.splitLines.filterIt(it.startsWith("-- Copia per una nuova")).allIt(" (" & oggi40 & "): nuova progettazione di BcddTool" in it) and bt.count("-- Copia per una nuova") == 1, cut(bt, 300))
    rec("AC-703", "l'anteprima lo dice: «Le cartelle aperte non hanno un registro delle decisioni»", q.len >= 1 and "non hanno un registro delle decisioni" in q[0], cut($q, 300))
    s.finisci()

  # ---- AC-698: stringhe, decisioni non valide e fine riga CRLF (senza finestra)
  block:
    let d15 = readFile(root / "prove" / "15_trappola_stringa.csc")
    let j15 = jsonDi(@[root / "prove" / "15_trappola_stringa.csc"])
    let (t15, n15) = testoCopia(d15, j15, "x.csc", "D-9", oggi40, "f", lgIt)
    rec("AC-698", "`STATUS RATIFIED BY D-1` dentro una stringa resta com'è: il file `15_trappola_stringa.csc` è uguale, nessun commento", t15 == d15 and n15 == 0, "")
    let d05 = readFile(root / "prove" / "05_ratified_senza_decisione.csc")
    let j05 = jsonDi(@[root / "prove" / "05_ratified_senza_decisione.csc"])
    let (t05, n05) = testoCopia(d05, j05, "x.csc", "D-9", oggi40, "f", lgIt)
    rec("AC-698", "`STATUS RATIFIED BY operatore` resta com'è; la riga con `D-7` torna ipotesi",
      "STATUS RATIFIED BY operatore:" in t05 and "GUARANTEE g4 STATUS HYPOTHESIS:" in t05 and "RATIFIED BY D-7" notin t05 and n05 >= 1, cut(t05, 500))
    let m = readFile(root / "prove" / "f6" / "kit" / "Misura.csc")
    let mc = m.replace("\n", "\r\n")
    let (tc, nc) = testoCopia(mc, jsonDi(@["--dir", ".", "Misura.csc"], root / "prove" / "f6" / "kit"), "../kit/Misura.csc", "D-9", oggi40, "f", lgIt)
    rec("AC-698", "con fine riga CRLF anche le righe di commento sono CRLF: ogni LF è preceduto da CR", nc == 4 and tc.count('\n') == tc.count("\r\n") and tc.count('\n') == mc.count('\n') + 3 and "-- Copia per una nuova" in tc, $nc & " " & $tc.count('\n') & " " & $tc.count("\r\n"))
    let (te, _) = testoCopia(m, jsonDi(@["--dir", ".", "Misura.csc"], root / "prove" / "f6" / "kit"), "../kit/Misura.csc", "D-9", oggi40, "f", lgEn)
    rec("AC-698", "in inglese i commenti sono quelli inglesi (`Copy for a new design`, `Lines approved in the original with`)", "-- Copy for a new design from ../kit/Misura.csc VERSION 0.1 (D-9, " & oggi40 & "): f" in te and "-- Lines approved in the original with D-338: mi1, mi2, mi-a1." in te, cut(te, 400))

  # ---- AC-699: rifiuti senza scrittura
  block:
    let wd = kit40()
    let kit = wd / "kit"
    createDir(wd / "altra" / "x")
    createDir(wd / "b" / "x")
    writeFile(wd / "altra" / "x" / "A.csc", "CSC A VERSION 0.1\n  PURPOSE \"a\"\nEND\n")
    writeFile(wd / "b" / "x" / "B.csc", "CSC B VERSION 0.1\n  PURPOSE \"b\"\nEND\n")
    let regPrima = readFile(kit / "WORK_REGISTER.md")
    let elPrima = elenco(wd)
    let cscPrima = solo(kit, "*")
    let casi = [("kit", "perché", "esiste già"), ("dentro", "perché", "dentro una cartella aperta"), ("", "perché", "non è valido"), ("a/b", "perché", "non è valido"),
      (".x", "perché", "non è valido"), ("ok", "", "in una frase"), ("ok", "una\nseconda", "una riga")]
    var clic = ""
    for (n, f, _) in casi:
      let dove = if n == "dentro": kit else: wd
      clic.add msgCopia(dove, n, f) & "|"
    clic.add msgCopia(wd / "non-c-e", "ok", "perché") & "|"
    var s = sess40(@[kit], clic & "?FINE")
    let r = risposte40(s)
    var ok = r.len == casi.len + 1
    var cattivi = ""
    if ok:
      for i, (_, _, frag) in casi:
        if r[i]["fase"].getStr != "errore" or frag notin r[i]["testo"].getStr: cattivi.add $i & ":" & r[i]["testo"].getStr & " "
      if r[casi.len]["fase"].getStr != "errore" or "non è una cartella che esiste" notin r[casi.len]["testo"].getStr: cattivi.add "dove:" & r[casi.len]["testo"].getStr
    rec("AC-699", "otto rifiuti (destinazione che esiste, dentro una cartella aperta, nome vuoto, con `/`, con `.` iniziale, frase vuota o di più righe, «Dove» che non c'è) dicono il motivo", ok and cattivi.len == 0, cattivi & " " & $r.len)
    rec("AC-699", "nessuna cartella creata, registro e `.csc` invariati, nessuna `save`", elenco(wd) == elPrima and readFile(kit / "WORK_REGISTER.md") == regPrima and solo(kit, "*") == cscPrima and azioniLanci(s).count("save") == 0, $elenco(wd) & $azioniLanci(s))
    s.finisci()
    var s2 = sess40(@[kit, wd / "altra" / "x", wd / "b" / "x"], msgCopia(wd, "copia3", "perché") & "|?FINE")
    let r2 = risposte40(s2)
    rec("AC-699", "due cartelle aperte fuori dalla principale con lo stesso nome (`x`): rifiuto che dice i due percorsi, niente scritto",
      r2.len == 1 and r2[0]["fase"].getStr == "errore" and (wd / "altra" / "x") in r2[0]["testo"].getStr and (wd / "b" / "x") in r2[0]["testo"].getStr and "stessa cartella" in r2[0]["testo"].getStr and
      elenco(wd) == elPrima and readFile(kit / "WORK_REGISTER.md") == regPrima and azioniLanci(s2).count("save") == 0, cut($r2, 400))
    s2.finisci()

  # ---- AC-700: tutto o niente
  block:
    let wd = kit40()
    let kit = wd / "kit"
    let cscPrima = solo(kit, "*.csc")
    let regPrima = readFile(kit / "WORK_REGISTER.md")
    let c = primoLiberoReg(kit)
    var s = sess40(@[kit], msgCopia(wd, "copia1", "perché") & "|?FINE", [("BCDD_EDITOR_PROVA_COPIA", "ostacolo:20")])
    let r = risposte40(s)
    rec("AC-700", "con la `save` del ventesimo file rifiutata: nessuna destinazione, nessuna cartella di lavoro, `.csc` d'origine invariati",
      not dirExists(wd / "copia1") and not dirExists(wd / ".copia1.bcdd-copia") and solo(kit, "*.csc") == cscPrima, $elenco(wd))
    rec("AC-700", "il messaggio dice che la copia non è riuscita, che non è stato creato niente e che la decisione D-" & $c & " resta nel registro, dove la riga c'è",
      r.len == 1 and r[0]["fase"].getStr == "errore" and "La copia non è riuscita" in r[0]["testo"].getStr and "Non è stato creato niente in" in r[0]["testo"].getStr and
      ("La decisione D-" & $c & " resta nel registro") in r[0]["testo"].getStr and ("| D-" & $c & " |") in readFile(kit / "WORK_REGISTER.md") and readFile(kit / "WORK_REGISTER.md").startsWith(regPrima), cut($r, 500))
    s.finisci()

  # ---- AC-701: cartella di lavoro rimasta
  block:
    let wd = kit40()
    let kit = wd / "kit"
    createDir(wd / ".copia2.bcdd-copia")
    writeFile(wd / ".copia2.bcdd-copia" / ".bcdd-copia", wd / "copia2\n")
    writeFile(wd / ".copia2.bcdd-copia" / "Resto.csc", "x\n")
    createDir(wd / ".copia3.bcdd-copia")
    writeFile(wd / ".copia3.bcdd-copia" / "Mio.txt", "mio\n")
    var s = sess40(@[kit], msgCopia(wd, "copia2", "perché") & "|" & msgCopia(wd, "copia3", "perché") & "|?FINE")
    let r = risposte40(s)
    rec("AC-701", "con una cartella di lavoro lasciata (con `.bcdd-copia`) la copia successiva la toglie e riesce: destinazione completa, niente `Resto.csc`, nessuna cartella di lavoro",
      r.len == 2 and r[0]["fase"].getStr == "fatto" and not dirExists(wd / ".copia2.bcdd-copia") and solo(wd / "copia2", "*.csc").len == 30 and not fileExists(wd / "copia2" / "Resto.csc") and not fileExists(wd / "copia2" / ".bcdd-copia"), cut($r, 300))
    rec("AC-701", "senza `.bcdd-copia` la copia rifiuta («non è una copia che l'editor ha lasciato a metà») e non tocca la cartella",
      r.len == 2 and r[1]["fase"].getStr == "errore" and "non è una copia che l'editor ha lasciato a metà" in r[1]["testo"].getStr and readFile(wd / ".copia3.bcdd-copia" / "Mio.txt") == "mio\n" and not dirExists(wd / "copia3"), cut($r, 300))
    s.finisci()

  # ---- AC-704: la struttura, le note, i file che non si copiano
  block:
    let wd = kit40()
    let kit = wd / "kit"
    createDir(kit / "sotto")
    createDir(wd / "est" / "esterna")
    for n in ["Sotto1", "Sotto2"]: writeFile(kit / "sotto" / (n & ".csc"), "CSC " & n & " VERSION 0.1\n  PURPOSE \"" & n & "\"\nEND\n")
    writeFile(kit / "sotto" / "Misura.csc", "CSC MisuraSotto VERSION 0.1\n  PURPOSE \"un nome doppio\"\nEND\n")
    writeFile(kit / "sotto" / "nota.txt", "no\n")
    regProva(kit / "sotto", [1])
    writeFile(wd / "est" / "esterna" / "Est1.csc", "CSC Est1 VERSION 0.1\n  PURPOSE \"fuori\"\nEND\n")
    let note = "{ \"forma\": \"bcdd-note\", \"versione\": 1, \"note\": [] }\n"
    writeFile(kit / "Amplificatore.csc.notes.json", note)
    let domQ41 = "{\n  \"forma\": \"bcdd-domande\",\n  \"versione\": 1,\n  \"domande\": []\n}\n"          # il file delle domande tenute segue il .csc
    writeFile(kit / "Amplificatore.csc.domande.json", domQ41)
    writeFile(kit / "Misura.csc.prima", "vecchio\n")
    writeFile(kit / "Misura.csc.giro", "giro\n")
    writeFile(kit / "Misura.csc.dialogo", "dialogo\n")
    writeFile(kit / "README.txt", "no\n")
    writeFile(kit / ".nascosto", "no\n")
    writeFile(kit / "Rotto.csc", "CSC Rotto VERSION 0.1\n  PURPOSE \"\xff\xfe\"\nEND\n")
    var s = sess40(@[kit, kit / "sotto", wd / "est" / "esterna"], msgCopia(wd, "copia4", "struttura") & "|?FINE")
    let r = risposte40(s)
    let dest = wd / "copia4"
    rec("AC-704", "la sottocartella aperta va allo stesso percorso (`sotto/`, con anche il nome doppio `Misura.csc`), quella fuori dalla principale in `esterna/`",
      r.len == 1 and r[0]["fase"].getStr == "fatto" and solo(dest / "sotto", "*.csc").len == 3 and fileExists(dest / "sotto" / "Misura.csc") and fileExists(dest / "esterna" / "Est1.csc") and solo(dest, "*.csc").len == 30, cut($r, 400) & $elenco(dest))
    rec("AC-704", "le note `NOME.csc.notes.json` sono copiate byte per byte", fileExists(dest / "Amplificatore.csc.notes.json") and readFile(dest / "Amplificatore.csc.notes.json") == note, "")
    rec("AC-Q41", "il file delle domande tenute `NOME.csc.domande.json` è copiato byte per byte accanto al `.csc` copiato", fileExists(dest / "Amplificatore.csc.domande.json") and readFile(dest / "Amplificatore.csc.domande.json") == domQ41, "")
    rec("AC-704", "`.prima`, `.giro`, `.dialogo`, i documenti, i file nascosti e i file di altre cartelle non sono copiati",
      not fileExists(dest / "Misura.csc.prima") and not fileExists(dest / "Misura.csc.giro") and not fileExists(dest / "Misura.csc.dialogo") and not fileExists(dest / "README.txt") and not fileExists(dest / ".nascosto") and not fileExists(dest / "sotto" / "nota.txt"), $elenco(dest))
    rec("AC-704", "un file non UTF-8 non è copiato ed è elencato nel messaggio", not fileExists(dest / "Rotto.csc") and r.len == 1 and "Non copiati, perché bcdd non li legge:" in r[0]["testo"].getStr and "Rotto.csc" in r[0]["testo"].getStr, cut($r, 400))
    rec("AC-704", "la sottocartella che aveva un proprio registro riceve un rinvio a quello (`../../kit/sotto/WORK_REGISTER.md`); la copia della principale uno verso `../kit/WORK_REGISTER.md`",
      readFile(dest / "sotto" / "WORK_REGISTER.md") == testoRinvio("../../kit/sotto/WORK_REGISTER.md", "it") and readFile(dest / "WORK_REGISTER.md") == testoRinvio("../kit/WORK_REGISTER.md", "it") and not fileExists(dest / "esterna" / "WORK_REGISTER.md"), "")
    s.finisci()

  # ---- AC-705: «Apri la copia» e «Resta qui»; AC-695: il modulo della pagina
  block:
    let wd = kit40()
    let kit = wd / "kit"
    var s = sess40(@[kit], "`{\"azione\":\"nuova_entita\",\"nome\":\"Nuova1\",\"scopo\":\"prova\"}|" & msgCopia(wd, "copia5", "per aprire") & "|`{\"azione\":\"copia_apri\"}|?cartelle-elenco|?percorso|!b-annulla|~b-annulla|?FINE")
    let q = sondeDi(s)
    rec("AC-705", "«Apri la copia»: le cartelle aperte sono quelle copiate (la destinazione come principale)", q.len >= 3 and "copia5" in q[0] and "kit" notin q[0].replace("copia5", ""), cut($q, 400))
    rec("AC-705", "dopo «Apri la copia» «Torna indietro di un'azione» è spento: non agisce sui file della copia", q.len >= 4 and "spento" in q[2], cut($q, 400))
    s.finisci()
    let wd2 = kit40()
    var s2 = sess40(@[wd2 / "kit"], "`{\"azione\":\"nuova_entita\",\"nome\":\"Nuova1\",\"scopo\":\"prova\"}|" & msgCopia(wd2, "copia5", "per restare") & "|`{\"azione\":\"copia_resta\"}|?cartelle-elenco|!b-annulla|~b-annulla|?FINE")
    let q2 = sondeDi(s2)
    rec("AC-705", "«Resta qui»: l'insieme resta com'era (la cartella d'origine, non la copia) e «Torna indietro» c'è ancora", q2.len >= 3 and "copia5" notin q2[0] and "kit" in q2[0] and "acceso" in q2[1] and "Nuova1" in q2[2], cut($q2, 400))
    s2.finisci()
    # il modulo della pagina, dall'apertura alla copia vera e al «Apri la copia»
    let wd3 = kit40()
    var s3 = sess40(@[wd3 / "kit"], "@b-cartelle|@b-copia|!cp-dove|!cp-nome|!cp-copia|!cp-chi|=cp-frase:Rivedere il banco|?cp-err-frase|!cp-copia|@cp-copia|?cp-esito|?cp-apri|@cp-apri|?cartelle-elenco|?FINE")
    let q3 = sondeDi(s3)
    rec("AC-695", "il modulo propone «Dove» (la cartella che contiene la principale) e il nome (la principale, `-` e la data); «Copia» è spento finché manca la frase; «Chi decide» c'è (c'è un registro)",
      q3.len >= 4 and ("valore=" & wd3) == q3[0].split("acceso ")[^1] and ("valore=kit-" & oggi40) in q3[1] and "spento" in q3[2] and "acceso" in q3[3], cut($q3, 500))
    rec("AC-695", "con la frase il bottone si accende, «Copia» scrive e il modulo dice «Copia creata in …» con «Apri la copia» e «Resta qui»; «Apri la copia» apre la copia",
      q3.len >= 9 and "acceso" in q3[5] and "Copia creata in" in q3[6] and "Decisione registrata: D-" in q3[6] and "Apri la copia" in q3[7] and ("kit-" & oggi40) in q3[8] and dirExists(wd3 / ("kit-" & oggi40)), cut($q3, 800))
    s3.finisci()
    # «Scegli…»: la scelta finta del posto
    let wd4 = kit40()
    createDir(wd4 / "altrove")
    var s4 = sess40(@[wd4 / "kit"], "@b-cartelle|@b-copia|@cp-scegli|!cp-dove|?FINE", [("BCDD_EDITOR_PROVA_CARTELLA", wd4 / "altrove")])
    let q4 = sondeDi(s4)
    rec("AC-695", "«Scegli…» mette nel campo «Dove» la cartella scelta", q4.len >= 1 and ("valore=" & wd4 / "altrove") in q4[0], cut($q4, 300))
    s4.finisci()

  # ---- AC-706: i testi esistono in italiano e in inglese; la suite resta tutta PASS (giudicata dalla riga «controlli:»)
  block:
    var chiaviIt, chiaviEn: seq[string]
    var ling = ""
    for l in readFile(root / "editor" / "pagina" / "testi.js").splitLines:
      if l.startsWith("  \"it\": {"): ling = "it"
      elif l.startsWith("  \"en\": {"): ling = "en"
      let t = l.strip
      if t.startsWith("\"cp_") or t.startsWith("\"b_copia"):
        let k = t[1 ..< t.find('"', 1)]
        if ling == "it": chiaviIt.add k else: chiaviEn.add k
    let attese = @["b_copia", "b_copia_aiuto", "cp_titolo", "cp_dove", "cp_scegli", "cp_nome", "cp_frase", "cp_anteprima", "cp_registro", "cp_senza_registro", "cp_esclusi", "cp_copia", "cp_apri", "cp_resta", "cp_spento_modifica"]
    rec("AC-706", "le chiavi della pagina (`b_copia*`, `cp_*`) sono in `testi.js` in italiano e in inglese, le stesse", attese.allIt(it in chiaviIt and it in chiaviEn) and chiaviIt.sorted == chiaviEn.sorted, $chiaviIt.len & "/" & $chiaviEn.len)
    let tn = readFile(root / "editor" / "edtesti.nim")
    rec("AC-706", "le chiavi del programma (`kCopiaEsiste`, `kCopiaDentro`, `kCopiaNomiUguali`, `kCopiaLavoroEsiste`, `kCopiaFatta`, `kCopiaNonRiuscita`, `kCopiaDecisioneResta`, `kComCopia`, `kComApprovate`, `kRegCopia`) sono nel catalogo, che esige italiano e inglese a compilazione",
      ["kCopiaEsiste", "kCopiaDentro", "kCopiaNomiUguali", "kCopiaLavoroEsiste", "kCopiaFatta", "kCopiaNonRiuscita", "kCopiaDecisioneResta", "kComCopia", "kComApprovate", "kRegCopia"].allIt("voce " & it & "," in tn), "")
    for l in [lgIt, lgEn]:
      lingua = l
      rec("AC-706", "(" & $l & ") `kCopiaFatta` compone i segnaposto: percorso, file, righe e decisione", "$" notin tx(kCopiaFatta, "/p", 3, 5, "D-9") and "D-9" in tx(kCopiaFatta, "/p", 3, 5, "D-9") and "/p" in tx(kCopiaFatta, "/p", 3, 5, "D-9"), "")
    lingua = lgIt


# ==== AC-707..AC-715: «Nuova versione» su più file e l'offerta quando un'azione è bloccata ====
# Mai casi vivi: ogni prova lavora su una cartella nuova con la copia di `prove/f6/kit` (30 `.csc`, 56 righe approvate), un registro di prova e `Misura` approvata
# intera (`ratify … `, come nelle sonde di 21.1). `bcdd refine` non si lancia mai: solo `tests/bcdd_prova` per `ratify` e `check`.
block w41:
  proc kit41(): string =
    ## Una cartella di lavoro nuova con `kit/` (i `.csc` di `prove/f6/kit`, un registro di prova) e `Misura` approvata intera: restituisce `kit/`.
    let wd = newWd0()
    result = wd / "kit"
    createDir(result)
    for f in walkFiles(root / "prove" / "f6" / "kit" / "*.csc"): copyFile(f, result / f.extractFilename)
    regProva(result, [338, 340, 341, 500])
    discard runExe(bcddProva, @["ratify", "Misura.csc", "--dir", ".", "D-500"], result)
  proc sess41(dir, nome, clic: string, extra: openArray[(string, string)] = []): Sess =
    result = nuovaSessione()
    var a = @["--lang", "it", "--dir", dir]
    if nome.len > 0: a.add nome
    result.avviaEditor(a, root, @[("BCDD_EDITOR_PROVA_CLIC", clic)] & @extra)
    discard attendi(result.trace, "sonda Q:FINE", 60)
    sleep(400)
    raccogli(result)
  proc salvataggi41(s: Sess): int = azioniLanci(s).count("save")
  proc caricati41(d: string): seq[(string, JsonNode)] =
    var nomi: seq[string]
    for f in walkFiles(d / "*.csc"): nomi.add f.extractFilename
    nomi.sort()
    for n in nomi: result.add (n, jsonDi(@["--dir", ".", n], d))
  proc blocco41(d, file, nome: string): JsonNode =
    let j = jsonDi(@["--dir", ".", file], d)
    if j == nil: return nil
    for b in j["blocchi"]:
      if b["nome"].getStr == nome and b["tipo"].getStr in ["ENTITY", "CSC"]: return b
  proc nv41(d, file, nome: string): JsonNode =
    ## i dati di «Nuova versione» del blocco, come li dà il modello
    let m = buildBanco("kit", caricati41(d))
    for k in ["entita", "csc"]:
      for v in m[k]:
        if v["nome"].getStr == nome: return v["scheda"]["nv"]
  proc approvate41(d, file: string): int =
    ## le righe `contratto` (e le intestazioni approvate) di un file
    let j = jsonDi(@["--dir", ".", file], d)
    if j == nil: return -1
    for b in j["blocchi"]:
      if b["stato"].getStr == "contratto": inc result
      if b.hasKey("garanzie"):
        for g in b["garanzie"]:
          if g["stato"].getStr == "contratto": inc result
  proc voce41(tipo, nome, file, versione: string, righe: seq[string]): JsonNode =
    %*{"tipo": tipo, "nome": nome, "file": file, "versione": versione, "righe": righe}
  proc tutte41(d, file, nome, tipo: string): JsonNode =
    ## la voce con tutte le righe approvate del blocco e il numero proposto
    let nv = nv41(d, file, nome)
    var ids: seq[string]
    for x in nv["righe"]: ids.add x["id"].getStr
    voce41(tipo, nome, file, nv["proposta"].getStr, ids)
  proc msgNv(frase: string, voci: seq[JsonNode], ripeti: JsonNode = nil): string =
    var j = %*{"azione": "nuova_versione", "frase": frase, "voci": voci}
    if ripeti != nil: j["ripeti"] = ripeti
    "`" & $j
  proc senzaFile(f: Table[string, string], tolti: openArray[string]): Table[string, string] =
    for k, v in f:
      if k notin tolti: result[k] = v
  proc soloCsc(d: string): Table[string, string] =
    for f in walkFiles(d / "*.csc"): result[f.extractFilename] = readFile(f)

  if xvfbOk:
    # ---- AC-707: la sezione «Anche i file collegati» di una Scheda di entità
    block:
      let d = kit41()
      let m = buildBanco("kit", caricati41(d))
      var collegati: seq[string]
      for v in m["entita"]:
        if v["nome"].getStr == "Kit1a":
          for c in v["collegati"]: collegati.add c["nome"].getStr
      rec("AC-707", "nel modello `Kit1a` ha come collegati `Calcolatore1a`, `MicrofonoMisura`, `DirectBox`, `Modalita`, `Misura` e non `SchedaUnica` né `CavoLoop`",
        ["Calcolatore1a", "MicrofonoMisura", "DirectBox", "Modalita", "Misura"].allIt(it in collegati) and "SchedaUnica" notin collegati and "CavoLoop" notin collegati and "Kit1a" notin collegati, $collegati)
      var s = sess41(d, "Kit1a", "?b-versione|@b-versione|?nv-collegati|?scheda-modulo|!v-inc-Kit1a|!v-inc-Misura|!f-versione-Misura|?FINE")
      let q = sondeDi(s)
      rec("AC-707", "la Scheda di `Kit1a` ha «Nuova versione»; il modulo ha la sezione «Anche i file collegati» con le voci e i file, non le entità senza righe approvate",
        q.len >= 6 and "Nuova versione" in q[0] and "Anche i file collegati" in q[1] and "Calcolatore1a" in q[2] and "DirectBox" in q[2] and "Misura" in q[2] and "Modalita" in q[2] and "MicrofonoMisura.csc" in q[2] and
        "SchedaUnica" notin q[2] and "CavoLoop" notin q[2], cut($q, 600))
      rec("AC-707", "`Kit1a` è inclusa, le altre no; il numero della versione è precompilato", q.len >= 6 and "scelto=true" in q[3] and "scelto=false" in q[4] and "valore=0.2" in q[5], cut($q, 400))
      s.finisci()

    # ---- AC-708: Nuova versione di tre file con «Tutte le righe approvate»: tre save, ciascuno col proprio commento e il proprio numero
    let tre = ["Kit1a.csc", "MicrofonoMisura.csc", "Misura.csc"]
    block:
      let d = kit41()
      let prima = soloCsc(d)
      let vK = tutte41(d, "Kit1a.csc", "Kit1a", "entita")
      let vM = tutte41(d, "MicrofonoMisura.csc", "MicrofonoMisura", "entita")
      let vS = tutte41(d, "Misura.csc", "Misura", "csc")
      let nvS = nv41(d, "Misura.csc", "Misura")
      var s = sess41(d, "Kit1a", msgNv("Per la prova al banco", @[vK, vM, vS]) & "|?esito|?FINE")
      let q = sondeDi(s)
      let dopo = soloCsc(d)
      rec("AC-708", "tre save, una per file, e l'esito dice i tre file", salvataggi41(s) == 3 and q.len >= 1 and "Scritti i file: Kit1a.csc, MicrofonoMisura.csc, Misura.csc" in q[0], $azioniLanci(s) & cut($q, 300))
      var commenti = true
      var numeri = true
      for (f, v) in [("Kit1a.csc", vK), ("MicrofonoMisura.csc", vM), ("Misura.csc", vS)]:
        let righeF = dopo[f].splitLines()
        let k = righeF.find("-- VERSION " & v["versione"].getStr & ": Per la prova al banco")
        if k < 0 or k + 1 >= righeF.len or not righeF[k + 1].contains("VERSION " & v["versione"].getStr): commenti = false
        if prima[f].contains("VERSION " & v["versione"].getStr & "\n"): numeri = false
      rec("AC-708", "ogni file ha sopra l'intestazione il proprio `-- VERSION x: frase` con il proprio numero (Kit1a, MicrofonoMisura e Misura hanno numeri diversi dall'ultima versione)", commenti and numeri, cut(dopo["Misura.csc"], 400))
      rec("AC-708", "in nessuno dei tre restano righe `contratto`, e per Misura neppure l'intestazione approvata",
        tre.allIt(approvate41(d, it) == 0) and nvS["intestazione"].getBool, $tre.mapIt(approvate41(d, it)))
      rec("AC-708", "gli altri file sono invariati byte per byte", senzaFile(dopo, tre) == senzaFile(prima, tre) and dopo.len == prima.len, "")
      s.finisci()

    # due blocchi nello stesso file: una sola save, composti dal fondo, ciascuno col proprio commento e numero
    block:
      let d = newWd0()
      writeFile(d / "Due.csc", "ENTITY Alfa VERSION 0.1\n  PURPOSE \"Prima\"\n  OFFERS Beta\n  GUARANTEE g1 STATUS RATIFIED BY D-9: VERBAL \"Una promessa\"\n                VERIFY BY JUDGEMENT \"l'operatore\"\nEND\n\n" &
        "CSC Beta VERSION 0.4\n  PURPOSE \"Seconda\"\n  EVENT IN premuto\n  GUARANTEE b1 STATUS RATIFIED BY D-9: VERBAL \"Un'altra promessa\"\n                VERIFY BY JUDGEMENT \"l'operatore\"\nEND\n")
      let prima = soloCsc(d)
      var s = sess41(d, "Alfa", msgNv("Per la prova", @[voce41("entita", "Alfa", "Due.csc", "0.2", @["g1"]), voce41("csc", "Beta", "Due.csc", "0.5", @["b1"])]) & "|?esito|?FINE")
      let q = sondeDi(s)
      let atteso = prima["Due.csc"].replace("ENTITY Alfa VERSION 0.1", "-- VERSION 0.2: Per la prova\nENTITY Alfa VERSION 0.2").replace("CSC Beta VERSION 0.4", "-- VERSION 0.5: Per la prova\nCSC Beta VERSION 0.5").replace("STATUS RATIFIED BY D-9", "STATUS HYPOTHESIS")
      rec("AC-708", "due blocchi dello stesso file (un'entità e un connettore): una sola save, il testo è l'originale con i due commenti, i due numeri e le due righe rimesse da approvare",
        salvataggi41(s) == 1 and soloCsc(d)["Due.csc"] == atteso and approvate41(d, "Due.csc") == 0, cut(soloCsc(d)["Due.csc"], 500) & cut($q, 200))
      s.finisci()

    # ---- AC-709: i rifiuti non scrivono niente, nemmeno i file che vengono prima nell'ordine
    block:
      let d = kit41()
      let prima = soloCsc(d)
      let vK = tutte41(d, "Kit1a.csc", "Kit1a", "entita")
      let vS = tutte41(d, "Misura.csc", "Misura", "csc")
      var vSuguale = vS
      vSuguale["versione"] = %"0.1"
      var s = sess41(d, "Kit1a", "@b-versione|!v-inc-Kit1a|@v-inc-Kit1a|!v-inc-Kit1a|=f-frase:x|@f-ok|?e-f-frase|?FINE")
      let q = sondeDi(s)
      rec("AC-709", "nessuna voce inclusa: il modulo lo dice sul campo e non invia niente; nessuna save, nessun file cambiato",
        q.len >= 4 and "scelto=true" in q[0] and "scelto=false" in q[1] and "Includere almeno un file." in q[2] and salvataggi41(s) == 0 and soloCsc(d) == prima, cut($q, 300))
      s.finisci()
      var s2 = sess41(d, "Kit1a", msgNv("Una frase", @[vK, vSuguale]) & "|?esito|" & msgNv("", @[vK, vS]) & "|?esito|?FINE")
      let q2 = sondeDi(s2)
      rec("AC-709", "un numero uguale a quello di adesso (Misura 0.1) in una voce, con Kit1a valida prima: rifiuto che nomina il blocco, nessuna save, nessun file cambiato",
        q2.len >= 2 and "Misura: " in q2[0] and "0.1" in q2[0] and salvataggi41(s2) == 0 and soloCsc(d) == prima, cut($q2, 300))
      rec("AC-709", "frase vuota: rifiuto, nessuna save, nessun file cambiato", q2.len >= 2 and "Non riuscito" in q2[1] and salvataggi41(s2) == 0 and soloCsc(d) == prima, cut($q2, 300))
      s2.finisci()
      let d3 = kit41()
      let prima3 = soloCsc(d3)
      let cambiato = prima3["Misura.csc"] & "-- cambiato fuori\n"
      var s3 = sess41(d3, "Kit1a", msgNv("Una frase", @[tutte41(d3, "Kit1a.csc", "Kit1a", "entita"), tutte41(d3, "Misura.csc", "Misura", "csc")]) & "|?esito|?FINE",
        [("BCDD_EDITOR_PROVA_PRIMA", (d3 / "Misura.csc") & "|" & cambiato.replace("\n", "\\n"))])
      let q3 = sondeDi(s3)
      rec("AC-709", "un file cambiato fuori dopo il caricamento (Misura): nessun file scritto, neppure Kit1a che viene prima; Misura resta quella del gancio",
        q3.len >= 1 and "cambiato dopo che l'hai letto" in q3[0] and salvataggi41(s3) == 0 and soloCsc(d3)["Kit1a.csc"] == prima3["Kit1a.csc"] and soloCsc(d3)["Misura.csc"] == cambiato, cut($q3, 300))
      s3.finisci()

    # ---- AC-710: tutto o niente
    block:
      let d = kit41()
      let prima = soloCsc(d)
      var s = sess41(d, "Kit1a", msgNv("Una frase", @[tutte41(d, "Kit1a.csc", "Kit1a", "entita"), tutte41(d, "MicrofonoMisura.csc", "MicrofonoMisura", "entita"), tutte41(d, "Misura.csc", "Misura", "csc")]) & "|?esito|?FINE",
        [("BCDD_EDITOR_PROVA_NV", "ostacolo:2")])
      let q = sondeDi(s)
      let dopo = soloCsc(d)
      rec("AC-710", "con la save del secondo file rifiutata il primo torna com'era byte per byte (righe approvate comprese), senza `.prima`",
        dopo["Kit1a.csc"] == prima["Kit1a.csc"] and not fileExists(d / "Kit1a.csc.prima") and approvate41(d, "Kit1a.csc") == 5, cut($q, 300))
      rec("AC-710", "il secondo file è quello cambiato fuori dal gancio, il terzo non è stato scritto", dopo["MicrofonoMisura.csc"] == prima["MicrofonoMisura.csc"] & "\n" and dopo["Misura.csc"] == prima["Misura.csc"], "")
      rec("AC-710", "il messaggio dice che i file già scritti sono stati rimessi (`kRimessiScritti`)", q.len >= 1 and "Non riuscito" in q[0] and "Ho rimesso com'erano i file già scritti" in q[0], cut($q, 400))
      rec("AC-710", "il rimettere è un `save --undo`: due save e un undo", righe(s.lanci).filterIt(it.startsWith("save ") and " --undo " in it).len == 1 and salvataggi41(s) == 3, $righe(s.lanci))
      s.finisci()

    # ---- AC-711: «Torna indietro di un'azione» rimette tutti i file, o nessuno
    block:
      let d = kit41()
      let prima = soloCsc(d)
      let voci = @[tutte41(d, "Kit1a.csc", "Kit1a", "entita"), tutte41(d, "MicrofonoMisura.csc", "MicrofonoMisura", "entita"), tutte41(d, "Misura.csc", "Misura", "csc")]
      var s = sess41(d, "Kit1a", msgNv("Una frase", voci) & "|~b-annulla|@b-annulla|@f-ok|?esito|?FINE")
      let q = sondeDi(s)
      rec("AC-711", "con un solo clic (e la conferma) i tre file tornano com'erano byte per byte; le `.prima` non ci sono più",
        soloCsc(d) == prima and tre.allIt(not fileExists(d / (it & ".prima"))), cut($q, 300))
      rec("AC-711", "il pulsante dice nel titolo «Nuova versione di 3 file» e i lanci sono tre scritture e tre `save --undo`",
        q.len >= 1 and "Nuova versione di 3 file" in q[0] and salvataggi41(s) == 6 and righe(s.lanci).filterIt(it.startsWith("save ") and " --undo " in it).len == 3, cut($q, 200) & $righe(s.lanci))
      s.finisci()
      let d2 = kit41()
      let prima2 = soloCsc(d2)
      var s2 = sess41(d2, "Kit1a", msgNv("Una frase", voci) & "|@b-annulla|@f-ok|?esito|?FINE", [("BCDD_EDITOR_PROVA_NV", "dopo:MicrofonoMisura.csc")])
      let q2 = sondeDi(s2)
      let dopo2 = soloCsc(d2)
      rec("AC-711", "con uno dei tre file cambiato fuori dopo l'azione non si rimette nessuno dei tre e il messaggio lo dice",
        q2.len >= 1 and "Non riuscito" in q2[0] and "MicrofonoMisura.csc" in q2[0] and dopo2["Kit1a.csc"] != prima2["Kit1a.csc"] and dopo2["Misura.csc"] != prima2["Misura.csc"] and
        righe(s2.lanci).filterIt(it.startsWith("save ") and " --undo " in it).len == 0, cut($q2, 400))
      s2.finisci()

    # ---- AC-712: Togli l'entità con righe approvate nei contenitori: tutti i bloccanti, l'offerta, il modulo, poi riesce
    block:
      let d = kit41()
      let prima = soloCsc(d)
      var s = sess41(d, "CavoLoop", "@b-togli-entita|?f-frase|?nb-offerta|@nb-offerta|!v-inc-Kit1a|!v-inc-Kit1b|!v-tutte-Kit1a|!v-tutte-Kit1b|?nv-blocca|?FINE")
      let q = sondeDi(s)
      rec("AC-712", "Togli l'entità `CavoLoop`: il rifiuto elenca `Kit1a` e `Kit1b` e il bottone dice «Nuova versione di questi 2 file…»",
        q.len >= 3 and "Kit1a" in q[0] and "Kit1b" in q[0] and "righe approvate" in q[0] and "Nuova versione di questi 2 file…" in q[1], cut($q, 400))
      rec("AC-712", "il modulo si apre con le due voci incluse, tutte le righe scelte, e senza avviso (con queste scelte l'azione si sblocca)",
        q.len >= 8 and "scelto=true" in q[2] and "scelto=true" in q[3] and "scelto=true" in q[4] and "scelto=true" in q[5] and q[6].endsWith(" ") , cut($q, 500))
      s.finisci()
      var s2 = sess41(d, "CavoLoop", "@b-togli-entita|@nb-offerta|=f-frase:Per togliere CavoLoop|@f-ok|?esito|@b-togli-entita|?f-frase|@f-ok|?esito|?FINE")
      let q2 = sondeDi(s2)
      rec("AC-712", "dopo la scrittura l'esito dice «Ora si può ripetere: togliere l'entità CavoLoop.»; Kit1a e Kit1b non hanno più righe approvate; gli altri file invariati",
        q2.len >= 2 and "Ora si può ripetere: togliere l'entità CavoLoop." in q2[0] and approvate41(d, "Kit1a.csc") == 0 and approvate41(d, "Kit1b.csc") == 0 and
        senzaFile(soloCsc(d), ["Kit1a.csc", "Kit1b.csc", "CavoLoop.csc"]) == senzaFile(prima, ["Kit1a.csc", "Kit1b.csc", "CavoLoop.csc"]), cut($q2, 500))
      rec("AC-712", "ripetuta l'azione (con la conferma dell'elenco delle parti) Togli l'entità `CavoLoop` riesce: il file è tolto e le parti `loop` non ci sono più",
        not fileExists(d / "CavoLoop.csc") and fileExists(d / "CavoLoop.csc.prima") and ": CavoLoop" notin soloCsc(d)["Kit1a.csc"] and ": CavoLoop" notin soloCsc(d)["Kit1b.csc"],
        soloCsc(d)["Kit1a.csc"].splitLines.filterIt("CavoLoop" in it).join(" / "))
      s2.finisci()
      # con `Calcolatore1a` (righe approvate, parte comune di `Kit1a`): il rifiuto elenca `Calcolatore1a` e `Kit1a`
      let d3 = kit41()
      var s3 = sess41(d3, "Calcolatore1a", "@b-togli-entita|?f-frase|?nb-offerta|?FINE")
      let q3 = sondeDi(s3)
      rec("AC-712", "con `Calcolatore1a` il rifiuto elenca `Calcolatore1a` e `Kit1a`", q3.len >= 2 and "Calcolatore1a, Kit1a" in q3[0] and "Nuova versione di questi 2 file…" in q3[1], cut($q3, 400))
      s3.finisci()

    # ---- AC-713: Rinomina di un connettore approvato: l'offerta, il modulo con la voce, e dopo la scrittura `bcdd rename --dry-run` non ha più bloccanti
    block:
      let d = kit41()
      let ren = runExe(bcddProva, @["rename", "Misura.csc", "--dir", ".", "--dry-run", "--json", "csc", "Misura", "Misurazione"], d)
      var bloccantiPrima = -1
      try: bloccantiPrima = parseJson(ren.output)["bloccanti"].len
      except CatchableError: discard
      rec("AC-713", "prima: `bcdd rename --dry-run` rifiuta con dei bloccanti, tutti in `Misura.csc`", bloccantiPrima > 0 and ren.output.count("Misura.csc") >= bloccantiPrima, cut(ren.output, 300))
      var s = sess41(d, "Kit1a", "#c-Misura|?scheda-nome|@b-rinomina|?f-rin-nome|=f-rin-nome:Misurazione|@rin-mostra|?rin-esito|?rin-approvato|?rin-versione|@rin-versione|?scheda-modulo|!v-sel-mi1|=f-frase:Per rinominare|@f-ok|?esito|?FINE")
      let q = sondeDi(s)
      rec("AC-713", "l'offerta è «Nuova versione di Misura.csc…» e apre il modulo con la sola voce `Misura` e le righe approvate con una loro decisione già scelte (dopo l'intestazione vale «il blocco ha righe approvate», B1 c)",
        q.len >= 8 and "Nuova versione di Misura.csc…" in q[4] and "Nuova versione di Misura" in q[5] and "scelto=true" in q[6] and "Anche i file collegati" notin q[5], cut($q[min(6, q.len - 1) .. ^1], 700))
      let r2 = runExe(bcddProva, @["rename", "Misura.csc", "--dir", ".", "--dry-run", "--json", "csc", "Misura", "Misurazione"], d)
      rec("AC-713", "dopo la scrittura: l'esito dice «Ora si può ripetere: rinominare Misura in Misurazione.» e `bcdd rename --dry-run` non riporta più bloccanti",
        q.len >= 8 and "Ora si può ripetere: rinominare Misura in Misurazione." in q[7] and r2.code == 0 and "\"bloccanti\": []" in r2.output.replace("\"bloccanti\":[]", "\"bloccanti\": []"), "codice " & $r2.code & "; errore: " & cut(r2.errout, 300) & "; uscita: " & cut(r2.output, 400) & "; esito: " & (if q.len >= 8: cut(q[7], 200) else: "assente"))
      s.finisci()

      # Scollega non è mai bloccata: nessuna offerta, né nel messaggio né nel modulo (`scollega_passaggio` di `Misura` dalla parte `computer` di `Kit1a`)
      let d2 = kit41()
      let kitA = readFile(d2 / "Kit1a.csc")
      let rigaOf = kitA.splitLines().find("  OFFERS Misura") + 1
      var s2 = sess41(d2, "Kit1a", "`" & $(%*{"azione": "scollega_passaggio", "entita": "Kit1a", "csc": "Misura", "lato": "OFFERS", "parte": "computer", "riga": $rigaOf}) & "|?esito|?nb-offerta|?FINE")
      let q2 = sondeDi(s2)
      rec("AC-713", "Scollega non mostra mai l'offerta: l'esito non ha «Nuova versione di…» e il bottone dell'offerta non c'è",
        rigaOf > 1 and q2.len >= 2 and "Nuova versione di" notin q2[0] and "assente" in q2[1], cut($q2, 300))
      s2.finisci()

    # ---- AC-714: righe che «Nuova versione» non rimette (NB4); l'avviso del modulo quando l'azione resterebbe bloccata (NB3)
    block:
      # un `BINDING` approvato (riga `BIND` approvata) blocca la rinomina del connettore: l'offerta non c'è e il messaggio nomina la riga da rimettere a mano
      let wd = newWd0()
      let d = wd / "luce"
      createDir(d)
      for f in walkFiles(root / "prove" / "rinomina" / "sintetica" / "luce" / "*.csc"): copyFile(f, d / f.extractFilename)
      writeFile(d / "Luce.csc", readFile(d / "Luce.csc").replace("BINDING Luce VERSION 0.1\n  STATUS HYPOTHESIS", "BINDING Luce VERSION 0.1\n  STATUS RATIFIED BY D-9"))
      let prima = soloCsc(d)
      var s = sess41(d, "LuceScale", "#c-Luce|@b-rinomina|=f-rin-nome:Lampadina|@rin-mostra|?rin-approvato|?rin-bloccanti|!rin-versione|?rin-versione-mano|?FINE")
      let q = sondeDi(s)
      rec("AC-714", "con una riga `BIND` approvata che blocca: nessun bottone «Nuova versione…»; il messaggio dice che le righe vanno rimesse a mano e nomina il file e la riga",
        q.len >= 4 and "assente" in q[2] and "Vanno rimesse a mano nel file" in q[3] and "Luce.csc:" in q[3] and salvataggi41(s) == 0 and soloCsc(d) == prima, cut($q, 600))
      s.finisci()
      # Togli `CavoLoop`: togliendo una delle righe scelte (o un file) il modulo avverte che l'azione resterebbe bloccata
      let dk = kit41()
      var s2 = sess41(dk, "CavoLoop", "@b-togli-entita|@nb-offerta|?nv-blocca|@v-sel-Kit1a-a1|?nv-blocca|@v-sel-Kit1a-a1|?nv-blocca|@v-inc-Kit1b|?nv-blocca|?FINE")
      let q2 = sondeDi(s2)
      rec("AC-714", "il modulo avverte «Con queste scelte Togli l'entità CavoLoop resta bloccata da: Kit1a» togliendo una riga scelta; l'avviso sparisce rimettendola; con Kit1b non inclusa dice Kit1b",
        q2.len >= 4 and q2[0].endsWith(" ") and "resta bloccata da: Kit1a" in q2[1] and "Togli l'entità CavoLoop" in q2[1] and q2[2].endsWith(" ") and "resta bloccata da: Kit1b" in q2[3], cut($q2, 600))
      s2.finisci()

    # ---- AC-714: l'offerta vale anche per Porta fuori, Sposta in, Ordine delle parti e Togli il connettore (un file solo)
    block:
      let d = kit41()
      let prima = soloCsc(d)
      var s = sess41(d, "Kit1a", "@t-dentro|#p-computer|@b-porta-fuori|?f-frase|?nb-offerta|@nb-offerta|!v-sel-a1|!v-sel-am2|?FINE")
      let q = sondeDi(s)
      rec("AC-714", "Porta fuori da `Kit1a` (righe approvate): il rifiuto porta «Nuova versione di Kit1a.csc…», che apre il modulo con tutte le righe scelte",
        q.len >= 3 and "ha righe approvate" in q[0] and "Nuova versione di Kit1a.csc…" in q[1] and "scelto=true" in q[2] and "scelto=true" in q[3] and salvataggi41(s) == 0 and soloCsc(d) == prima, cut($q, 500))
      s.finisci()
      var s2 = sess41(d, "Kit1a", "@t-dentro|#p-computer|@b-sposta|?f-frase|?nb-offerta|?FINE")
      let q2 = sondeDi(s2)
      rec("AC-714", "Sposta in da `Kit1a`: stessa offerta", q2.len >= 2 and "ha righe approvate" in q2[0] and "Nuova versione di Kit1a.csc…" in q2[1], cut($q2, 500))
      s2.finisci()
      # Ordine delle parti: il rifiuto è del programma e porta `offerta` nell'esito
      let kitA = readFile(d / "Kit1a.csc").splitLines()
      let rigaP = kitA.find("    scheda    : SchedaUnica") + 1
      var s3 = sess41(d, "Kit1a", "`" & $(%*{"azione": "sposta_parte", "entita": "Kit1a", "parte": "scheda", "verso": "prima", "riga": $rigaP}) & "|?esito|?nb-offerta|@nb-offerta|?scheda-modulo|?FINE")
      let q3 = sondeDi(s3)
      rec("AC-714", "Ordine delle parti di `Kit1a`: il rifiuto del programma («l'ordine delle parti non si può cambiare») porta il bottone dell'offerta, che apre il modulo",
        rigaP > 1 and q3.len >= 3 and "l'ordine delle parti non si può cambiare" in q3[0] and "Nuova versione di Kit1a.csc…" in q3[1] and "Nuova versione di Kit1a" in q3[2] and salvataggi41(s3) == 0, cut($q3, 500))
      s3.finisci()

    # Togli il connettore (un file solo): un connettore approvato che nessuna entità nomina
    block:
      let d = newWd0()
      writeFile(d / "Solo.csc", "CSC Solo VERSION 0.1\n  PURPOSE \"Un connettore di prova\"\n  EVENT IN premuto\n  GUARANTEE s1 STATUS RATIFIED BY D-9: VERBAL \"Una promessa di prova\"\n                VERIFY BY JUDGEMENT \"l'operatore\"\nEND\n")
      writeFile(d / "Ent.csc", "ENTITY Ent VERSION 0.1\n  PURPOSE \"Un'entità di prova\"\nEND\n")
      let prima = soloCsc(d)
      var s = sess41(d, "", "#alb:@csc|#alb:@csc/Solo|@b-togli-csc|?f-frase|?nb-offerta|@nb-offerta|!v-sel-s1|?FINE")
      let q = sondeDi(s)
      rec("AC-714", "Togli il connettore approvato `Solo`: il rifiuto porta «Nuova versione di Solo.csc…», che apre il modulo con la riga scelta",
        q.len >= 4 and "ha righe approvate" in q[0] and "Nuova versione di Solo.csc…" in q[1] and "scelto=true" in q[2] and salvataggi41(s) == 0 and soloCsc(d) == prima, cut($q, 500))
      s.finisci()

  # ---- AC-715: i testi di 21.7 esistono in italiano e in inglese; la suite resta tutta PASS (giudicata dalla riga «controlli:»)
  block:
    var chiaviIt, chiaviEn: seq[string]
    var ling = ""
    for l in readFile(root / "editor" / "pagina" / "testi.js").splitLines:
      if l.startsWith("  \"it\": {"): ling = "it"
      elif l.startsWith("  \"en\": {"): ling = "en"
      let t = l.strip
      if t.startsWith("\"nv_") or t.startsWith("\"nb_") or t.startsWith("\"versione_nota_n\""):
        let k = t[1 ..< t.find('"', 1)]
        if ling == "it": chiaviIt.add k else: chiaviEn.add k
    let attese = @["nv_collegati", "nv_collegati_aiuto", "nv_includi", "nv_tutte", "nv_resta_bloccata", "nb_offerta_n", "nb_offerta_1", "nv_titolo_n", "nv_nessuna_voce", "nb_a_mano", "nb_togli_bloccata", "nb_az_ordine", "nb_az_rinomina", "versione_nota_n"]
    rec("AC-715", "le chiavi della pagina (`nv_*`, `nb_*`) sono in `testi.js` in italiano e in inglese, le stesse", attese.allIt(it in chiaviIt and it in chiaviEn) and chiaviIt.sorted == chiaviEn.sorted, $chiaviIt.len & "/" & $chiaviEn.len)
    let tn = readFile(root / "editor" / "edtesti.nim")
    let chiaviK = ["kDNuovaVersioneN", "kRipetiAzione", "kBloccantiAMano", "kTogliBloccataDa", "kRipTogliEntita", "kRipTogliCsc", "kRipSposta", "kRipPortaFuori", "kRipOrdine", "kRipRinomina"]
    rec("AC-715", "le chiavi del programma (`kDNuovaVersioneN`, `kRipetiAzione`, `kBloccantiAMano`, `kTogliBloccataDa` e le frasi di `kRip*`) sono nel catalogo, che esige italiano e inglese a compilazione",
      chiaviK.allIt("voce " & it & "," in tn), "")
    for l in [lgIt, lgEn]:
      lingua = l
      rec("AC-715", "(" & $l & ") i testi del programma si compongono con i segnaposto: nessun `$` rimasto, gli argomenti ci sono",
        "$" notin tx(kTogliBloccataDa, "CavoLoop", "Kit1a, Kit1b") and "Kit1b" in tx(kTogliBloccataDa, "CavoLoop", "Kit1a, Kit1b") and "3" in tx(kDNuovaVersioneN, "3") and
        "$" notin tx(kRipetiAzione, tx(kRipRinomina, "A", "B")) and "A" in tx(kRipetiAzione, tx(kRipRinomina, "A", "B")) and "$" notin tx(kBloccantiAMano, "Luce.csc:15"), "")
    lingua = lgIt


# ==== AC-724..AC-731: riga proposta non valida per intero, «Modifica e accetta», voci «Da giudicare» ====
# Solo `tests/bcdd_prova`, `tests/bcdd-editor_prova` e l'LLM finto (`prove/f2/ULlmFinto.sh`): mai il `bcdd` di release, mai l'LLM vero.
block w42:
  let rf = root / "prove" / "f2" / "refine"
  let fintoLlm = root / "prove" / "f2" / "ULlmFinto.sh"
  let lungaOrig = rf / "risposte" / "w42_lunga.json"
  # W-48: il limite è 500; la fissa da 471 caratteri (usata anche da tbcdd) ora è valida: si prova con una copia temporanea da 501
  let lunga = getTempDir() / "w48_editor_501.json"
  block:
    var j = parseJson(readFile(lungaOrig))
    let base = j["proposte"][1]["verifica_testo"].getStr
    j["proposte"][1]["verifica_testo"] = %(base & "x".repeat(501 - base.len))
    writeFile(lunga, $j)
  let lampada42 = "ENTITY Lampada VERSION 0.1\n  PURPOSE \"La lampada\"\n  OFFERS Luce\nEND\n"
  proc cartella42(file = "Luce.csc"): string =
    result = newWd0()
    copyFile(rf / file, result / file)
    writeFile(result / "Lampada.csc", lampada42)
  proc env42(s: Sess, risposta: string): seq[(string, string)] =
    createDir s.dir / "aux"
    @[("BCDD_LLM", fintoLlm), ("BCDD_ATTESA_LLM", "30"), ("BCDD_ORA", "2026-10-16T18:00:00+02:00"), ("BCDD_REGISTRO", s.dir / "chiamate.tsv"),
      ("BCDD_FINTO_CONTA", s.dir / "aux" / "conta"), ("BCDD_FINTO_RISPOSTA", risposta), ("BCDD_FINTO_RISPOSTA_2", risposta)]
  proc sonde42(s: Sess): seq[string] = leggiSe(s.trace).splitLines().filterIt("sonda Q:" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])
  proc lancia42(d, clic: string, risposta: string, attesaPagina = "sonda Q:FINE", nome = "Lampada", prepara: proc (s: Sess) = nil): Sess =
    result = nuovaSessione()
    if prepara != nil: prepara(result)
    result.avviaEditor(@["--dir", d, nome], root, env42(result, risposta) & @[("BCDD_EDITOR_PROVA_CLIC", clic)])
    discard attendi(result.trace, attesaPagina, 60)
    sleep(400)
    raccogli(result)
  proc oracolo42(d, risposta: string, accettate, corrette: JsonNode) =
    ## lo stesso giro a mano con `bcdd_prova`: tempo 1, poi il tempo 3 con le accettate e le corrette (l'oracolo dei file scritti dalla finestra)
    let env = envPulito(@[("BCDD_LLM", fintoLlm), ("BCDD_ATTESA_LLM", "30"), ("BCDD_ORA", "2026-10-16T18:00:00+02:00"), ("BCDD_FINTO_RISPOSTA", risposta)])
    discard runExe(bcddProva, @["refine", "--json", "Luce.csc", "--csc", "Luce", "--modello", "veloce"], d, env)
    let p = startProcess(bcddProva, workingDir = d, args = @["refine", "--json", "--accept", "Luce.csc"], env = env, options = {})
    var ing = %*{"accettate": accettate}
    if corrette != nil and corrette.len > 0: ing["corrette"] = corrette
    p.inputStream.write($ing)
    p.inputStream.close()
    discard p.outputStream.readAll()
    discard p.waitForExit()
    p.close()
  proc lanciRefine42(s: Sess): seq[string] = righe(s.lanci).filterIt(it.startsWith("refine "))
  let lungaJ = parseJson(readFile(lunga))
  let verLunga = lungaJ["proposte"][1]["verifica_testo"].getStr           # 501 caratteri nella risposta (copia temporanea); bcdd la manda intera in `verifica_testo_intero`
  let corta = "l'operatore, con un cronometro"

  # ---- AC-724 (W42-9): la riga non valida si vede per intero, col campo che sfora segnato
  block:
    let d = cartella42()
    var s2 = lancia42(d, "#c-Luce|@b-completa|?scheda-completa|?c-int-p2-verifica_testo|?c-lung-p2|?FINE", lunga)
    let q = sonde42(s2)
    rec("AC-724", "tre carte: una valida e due scartate; la frase e la verifica della scartata per la lunghezza sono per intero, senza «…»",
      q.len >= 4 and q[0].count("Riga proposta") == 3 and verLunga in q[0] and "…" notin q[0], cut($q, 500))
    rec("AC-724", "il campo che sfora è `verifica_testo` e vale 501 caratteri esatti", q.len >= 4 and q[1].len > 0 and q[1].endsWith(verLunga) and verLunga.len == 501, $q.len)
    rec("AC-724", "la nota dice «501 caratteri, al più 500»; la proposta scartata per un altro motivo (id già usato) non ha nota di lunghezza",
      q.len >= 4 and "501 caratteri, al più 500" in q[2], cut($q, 500))
    rec("AC-724", "la ragione ha le parole della pagina («Questa riga proposta non si può accettare così. Motivo: …»)", q.len >= 1 and "Questa riga proposta non si può accettare così. Motivo:" in q[0], cut($q, 400))
    s2.finisci()

  # ---- AC-725 (W42-10): il modulo «Modifica e accetta»
  block:
    let d = cartella42()
    let x501 = "x".repeat(501)
    let x500 = "x".repeat(500)
    let clic = "#c-Luce|@b-completa|@c-mod-p2|?c-modulo-p2|!c-ok-p2|=c-m-p2-verifica_testo:" & x501 & "|!c-ok-p2|=c-m-p2-verifica_testo:" & x500 & "|!c-ok-p2|" &
      "@c-annulla-p2|?c-modulo-p2|?c-int-p2-verifica_testo|?FINE"
    var s = lancia42(d, clic, lunga)
    let q = sonde42(s)
    rec("AC-725", "il modulo si apre compilato, con l'id («Nome breve: g2b») e la riga che precisa («Precisa la promessa g2») non modificabili",
      q.len >= 7 and "Nome breve: g2b (non si cambia)" in q[0] and "Precisa la promessa g2 (non si cambia)" in q[0] and "Accetta questa riga" in q[0] and "Annulla" in q[0], cut($q, 500))
    rec("AC-725", "con la verifica di 501 caratteri (la riga com'è e un testo da 501) «Accetta questa riga» è spento; con 500 si accende",
      q.len >= 7 and q[1] == "c-ok-p2 spento" and q[2] == "c-ok-p2 spento" and q[3] == "c-ok-p2 acceso", $q)
    rec("AC-725", "Annulla chiude il modulo e la proposta è com'era (la verifica intera di 501 caratteri)", q.len >= 7 and "assente" in q[4] and q[5].endsWith(verLunga), cut($q, 400))
    s.finisci()

  # ---- AC-726 (W42-11): un giro completo, il file è quello dell'oracolo; «Torna indietro» rimette tutto
  block:
    let d = cartella42()
    let o = cartella42()
    let clic = "#c-Luce|@b-completa|@c-acc-p1|@c-mod-p2|=c-m-p2-verifica_testo:" & corta & "|@c-ok-p2|@c-sca-p3|?scheda-completa|@c-scrivi|?FINE"
    var s = lancia42(d, clic, lunga, "pagina 3")
    let q = sonde42(s)
    oracolo42(o, lunga, %*["p1"], %*[{"n": "p2", "testo": lungaJ["proposte"][1]["testo"].getStr, "verifica": "JUDGEMENT", "verifica_testo": corta}])
    rec("AC-726", "la riga corretta mostra le righe come diventeranno e la nota «modificata»; «Scrivi le righe accettate» conta 2 righe",
      q.len >= 1 and "modificata" in q[0] and "da te" notin q[0] and "2 righe accettate" in q[0] and "VERIFY BY JUDGEMENT \"" & corta & "\"" in q[0], cut($q, 600))
    rec("AC-726", "Luce.csc scritto dalla finestra è quello dell'oracolo (`bcdd_prova refine` a mano), riga per riga; il dialogo pure",
      leggiSe(d / "Luce.csc").splitLines() == leggiSe(o / "Luce.csc").splitLines() and leggiSe(d / "Luce.csc.dialogo") == leggiSe(o / "Luce.csc.dialogo") and
      "g2b DETAILS g2" in leggiSe(d / "Luce.csc") and "g2a DETAILS g2" in leggiSe(d / "Luce.csc") and "Un'altra frase" notin leggiSe(d / "Luce.csc"), cut(leggiSe(d / "Luce.csc"), 900))
    rec("AC-726", "il tempo 3 è uno solo (`--accept`), nessun save; il file ha la verifica corta, non quella di 501 caratteri", lanciRefine42(s).len == 2 and lanciRefine42(s)[1].endsWith("--json --accept Luce.csc") and azioniLanci(s).count("save") == 0 and "operatore, con un cronometro, misurando" notin leggiSe(d / "Luce.csc"), $azioniLanci(s))
    s.finisci()
    let d2 = cartella42()
    let clic2 = clic.replace("|?FINE", "|@b-annulla|@f-ok|?FINE")
    var s3 = lancia42(d2, clic2, lunga, "pagina 4")
    rec("AC-726", "«Torna indietro» di un'azione: Luce.csc torna com'era (un solo save)", leggiSe(d2 / "Luce.csc") == readFile(rf / "Luce.csc") and azioniLanci(s3).count("save") == 1, $azioniLanci(s3) & cut(leggiSe(d2 / "Luce.csc")))
    s3.finisci()

  # ---- AC-727 (W42-12): bcdd rifiuta la corretta: il modulo si riapre col messaggio, niente scritto, giro aperto
  block:
    let d = cartella42()
    let prima = fotografia(d)
    let rifiuto = """{"forma":"bcdd-giro","versione":1,"file":"Luce.csc","tempo":3,"modello":"veloce","errore":"corretta_rifiutata","n":"p2","campo":"verifica_testo","ragione":"testo della verifica troppo lungo: 301 caratteri, al più 300","ragione_chiave":"verifica_testo_troppo_lungo","ragione_argomenti":["301"]}"""
    proc finto(s: Sess) =
      writeFile(s.bin / "bcdd_prova", "#!/bin/sh\nprintf '%s\\n' \"$*\" >> '" & s.lanci & ".completi'\nL=\"$1\"\nif [ \"$1\" = \"--lang\" ]; then A=\"$2\"; shift 2; fi\nprintf '%s\\n' \"$*\" >> '" & s.lanci & "'\n" &
        "case \"$*\" in *--accept*) cat > '" & s.dir / "stdin_tempo3" & "'; printf '%s\\n' '" & rifiuto & "'; echo 'testo della verifica troppo lungo: 301 caratteri, al più 300' >&2; exit 2;; esac\n" &
        "exec '" & bcddProva & "' ${A:+--lang \"$A\"} \"$@\"\n")
      setFilePermissions(s.bin / "bcdd_prova", {fpUserExec, fpUserRead, fpUserWrite})
    let clic = "#c-Luce|@b-completa|@c-mod-p2|=c-m-p2-verifica_testo:" & corta & "|@c-ok-p2|@c-scrivi|?c-modulo-p2|?c-rifiuto-p2|!c-m-p2-verifica_testo|?FINE"
    var s = lancia42(d, clic, lunga, "sonda Q:FINE", "Lampada", finto)
    let q = sonde42(s)
    rec("AC-727", "il tempo 3 porta `accettate` e `corrette` con `n`, `testo`, `verifica`, `verifica_testo` (esattamente le quattro chiavi)",
      leggiSe(s.dir / "stdin_tempo3").len > 0 and parseJson(leggiSe(s.dir / "stdin_tempo3"))["corrette"][0].len == 4 and parseJson(leggiSe(s.dir / "stdin_tempo3"))["corrette"][0]["n"].getStr == "p2" and
      parseJson(leggiSe(s.dir / "stdin_tempo3"))["accettate"].len == 0, cut(leggiSe(s.dir / "stdin_tempo3")))
    rec("AC-727", "la finestra riapre il modulo di quella proposta, con il messaggio («bcdd non accetta la riga modificata. Motivo: …. Non è stato scritto niente.») e il testo che avevo scritto",
      q.len >= 3 and "visibile" in q[0] and "bcdd non accetta la riga modificata" in q[1] and "Non è stato scritto niente." in q[1] and corta in q[2], cut($q, 600))
    rec("AC-727", "niente scritto: la cartella è identica (file, contenuti, date), il giro è ancora aperto (`Luce.csc.giro`)", leggiSe(d / "Luce.csc") == readFile(rf / "Luce.csc") and fileExists(d / "Luce.csc.giro") and not fileExists(d / "Luce.csc.dialogo") and prima.len == 2, $(toSeq(walkFiles(d / "*")).mapIt(it.extractFilename)))
    s.finisci()

  # ---- AC-728 (O-3): «Modifica e accetta» c'è anche su una proposta valida e su una sostituzione, e la sostituzione corretta si scrive
  block:
    let d = cartella42("Sostituzioni.csc")
    writeFile(d / "Lampada.csc", lampada42.replace("OFFERS Luce", "OFFERS Sostituzioni"))
    let r = d / "risposta.json"
    writeFile(r, """{"formato":"bcdd-refine-5","domande":[],"nuove_csc":[],"interfaccia":[],"sostituzioni":[{"id":"g1a","testo":"La luce si accende entro un secondo","verifica":"JUDGEMENT","verifica_testo":"l'operatore, con un cronometro"}],""" &
      """"proposte":[{"tipo":"GUARANTEE","id":"g2a1","dettaglia":"g2a","testo":"Dopo un minuto la luce è spenta","verifica":"JUDGEMENT","verifica_testo":"l'operatore"}]}""")
    let clic = "#c-Sostituzioni|@b-completa|?c-mod-s1|?c-mod-p1|@c-mod-s1|=c-m-s1-testo:La luce si accende entro mezzo secondo|@c-ok-s1|?scheda-completa|@c-scrivi|?FINE"
    var s = nuovaSessione()
    s.avviaEditor(@["--dir", d, "Lampada"], root, env42(s, r) & @[("BCDD_EDITOR_PROVA_CLIC", clic)])
    discard attendi(s.trace, "sonda Q:FINE", 60)
    sleep(400)
    raccogli(s)
    let q = sonde42(s)
    rec("AC-728", "«Modifica e accetta» c'è sulla sostituzione valida (`s1`) e sulla proposta valida (`p1`)", q.len >= 2 and "visibile" in q[0] and "visibile" in q[1] and "Modifica e accetta" in q[0], cut($q, 400))
    rec("AC-728", "la sostituzione corretta mostra le righe come diventeranno («entro mezzo secondo») e la nota «modificata»", q.len >= 3 and "modificata" in q[2] and "da te" notin q[2] and "entro mezzo secondo" in q[2], cut($q, 600))
    rec("AC-728", "il file scritto ha il testo corretto al posto di g1a, e `bcdd check` non dà errori",
      "La luce si accende entro mezzo secondo" in leggiSe(d / "Sostituzioni.csc") and "La luce si accende subito" notin leggiSe(d / "Sostituzioni.csc") and
      "La luce si accende entro un secondo" notin leggiSe(d / "Sostituzioni.csc") and runExe(bcddProva, @["check", "--dir", ".", "Sostituzioni.csc"], d).code == 0, cut(leggiSe(d / "Sostituzioni.csc"), 700))
    s.finisci()

  # ---- AC-729 (W42-14, B1, O-5): «Da giudicare» con i quattro dettagli
  let base729 = "CSC Luce VERSION 0.1\n  STATUS HYPOTHESIS\n  PURPOSE \"Accende la luce delle scale quando qualcuno preme un pulsante\"\n\n  EVENT IN  pressione\n  STATE     accesa : Boolean INITIAL false\n\n" &
    "  GUARANTEE g1: VERBAL \"Una pressione accende la luce\"\n                VERIFY BY JUDGEMENT \"l'operatore, premendo il pulsante\"\n" &
    "  GUARANTEE g1a DETAILS g1 STATUS HYPOTHESIS: VERBAL \"Con la luce spenta una pressione la accende subito\"\n                VERIFY BY JUDGEMENT \"l'operatore\"\n" &
    "  GUARANTEE g1b DETAILS g1 STATUS HYPOTHESIS: VERBAL \"Con la luce accesa una pressione non la spegne\"\n                VERIFY BY JUDGEMENT \"l'operatore\"\n" &
    "  GUARANTEE g2: VERBAL \"La luce si spegne da sola dopo un po'\"\n                VERIFY BY JUDGEMENT \"l'operatore, con un orologio\"\n" &
    "  GUARANTEE g2a DETAILS g2 STATUS HYPOTHESIS: VERBAL \"La luce si spegne dopo tre minuti\"\n                VERIFY BY JUDGEMENT \"l'operatore\"\n" &
    "  GUARANTEE g2b DETAILS g2 STATUS HYPOTHESIS: VERBAL \"Una pressione a luce accesa fa ripartire i tre minuti\"\n                VERIFY BY JUDGEMENT \"l'operatore\"\nEND\n"
  proc cartella729(approvata: bool, soloDettagli = false): string =
    ## i dettagli hanno ciascuno il proprio STATUS: si approvano ognuno per conto suo (`ratify --csc Luce ID `), l'intestazione (e con lei g1 e g2) col comando intero
    result = newWd0()
    writeFile(result / "Luce.csc", base729)
    writeFile(result / "Lampada.csc", lampada42)
    regProva(result, [500])
    if approvata: discard runExe(bcddProva, @["ratify", "Luce.csc", "--dir", ".", "D-500"], result)
    if approvata or soloDettagli:
      for g in ["g1a", "g1b", "g2a", "g2b"]: discard runExe(bcddProva, @["ratify", "Luce.csc", "--dir", ".", "--csc", "Luce", g, "D-500"], result)
  block:
    let dA = cartella729(true)
    let dB = cartella729(false)
    let jA = parseJson(runExe(bcddProva, @["check", "--json", "Luce.csc"], dA).output)
    let jB = parseJson(runExe(bcddProva, @["check", "--json", "Luce.csc"], dB).output)
    rec("AC-729", "(oracolo) con tutte le righe approvate `check --json` non manda voci; da approvare ne manda 4", jA["rapporto"]["da_giudicare"].len == 0 and jB["rapporto"]["da_giudicare"].len == 4,
      $jA["rapporto"]["da_giudicare"].len & "/" & $jB["rapporto"]["da_giudicare"].len)
    var sA = nuovaSessione()
    sA.avviaEditor(@["--dir", dA, "Lampada"], root, @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|?rq-giudicare|?FINE")])
    discard attendi(sA.trace, "sonda Q:FINE", 40)
    raccogli(sA)
    let qA = sonde42(sA)
    rec("AC-729", "connettore tutto approvato: il riquadro «Da giudicare» non c'è", qA.len >= 1 and qA[0] == "rq-giudicare assente", $qA)
    sA.finisci()
    var sB = nuovaSessione()
    sB.avviaEditor(@["--dir", dB, "Lampada"], root, @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|?rq-giudicare|@dg-0|\"#scheda-righe .evidenza|@dg-1|\"#scheda-righe .evidenza|?FINE")])
    discard attendi(sB.trace, "sonda Q:FINE", 40)
    raccogli(sB)
    let qB = sonde42(sB)
    rec("AC-729", "con i dettagli da approvare il riquadro ha 4 voci col testo della pagina e l'aiuto (non il testo di bcdd)",
      qB.len >= 1 and "Da giudicare (4)" in qB[0] and "g1a precisa g1, ma una delle due è scritta solo a parole: bcdd non può confrontarle." in qB[0] and
      "Leggi le due righe. g1a deve dire la stessa cosa di g1, ma in modo più preciso, senza contraddirla e senza aggiungere nulla di nuovo." in qB[0] and "consistency" notin qB[0] and "coerenza fra la riga" notin qB[0], cut($qB, 600))
    rec("AC-729", "il clic su una voce evidenzia le due righe (g1a e g1, due righe di testo ciascuna: quattro righe del file)",
      qB.len >= 3 and qB[1].startsWith("\" n=4 ") and qB[2].startsWith("\" n=4 ") and qB[1] != qB[2], $qB)
    sB.finisci()

  # ---- AC-730 (W42-15, O-6): la conferma di Approva dice che cosa si conferma
  block:
    let dB = cartella729(false)
    let dD = cartella729(false, true)
    var s = nuovaSessione()
    s.avviaEditor(@["--dir", dB, "Lampada"], root, @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|?ap-giudica|@a-sel-g1a|?ap-giudica|@a-sel-g1|?ap-giudica|@a-sel-g1a|?ap-giudica|?FINE")])
    discard attendi(s.trace, "sonda Q:FINE", 40)
    raccogli(s)
    let q = sonde42(s)
    rec("AC-730", "con nessuna riga scelta, o con g1a sola (g1 resta da approvare), il capoverso non c'è", q.len >= 3 and "nascosto" in q[0] and "nascosto" in q[1], $q)
    rec("AC-730", "con g1a e g1 scelte la conferma dice «Approvando si conferma anche che:» e «g1a dice la stessa cosa di g1, più in dettaglio.»",
      q.len >= 3 and "Approvando si conferma anche che:" in q[2] and "g1a dice la stessa cosa di g1, più in dettaglio." in q[2] and "g2a" notin q[2], cut($q, 400))
    rec("AC-730", "tolta g1a il capoverso sparisce", q.len >= 4 and "nascosto" in q[3], cut($q, 600))
    s.finisci()
    # i dettagli già approvati uno per uno, l'intestazione (e con lei g1 e g2) no: «Approva il connettore intero» chiude le quattro voci
    var s2 = nuovaSessione()
    s2.avviaEditor(@["--dir", dD, "Lampada"], root, @[("BCDD_EDITOR_PROVA_CLIC", "#c-Luce|?rq-giudicare|@b-approva-intero|?ap-giudica|?FINE")])
    discard attendi(s2.trace, "sonda Q:FINE", 40)
    raccogli(s2)
    let q2 = sonde42(s2)
    rec("AC-730", "«Approva il connettore intero» elenca le quattro voci che chiude (una riga per voce), nel testo di W42-15",
      q2.len >= 2 and "Da giudicare (4)" in q2[0] and q2[1].count("dice la stessa cosa di") == 4 and "g2b dice la stessa cosa di g2, più in dettaglio." in q2[1] and
      "Approvando si conferma anche che:" in q2[1], cut($q2, 700))
    s2.finisci()

  # ---- AC-731 (W42-16): i testi nuovi esistono in italiano e in inglese; AC-242 e le altre prove della suite restano a posto (riga «controlli:»)
  block:
    var chiaviIt, chiaviEn: seq[string]
    var ling = ""
    for l in readFile(root / "editor" / "pagina" / "testi.js").splitLines:
      if l.startsWith("  \"it\": {"): ling = "it"
      elif l.startsWith("  \"en\": {"): ling = "en"
      let t = l.strip
      for k in ["cc_campo_lungo", "b_modifica_accetta", "b_accetta_questa", "cc_modificata", "cc_precisa_fisso_gar", "cc_precisa_fisso_ass", "cc_id_fisso", "cc_corretta_rifiutata", "dg_dettaglio", "dg_dettaglio_aiuto",
          "dg_ext_meaning", "dg_ext_senza_riduzione", "dg_ext_riduzione", "dg_ext_aiuto", "ap_giudica", "ap_giudica_dettaglio"]:
        if t.startsWith("\"" & k & "\":"):
          if ling == "it": chiaviIt.add k else: chiaviEn.add k
    rec("AC-731", "le 16 chiavi nuove di 22.8 sono in `testi.js`, le stesse in italiano e in inglese", chiaviIt.len == 16 and chiaviIt.sorted == chiaviEn.sorted, $chiaviIt.len & "/" & $chiaviEn.len)
    let css = readFile(root / "editor" / "pagina" / "pagina.css")
    rec("AC-731", "il campo che sfora ha il bordo di avviso (`.cc-avviso`, 2px)", "cc-avviso { border: 2px solid var(--badt)" in css, "")

  # ---- AC-732 (W42, rilievo dell'operatore): il modulo «Modifica e accetta» si apre in vista, anche quando il riquadro è più in basso del bordo della Scheda
  block:
    let d = cartella42()
    var s = lancia42(d, "#c-Luce|@b-completa|}#c-modulo-p2|@c-mod-p2|}#c-modulo-p2|}#c-ok-p2|?FINE", lunga)
    let q = sonde42(s)
    rec("AC-732", "prima di aprirlo non c'è; aperto, il modulo è nella Scheda (visibile=true), la Scheda è scorsa e il bottone «Accetta questa riga» è in vista",
      q.len >= 4 and "assente" in q[0] and "visibile=true" in q[1] and "visibile=true" in q[2] and "scheda_scroll=0" notin q[1], cut($q, 600))
    s.finisci()


# ==== AC-Q30..AC-Q42: le domande dell'LLM tenute per dopo; W-49: la Scheda scorre in alto dopo la scrittura di Completa ====
# Solo `tests/bcdd_prova`, `tests/bcdd-editor_prova` e l'LLM finto (`prove/f2/ULlmFinto.sh`): mai il `bcdd` di release, mai l'LLM vero.
if xvfbOk:
  block w47:
    let rf47 = root / "prove" / "f2" / "refine"
    let fintoLlm47 = root / "prove" / "f2" / "ULlmFinto.sh"
    let tre47 = root / "prove" / "w47" / "tre_domande.json"             # tre domande (la 1 con tre scelte), nessuna proposta
    let seconda47 = rf47 / "risposte" / "buona_seconda.json"            # due proposte valide (p1, p2): la seconda chiamata e il giro di risposta
    let lampada47 = "ENTITY Lampada VERSION 0.1\n  PURPOSE \"La lampada\"\n  OFFERS Luce\nEND\n"
    proc cartella47(): string =
      result = newWd0()
      copyFile(rf47 / "Luce.csc", result / "Luce.csc")
      writeFile(result / "Lampada.csc", lampada47)
    proc env47(s: Sess, prima = tre47): seq[(string, string)] =
      createDir s.dir / "aux"
      @[("BCDD_LLM", fintoLlm47), ("BCDD_ATTESA_LLM", "30"), ("BCDD_ORA", "2026-10-16T18:00:00+02:00"), ("BCDD_REGISTRO", s.dir / "chiamate.tsv"),
        ("BCDD_FINTO_CONTA", s.dir / "aux" / "conta"), ("BCDD_FINTO_RISPOSTA", prima), ("BCDD_FINTO_RISPOSTA_2", seconda47),
        ("BCDD_FINTO_RICHIESTA_2", s.dir / "aux" / "ric2")]
    proc sonde47(s: Sess): seq[string] = leggiSe(s.trace).splitLines().filterIt("sonda Q:" in it).mapIt(it[it.find("sonda Q:") + 8 .. ^1])
    proc lancia47(d, clic: string, extra: seq[(string, string)] = @[], args: seq[string] = @[], dim = "", prima = tre47, prepara: proc (s: Sess) = nil): Sess =
      result = nuovaSessione()
      if prepara != nil: prepara(result)
      var ex = env47(result, prima) & @[("BCDD_EDITOR_PROVA_CLIC", clic)] & extra
      if dim.len > 0: ex.add ("BCDD_EDITOR_PROVA_DIM", dim)
      result.avviaEditor(args & @["--dir", d, "Lampada"], root, ex)
      discard attendi(result.trace, "sonda Q:FINE", 90)
      sleep(500)
      raccogli(result)
    proc tuttePagine47(s: Sess): string =
      for f in walkFiles(s.trace & ".pagina.*"): result.add readFile(f) & "\n"
    proc ultimaPagina47(s: Sess): string =
      var n = 0
      for f in walkFiles(s.trace & ".pagina.*"): n = max(n, parseInt(f.splitFile.ext[1 .. ^1]))
      paginaN(s, n)
    proc lanciRefine47(s: Sess): seq[string] = righe(s.lanci).filterIt(it.startsWith("refine "))
    proc stdin47(args: seq[string], cwd: string, env: StringTableRef, input: string) =
      let p = startProcess(bcddProva, workingDir = cwd, args = args, env = env, options = {})
      p.inputStream.write(input)
      p.inputStream.close()
      discard p.outputStream.readAll()
      discard p.waitForExit()
      p.close()
    proc prepara47(d: string, lasciaAperto = false) =
      ## il giro del caso dello screenshot, a mano con `bcdd_prova`: tre domande, risposta alla 1, «Tieni per dopo» sulla 2 e sulla 3 (nel file: q1 e q2)
      let aux = d & ".aux"
      createDir aux
      let env = envPulito(@[("BCDD_LLM", fintoLlm47), ("BCDD_ATTESA_LLM", "30"), ("BCDD_ORA", "2026-10-16T18:00:00+02:00"), ("BCDD_FINTO_CONTA", aux / "conta"),
        ("BCDD_FINTO_RISPOSTA", tre47), ("BCDD_FINTO_RISPOSTA_2", seconda47)])
      discard runExe(bcddProva, @["refine", "--json", "Luce.csc", "--csc", "Luce"], d, env)
      stdin47(@["refine", "--json", "--answers", "Luce.csc"], d, env, """{"risposte":[{"n":1,"scelta":2},{"n":2,"dopo":true},{"n":3,"dopo":true}]}""")
      if not lasciaAperto: discard runExe(bcddProva, @["refine", "--json", "--cancel", "Luce.csc"], d, env)
    let q1Testo = "Una pressione a luce accesa fa ripartire il tempo da capo?"
    let q2Testo = "Dopo un'interruzione della corrente la luce riparte spenta?"
    let q0Testo = "Dopo quanto tempo senza pressioni la luce si deve spegnere?"
    proc domandeIds(d: string): seq[string] =
      let f = d / "Luce.csc.domande.json"
      if not fileExists(f): return @[]
      for x in parseJson(readFile(f))["domande"]: result.add x["id"].getStr

    # ---- AC-Q30, AC-Q31: passo 2, «Tieni per dopo», «Annulla», Avanti; riquadro e contatore dopo il tempo 2
    block:
      let d = cartella47()
      let clic = "#c-Luce|@b-completa|@c-dopo-2|?scheda-completa|!c-dopo-2|@c-dopo-annulla-2|?scheda-completa|@c-dopo-2|@c-dopo-3|@c-scelta-1-2|@c-avanti|@b-ricarica|?scheda-domande|?scheda-domande-cont|?FINE"
      var s = lancia47(d, clic)
      let q = sonde47(s)
      rec("AC-Q30", "la sessione risponde a tutte le sonde", q.len >= 6, $q.len & " " & cut(leggiSe(s.dir / "errori")) & " " & cut(leggiSe(s.trace), 600))
      rec("AC-Q31", "«Tieni per dopo» riduce la carta a una riga con «Tenuta per dopo» e «Annulla»", q.len >= 2 and "Tenuta per dopo" in q[0] and "Annulla" in q[0] and "assente" in q[1], cut($q, 400))
      rec("AC-Q31", "dopo «Annulla» la domanda torna com'era (le sue scelte, «Tieni per dopo»); le altre due non erano tenute", q.len >= 4 and "Tenuta per dopo" notin q[2] and q0Testo in q[2] and "Tieni per dopo" in q[2], cut($q, 600))
      let ric2 = leggiSe(s.dir / "aux" / "ric2")
      rec("AC-Q30", "la seconda richiesta all'LLM porta solo la domanda 1 con la sua risposta (le tenute non vanno)", q0Testo in ric2 and q1Testo notin ric2 and q2Testo notin ric2, cut(ric2, 200))
      rec("AC-Q30", "i refine sono: tempo 1, tempo 2 (--answers); il file delle domande ha le domande 2 e 3 (q1, q2), con i testi della risposta finta",
        lanciRefine47(s).len == 2 and lanciRefine47(s)[1].endsWith("--json --answers Luce.csc") and domandeIds(d) == @["q1", "q2"] and
        q1Testo in leggiSe(d / "Luce.csc.domande.json") and q2Testo in leggiSe(d / "Luce.csc.domande.json"), $lanciRefine47(s) & " " & $domandeIds(d))
      rec("AC-Q30", "il riquadro «Domande tenute per dopo (2)» ha le due domande, «Rispondi» e «Scarta»; il contatore dice 2",
        q.len >= 6 and "Domande tenute per dopo (2)" in q[3] and q1Testo in q[3] and q2Testo in q[3] and "Rispondi" in q[3] and "Scarta" in q[3] and "Chiedi all'LLM con queste risposte (0)" in q[3] and
        "visibile" in q[4] and "Domande tenute per dopo: 2" in q[4], cut($q, 700))
      rec("AC-Q30", "la striscia d'esito dice «2 domande tenute per dopo»", "2 domande tenute per dopo" in tuttePagine47(s), "")
      rec("AC-Q30", "la finestra non ha scritto il .csc (nessun save), che è ancora com'era", azioniLanci(s).count("save") == 0 and readFile(d / "Luce.csc") == readFile(rf47 / "Luce.csc"), $azioniLanci(s))
      s.finisci()

    # ---- AC-Q32: il caso dello screenshot: il file cambia durante il passo 2 (l'LLM lo tocca alla seconda chiamata), poi Avanti
    block:
      let d = cartella47()
      let clic = "#c-Luce|@b-completa|@c-dopo-2|@c-dopo-3|@c-scelta-1-2|@c-avanti|@b-ricarica|?scheda-domande|?FINE"
      var s = lancia47(d, clic, @[("BCDD_FINTO_TOCCA", d / "Luce.csc")])
      let q = sonde47(s)
      let pag = tuttePagine47(s)
      rec("AC-Q32", "il messaggio di `file_cambiato` come oggi («Il file è cambiato mentre aspettavo l'LLM: non ho scritto niente»)", "Il file è cambiato mentre aspettavo l'LLM: non ho scritto niente" in pag, cut(ultimaPagina47(s)[max(0, ultimaPagina47(s).find("Completa il")) .. ^1], 700) & " | " & cut(righe(s.lanci).join(";"), 300) & leggiSe(d / "Luce.csc.giro")[0 .. min(200, leggiSe(d / "Luce.csc.giro").len - 1)])
      rec("AC-Q32", "il riquadro ha le due domande tenute (3: le due tenute e quella a cui si è risposto, A2 di 0.4) e sono nel file delle domande", q.len >= 1 and q1Testo in q[0] and q2Testo in q[0] and
        domandeIds(d).len == 3, cut($q, 500) & $domandeIds(d))
      rec("AC-Q32", "il .csc non l'ha scritto la finestra: ha solo la riga aggiunta da fuori", azioniLanci(s).count("save") == 0 and "riga aggiunta da un altro programma" in readFile(d / "Luce.csc") and
        readFile(d / "Luce.csc").splitLines().len == readFile(rf47 / "Luce.csc").splitLines().len + 1, "")
      s.finisci()

    # ---- AC-Q33: Riprendi su un giro fermo alle domande con il file cambiato
    block:
      let dA = cartella47()
      let envA = envPulito(@[("BCDD_LLM", fintoLlm47), ("BCDD_ATTESA_LLM", "30"), ("BCDD_ORA", "2026-10-16T18:00:00+02:00"), ("BCDD_FINTO_RISPOSTA", tre47)])
      discard runExe(bcddProva, @["refine", "--json", "Luce.csc", "--csc", "Luce"], dA, envA)
      let dB = cartella47()
      discard runExe(bcddProva, @["refine", "--json", "Luce.csc", "--csc", "Luce"], dB, envA)
      for d in [dA, dB]:
        writeFile(d / "Luce.csc", readFile(d / "Luce.csc") & "-- riga aggiunta da fuori\n")
      let clicA = "#c-Luce|@b-completa|?scheda-completa|@c-riprendi|?scheda-completa|!c-scelta-1-1|?c-salta-1|@c-dopo-2|@c-chiudi-giro|@b-ricarica|?scheda-domande|?FINE"
      var sA = lancia47(dA, clicA)
      let q = sonde47(sA)
      rec("AC-Q33", "Riprendi con il file cambiato: la striscia dice che il file è cambiato e che si possono tenere per dopo; scelte spente, niente «Salta», solo «Tieni per dopo»",
        q.len >= 5 and "Il file è cambiato dopo queste domande: adesso non si può rispondere" in q[1] and "Tieni per dopo" in q[1] and "spento" in q[2] and "assente" in q[3], cut($q, 600))
      rec("AC-Q33", "«Chiudi il giro» con una tenuta: la domanda 2 è nel riquadro, il giro è chiuso (nessun .giro), il .csc è com'era dopo la modifica esterna",
        q.len >= 5 and q1Testo in q[4] and "Domande tenute per dopo (1)" in q[4] and not fileExists(dA / "Luce.csc.giro") and domandeIds(dA) == @["q1"] and azioniLanci(sA).count("save") == 0, cut($q, 500) & $domandeIds(dA))
      sA.finisci()
      let clicB = "#c-Luce|@b-completa|@c-riprendi|@c-chiudi-giro|@b-ricarica|?scheda-domande|?FINE"
      var sB = lancia47(dB, clicB)
      rec("AC-Q33", "senza tenute «Chiudi il giro» manda `--cancel`: giro chiuso, nessun file delle domande",
        lanciRefine47(sB).len >= 1 and lanciRefine47(sB)[^1].endsWith("--json --cancel Luce.csc") and not fileExists(dB / "Luce.csc.giro") and not fileExists(dB / "Luce.csc.domande.json"), $lanciRefine47(sB))
      sB.finisci()

    # ---- AC-Q34: riapertura in un processo nuovo: il segnale solo sulle domande il cui blocco è cambiato
    block:
      let dA = cartella47()
      prepara47(dA)
      let dB = cartella47()
      prepara47(dB)
      writeFile(dA / "Luce.csc", readFile(dA / "Luce.csc").replace("END\n", "  EVENT IN altro\nEND\n"))
      let clic = "#c-Luce|?scheda-domande|?dom-seg-q1|?dom-seg-q2|?FINE"
      var sA = lancia47(dA, clic)
      let qA = sonde47(sA)
      rec("AC-Q34", "con il connettore cambiato dopo le domande: le due carte portano «Il connettore è cambiato dopo la domanda: la domanda potrebbe non valere più»",
        qA.len >= 3 and qA[0].count("Il connettore è cambiato dopo la domanda: la domanda potrebbe non valere più") == 2 and "visibile" in qA[1] and "visibile" in qA[2], cut($qA, 600))
      sA.finisci()
      var sB = lancia47(dB, clic)
      let qB = sonde47(sB)
      rec("AC-Q34", "con il file com'era: le domande ci sono, nessun segnale", qB.len >= 3 and q1Testo in qB[0] and "potrebbe non valere più" notin qB[0] and "assente" in qB[1] and "assente" in qB[2], cut($qB, 600))
      sB.finisci()

    # ---- AC-Q35, AC-Q42, W-49: Rispondi (scelta e parole), «Chiedi all'LLM…», proposte, scrivi; Torna indietro; la Scheda scorre in alto
    block:
      let d = cartella47()
      prepara47(d)
      let clic = "#c-Luce|@dom-rispondi-q1|@dom-scelta-q1-2|@dom-rispondi-q2|=dom-testo-q2:riparte come prima|?dom-chiedi|@dom-chiedi|?scheda-completa|@c-acc-p1|@c-sca-p2|" &
        "_#scheda:100|<#scheda|@c-scrivi|<#scheda|?scheda-domande|@b-annulla|@f-ok|?FINE"
      var s = lancia47(d, clic, dim = "1100x560", prima = seconda47)
      let q = sonde47(s)
      let lr = lanciRefine47(s)
      rec("AC-Q35", "il giro di risposta è `refine --json Luce.csc --csc Luce --modello veloce --kept-answers`", lr.len >= 1 and lr[0].endsWith("--json Luce.csc --csc Luce --modello veloce --kept-answers"), $lr)
      rec("AC-Q35", "«Chiedi all'LLM…» dice quante risposte (2) ed è acceso; il riquadro di Completa si apre al passo 3, con «Risposte a domande tenute per dopo» e le due proposte",
        q.len >= 3 and "Chiedi all'LLM con queste risposte (2)" in q[0] and q[1].count("Riga proposta") == 2 and "Risposte a domande tenute per dopo" in q[1] and "Scrivi le righe accettate" in q[1], cut($q, 700))
      rec("AC-Q35", "dopo «Scrivi»: righe scritte (Luce.csc con la proposta accettata, dialogo con le due risposte), le due domande sono sparite (file delle domande tolto)",
        "g2a" in leggiSe(d / "Luce.csc") or "g2" in leggiSe(d / "Luce.csc"), "")
      rec("W-49", "prima di «Scrivi» la Scheda è scorsa in fondo (scrollTop > 0); dopo la scrittura riuscita è all'inizio (scrollTop = 0)",
        q.len >= 6 and "scrollTop=0 " notin q[3] and q[4].contains("scrollTop=0 "), cut($q, 700))
      rec("AC-Q35", "il file delle domande non c'è più e il riquadro è nascosto", not fileExists(d / "Luce.csc.domande.json") and q.len >= 7 and "nascosto" in q[5], cut($q, 700))
      rec("AC-Q35", "Torna indietro: Luce.csc com'era; l'esito finisce con «; le domande a cui hai risposto non sono rimesse fra quelle tenute per dopo»; il file delle domande non torna",
        readFile(d / "Luce.csc") == readFile(rf47 / "Luce.csc") and "; le domande a cui hai risposto non sono rimesse fra quelle tenute per dopo" in ultimaPagina47(s) and not fileExists(d / "Luce.csc.domande.json"),
        cut(ultimaPagina47(s)[max(0, ultimaPagina47(s).len - 500) .. ^1], 500))
      s.finisci()
      # la sonda: Torna indietro dopo un tempo 3 di Completa normale non ha il frammento
      let d2 = cartella47()
      var s2 = lancia47(d2, "#c-Luce|@b-completa|=c-testo-1:fra tre minuti circa|@c-avanti|@c-acc-p1|@c-sca-p2|@c-scrivi|@b-annulla|@f-ok|?FINE", prima = rf47 / "risposte" / "buona.json")
      rec("AC-Q35", "SONDA: Torna indietro dopo un tempo 3 di Completa normale non ha il frammento delle domande tenute", "tenute per dopo" notin ultimaPagina47(s2) and "Scritti i file" in tuttePagine47(s2), cut(ultimaPagina47(s2)[max(0, ultimaPagina47(s2).len - 300) .. ^1]))
      s2.finisci()

    # ---- W-49: con un errore al tempo 3 (file cambiato) la Scheda non si sposta
    block:
      let d = cartella47()
      let clic = "#c-Luce|@b-completa|=c-testo-1:fra tre minuti circa|@c-avanti|@c-acc-p1|@c-sca-p2|_#scheda:100|<#scheda|@c-scrivi|<#scheda|?FINE"
      var s = lancia47(d, clic, @[("BCDD_EDITOR_PROVA_PRIMA", d / "Luce.csc" & "|" & readFile(rf47 / "Luce.csc").replace("\n", "\\n") & "-- cambiato da fuori\\n")], dim = "1100x420", prima = rf47 / "risposte" / "buona.json")
      let q = sonde47(s)
      rec("W-49", "con il file cambiato fra la lettura e la scrittura niente è scritto e la Scheda resta dov'era (scrollTop > 0)",
        q.len >= 2 and "scrollTop=0 " notin q[0] and "scrollTop=0 " notin q[1] and not fileExists(d / "Luce.csc.dialogo"), cut($q, 500))
      s.finisci()

    # ---- AC-Q36: Scarta: «Annulla» (chiave `annulla`), poi Scarta; --lang en per «Cancel»
    block:
      let d = cartella47()
      prepara47(d)
      let clic = "#c-Luce|@dom-scarta-q1|?dom-conferma-q1|?dom-scarta-no-q1|@dom-scarta-no-q1|?scheda-domande|@dom-scarta-q1|@dom-scarta-ok-q1|?scheda-domande|?FINE"
      var s = lancia47(d, clic)
      let q = sonde47(s)
      rec("AC-Q36", "la conferma dice «Scarto la domanda? Non si potrà recuperare.» e il bottone di rinuncia è «Annulla»", q.len >= 2 and "Scarto la domanda? Non si potrà recuperare." in q[0] and q[1].endsWith("Annulla"), cut($q, 400))
      rec("AC-Q36", "con «Annulla» la domanda resta; con «Scarta» parte `--drop-kept q1`, la carta sparisce e resta la q2; nessun «Torna indietro» (non è un'azione)",
        q.len >= 4 and q1Testo in q[2] and "--drop-kept q1" in righe(s.lanci).join(" ") and q1Testo notin q[3] and q2Testo in q[3] and domandeIds(d) == @["q2"] and "Torna indietro" notin q[3], cut($q, 700) & $domandeIds(d))
      s.finisci()
      let d2 = cartella47()
      prepara47(d2)
      var s2 = lancia47(d2, "#c-Luce|@dom-scarta-q1|?dom-scarta-no-q1|?FINE", args = @["--lang", "en"])
      let q2 = sonde47(s2)
      rec("AC-Q36", "con --lang en il bottone di rinuncia è «Cancel» (la chiave `annulla`)", q2.len >= 1 and q2[0].endsWith("Cancel"), cut($q2, 300))
      s2.finisci()

    # ---- AC-Q37: bottoni spenti, con il motivo nel titolo
    block:
      let d = cartella47()
      prepara47(d, lasciaAperto = true)
      var s = lancia47(d, "#c-Luce|!dom-rispondi-q1|~dom-rispondi-q1|!dom-scarta-q1|~dom-scarta-q1|!dom-chiedi|?FINE")
      let q = sonde47(s)
      rec("AC-Q37", "con un giro aperto sullo stesso file: Rispondi e Scarta spenti col titolo «Chiudi prima il giro di Completa»; Chiedi all'LLM spento",
        q.len >= 6 and "spento" in q[0] and "Chiudi prima il giro di Completa" in q[1] and "spento" in q[2] and "Chiudi prima il giro di Completa" in q[3] and "spento" in q[4], cut($q, 600))
      s.finisci()
      let d2 = cartella47()
      prepara47(d2)
      writeFile(d2 / ".bcdd-rinomina", "x\ny\nz\n")
      var s2 = lancia47(d2, "#c-Luce|!dom-rispondi-q1|!dom-scarta-q1|?FINE")
      let q2 = sonde47(s2)
      rec("AC-Q37", "con il giornale di una rinomina: Rispondi e Scarta spenti", q2.len >= 2 and "spento" in q2[0] and "spento" in q2[1], cut($q2, 400))
      s2.finisci()
      let d3 = cartella47()
      prepara47(d3)
      writeFile(d3 / "Luce.csc", readFile(d3 / "Luce.csc").replace("END\n", "  EVENT IN pressione\nEND\n"))
      var s3 = lancia47(d3, "#c-Luce|!dom-rispondi-q1|~dom-rispondi-q1|!dom-scarta-q1|?FINE")
      let q3 = sonde47(s3)
      rec("AC-Q37", "con errori di `check` nel connettore: Rispondi spento (il titolo dice di correggere), Scarta acceso", q3.len >= 3 and "spento" in q3[0] and q3[1].len > "dom-rispondi-q1 titolo=".len and "acceso" in q3[2], cut($q3, 500))
      s3.finisci()

    # ---- AC-Q38, AC-Q39: orfane, file non valido, testo non fidato
    block:
      let d = cartella47()
      prepara47(d)
      let t0f = readFile(d / "Luce.csc.domande.json")
      writeFile(d / "Luce.csc.domande.json", t0f.replace("\"blocco\": \"Luce\"", "\"blocco\": \"Fantasma\""))
      var s = lancia47(d, "#c-Luce|?scheda-domande|?dom-rispondi-q1|?FINE")
      let q = sonde47(s)
      rec("AC-Q38", "domande orfane: il gruppo «Domande su connettori o entità che non trovo più (2)» nella Scheda del primo blocco, solo Scarta (niente Rispondi)",
        q.len >= 2 and "Domande su connettori o entità che non trovo più (2)" in q[0] and "Scarta" in q[0] and "Rispondi" notin q[0] and "assente" in q[1], cut($q, 500))
      s.finisci()
      let d2 = cartella47()
      prepara47(d2)
      writeFile(d2 / "Luce.csc.domande.json", "{ non json")
      var s2 = lancia47(d2, "#c-Luce|?scheda-domande|?rq-domande|?scheda-nome|?FINE")
      let q2 = sonde47(s2)
      rec("AC-Q38", "file non valido: un solo avviso col motivo, nessuna carta; la finestra si apre come senza domande", q2.len >= 3 and "Il file delle domande Luce.csc.domande.json non si può usare:" in q2[0] and "assente" in q2[1] and "Luce" in q2[2], cut($q2, 500))
      s2.finisci()
      let dN = cartella47()
      prepara47(dN)
      removeFile(dN / "Luce.csc.domande.json")
      createDir(dN / "Luce.csc.domande.json")
      writeFile(dN / "Luce.csc.domande.json" / "altro.txt", "x\n")
      var sN = lancia47(dN, "#c-Luce|?scheda-domande|?rq-domande|?scheda-nome|?FINE")
      let qN = sonde47(sN)
      rec("AC-Q38", "una cartella al posto del file: l'avviso `kDomNonFile` (senza «cancellalo»), nessuna carta; la finestra si apre", qN.len >= 3 and "Al posto del file delle domande Luce.csc.domande.json c'è una cartella o un collegamento simbolico che non porta a un file" in qN[0] and
        "Per ripartire cancellalo" notin qN[0] and "assente" in qN[1] and "Luce" in qN[2] and fileExists(dN / "Luce.csc.domande.json" / "altro.txt"), cut($qN, 500))
      sN.finisci()
      let d3 = cartella47()
      prepara47(d3)
      var j3 = parseJson(readFile(d3 / "Luce.csc.domande.json"))
      j3["domande"][0]["testo"] = %"<img src=x onerror=document.title='x'>"
      writeFile(d3 / "Luce.csc.domande.json", pretty(j3))
      var s3 = lancia47(d3, "#c-Luce|?scheda-domande|\"#scheda-domande img|?FINE")
      let q3 = sonde47(s3)
      rec("AC-Q39", "il testo della domanda con `<img …>` è mostrato come testo; nessun elemento img nuovo", q3.len >= 2 and "<img src=x onerror=document.title='x'>" in q3[0] and "n=0" in q3[1], cut($q3, 400))
      s3.finisci()

    # ---- AC-Q40: --lang en
    block:
      let d = cartella47()
      prepara47(d)
      var s = lancia47(d, "#c-Luce|?scheda-domande|?scheda-domande-cont|@dom-rispondi-q1|?dom-chiedi|?FINE", args = @["--lang", "en"])
      let q = sonde47(s)
      rec("AC-Q40", "riquadro, contatore e bottoni in inglese", q.len >= 3 and "Questions kept for later (2)" in q[0] and "Answer" in q[0] and "Discard" in q[0] and "Questions kept for later: 2" in q[1] and
        "Ask the language model with these answers (0)" in q[2], cut($q, 600))
      s.finisci()
      let d2 = cartella47()
      var s2 = lancia47(d2, "#c-Luce|@b-completa|@c-dopo-2|?scheda-completa|?FINE", args = @["--lang", "en"])
      let q2 = sonde47(s2)
      rec("AC-Q40", "nel passo 2: «Keep for later», poi «Kept for later» e «Undo»", q2.len >= 1 and "Kept for later" in q2[0] and "Undo" in q2[0] and "Keep for later" in q2[0], cut($q2, 500))
      s2.finisci()

    # ---- AC-Q42: `domande_non_aggiornate` al tempo 3 (un bcdd finto che scrive .csc e dialogo e dice che il file delle domande non è stato riscritto)
    block:
      let d = cartella47()
      prepara47(d)
      proc finto(s: Sess) =
        let aux = d & ".bak"
        writeFile(s.bin / "bcdd_prova", "#!/bin/sh\nprintf '%s\\n' \"$*\" >> '" & s.lanci & ".completi'\nif [ \"$1\" = \"--lang\" ]; then A=\"$2\"; shift 2; fi\nprintf '%s\\n' \"$*\" >> '" & s.lanci & "'\n" &
          "case \"$*\" in\n  *--accept*)\n    IN=$(cat)\n    cp '" & d / "Luce.csc.domande.json" & "' '" & aux & "'\n    printf '%s' \"$IN\" | '" & bcddProva & "' ${A:+--lang \"$A\"} \"$@\" >/dev/null\n" &
          "    cp '" & aux & "' '" & d / "Luce.csc.domande.json" & "'\n    printf '%s\\n' '{\"forma\": \"bcdd-giro\", \"versione\": 1, \"tempo\": 3, \"errore\": \"domande_non_aggiornate\", \"tolte\": []}'\n" &
          "    printf '%s\\n' 'bcdd refine: righe scritte. Il file delle domande Luce.csc.domande.json non è stato aggiornato: le domande a cui hai risposto restano fra quelle tenute per dopo. Toglile con Scarta nella Scheda.' >&2\n    exit 1;;\n" &
          "  *) exec '" & bcddProva & "' ${A:+--lang \"$A\"} \"$@\";;\nesac\n")
        setFilePermissions(s.bin / "bcdd_prova", {fpUserExec, fpUserRead, fpUserWrite})
      let clic = "#c-Luce|@dom-rispondi-q1|@dom-scelta-q1-1|@dom-chiedi|@c-acc-p1|@c-sca-p2|@c-scrivi|?scheda-completa|?dom-scarta-q1|!dom-scarta-q1|@b-annulla|@f-ok|?FINE"
      var s = lancia47(d, clic, prima = seconda47, prepara = finto)
      let q = sonde47(s)
      let pag = tuttePagine47(s)
      rec("AC-Q42", "l'esito è il messaggio di bcdd senza il prefisso; il riquadro di Completa è chiuso (né «copia» né «riprova»)",
        "righe scritte. Il file delle domande Luce.csc.domande.json non è stato aggiornato: le domande a cui hai risposto restano fra quelle tenute per dopo. Toglile con Scarta nella Scheda." in pag and
        "bcdd refine: righe scritte" notin pag and q.len >= 1 and "nascosto" in q[0] and "Riprova" notin pag, cut($q, 500))
      rec("AC-Q42", "le domande a cui si è risposto sono ancora nel riquadro, con Scarta acceso", q.len >= 3 and "visibile" in q[1] and "acceso" in q[2] and domandeIds(d) == @["q1", "q2"], cut($q, 500) & $domandeIds(d))
      rec("AC-Q42", "Torna indietro riporta il .csc com'era (il dialogo, creato dall'azione, resta) e il frammento sulle domande compare",
        readFile(d / "Luce.csc") == readFile(rf47 / "Luce.csc") and "non sono rimesse fra quelle tenute per dopo" in ultimaPagina47(s), cut(ultimaPagina47(s)[max(0, ultimaPagina47(s).len - 400) .. ^1], 400))
      s.finisci()


spegni(xvfb)
removeDir(tmpBase)
var acFail680 = 0
for ac in acOrder:
  if ac != "AC-680" and acPass[ac] != acTotal[ac]: inc acFail680
rec("AC-680", "regressione: tutte le altre prove di questa suite dell'editor passano (le prove di `tests/tbcdd.nim` si giudicano nella loro riga «controlli:»)", acFail680 == 0, $acFail680 & " criteri non riusciti")
var acFail0 = 0
for ac in acOrder:
  if acPass[ac] != acTotal[ac]: inc acFail0
rec("AC-199", "nessun criterio dell'editor è fallito", acFail0 == 0, $acFail0 & " criteri non riusciti")
var totalPass, totalAll, acFail = 0
proc numeroAc(a: string): int =
  ## il numero di un criterio per l'ordine di stampa: AC-724 → 724; AC-Q30 → 30; W-49 → 49
  let d = a.filterIt(it in {'0' .. '9'}).join
  if d.len > 0: parseInt(d) else: 0
acOrder.sort(proc(a, b: string): int = cmp(numeroAc(a), numeroAc(b)))
for ac in acOrder:
  let ok = acPass[ac] == acTotal[ac]
  totalPass += acPass[ac]
  totalAll += acTotal[ac]
  if not ok: inc acFail
  echo align(ac, 5) & "  " & (if ok: "PASS " else: "FAIL ") & $acPass[ac] & "/" & $acTotal[ac]
  if not ok:
    for d in details[ac]: echo "        - " & d
for n in nonEsercitati: echo "non esercitato " & n
echo "controlli: " & $totalPass & "/" & $totalAll & " PASS; criteri non riusciti: " & $acFail &
  "; non esercitati: " & $nonEsercitati.len & "; durata suite: " & formatFloat(epochTime() - t0, ffDecimal, 2) & " s"
quit(if totalPass == totalAll: 0 else: 1)
