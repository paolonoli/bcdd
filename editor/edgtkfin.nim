# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Noli Paolo
# 007:3:1 edgtkfin: il livello di piattaforma di Linux: la finestra GTK3, la vista WebKit2GTK 4.1, il ponte pagina-Nim e i processi
# con GSubprocess. Il codice è quello che prima stava in `edfinestra`, spostato qui senza cambiare comportamento; l'interfaccia
# (`apri`, `valuta`, `lanciaSincrono`, `avviaAsincrono`, `fermaAsincrono`, `asincronoInCorso`, `remoto`) è la stessa di `edwebview2`.
# Le procedure `cdecl` non catturano niente: lo stato sta in variabili globali del modulo.
import std/[os, strutils]
import edgtk, edbcdd, edtesti, edtraccia, edfintipi
export edfintipi

var
  remoto*: bool                          ## i pixel viaggiano su una rete (ssh -X): la pagina lo sa dalla classe `remoto` di body
  gest: Gestori
  finestra, vista: pointer
  primaNavigazione = true
  asSub: pointer = nil                   # il processo asincrono in corso (il `bcdd refine --json` che chiama l'LLM)
  asInb: pointer = nil
  asFine: FineProcesso = nil

# 007:3:2 I lanci: g_subprocess_newv con gli argomenti uno per uno, senza shell (`lanciaSincrono`, con il tempo massimo di, sta dopo `iniziaGtk`)
proc cbAsincrono(src, res, data: pointer) {.cdecl.} =
  var bo, be: pointer
  var err: ptr GError
  let ok = g_subprocess_communicate_finish(src, res, addr bo, addr be, addr err)
  var o, e = ""
  var codice = 255
  var segnalato = false
  if ok != 0:
    var n: csize_t
    if bo != nil:
      let p = g_bytes_get_data(bo, addr n)
      if p != nil and n > 0:
        o = newString(int(n))
        copyMem(addr o[0], p, int(n))
      g_bytes_unref(bo)
    if be != nil:
      let p = g_bytes_get_data(be, addr n)
      if p != nil and n > 0:
        e = newString(int(n))
        copyMem(addr e[0], p, int(n))
      g_bytes_unref(be)
    if g_subprocess_get_if_exited(src) != 0: codice = int(g_subprocess_get_exit_status(src))
    elif g_subprocess_get_if_signaled(src) != 0: segnalato = true
  elif err != nil:
    e = $err.message
    g_error_free(err)
  if asInb != nil:
    g_bytes_unref(asInb)
    asInb = nil
  g_object_unref(src)
  asSub = nil
  let f = asFine
  asFine = nil
  if f != nil: f(o, e, codice, segnalato)

proc avviaAsincrono*(argv: seq[string], input: string, fine: FineProcesso, errore: var string): bool =
  ## Lancia senza aspettare (il ciclo di GTK resta libero); `fine` è chiamata dal ciclo a processo finito. Se non parte: false e `errore`.
  var av = allocCStringArray(argv)
  var err: ptr GError
  let sub = g_subprocess_newv(av, G_SUBPROCESS_FLAGS_STDIN_PIPE or G_SUBPROCESS_FLAGS_STDOUT_PIPE or G_SUBPROCESS_FLAGS_STDERR_PIPE,
    addr err)
  deallocCStringArray(av)
  if sub == nil:
    errore = tx(kImpossibileLanciare, argv[0])
    if err != nil:
      errore = $err.message
      g_error_free(err)
    return false
  asSub = sub
  asFine = fine
  asInb = if input.len > 0: g_bytes_new(unsafeAddr input[0], csize_t(input.len)) else: g_bytes_new(nil, 0)
  g_subprocess_communicate_async(sub, asInb, nil, cbAsincrono, nil)
  true

proc asincronoInCorso*(): bool = asSub != nil

proc fermaAsincrono*() =
  ## SIGINT al processo asincrono, se c'è: `bcdd` esce con 130 e lascia il giro com'è.
  if asSub != nil: g_subprocess_send_signal(asSub, 2)

# 007:3:3 Nim -> pagina
type Chiamata = object
  cb: RispostaJs
  dato: int

