# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Noli Paolo
# 160:1:1 Fornitore `locale`: una richiesta HTTP a un server compatibile con
# 160:1:2 l'API OpenAI di llama-server. Solo std/httpclient, std/json e std/asyncdispatch; solo `http://` (niente -d:ssl),
# 160:1:3 nessun proxy. Non avvia processi. L'uscita non è affidabile: la valuta il chiamante, per intero.
# 160:1:4 Una scadenza sola e «Ferma» si guardano ogni 150 ms con `poll`: il `timeout` di httpclient vale per ogni operazione
# 160:1:5 sul socket, non per la chiamata intera (sezione 7.1). La risoluzione di un nome è una chiamata di sistema che
# 160:1:6 non si interrompe: per un indirizzo numerico non conta; per un nome, finisce da sola.
import std/[asyncdispatch, httpclient, json, strutils, monotimes, times, os]
import bcddllm

const
  SchemaRefine5 = staticRead("../modelli/risposta_refine_5.schema.json")
  SchemaRefine4 = staticRead("../modelli/risposta_refine_4.schema.json")
  SchemaCoerenza1 = staticRead("../modelli/risposta_coerenza_1.schema.json")
  SchemaSemplifica1 = staticRead("../modelli/risposta_semplifica_1.schema.json")
  MaxEnvelope* = 4 * 1024 * 1024      # sezione 4.4, punto 1
  StepMs = 150                        # sezione 7.1: 100-200 ms
  MaxTokensVeloce = 8192              # sezione 3.1
  MaxTokensAccurato = 16384

type
  RawKind = enum rkPending, rkDone, rkUnreachable, rkTimeout, rkInterrupted

  RawHttp = ref object
    kind: RawKind
    status: int
    body: string
    cause: string
    tooBig: bool

proc oneLine(s: string, maxLen: int): string =
  ## 161:1:1 Una riga sola: controlli e a capo diventano '?', al più maxLen byte.
  for c in s:
    if result.len >= maxLen: break
    result.add (if c < ' ' or c == '\127': '?' else: c)

proc doCall(client: AsyncHttpClient, meth: HttpMethod, url, body: string, r: RawHttp) {.async.} =
  ## 161:2:1 Richiesta e lettura del corpo; ogni eccezione prima della risposta è «non raggiungibile».
  try:
    let resp = await client.request(url, meth, body)
    r.status = int(resp.code)
    let cl = resp.headers.getOrDefault("content-length")
    if cl.len in 1 .. 12 and cl.allCharsInSet({'0' .. '9'}) and parseBiggestInt(cl) > MaxEnvelope:
      r.tooBig = true
      r.kind = rkDone
      return
    let b = await resp.body
    if b.len > MaxEnvelope: r.tooBig = true
    else: r.body = b
    r.kind = rkDone
  except CatchableError as e:
    r.kind = rkUnreachable
    r.cause = oneLine(e.msg, 200)

proc httpDo(meth: HttpMethod, url, body, key: string, limitSec: int): (RawHttp, int) =
  ## 161:3:1 Una chiamata con una scadenza sola e l'interruzione. Restituisce l'esito grezzo e la durata in ms.
  let t0 = getMonoTime()
  let hs = newHttpHeaders()
  if body.len > 0: hs["Content-Type"] = "application/json"
  if key.len > 0: hs["Authorization"] = "Bearer " & key
  let client = newAsyncHttpClient(userAgent = "bcdd", maxRedirects = 0, proxy = nil, headers = hs)
  let r = RawHttp(kind: rkPending)
  let fut = doCall(client, meth, url, body, r)
  let deadline = limitSec * 1000
  while not fut.finished:
    if interrupted():
      r.kind = rkInterrupted
      break
    let el = int((getMonoTime() - t0).inMilliseconds)
    if el >= deadline:
      r.kind = rkTimeout
      break
    try:
      poll(min(StepMs, deadline - el))
    except ValueError:
      sleep(10)
    except CatchableError:
      sleep(10)
  try: client.close()      # a scadenza o interruzione chiude la connessione, e il server lo vede
  except CatchableError: discard
  (r, int((getMonoTime() - t0).inMilliseconds))

proc schemaOf(entity: bool): JsonNode =
  parseJson((if entity: SchemaRefine4 else: SchemaRefine5).strip())

proc schemaCoerenza*(): JsonNode = parseJson(SchemaCoerenza1.strip())

proc schemaSemplifica*(): JsonNode = parseJson(SchemaSemplifica1.strip())