proc cbValuta(src, res, data: pointer) {.cdecl.} =
  let ch = cast[ptr Chiamata](data)
  var err: ptr GError
  let v = webkit_web_view_evaluate_javascript_finish(src, res, addr err)
  var r = ""
  var ha = false
  if v != nil:
    let c = jsc_value_to_string(v)
    if c != nil:
      r = $c
      ha = true
      g_free(c)
    g_object_unref(v)
  var e = ""
  if err != nil:
    e = $err.message
    g_error_free(err)
  let cb = ch.cb
  let dato = ch.dato
  dealloc(ch)
  if cb != nil: cb(r, ha, e, dato)

proc valuta*(js: string, espr: string, cb: RispostaJs, dato = 0) =
  ## Esegue `js` nella pagina e poi valuta l'espressione `espr` (può essere vuota); `cb` riceve il valore di `espr` in testo.
  let tutto = if espr.len > 0: js & " " & espr & ";" else: js
  let ch = cast[ptr Chiamata](alloc0(sizeof(Chiamata)))
  ch.cb = cb
  ch.dato = dato
  webkit_web_view_evaluate_javascript(vista, cstring(tutto), tutto.len, nil, nil, nil, cbValuta, ch)

# 007:3:4 Pagina -> Nim e gli eventi della finestra
proc cbMessaggio(mgr, valore, data: pointer) {.cdecl.} =
  # in WebKit2GTK 4.1 il valore del segnale è sempre un WebKitJavascriptResult: nessun controllo di tipo a runtime
  let c = jsc_value_to_json(webkit_javascript_result_get_js_value(valore), 0)
  if c == nil: return
  let testo = $c
  g_free(c)
  if gest.messaggio != nil: gest.messaggio(testo)

proc cbAttiva(obj, pspec, data: pointer) {.cdecl.} =
  if gest.attiva != nil: gest.attiva(gtk_window_is_active(finestra) != 0)

var passoDaFare: proc() {.nimcall.}

proc cbPasso(data: pointer): cint {.cdecl.} =
  let f = passoDaFare
  passoDaFare = nil
  if f != nil: f()
  0                                      # G_SOURCE_REMOVE: una volta sola

proc prossimoPasso*(fn: proc() {.nimcall.}) =
  ## `fn` gira una volta sul ciclo principale, quando non c'è niente di più urgente (disegno, messaggi): fra un passo e l'altro il ciclo
  ## degli eventi lavora, e la pagina si ridisegna. Non è un timer: nessun ritardo, nessuna ripetizione.
  passoDaFare = fn
  discard g_idle_add(cbPasso, nil)

proc cbCaricata(v: pointer, evento: cint, data: pointer) {.cdecl.} =
  if evento == WEBKIT_LOAD_FINISHED and gest.caricata != nil: gest.caricata()

proc cbPolicy(v, decisione: pointer, tipo: cint, data: pointer): cint {.cdecl.} =
  ## Passa solo la prima navigazione (il caricamento di load_html); tutto il resto si ignora.
  if tipo == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION and primaNavigazione:
    primaNavigazione = false
    webkit_policy_decision_use(decisione)
  else:
    webkit_policy_decision_ignore(decisione)
  result = 1

proc cbMenu(v, menu, evento, hit, data: pointer): cint {.cdecl.} = 1

proc cbChiusa(obj, data: pointer) {.cdecl.} =
  # una finestra chiusa mentre l'LLM lavora ferma anche bcdd; il giro resta aperto e alla prossima apertura si riprende o si chiude
  if gest.chiusa != nil: gest.chiusa()
  gtk_main_quit()