proc buildBodyS*(modello, modo, schemaName: string, schema: JsonNode, request: string): string =
  ## 162:1:1 Sezione 3.1: un solo messaggio `user` con la richiesta così com'è; `model` solo se configurato; stream falso;
  ## lo schema del formato; i soli `chat_template_kwargs` della variante A (sezione 6.1).
  ## 162:1:2 il nome e lo schema sono parametri, così il corpo di `refine` resta lo stesso byte per byte.
  var j = newJObject()
  if modello.len > 0: j["model"] = %modello
  j["messages"] = %*[{"role": "user", "content": request}]
  j["stream"] = %false
  j["max_tokens"] = %(if modo == "accurato": MaxTokensAccurato else: MaxTokensVeloce)
  j["response_format"] = %*{"type": "json_schema",
    "json_schema": {"name": schemaName, "strict": true, "schema": schema}}
  j["chat_template_kwargs"] =
    if modo == "accurato": %*{"enable_thinking": true, "reasoning_effort": "low"}
    else: %*{"enable_thinking": false}
  $j

proc buildBody*(modello, modo: string, entity: bool, request: string): string =
  buildBodyS(modello, modo, (if entity: "bcdd_refine_4" else: "bcdd_refine_5"), schemaOf(entity), request)

proc strOf(n: JsonNode, k: string): string =
  if n == nil or n.kind != JObject: return ""
  let v = n.getOrDefault(k)
  if v != nil and v.kind == JString: v.str else: ""

proc callLocalS*(indirizzo, modello, chiave, modo, schemaName: string, schema: JsonNode, request: string, limitSec: int): LlmResult =
  ## 163:1:1 La chiamata di inferenza: `POST INDIRIZZO/v1/chat/completions`. `output` è `content`; il ragionamento non entra
  ## mai (sezione 4.4, punto 3). Cause di loBadEnvelope: "nojson", "nochoices", "big".
  let (r, ms) = httpDo(HttpPost, indirizzo & "/v1/chat/completions", buildBodyS(modello, modo, schemaName, schema, request), chiave, limitSec)
  result.durationMs = ms
  case r.kind
  of rkTimeout:
    result.outcome = loTimeout
    return
  of rkInterrupted:
    result.outcome = loInterrupted
    return
  of rkUnreachable, rkPending:
    result.outcome = loUnreachable
    result.cause = r.cause
    return
  of rkDone: discard
  result.httpStatus = r.status
  if r.tooBig:
    result.outcome = loBadEnvelope
    result.cause = "big"
    return
  var env: JsonNode = nil
  try: env = parseJson(r.body)
  except CatchableError: env = nil
  if r.status != 200:
    result.outcome = loHttp
    if env != nil and env.kind == JObject:
      result.errout = strOf(env.getOrDefault("error"), "message")
    return
  if env == nil:
    result.outcome = loBadEnvelope
    result.cause = "nojson"
    return
  let ch = if env.kind == JObject: env.getOrDefault("choices") else: nil
  if ch == nil or ch.kind != JArray or ch.len == 0 or ch[0].kind != JObject or
      ch[0].getOrDefault("message") == nil or ch[0]["message"].kind != JObject:
    result.outcome = loBadEnvelope
    result.cause = "nochoices"
    return
  let msg = ch[0]["message"]
  result.output = strOf(msg, "content")
  result.reasoning = strOf(msg, "reasoning_content").len > 0
  result.finish = strOf(ch[0], "finish_reason")
  result.modelName = strOf(env, "model")
  result.outcome = loOk

proc callLocal*(indirizzo, modello, chiave, modo: string, entity: bool, request: string, limitSec: int): LlmResult =
  ## 163:2:1 La chiamata di `refine`: lo schema è quello del formato bcdd-refine-4 (entità) o bcdd-refine-5.
  callLocalS(indirizzo, modello, chiave, modo, (if entity: "bcdd_refine_4" else: "bcdd_refine_5"), schemaOf(entity), request, limitSec)

type ModelsProbe* = object
  ok*: bool
  models*: seq[string]
  error*: string

proc probeModels*(indirizzo, chiave: string, limitSec: int): ModelsProbe =
  ## 164:1:1 `bcdd llm --prova`: una sola `GET INDIRIZZO/v1/models`, i nomi dei modelli serviti.
  let (r, _) = httpDo(HttpGet, indirizzo & "/v1/models", "", chiave, limitSec)
  case r.kind
  of rkTimeout:
    result.error = "timeout"
    return
  of rkInterrupted:
    result.error = "interrupted"
    return
  of rkUnreachable, rkPending:
    result.error = r.cause
    return
  of rkDone: discard
  if r.tooBig:
    result.error = "answer over 4 MiB"
    return
  if r.status != 200:
    result.error = "HTTP " & $r.status
    return
  try:
    let env = parseJson(r.body)
    let d = if env.kind == JObject: env.getOrDefault("data") else: nil
    if d == nil or d.kind != JArray:
      result.error = "no data"
      return
    for m in d:
      let id = strOf(m, "id")
      if id.len > 0: result.models.add oneLine(id, 200)
    result.ok = true
  except CatchableError:
    result.error = "not JSON"

proc registryModel*(name: string): string =
  ## 165:1:1 Sezione 4.1: il nome del modello dalla busta, con controlli e tabulatori sostituiti da `?`, al più 80 caratteri; `?` se manca.
  if name.len == 0: return "?"
  oneLine(name, 80)