proc impostazioni(s: pointer, politica: PoliticaGrafica) =
  # 005:5:2 Lo scorrimento animato di WebKit costa un fotogramma intero per passo (62 contro 15 MB per tre tacche via ssh -X)
  webkit_settings_set_enable_smooth_scrolling(s, 0)
  case politica
  of pgSpenta: webkit_settings_set_hardware_acceleration_policy(s, WEBKIT_HW_POLICY_NEVER)
  of pgAccesa: webkit_settings_set_hardware_acceleration_policy(s, WEBKIT_HW_POLICY_ALWAYS)
  of pgPredefinita: discard
  webkit_settings_set_enable_developer_extras(s, 0)
  webkit_settings_set_javascript_can_open_windows_automatically(s, 0)
  webkit_settings_set_enable_html5_local_storage(s, 0)
  webkit_settings_set_enable_html5_database(s, 0)
  webkit_settings_set_enable_page_cache(s, 0)
  webkit_settings_set_allow_file_access_from_file_urls(s, 0)
  webkit_settings_set_allow_universal_access_from_file_urls(s, 0)
  webkit_settings_set_enable_webgl(s, 0)
  webkit_settings_set_enable_webaudio(s, 0)

var gtkIniziato = false

proc iniziaGtk(): bool =
  ## Una sola volta: la finestra di scelta della cartella e la finestra dell'editor condividono l'inizializzazione.
  if gtkIniziato: return true
  # 005:6:1 Tastiera con GTK_IM_MODULE=xim senza server XIM (minthome): si passa al contesto semplice prima di gtk_init
  let im = metodoInput(getEnv("GTK_IM_MODULE"), getEnv("XMODIFIERS"))
  if im.len > 0:
    putEnv("GTK_IM_MODULE", im)
    traccia("input " & im)
  var argc: cint = 0
  if gtk_init_check(addr argc, nil) == 0: return false
  gtkIniziato = true
  true

# 007:3:2b (TM1-TM9) Un lancio che aspetta, con il tempo massimo. Il processo gira con `g_subprocess_communicate_async` in un contesto di GLib
# PRIVATO (thread-default) che si fa girare soltanto qui: il ciclo della pagina resta fermo come prima, nessun messaggio della pagina si esegue durante
# l'attesa (garanzia e-8 invariata: il limite è un'attesa nel programma, non un osservatore nella pagina). Allo scadere si apre la finestra di dialogo nativa e modale
# (`gtk_dialog_run` fa girare il ciclo vero: i messaggi della pagina e il cambio di fuoco si ignorano per `attesaBcdd`, TM9).
var
  lanFinito, lanScaduto: bool
  lanRes: pointer                        # il GAsyncResult del processo finito
  dlgAttesa: pointer                     # la finestra di dialogo aperta (per la risposta automatica della versione di prova)

proc cbLancioFine(src, res, data: pointer) {.cdecl.} =
  lanRes = g_object_ref(res)
  lanFinito = true

proc cbLancioScade(data: pointer): cint {.cdecl.} =
  lanScaduto = true
  0                                      # G_SOURCE_REMOVE

proc attendiLancio(ctx: pointer, ms: int): bool =
  ## Fa girare solo il contesto privato fino alla fine del processo o alla scadenza (orologio di GLib, monotono). true se il processo è finito.
  lanScaduto = false
  let src = g_timeout_source_new(cuint(ms))
  g_source_set_callback(src, cbLancioScade, nil, nil)
  discard g_source_attach(src, ctx)
  while not lanFinito and not lanScaduto: discard g_main_context_iteration(ctx, 1)
  g_source_destroy(src)
  g_source_unref(src)
  lanFinito

proc cbRispostaProva(data: pointer): cint {.cdecl.} =
  ## Solo la versione di prova (TM10): consegna l'eventuale messaggio della pagina (TM9) e risponde alla finestra di dialogo con la lettera della sequenza.
  when defined(bcddEditorProva):
    let m = messaggioProvaAttesa()
    if m.len > 0 and gest.messaggio != nil:
      traccia("attesa messaggio consegnato")
      gest.messaggio(m)
    let r = rispostaAttesaProva()
    traccia("attesa risposta " & $r)
    if dlgAttesa != nil: gtk_dialog_response(dlgAttesa, if r == 'R': 1 else: 2)
  0

proc chiediAttesa(descr: string, apertura: bool, secondi: int): bool =
  ## TM3: la finestra di dialogo nativa e modale sulla finestra principale, con «Riprova» (predefinito) e «Interrompi». true: Riprova.
  ## Senza display non si può chiedere: si interrompe.
  if not iniziaGtk(): return false
  let titolo = tx(kAttesaTitolo)
  let corpo = tx(if apertura: kAttesaTesto else: kAttesaTestoAzione, descr, $secondi).replace("<br>", "\n")
  traccia("attesa finestra " & titolo & " | " & corpo.replace("\n", " / "))
  let d = gtk_message_dialog_new(finestra, 1.cint, 1.cint, 0.cint, nil)           # GTK_DIALOG_MODAL, GTK_MESSAGE_WARNING, GTK_BUTTONS_NONE
  gtk_window_set_title(d, cstring(titolo))
  g_object_set(d, "text", cstring(titolo), nil)
  g_object_set(d, "secondary-text", cstring(corpo), nil)
  discard gtk_dialog_add_button(d, cstring(tx(kAttesaRiprova)), 1)
  discard gtk_dialog_add_button(d, cstring(tx(kAttesaInterrompi)), 2)
  gtk_dialog_set_default_response(d, 1)
  dlgAttesa = d
  when defined(bcddEditorProva):
    if getEnv("BCDD_EDITOR_PROVA_ATTESA").len > 0 or getEnv("BCDD_EDITOR_PROVA_LIMITE").len > 0: discard g_idle_add(cbRispostaProva, nil)
  let r = gtk_dialog_run(d)
  gtk_widget_destroy(d)
  dlgAttesa = nil
  while gtk_events_pending() != 0: discard gtk_main_iteration()
  r != 2

proc leggiBuffer(b: pointer): string =
  if b == nil: return ""
  var n: csize_t
  let p = g_bytes_get_data(b, addr n)
  if p != nil and n > 0:
    result = newString(int(n))
    copyMem(addr result[0], p, int(n))
  g_bytes_unref(b)

proc lanciaSincrono*(argv: seq[string], input = "", descr = "", conLimite = true): (string, string, int) =
  ## Lancia e aspetta: (standard output, standard error, codice). Se non parte: ("", messaggio, 255). Con `conLimite` (TM1: ogni comando `bcdd` tranne `refine`)
  ## l'attesa ha un limite di 30 s per lancio (TM2); allo scadere la finestra di dialogo chiede (TM3): «Riprova» aspetta altri 30 s lo stesso processo, senza
  ## rilanciarlo (TM4); «Interrompi» manda SIGINT, dopo 5 s SIGKILL, dopo altri 3 s abbandona (TM5) e `esitoLancio` lo dice. `descr` è «bcdd check Luce.csc».
  esitoLancio = elNormale
  var av = allocCStringArray(argv)
  var err: ptr GError
  let sub = g_subprocess_newv(av, G_SUBPROCESS_FLAGS_STDIN_PIPE or G_SUBPROCESS_FLAGS_STDOUT_PIPE or G_SUBPROCESS_FLAGS_STDERR_PIPE,
    addr err)
  deallocCStringArray(av)
  if sub == nil:
    var m = tx(kImpossibileLanciare, argv[0])
    if err != nil:
      m = $err.message
      g_error_free(err)
    return ("", m, 255)
  let limite = if conLimite: limiteLancioMs() else: 0
  attesaBcdd = true
  defer: attesaBcdd = false
  let ctx = g_main_context_new()
  g_main_context_push_thread_default(ctx)
  lanFinito = false
  lanRes = nil
  # con STDIN_PIPE il buffer non può essere NULL: per nessun input ne basta uno vuoto
  let inb = if input.len > 0: g_bytes_new(unsafeAddr input[0], csize_t(input.len)) else: g_bytes_new(nil, 0)
  g_subprocess_communicate_async(sub, inb, nil, cbLancioFine, nil)
  var abbandonato = false
  if limite == 0:
    while not lanFinito: discard g_main_context_iteration(ctx, 1)
  else:
    var finito = attendiLancio(ctx, limite)
    while not finito:
      traccia("attesa scaduta " & descr)
      if chiediAttesa(descr, inApertura, secondiDi(limite)):
        traccia("attesa riprova")
        finito = attendiLancio(ctx, limite)                    # TM4: lo stesso processo, altri 30 s; se è finito intanto, l'esito si usa subito (TM6)
      else:
        while g_main_context_iteration(ctx, 0) != 0: discard       # mentre la finestra era aperta il contesto non girava: il processo può aver finito (TM6)
        if lanFinito:
          esitoLancio = elInterrottoFinito                     # TM6: il processo ha finito mentre la finestra era aperta
        else:
          esitoLancio = elInterrotto
          g_subprocess_send_signal(sub, 2)                     # TM5: SIGINT, che `bcdd` sa gestire (`deferInterrupt`: un file non resta mai a metà)
          if not attendiLancio(ctx, 5000):
            traccia("interruzione: SIGKILL " & descr)
            g_subprocess_force_exit(sub)
            if not attendiLancio(ctx, 3000):
              traccia("interruzione: processo abbandonato " & descr)
              abbandonato = true
        break
  g_main_context_pop_thread_default(ctx)
  var o, e = ""
  var codice = 255
  if esitoLancio == elInterrotto:
    if lanRes != nil:
      var bo, be: pointer
      var err2: ptr GError
      discard g_subprocess_communicate_finish(sub, lanRes, addr bo, addr be, addr err2)
      if err2 != nil: g_error_free(err2)
      discard leggiBuffer(bo)
      discard leggiBuffer(be)
      g_object_unref(lanRes)
      lanRes = nil
    if not abbandonato:
      g_main_context_unref(ctx)
      g_object_unref(sub)
    return ("", tx(kComandoInterrotto, descr), 255)
  var ok = 0.cint
  if lanRes != nil:
    var bo, be: pointer
    ok = g_subprocess_communicate_finish(sub, lanRes, addr bo, addr be, addr err)
    o = leggiBuffer(bo)
    e = leggiBuffer(be)
    g_object_unref(lanRes)
    lanRes = nil
  if ok != 0:
    if g_subprocess_get_if_exited(sub) != 0: codice = int(g_subprocess_get_exit_status(sub))
  elif err != nil:
    e = $err.message
    g_error_free(err)
  g_main_context_unref(ctx)
  g_object_unref(sub)
  (o, e, codice)

proc scegliCartelle*(titolo, annulla, scegli, iniziale: string, aggiungi = false): Scelta =
  ## la finestra di scelta delle cartelle del sistema (GTK, SELECT_FOLDER, scelta multipla, anche posti che non sono locali:
  ## quelli di gvfs si danno col percorso locale della FUSE). Parte da `iniziale` se non è vuota. `ok` falso: GTK non apre il display.
  when defined(bcddEditorProva):
    # solo la versione di prova: la variabile BCDD_EDITOR_PROVA_CARTELLA (BCDD_EDITOR_PROVA_AGGIUNGI con `aggiungi`) (cartelle separate da `|`) sceglie senza finestra, `-` annulla
    let finta = getEnv(if aggiungi: "BCDD_EDITOR_PROVA_AGGIUNGI" else: "BCDD_EDITOR_PROVA_CARTELLA")   # nomi solo nella versione di prova
    if finta.len > 0:
      traccia("scelta finta " & finta)
      return sceltaDaGancio(finta)
  if not iniziaGtk(): return Scelta()
  traccia("scelta cartella iniziale=" & iniziale)
  result.ok = true
  let d = gtk_file_chooser_dialog_new(cstring(titolo), nil, GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER,
    cstring(annulla), GTK_RESPONSE_CANCEL, cstring(scegli), GTK_RESPONSE_ACCEPT, nil)
  if finestra != nil: gtk_window_set_transient_for(d, finestra)      # «Aggiungi cartella»: la finestra dell'editor è già aperta
  gtk_file_chooser_set_select_multiple(d, 1)
  gtk_file_chooser_set_local_only(d, 0)
  # senza cartella ricordata GTK partirebbe dai «Recenti», dove il comando «Scegli» è spento e il percorso scritto non porta da nessuna parte: si parte dalla cartella personale
  discard gtk_file_chooser_set_current_folder(d, cstring(if iniziale.len > 0: iniziale else: getHomeDir()))
  if gtk_dialog_run(d) == GTK_RESPONSE_ACCEPT:
    let lista = gtk_file_chooser_get_files(d)
    var n = lista
    while n != nil:
      let p = g_file_get_path(n.data)
      if p != nil:
        result.cartelle.add $p
        g_free(p)
      else:
        let u = g_file_get_uri(n.data)
        if u != nil:
          result.rifiutate.add $u
          g_free(u)
      g_object_unref(n.data)
      n = n.next
    g_slist_free(lista)
  gtk_widget_destroy(d)
  while gtk_events_pending() != 0: discard gtk_main_iteration()    # la finestra sparisce prima che l'editor ne apra un'altra

proc scegliFile*(titolo, annulla, scegli, iniziale, filtroNome: string): Scelta =
  ## : la finestra di scelta di un file `.md` del sistema (GTK, OPEN, un file, filtro `*.md`), che parte
  ## da `iniziale`. `ok` falso: GTK non apre il display. Annullata: nessun percorso. Il percorso scelto è in `cartelle[0]`.
  when defined(bcddEditorProva):
    # solo la versione di prova: BCDD_EDITOR_PROVA_RINVIO (un percorso, `-` annulla) sceglie senza finestra
    let finta = getEnv("BCDD_EDITOR_PROVA_RINVIO")   # nome solo nella versione di prova
    if finta.len > 0:
      traccia("scelta finta file " & finta)
      result.ok = true
      if finta != "-": result.cartelle.add finta
      return
  if not iniziaGtk(): return Scelta()
  traccia("scelta file iniziale=" & iniziale)
  result.ok = true
  let d = gtk_file_chooser_dialog_new(cstring(titolo), nil, GTK_FILE_CHOOSER_ACTION_OPEN,
    cstring(annulla), GTK_RESPONSE_CANCEL, cstring(scegli), GTK_RESPONSE_ACCEPT, nil)
  if finestra != nil: gtk_window_set_transient_for(d, finestra)
  gtk_file_chooser_set_local_only(d, 0)
  let f = gtk_file_filter_new()
  gtk_file_filter_set_name(f, cstring(filtroNome))
  gtk_file_filter_add_pattern(f, "*.md")
  gtk_file_chooser_add_filter(d, f)
  discard gtk_file_chooser_set_current_folder(d, cstring(if iniziale.len > 0: iniziale else: getHomeDir()))
  if gtk_dialog_run(d) == GTK_RESPONSE_ACCEPT:
    let p = gtk_file_chooser_get_filename(d)
    if p != nil:
      result.cartelle.add $p
      g_free(p)
  gtk_widget_destroy(d)
  while gtk_events_pending() != 0: discard gtk_main_iteration()

proc apriEsterno*(bersaglio: string): bool =
  ## : apre un file (percorso locale) o un indirizzo http(s) con l'applicazione predefinita del sistema.
  ## Nessun accesso alla rete da parte dell'editor: lo fa l'applicazione scelta dal sistema. Falso se il sistema non sa aprirlo.
  var err: ptr GError = nil
  var uri = bersaglio
  if not (bersaglio.startsWith("http://") or bersaglio.startsWith("https://")):
    let u = g_filename_to_uri(cstring(bersaglio), nil, addr err)
    if u == nil:
      if err != nil: g_error_free(err)
      return false
    uri = $u
    g_free(u)
  result = g_app_info_launch_default_for_uri(cstring(uri), nil, addr err) != 0
  if err != nil: g_error_free(err)

proc mostraErrore*(titolo, testo: string) =
  ## su Linux gli errori d'avvio vanno solo sullo standard error (già scritti da chi chiama); su Windows anche in una finestra.
  discard

proc apri*(sc: Scheda, g: Gestori): string =
  ## Apre la finestra e gira finché non è chiusa. Ritorna "" a chiusura normale, altrimenti il codice del messaggio di errore da dire
  ## ("display": GTK non apre il display).
  gest = g
  # La composizione si decide per caso, mai con putEnv: via ssh -X resta accesa (senza, ogni ridisegno lascia vedere
  # lo sfondo di GTK: lampo misurato il 2026-10-19), in locale è spenta (in VM senza GPU, macchina-prova, con la composizione accesa la
  # finestra non si ridimensiona e perde parti). Precedenza e rilevazione: sceltaGrafica in edbcdd.nim.
  let scelta = sceltaGrafica(getEnv("WEBKIT_DISABLE_COMPOSITING_MODE"), getEnv("BCDD_EDITOR_COMPOSITING"), getEnv("DISPLAY"))
  remoto = scelta.remoto
  traccia("grafica remoto=" & $scelta.remoto & " politica=" & $scelta.politica & " (" & scelta.perche & ")")
  if not iniziaGtk(): return "display"
  # Il cursore che lampeggia ridisegna la vista intera a ogni lampo: 54 MB in 4 s via ssh -X con un campo di testo con il fuoco (P2)
  g_object_set(gtk_settings_get_default(), "gtk-cursor-blink", 0.cint, nil)
  finestra = gtk_window_new(GTK_WINDOW_TOPLEVEL)
  gtk_window_set_title(finestra, cstring(sc.titolo))
  when defined(bcddEditorProva):
    # solo la versione di prova: la misura a larghezze diverse (BCDD_EDITOR_PROVA_DIM=1024x700)
    let dimP = sc.dimensioniProva.split('x')
    if dimP.len == 2: gtk_window_set_default_size(finestra, parseInt(dimP[0]).cint, parseInt(dimP[1]).cint)
    else: gtk_window_set_default_size(finestra, 1200, 800)
  else:
    # la finestra si apre massimizzata, nell'area di lavoro (non a schermo intero); senza gestore di finestre, che non
    # può massimizzare, la dimensione di partenza è quella dello schermo meno un margine per i pannelli
    let scr = gdk_screen_get_default()
    let sw = if scr != nil: int(gdk_screen_get_width(scr)) else: 1200
    let sh = if scr != nil: int(gdk_screen_get_height(scr)) else: 800
    gtk_window_set_default_size(finestra, max(640, sw - 8).cint, max(480, sh - 48).cint)
    gtk_window_maximize(finestra)
  let ctx = webkit_web_context_new_ephemeral()
  vista = webkit_web_view_new_with_context(ctx)
  impostazioni(webkit_web_view_get_settings(vista), scelta.politica)
  # Lo sfondo della vista prima che la pagina sia disegnata: il tema di partenza è «notte» (--bg #0D1117); senza,
  # all'apertura la finestra resta bianca per un istante (misurato via ssh -X su Xvfb).
  # segue il tema ricordato: #0D1117 (notte) o #F1F2EE (giorno), i --bg di pagina.css
  var sfondo = if sc.giorno: GdkRGBA(red: 241.0 / 255, green: 242.0 / 255, blue: 238.0 / 255, alpha: 1.0)
    else: GdkRGBA(red: 13.0 / 255, green: 17.0 / 255, blue: 23.0 / 255, alpha: 1.0)
  webkit_web_view_set_background_color(vista, addr sfondo)
  gtk_widget_override_background_color(finestra, 0, addr sfondo)
  let ucm = webkit_web_view_get_user_content_manager(vista)
  discard g_signal_connect_data(ucm, "script-message-received::nimBridge", cast[GCallback](cbMessaggio), nil, nil, 0)
  discard webkit_user_content_manager_register_script_message_handler(ucm, "nimBridge")
  for s in sc.script:
    webkit_user_content_manager_add_script(ucm, webkit_user_script_new(cstring(s),
      WEBKIT_USER_CONTENT_INJECT_TOP_FRAME, WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_END, nil, nil))
  discard g_signal_connect_data(vista, "decide-policy", cast[GCallback](cbPolicy), nil, nil, 0)
  discard g_signal_connect_data(vista, "context-menu", cast[GCallback](cbMenu), nil, nil, 0)
  discard g_signal_connect_data(vista, "load-changed", cast[GCallback](cbCaricata), nil, nil, 0)
  gtk_container_add(finestra, vista)
  discard g_signal_connect_data(finestra, "notify::is-active", cast[GCallback](cbAttiva), nil, nil, 0)
  discard g_signal_connect_data(finestra, "destroy", cast[GCallback](cbChiusa), nil, nil, 0)
  gtk_widget_show_all(finestra)
  webkit_web_view_load_html(vista, cstring(sc.html), nil)
  gtk_main()
  ""
