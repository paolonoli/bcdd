// SPDX-License-Identifier: BSD-3-Clause
// Copyright (c) 2026, Noli Paolo
// 003:1:1 Il JavaScript del programma: entra come WebKitUserScript, non è nella pagina. Disegna il modello
// ricevuto dal programma e manda le azioni del banco; non scrive niente da solo. Testo solo con textContent.
'use strict';
var SVGNS = 'http://www.w3.org/2000/svg';
var M = null;                // il modello del banco, come l'ultimo disegno
var corrente = null;         // il nome dell'entità sul banco
var vista = 'fuori';
var sel = null;              // {tipo: 'entita' | 'csc', nome}: che cosa mostra la scheda
var scomposte = {};          // entità scomposte a mano (vista da dentro anche senza parti)
var moduloAperto = null;
var puntato = null;          // ciò che si può togliere con un clic: {tipo: 'parte' | 'pubblico' | 'passaggio' | 'acc', ...}
var NOME = /^[A-Za-z][A-Za-z0-9_]{0,63}$/;
// 003:1:2 E-4: la lingua della pagina (it | en) e il catalogo TESTI (testi.js, caricato prima di questo file). La lingua viene da
// <html lang> alla partenza e da M.lingua a ogni modello; i testi per la persona stanno tutti nel catalogo, qui solo le chiavi.
var LINGUA = (document.documentElement.getAttribute('lang') === 'it') ? 'it' : 'en';
function T(chiave) {
  var tab = TESTI[LINGUA] || TESTI.en, s = tab[chiave];
  if (s === undefined) s = TESTI.en[chiave];
  if (s === undefined) return chiave;
  var a = arguments;
  return s.replace(/\{(\d+)\}/g, (m, n) => (a[Number(n)] === undefined ? m : String(a[Number(n)])));
}

function svuota(n) { while (n.firstChild) n.removeChild(n.firstChild); }
function el(tag, cls, testo) {
  var e = document.createElement(tag);
  if (cls) e.className = cls;
  if (testo !== undefined && testo !== null) e.textContent = testo;
  return e;
}
function sv(tag, attrs) {
  var e = document.createElementNS(SVGNS, tag);
  for (var k in attrs) e.setAttribute(k, String(attrs[k]));
  return e;
}
function svt(attrs, testo) {
  var t = sv('text', attrs);
  t.textContent = testo;
  return t;
}
function $(id) { return document.getElementById(id); }
function invia(msg) {
  window.__nim = true;
  window.webkit.messageHandlers.nimBridge.postMessage(msg);
}
function entita(nome) {
  if (!M) return null;
  for (var i = 0; i < M.entita.length; i++) if (M.entita[i].nome === nome) return M.entita[i];
  return null;
}
function cscDi(nome) {
  if (!M) return null;
  for (var i = 0; i < M.csc.length; i++) if (M.csc[i].nome === nome) return M.csc[i];
  return null;
}

// ---- l'indicatore di maturità: il livello lo calcola il modello (`maturita`), la pagina lo mostra e basta
var GLIFI_MAT = {vuoto: '\u25CB', bozza: '\u25D4', parte: '\u25D1', approvato: '\u25CF'};
function matLivello(o) { return o && o.maturita && GLIFI_MAT[o.maturita.livello] ? o.maturita.livello : null; }
function matNome(lv, entitaGenere) { return T('mat_' + lv + (entitaGenere ? '_e' : '')); }
// il testo breve del passaggio del mouse: «Connettore: {livello}. Approvate (contratto): {A}; da approvare: {D}»
function matTitolo(o, entitaGenere) {
  var m = o.maturita;
  return T(entitaGenere ? 'mat_tip_ent' : 'mat_tip_csc', matNome(m.livello, entitaGenere), m.A, m.D);
}
// le forme del segno: disegnate, non glifi, perché ◔ e ◑ hanno due colori; stesse forme su WebKitGTK e WebView2.
// ○ vuoto: contorno nel grigio del testo spento; ◔ bozza: contorno e quarto in alto a destra nel giallo di «da approvare»;
// ◑ in parte: metà destra nel verde di «approvata (contratto)», metà sinistra nel giallo; ● approvato: disco nel verde.
// I colori sono i token della Scheda (--okb, --ipob, --muted): cambiano col tema.
function matForme(lv, cx, cy, R) {
  var G = 'var(--ipob)', V = 'var(--okb)', r = R - 0.7, f = [];
  var su = cx + ',' + (cy - R), giu = cx + ',' + (cy + R);
  if (lv === 'vuoto') f.push(sv('circle', {cx: cx, cy: cy, r: r, fill: 'none', stroke: 'var(--muted)', 'stroke-width': 1.4}));
  else if (lv === 'bozza') {
    f.push(sv('path', {d: 'M ' + cx + ',' + cy + ' L ' + su + ' A ' + R + ',' + R + ' 0 0 1 ' + (cx + R) + ',' + cy + ' Z', fill: G, stroke: 'none'}));
    f.push(sv('circle', {cx: cx, cy: cy, r: r, fill: 'none', stroke: G, 'stroke-width': 1.4}));
  } else if (lv === 'parte') {
    f.push(sv('path', {d: 'M ' + su + ' A ' + R + ',' + R + ' 0 0 1 ' + giu + ' Z', fill: V, stroke: 'none'}));
    f.push(sv('path', {d: 'M ' + su + ' A ' + R + ',' + R + ' 0 0 0 ' + giu + ' Z', fill: G, stroke: 'none'}));
  } else f.push(sv('circle', {cx: cx, cy: cy, r: R, fill: V, stroke: 'none'}));
  return f;
}
// il segno in HTML (albero, Scheda): dopo il nome; il glifo resta nel testo (per chi copia e per le prove) ma invisibile, il disegno è un <svg>; `genere` è true per un'entità
function matSegno(o, entitaGenere) {
  var lv = matLivello(o);
  if (!lv) return null;
  var e = el('span', 'mat mat-h mat-' + lv, GLIFI_MAT[lv]);
  var g = sv('svg', {width: 11, height: 11, viewBox: '0 0 11 11', 'aria-hidden': 'true'});
  matForme(lv, 5.5, 5.5, 5).forEach((x) => g.appendChild(x));
  e.appendChild(g);
  e.setAttribute('data-liv', lv);
  e.title = matTitolo(o, entitaGenere);
  return e;
}
// il testo di una etichetta del Banco con il segno in coda (serve a misurarla e accorciarla insieme: il segno è sempre «spazio + un carattere»)
function conSegno(testo, o) { var lv = matLivello(o); return lv ? testo + ' ' + GLIFI_MAT[lv] : testo; }
// l'elemento <text> di un'etichetta del Banco; se `o` ha il segno, `testo` finisce con «spazio + glifo»: il glifo va in un tspan trasparente
// (tiene il posto e il passaggio del mouse) e il disegno lo mette `disegnaSegniSvg` quando il riquadro è disposto
function svtSegno(attrs, testo, o, entitaGenere) {
  var lv = matLivello(o);
  var t = svt(attrs, lv ? testo.slice(0, -1) : testo);
  if (lv) {
    var ts = sv('tspan', {'class': 'mat mat-' + lv, 'data-liv': lv});
    ts.textContent = GLIFI_MAT[lv];
    var ti = sv('title', {});
    ti.textContent = matTitolo(o, entitaGenere);
    ts.appendChild(ti);
    t.appendChild(ts);
  }
  return t;
}
// sul Banco: per ogni segno (tspan trasparente) il disegno sopra il suo glifo; va chiamata con l'<svg> già nel documento
function disegnaSegniSvg(svg) {
  Array.prototype.forEach.call(svg.querySelectorAll('tspan.mat'), (ts) => {
    var ex;
    try { ex = ts.getExtentOfChar(0); } catch (err) { return; }
    var fs = parseFloat(getComputedStyle(ts).fontSize) || 11;
    var R = Math.max(3.5, Math.round(fs * 0.4 * 2) / 2);
    var g = sv('g', {'class': 'mat-f', 'data-liv': ts.getAttribute('data-liv'), 'pointer-events': 'none'});
    matForme(ts.getAttribute('data-liv'), ex.x + ex.width / 2, ex.y + ex.height * 0.56, R).forEach((x) => g.appendChild(x));
    var t = ts.parentNode;
    t.parentNode.insertBefore(g, t.nextSibling);
    ts.__forme = g;
  });
}
// il riepilogo in cima alla Scheda: righe di testo, o [] se il blocco non ha l'indicatore
function matRiepilogo(o, entitaGenere) {
  var lv = matLivello(o);
  if (!lv) return [];
  var m = o.maturita, r = [T('mat_r1', GLIFI_MAT[lv], matNome(lv, entitaGenere))];
  if (lv === 'vuoto') { r.push(T(entitaGenere ? 'mat_vuoto_ent' : 'mat_vuoto_csc')); return r; }
  var r2 = T(m.A === 1 ? 'mat_r2_una' : 'mat_r2', m.A, m.D);
  if (m.U > 0) r2 += T(m.U === 1 ? 'mat_r2_nonric_una' : 'mat_r2_nonric', m.U);
  r.push(r2);
  var r3 = T(entitaGenere ? 'mat_r3_ent' : 'mat_r3_csc', T(m.F === 1 ? 'mat_formale_una' : 'mat_formali', m.F), m.V);
  if (m.X > 0) r3 += T('mat_r3_est', m.X);
  r.push(r3);
  return r;
}

// ---- tema
function applicaTema(notte) {
  document.body.classList.remove('tema-notte', 'tema-giorno');
  document.body.classList.add(notte ? 'tema-notte' : 'tema-giorno');
  $('b-tema').setAttribute('aria-pressed', notte ? 'false' : 'true');
}
function cambiaTema() {
  var notte = !document.body.classList.contains('tema-notte');
  applicaTema(notte);
  // il programma ricorda il tema in un file (una sola fonte, sui due sistemi); nessun ridisegno in risposta, non si passa da invia
  window.webkit.messageHandlers.nimBridge.postMessage({azione: 'tema', tema: notte ? 'notte' : 'giorno'});
}
// il tema di partenza lo decide il programma (classe del corpo); qui si allinea solo il pulsante
if (document.body.classList.contains('tema-giorno')) applicaTema(false);
$('b-tema').addEventListener('click', cambiaTema);

// ---- la lingua dell'interfaccia: le etichette fisse della pagina portano data-t (testo), data-t-title,
// data-t-aria, data-t-ph; il cambio lo fa il programma (azione 'lingua'), che rilancia bcdd e rimanda il modello con M.lingua
var sporco = false;          // un campo di un modulo, della casella o di Approva è stato toccato e non ancora salvato
function applicaLingua() {
  document.documentElement.setAttribute('lang', LINGUA);
  [['data-t', 'textContent'], ['data-t-title', 'title'], ['data-t-aria', 'aria-label'], ['data-t-ph', 'placeholder']].forEach((a) => {
    var l = document.querySelectorAll('[' + a[0] + ']');
    for (var i = 0; i < l.length; i++) {
      var t = T(l[i].getAttribute(a[0]));
      if (a[1] === 'textContent') l[i].textContent = t; else if (a[1] === 'title') l[i].title = t; else l[i].setAttribute(a[1], t);
    }
  });
  applicaAlbero();
  aggiornaLingua();
}
function linguaBloccata() { return occ() ? 'lingua_no_giro' : (sporco ? 'lingua_no_modifiche' : ''); }
function aggiornaLingua() {
  aggiornaRicarica();
  var perche = linguaBloccata();
  ['en', 'it'].forEach((l) => {
    var b = $('l-' + l);
    b.className = 'tab' + (LINGUA === l ? ' on' : '');
    b.setAttribute('aria-pressed', LINGUA === l ? 'true' : 'false');
    b.disabled = perche !== '' && LINGUA !== l;
    b.title = perche !== '' && LINGUA !== l ? T(perche) : T('lingua_aiuto');
  });
}
['en', 'it'].forEach((l) => $('l-' + l).addEventListener('click', () => { if (l !== LINGUA && linguaBloccata() === '') invia({azione: 'lingua', lingua: l}); }));
// ---- : «Ricarica» rilegge i file dal disco e rifà il controllo, sempre. Con una modifica non salvata chiede (garanzia e-9):
// ricaricare perdendo la modifica, o annullare tenendola. Nessun timer: parte solo da un clic.
function aggiornaRicarica() {
  var b = $('b-ricarica');
  if (!b) return;
  b.disabled = completa != null;
  b.title = completa != null ? T('ricarica_no_giro') : T('b_ricarica_aiuto');
}
function chiudiAvvisoRicarica() { var a = $('avviso'); a.hidden = true; svuota(a); }
function ricaricaOra() {
  chiudiAvvisoRicarica();
  chiudiModulo();
  chiudiScheda();
  appr = null;
  invia({azione: 'ricarica'});
}
$('b-ricarica').addEventListener('click', () => {
  if (completa != null) return;
  if (!sporco) { ricaricaOra(); return; }
  var a = $('avviso');
  svuota(a);
  a.hidden = false;
  a.appendChild(el('span', '', T('ricarica_conferma') + ' '));
  a.appendChild(pulsante('f-ricarica-si', T('ricarica_si'), 'primario', ricaricaOra));
  a.appendChild(pulsante('f-ricarica-no', T('ricarica_no'), '', chiudiAvvisoRicarica));
});
document.addEventListener('input', (ev) => {
  var t = ev.target;
  // E4: il modulo di rinomina non è una modifica non salvata (il nome scritto e le caselle dell'anteprima si perdono senza conferma)
  if (t && t.closest && t.closest('#modulo, #scheda-modulo, #scheda-approva, #scheda-completa') && !t.closest('.rinomina')) { sporco = true; aggiornaLingua(); }
}, true);

// ---- i divisori (001:2:1): fra Entità e Banco e fra Banco e Scheda. Si ridisegna solo durante il trascinamento, la posizione non si salva
(function () {
  var col = document.querySelector('.colonne'), minL = 300, minA = 160, giu = null;
  function muoviBS(ev) {
    var rb = $('banco').getBoundingClientRect(), rs = $('scheda').getBoundingClientRect(), tot = rb.width + rs.width;
    if (tot < 2 * minL) return;
    var l = Math.max(minL, Math.min(tot - minL, ev.clientX - rb.left));
    col.style.setProperty('--quota-banco', String(Math.round(l)));
    col.style.setProperty('--quota-scheda', String(Math.round(tot - l)));
  }
  function muoviEB(ev) {
    var r = col.getBoundingClientRect(), ra = $('entita-pannello').getBoundingClientRect();
    var max = r.width - 2 * minL - 16 - 6 * 4;
    if (max < minA) return;
    col.style.setProperty('--larg-albero', Math.round(Math.max(minA, Math.min(max, ev.clientX - ra.left))) + 'px');
  }
  [['divisore', muoviBS], ['divisore-e', muoviEB]].forEach((x) => {
    var dv = $(x[0]);
    dv.addEventListener('mousedown', (ev) => { giu = x[1]; dv.classList.add('trascina'); ev.preventDefault(); });
    document.addEventListener('mouseup', () => { if (giu === x[1]) { giu = null; dv.classList.remove('trascina'); } });
  });
  document.addEventListener('mousemove', (ev) => { if (giu) giu(ev); });
})();

// ---- il banco
function statoEntitaTesto(s) { return T('stato_' + s); }
// le parole dell'interfaccia per il lato di un connettore: il valore OFFERS/USES resta solo nel ponte
function latoVoce(lato) { return T(lato === 'OFFERS' ? 'lato_voce_OFFERS' : 'lato_voce_USES'); }
function latoPart(lato) { return T(lato === 'OFFERS' ? 'lato_part_OFFERS' : 'lato_part_USES'); }

function scegliEntita(nome, chiave) {
  albSel = chiave || null;
  corrente = nome;
  puntato = null;
  sel = {tipo: 'entita', nome: nome};
  vista = 'fuori';
  chiudiModulo();
  ridisegna();
}
function scegliCsc(nome) {
  if (!cscDi(nome)) return;
  sel = {tipo: 'csc', nome: nome};
  ridisegna();
}
function selezionaScheda(tipo, nome) {
  sel = {tipo: tipo, nome: nome};
  ridisegna();
}
function punta(p, dopo) { puntato = p; dopo(); }
function puntatoValido(e) {
  if (!puntato || !e) return false;
  var i, p = puntato;
  if (p.tipo === 'parte') { for (i = 0; i < e.parti.length; i++) if (e.parti[i].parte === p.parte) return vista === 'dentro'; return false; }
  if (p.tipo === 'pubblico') return (p.lato === 'OFFERS' ? e.offre : e.usa).indexOf(p.csc) >= 0;
  if (p.tipo === 'passaggio') { for (i = 0; i < e.passaggi.length; i++) if (e.passaggi[i].csc === p.csc && e.passaggi[i].parte === p.parte && e.passaggi[i].lato === p.lato) return vista === 'dentro'; return false; }
  if (p.tipo === 'acc') { for (i = 0; i < e.accoppiamenti.length; i++) if (e.accoppiamenti[i].csc === p.csc && e.accoppiamenti[i].da === p.da && e.accoppiamenti[i].a === p.a) return vista === 'dentro'; return false; }
  return false;
}
// BCDD/ Le varianti. Una entità con `VARIANT` porta `varianti` (le dimensioni con le scelte) e `configurazioni` (una per combinazione di scelte, già calcolate
// dal modello: accoppiamenti, passaggi, liberi, problemi, stato). La finestra ricorda la scelta per entità finché resta aperta. `e.tutte` sono le parti di tutte
// le varianti; `e.parti` (e con lei accoppiamenti, passaggi, ...) sono quelle della configurazione scelta, quindi il disegno e i comandi non cambiano.
var selVar = {};
function applicaVariante(e) {
  if (!e.tutte) e.tutte = e.parti;
  if (!e.varianti || !e.varianti.length) return;
  var s0 = selVar[e.nome] || [];
  var sel = e.varianti.map((d, i) => d.scelte.indexOf(s0[i]) >= 0 ? s0[i] : d.scelte[0]);
  var conf = null;
  for (var i = 0; i < e.configurazioni.length; i++) if (e.configurazioni[i].scelte.join('\u0001') === sel.join('\u0001')) conf = e.configurazioni[i];
  if (!conf) { sel = e.varianti.map((d) => d.scelte[0]); conf = e.configurazioni[0]; }
  selVar[e.nome] = sel;
  e.parti = e.tutte.filter((p) => {
    if (!p.variante) return true;
    for (var k = 0; k < e.varianti.length; k++) if (e.varianti[k].dimensione === p.variante.dimensione) return sel[k] === p.variante.scelta;
    return true;
  });
  ['accoppiamenti', 'passaggi', 'liberi', 'problemi', 'non_trovate', 'stato', 'messaggi'].forEach((k) => { e[k] = conf[k]; });
}
function partiTutte(e) { return e.tutte || e.parti; }
function parteInVariante(e, nome) { for (var i = 0; i < e.parti.length; i++) if (e.parti[i].parte === nome) return !!e.parti[i].variante; return false; }
function ridisegnaVariante(e) {
  var b = $('sel-variante');
  svuota(b);
  b.hidden = !(e && vista === 'dentro' && e.varianti && e.varianti.length);
  if (b.hidden) return;
  b.title = T('variante_aiuto');
  e.varianti.forEach((d, ix) => {
    var g = el('span', 'sel-var-gruppo');
    g.setAttribute('role', 'radiogroup');
    g.setAttribute('aria-label', T('variante_dim', d.dimensione));
    g.appendChild(el('span', 'muto piccolo', T('variante_dim', d.dimensione)));
    d.scelte.forEach((sc) => {
      var on = selVar[e.nome][ix] === sc;
      var bt = pulsante('sv-' + d.dimensione + '-' + sc, sc, 'neutro mini' + (on ? ' on' : ''), () => {
        if (selVar[e.nome][ix] === sc) return;
        selVar[e.nome][ix] = sc;
        applicaVariante(e);
        puntato = null;
        chiudiModulo();
        ridisegna();
      });
      bt.setAttribute('role', 'radio');
      bt.setAttribute('aria-checked', on ? 'true' : 'false');
      g.appendChild(bt);
    });
    b.appendChild(g);
  });
}
// la riga della parte `nome` nella configurazione mostrata (le righe sono quelle del testo: il nome si ripete fra le scelte, la riga no)
function rigaParte(e, nome) { for (var i = 0; i < e.parti.length; i++) if (e.parti[i].parte === nome) return String(e.parti[i].riga); return '0'; }
function tipoDi(e, parte) { for (var i = 0; i < e.parti.length; i++) if (e.parti[i].parte === parte) return e.parti[i].entita; return parte; }
// la frase di conferma e il messaggio per il programma, per ciò che è puntato
function perTogliere(e) {
  var p = puntato;
  if (p.tipo === 'parte') return {testo: T('togli_parte_voce', p.parte), frase: T('togli_parte_frase', p.parte, tipoDi(e, p.parte), e.nome),
    msg: {azione: 'togli_parte', entita: e.nome, parte: p.parte, riga: rigaParte(e, p.parte)}};
  if (p.tipo === 'pubblico') return {testo: T('togli_pubblico_voce', p.csc, latoVoce(p.lato)), frase: T('togli_pubblico_frase', p.csc, latoPart(p.lato), e.nome),
    msg: {azione: 'togli_pubblico', entita: e.nome, csc: p.csc, lato: p.lato}};
  if (p.tipo === 'passaggio') return {testo: T('scollega_passaggio_voce', p.csc, p.parte), frase: T('scollega_passaggio_frase', p.csc, p.parte, latoPart(p.lato), tipoDi(e, p.parte)),
    msg: {azione: 'scollega_passaggio', entita: e.nome, csc: p.csc, lato: p.lato, parte: p.parte, riga: rigaParte(e, p.parte)}};
  return {testo: T('scollega_acc_voce', p.csc), frase: T(tipoDi(e, p.da) === tipoDi(e, p.a) ? 'scollega_acc_frase_una' : 'scollega_acc_frase_due', p.csc, p.da, p.a, tipoDi(e, p.da), tipoDi(e, p.a)),
    msg: {azione: 'scollega_accoppiamento', entita: e.nome, csc: p.csc, offre: p.da, usa: p.a, riga_offre: rigaParte(e, p.da), riga_usa: rigaParte(e, p.a)}};
}
function apriConferma(frase, msg) {
  var m = $('modulo');
  svuota(m);
  m.hidden = false;
  moduloAperto = 'conferma';
  m.appendChild(el('div', 'titolo', frase));
  var riga = el('div', 'riga-btn');
  riga.appendChild(pulsante('f-ok', T('si'), 'primario', () => { chiudiModulo(); puntato = null; invia(msg); }));
  riga.appendChild(pulsante('f-annulla', T('no'), '', () => chiudiModulo()));
  m.appendChild(riga);
}
function haVistaDentro(e) { return e && (e.parti.length > 0 || scomposte[e.nome]); }

function pulsante(id, testo, cls, onclick, disabilitato) {
  var b = el('button', 'btn' + (cls ? ' ' + cls : ''), testo);
  b.id = id;
  if (disabilitato) b.disabled = true;
  b.addEventListener('click', onclick);
  return b;
}

// ---- l'albero delle entità: si ricalcola dal modello a ogni ridisegno, nessun file di stato
var aperti = {};           // chiave del ramo -> aperto o chiuso a mano; si ricorda finché la finestra resta aperta
var albSel = null;         // la chiave della riga scelta nell'albero (se no, la prima riga che mostra l'entità sul Banco)
var filtro = '';           // il testo della ricerca, in minuscolo
var trascinato = null;     // la riga che si sta trascinando
var nodiAlbero = {};       // chiave -> nodo, dell'ultimo disegno
var primoTrovato = null;   // il primo nodo che combacia con la ricerca (Invio lo sceglie)
var alberoChiuso = false;

function cmpNome(a, b) { var x = a.toLowerCase(), y = b.toLowerCase(); return x < y ? -1 : (x > y ? 1 : (a < b ? -1 : (a > b ? 1 : 0))); }
// «posto — Entità»; se posto ed entità hanno lo stesso nome a meno delle maiuscole, solo l'entità (8.1)
function etichettaPosto(posto, ent) { return posto.toLowerCase() === ent.toLowerCase() ? ent : posto + ' — ' + ent; }
// la molteplicità di un posto (GRAMMATICA_F1 1.20, G35): «[1 .. 4]» dopo il nome, o niente se il posto non la scrive
function moltDi(contenitore, parte) {
  var e = contenitore ? entita(contenitore) : null;
  if (e) for (var i = 0; i < e.parti.length; i++) if (e.parti[i].parte === parte && e.parti[i].molteplicita) return ' [' + e.parti[i].molteplicita + ']';
  return '';
}
function postiDi(nome) {
  var r = [];
  M.entita.forEach((e) => partiTutte(e).forEach((p) => { if (p.entita === nome && !r.some((x) => x.c === e.nome && x.posto === p.parte)) r.push({c: e.nome, posto: p.parte}); }));
  return r;
}
function radiciAlbero() {
  var occ = {}, visti = {};
  M.entita.forEach((e) => partiTutte(e).forEach((p) => { occ[p.entita] = true; }));
  var r = M.entita.map((e) => e.nome).filter((n) => !occ[n]).sort(cmpNome);
  function visita(n) {
    if (visti[n]) return;
    visti[n] = true;
    var e = entita(n);
    if (e) partiTutte(e).forEach((p) => visita(p.entita));
  }
  r.forEach(visita);
  // un giro che nessuna radice raggiunge entra comunque, una volta, per nome
  M.entita.map((e) => e.nome).sort(cmpNome).forEach((n) => { if (!visti[n]) { r.push(n); visita(n); } });
  return r;
}
function nodoAlbero(entNome, posto, contenitore, antenati, chiave, prof) {
  var e = entita(entNome);
  var n = {chiave: chiave, prof: prof, tipo: posto === null ? 'entita' : 'posto', entita: entNome, posto: posto, contenitore: contenitore, mancante: !e, giro: false, figli: []};
  nodiAlbero[chiave] = n;
  if (!e) return n;
  if (antenati.indexOf(entNome) >= 0) { n.giro = true; return n; }
  var anc = antenati.concat([entNome]);
  e.parti.forEach((p) => {
    var f = nodoAlbero(p.entita, p.parte, entNome, anc, chiave + '/' + p.parte, prof + 1);
    f.inVariante = !!p.variante;          // BCDD/: il posto sta dentro una VARIANT: non si sposta da qui (la scrittura per nome toccherebbe le altre varianti)
    n.figli.push(f);
  });
  return n;
}
function combacia(n, f) { return n.entita.toLowerCase().indexOf(f) >= 0 || (n.posto !== null && n.posto.toLowerCase().indexOf(f) >= 0); }
function marcaTrovati(n, f) {
  var fig = false;
  n.figli.forEach((c) => { if (marcaTrovati(c, f)) fig = true; });
  n.mio = combacia(n, f);
  n.vis = n.mio || fig;
  n.forzaApri = fig;
  return n.vis;
}
// il testo di una riga con la parte che combacia evidenziata (mark), a pezzi di testo
function scriviEtichetta(box, testo, f) {
  var k = f ? testo.toLowerCase().indexOf(f) : -1;
  if (k < 0 || testo.toLowerCase().length !== testo.length) { box.textContent = testo; return; }
  box.appendChild(document.createTextNode(testo.slice(0, k)));
  box.appendChild(el('mark', null, testo.slice(k, k + f.length)));
  box.appendChild(document.createTextNode(testo.slice(k + f.length)));
}
// gli altri posti della stessa entità: i contenitori, e fra parentesi i posti quando ce n'è più d'uno nello stesso contenitore
function altriPosti(n) {
  var perC = {}, ordine = [];
  postiDi(n.entita).forEach((q) => {
    if (q.c === n.contenitore && q.posto === n.posto) return;
    if (!(q.c in perC)) { perC[q.c] = []; ordine.push(q.c); }
    perC[q.c].push(q.posto);
  });
  return ordine.map((c) => (c === n.contenitore || perC[c].length > 1) ? c + ' (' + perC[c].join(', ') + ')' : c);
}
function chiaveMarcata(radici) {
  if (albSel && nodiAlbero[albSel]) return albSel;
  var prima = null;
  (function giu(lista) {
    lista.forEach((n) => { if (prima === null && n.entita === corrente) prima = n.chiave; if (prima === null) giu(n.figli); });
  })(radici);
  return prima;
}
function rientroAlbero() { var v = parseInt(getComputedStyle(document.documentElement).getPropertyValue('--ind-albero'), 10); return v > 0 ? v : 10; }
function ridisegnaAlbero() {
  var box = $('albero');
  svuota(box);
  nodiAlbero = {};
  primoTrovato = null;
  if (!M) return;
  $('albero-conto').textContent = M.entita.length === 1 ? T('n_entita_una') : T('n_entita', M.entita.length);
  var radici = radiciAlbero().map((nome) => nodoAlbero(nome, null, '', [], nome, 0));
  if (filtro) radici.forEach((n) => marcaTrovati(n, filtro));
  var marcata = chiaveMarcata(radici);
  var visibili = 0;
  function riga(n) {
    if (filtro && !n.vis) return;
    visibili++;
    var haFigli = n.figli.length > 0;
    var aperto = filtro ? n.forzaApri : (n.chiave in aperti ? aperti[n.chiave] : n.prof === 0);
    if (filtro && n.mio && primoTrovato === null) primoTrovato = n;
    var e = entita(n.entita);
    var testo = etichettaPosto(n.posto === null ? n.entita : n.posto, n.entita) + (n.posto === null ? '' : moltDi(n.contenitore, n.posto));
    var r = el('div', 'nodo' + (n.mancante ? ' mancante' : '') + (n.chiave === marcata ? ' on' : ''));
    r.setAttribute('role', 'treeitem');
    r.setAttribute('aria-level', String(n.prof + 1));
    if (haFigli) r.setAttribute('aria-expanded', aperto ? 'true' : 'false');
    r.setAttribute('aria-selected', n.chiave === marcata ? 'true' : 'false');
    r.tabIndex = n.chiave === marcata ? 0 : -1;
    r.draggable = !n.inVariante;
    r.style.paddingLeft = (n.prof * rientroAlbero() + 2) + 'px';
    r.setAttribute('data-id', 'alb:' + n.chiave);
    if (haFigli) {
      var t = el('button', 'tri', aperto ? '▾' : '▸');
      t.type = 'button';
      t.tabIndex = -1;
      t.setAttribute('aria-label', T(aperto ? 'chiudi_ramo' : 'apri_ramo'));
      t.setAttribute('data-id', 'tri:' + n.chiave);
      t.addEventListener('click', (ev) => { ev.stopPropagation(); aperti[n.chiave] = !aperto; ridisegnaAlbero(); });
      r.appendChild(t);
    } else r.appendChild(el('span', 'tri'));
    var pal = el('span', 'pallino ' + (e ? e.stato : 'mancante'));
    if (e) pal.title = statoEntitaTesto(e.stato);
    r.appendChild(pal);
    var nome = el('span', 'nome-nodo');
    scriviEtichetta(nome, testo, filtro);
    r.appendChild(nome);
    var segnoM = e ? matSegno(e, true) : null;
    if (segnoM) { nome.classList.add('con-mat'); r.appendChild(segnoM); }
    var titolo = testo;
    if (n.mancante) { r.appendChild(el('span', 'segno a-capo', T('parte_mancante'))); titolo += T('parte_mancante_titolo', n.entita); }
    if (n.giro) {
      var g = el('span', 'segno', '↻');
      g.title = T('giro_titolo', n.entita);
      r.appendChild(g);
      titolo += T('giro_sigla');
    }
    if (n.tipo === 'posto' && !n.mancante) {
      var altri = altriPosti(n);
      if (altri.length > 0) {
        var s = el('span', 'segno', '≡');
        s.title = T('anche_in', altri.join(', '));
        r.appendChild(s);
        titolo += T('anche_in_titolo', altri.join(', '));
      }
    }
    r.title = titolo;
    r.addEventListener('click', () => scegliNodo(n));
    r.addEventListener('keydown', (ev) => tastoNodo(ev, n, haFigli, aperto));
    r.addEventListener('dragstart', (ev) => {
      trascinato = n;
      if (n.tipo === 'posto') { var ff = $('fascia-fuori'); ff.style.top = $('albero-cerca').offsetTop + 'px'; ff.hidden = false; }
      try { ev.dataTransfer.setData('text/plain', n.chiave); ev.dataTransfer.effectAllowed = 'move'; } catch (x) { /* senza dati il trascinamento parte lo stesso */ }
    });
    r.addEventListener('dragend', () => { trascinato = null; togliBersagli(); $('fascia-fuori').hidden = true; });
    r.addEventListener('dragover', (ev) => {
      if (!bersaglioValido(trascinato, n)) return;
      ev.preventDefault();
      try { ev.dataTransfer.dropEffect = 'move'; } catch (x) { /* idem */ }
      if (!r.classList.contains('bersaglio')) { togliBersagli(); r.classList.add('bersaglio'); }
    });
    r.addEventListener('dragleave', () => r.classList.remove('bersaglio'));
    r.addEventListener('drop', (ev) => {
      ev.preventDefault();
      var d = trascinato;
      trascinato = null;
      togliBersagli();
      if (d && bersaglioValido(d, n)) lasciaSu(d, n);
    });
    box.appendChild(r);
    if (haFigli && aperto) n.figli.forEach(riga);
  }
  radici.forEach(riga);
  // A-8: i gruppi «Profili (N)» e «Blocchi senza connettore (N)», prima dei connettori non usati
  var gruppoVoci = (chiaveG, titolo, aiuto, voci) => {
    var visti = filtro ? voci.filter((v) => v.nome.toLowerCase().indexOf(filtro) >= 0) : voci;
    if (voci.length === 0 || (filtro && visti.length === 0)) return;
    var aperto = filtro ? true : (aperti[chiaveG] === true);
    var rg = el('div', 'nodo gruppo');
    rg.setAttribute('role', 'treeitem');
    rg.setAttribute('aria-level', '1');
    rg.setAttribute('aria-expanded', aperto ? 'true' : 'false');
    rg.tabIndex = -1;
    rg.setAttribute('data-id', 'alb:' + chiaveG);
    var tg = el('button', 'tri', aperto ? '▾' : '▸');
    tg.type = 'button';
    tg.tabIndex = -1;
    tg.setAttribute('aria-label', T(aperto ? 'chiudi_gruppo' : 'apri_gruppo'));
    tg.setAttribute('data-id', 'tri:' + chiaveG);
    rg.appendChild(tg);
    rg.appendChild(el('span', 'nome-nodo', titolo + ' (' + voci.length + ')'));
    rg.title = aiuto;
    var apriChiudi = () => { if (!filtro) { aperti[chiaveG] = !aperto; ridisegnaAlbero(); } };
    rg.addEventListener('click', apriChiudi);
    rg.addEventListener('keydown', (ev) => { if (ev.key === 'Enter' || ev.key === ' ') { apriChiudi(); ev.preventDefault(); } });
    box.appendChild(rg);
    visibili++;
    if (aperto) visti.forEach((v) => {
      var nn = {tipo: v.tipo, entita: v.id, posto: null, contenitore: '', chiave: chiaveG + '/' + v.id};
      if (filtro && primoTrovato === null) primoTrovato = nn;
      var on = sel && sel.tipo === v.tipo && sel.nome === v.id;
      var rc = el('div', 'nodo' + (on ? ' on' : ''));
      rc.setAttribute('role', 'treeitem');
      rc.setAttribute('aria-level', '2');
      rc.setAttribute('aria-selected', on ? 'true' : 'false');
      rc.tabIndex = -1;
      rc.style.paddingLeft = '16px';
      rc.setAttribute('data-id', 'alb:' + chiaveG + '/' + v.id);
      rc.appendChild(el('span', 'tri'));
      var ncs = el('span', 'nome-nodo');
      scriviEtichetta(ncs, v.nome, filtro);
      rc.appendChild(ncs);
      rc.title = v.titolo;
      rc.addEventListener('click', () => scegliNodo(nn));
      rc.addEventListener('keydown', (ev) => { if (ev.key === 'Enter' || ev.key === ' ') { scegliNodo(nn); ev.preventDefault(); } else tastoNodo(ev, nn, false, false); });
      box.appendChild(rc);
      visibili++;
    });
  };
  gruppoVoci('@pro', T('gruppo_profili'), T('gruppo_profili_aiuto'), (M.profili || []).map((p) => ({tipo: 'profilo', id: p.nome, nome: p.nome, titolo: T('profilo_versione', p.nome, p.versione)})));
  gruppoVoci('@sc', T('gruppo_senza_connettore'), T('gruppo_senza_connettore_aiuto'),
    (M.senza_connettore || []).map((b) => ({tipo: 'blocco', id: chiaveBlocco(b), nome: T(b.tipo === 'BINDING' ? 'forme_di' : 'piano_di', b.nome), titolo: motivoBlocco(b)})));
  // in fondo, i connettori che nessuna entità nomina; chiuso all'inizio, la ricerca lo apre
  var nonUsati = M.csc.filter((c) => c.offerta_da.length === 0 && c.usata_da.length === 0).map((c) => c.nome).sort(cmpNome);
  var visti2 = filtro ? nonUsati.filter((n) => n.toLowerCase().indexOf(filtro) >= 0) : nonUsati;
  if (nonUsati.length > 0 && (!filtro || visti2.length > 0)) {
    var gAperto = filtro ? true : (aperti['@csc'] === true);
    var rg = el('div', 'nodo gruppo');
    rg.setAttribute('role', 'treeitem');
    rg.setAttribute('aria-level', '1');
    rg.setAttribute('aria-expanded', gAperto ? 'true' : 'false');
    rg.tabIndex = -1;
    rg.setAttribute('data-id', 'alb:@csc');
    var tg = el('button', 'tri', gAperto ? '▾' : '▸');
    tg.type = 'button';
    tg.tabIndex = -1;
    tg.setAttribute('aria-label', T(gAperto ? 'chiudi_gruppo' : 'apri_gruppo'));
    tg.setAttribute('data-id', 'tri:@csc');
    rg.appendChild(tg);
    rg.appendChild(el('span', 'nome-nodo', T('connettori_non_usati', nonUsati.length)));
    rg.title = T('connettori_non_usati_aiuto');
    var apriChiudiG = () => { if (!filtro) { aperti['@csc'] = !gAperto; ridisegnaAlbero(); } };
    rg.addEventListener('click', apriChiudiG);
    rg.addEventListener('keydown', (ev) => { if (ev.key === 'Enter' || ev.key === ' ') { apriChiudiG(); ev.preventDefault(); } });
    box.appendChild(rg);
    visibili++;
    if (gAperto) visti2.forEach((nc) => {
      var nn = {tipo: 'csc', entita: nc, posto: null, contenitore: '', chiave: '@csc/' + nc};
      if (filtro && primoTrovato === null) primoTrovato = nn;
      var on = sel && sel.tipo === 'csc' && sel.nome === nc;
      var rc = el('div', 'nodo' + (on ? ' on' : ''));
      rc.setAttribute('role', 'treeitem');
      rc.setAttribute('aria-level', '2');
      rc.setAttribute('aria-selected', on ? 'true' : 'false');
      rc.tabIndex = -1;
      rc.style.paddingLeft = '16px';
      rc.setAttribute('data-id', 'alb:@csc/' + nc);
      rc.appendChild(el('span', 'tri'));
      var ncs = el('span', 'nome-nodo');
      scriviEtichetta(ncs, nc, filtro);
      rc.appendChild(ncs);
      var segnoC = matSegno(cscDi(nc), false);
      if (segnoC) { ncs.classList.add('con-mat'); rc.appendChild(segnoC); }
      rc.title = T('connettore_non_usato_titolo', nc);
      rc.addEventListener('click', () => scegliNodo(nn));
      rc.addEventListener('keydown', (ev) => { if (ev.key === 'Enter' || ev.key === ' ') { scegliNodo(nn); ev.preventDefault(); } else tastoNodo(ev, nn, false, false); });
      box.appendChild(rc);
      visibili++;
    });
  }
  if (visibili === 0) box.appendChild(el('div', 'vuoto', T(M.entita.length === 0 ? 'cartella_senza_entita' : 'nessuna_entita_con', $('albero-cerca').value.trim())));
}
// la fascia «Fuori da tutte» (8.8): c'è solo mentre si trascina un posto; lasciarci un posto apre la conferma di «Porta fuori…»
(function () {
  var f = $('fascia-fuori');
  f.addEventListener('dragover', (ev) => {
    if (!trascinato || trascinato.tipo !== 'posto') return;
    ev.preventDefault();
    try { ev.dataTransfer.dropEffect = 'move'; } catch (x) { /* idem */ }
    f.classList.add('bersaglio');
  });
  f.addEventListener('dragleave', () => f.classList.remove('bersaglio'));
  f.addEventListener('drop', (ev) => {
    ev.preventDefault();
    var d = trascinato;
    trascinato = null;
    f.classList.remove('bersaglio');
    f.hidden = true;
    if (d && d.tipo === 'posto') { scegliNodo(d); apriPortaFuori(d.contenitore, d.posto); }
  });
})();
$('albero').addEventListener('dblclick', (ev) => {
  var r = ev.target.closest ? ev.target.closest('.nodo[data-id]') : null;
  if (!r || ev.target.closest('.tri')) return;
  var id = r.getAttribute('data-id');
  if (id.indexOf('alb:') !== 0) return;
  var n = nodiAlbero[id.substring(4)];
  if (n && n.tipo === 'posto') apriNodo(n);
});
$('tela').addEventListener('dblclick', (ev) => {
  var g = ev.target.closest ? ev.target.closest('[data-id^="p-"]') : null;
  var ec = entita(corrente);
  if (!g || !ec || vista !== 'dentro') return;
  var parte = g.getAttribute('data-id').substring(2);
  for (var i = 0; i < ec.parti.length; i++) if (ec.parti[i].parte === parte) { apriNodo(nodoDelPosto(parte)); return; }
});
function togliBersagli() {
  var l = document.querySelectorAll('.nodo.bersaglio');
  for (var i = 0; i < l.length; i++) l[i].classList.remove('bersaglio');
}
// ---- aprire l'entità di un posto. Un doppio clic produce anche due clic singoli: il primo sceglie il posto come sempre,
// poi il doppio clic riscrive da solo tutto lo stato (albero, entità, posto puntato, vista, moduli): non resta niente del primo clic.
function apriNodo(n) {
  if (!n || n.tipo === 'csc' || n.tipo === 'profilo' || n.tipo === 'blocco' || n.mancante) return;
  var e = entita(n.entita);
  if (!e) return;
  chiudiModulo();
  albSel = n.chiave || null;
  corrente = n.entita;
  puntato = null;
  sel = {tipo: 'entita', nome: n.entita};
  vista = haVistaDentro(e) ? 'dentro' : 'fuori';
  ridisegna();
}
// la chiave dell'albero dell'entità che il Banco mostra: la riga scelta se è lei, oppure il suo contenitore; se la via non ha lasciato la riga
// (ricerca, «Vai a», salvataggio), la catena che il modello dà quando ogni livello ha un solo contenitore; se no, la prima riga che la mostra.
// `sicura` dice che la chiave è quella della via fatta (albero) e non una ricostruzione o la prima trovata.
function catenaCorrente() {
  if (!corrente) return {chiave: null, sicura: false};
  var k = albSel && nodiAlbero[albSel] ? albSel : null;
  if (k) {
    if (nodiAlbero[k].entita === corrente) return {chiave: k, sicura: true};
    var su = k.lastIndexOf('/');
    if (su > 0 && nodiAlbero[k.substring(0, su)] && nodiAlbero[k.substring(0, su)].entita === corrente) return {chiave: k.substring(0, su), sicura: true};
  }
  if (nodiAlbero[corrente] && nodiAlbero[corrente].entita === corrente) return {chiave: corrente, sicura: true};
  var ku = chiaveUnica(corrente);
  if (ku && nodiAlbero[ku] && nodiAlbero[ku].entita === corrente) return {chiave: ku, sicura: false};
  var prima = null;
  Object.keys(nodiAlbero).forEach((c) => { if (prima === null && nodiAlbero[c].entita === corrente && c.charAt(0) !== '@') prima = c; });
  return {chiave: prima, sicura: false};
}
function chiaveCorrente() { return catenaCorrente().chiave; }
// Risalire al contenitore. I contenitori di un'entità si calcolano dal modello: le entità che hanno un posto di quel tipo, anche dentro una VARIANT.
function contenitoriDi(nome) {
  var r = [];
  M.entita.forEach((e) => partiTutte(e).forEach((p) => {
    if (p.entita !== nome) return;
    var x = r.filter((y) => y.c === e.nome && y.posto === p.parte)[0];
    if (!x) { x = {c: e.nome, posto: p.parte, parti: []}; r.push(x); }
    x.parti.push(p);
  }));
  return r;
}
// la chiave dell'albero di `nome` quando ogni livello ha un solo contenitore, fino a un'entità di primo livello; se no null
function chiaveUnica(nome, visti) {
  visti = visti || [];
  if (visti.indexOf(nome) >= 0) return null;
  var c = contenitoriDi(nome);
  if (c.length === 0) return entita(nome) ? nome : null;
  if (c.length > 1) return null;
  var su = chiaveUnica(c[0].c, visti.concat([nome]));
  return su === null ? null : su + '/' + c[0].posto;
}
// dove si può salire dall'entità sul Banco: lungo la catena dell'albero se la via l'ha fatta, se no dal modello
function opzioniSu() {
  if (!corrente || !M) return [];
  var cc = catenaCorrente();
  if (cc.sicura && cc.chiave) {
    var s = cc.chiave.lastIndexOf('/');
    var np = nodiAlbero[cc.chiave], nc = s > 0 ? nodiAlbero[cc.chiave.substring(0, s)] : null;
    if (np && nc && np.posto !== null && !nc.mancante) return [{c: nc.entita, posto: np.posto, chiave: cc.chiave.substring(0, s)}];
  }
  return contenitoriDi(corrente).map((x) => ({c: x.c, posto: x.posto, chiave: chiaveUnica(x.c)}));
}
// sale: il Banco mostra il contenitore da dentro, con la parte da cui si viene puntata; se la parte sta in una variante, si sceglie quella variante
function vaiSu(o) {
  var ec = entita(o.c), da = corrente;
  if (!ec) return;
  var cand = partiTutte(ec).filter((p) => p.parte === o.posto && p.entita === da);
  if (cand.length && !cand.some((p) => ec.parti.indexOf(p) >= 0)) {
    var pv = cand[0].variante;
    for (var ix = 0; pv && ix < ec.varianti.length; ix++) if (ec.varianti[ix].dimensione === pv.dimensione) selVar[ec.nome][ix] = pv.scelta;
    applicaVariante(ec);
  }
  chiudiModulo();
  albSel = o.chiave || null;
  corrente = o.c;
  puntato = {tipo: 'parte', parte: o.posto};
  sel = {tipo: 'entita', nome: o.c};
  vista = 'dentro';
  ridisegna();
}
function chiudiMenuSu() { var m = $('menu-su'); if (m) m.remove(); }
function apriMenuSu(b, lista) {
  var m = el('div', 'menu-altro menu-su');
  m.id = 'menu-su';
  m.setAttribute('role', 'menu');
  m.setAttribute('aria-label', T('su_menu_aria', corrente));
  lista.forEach((o, i) => {
    var v = pulsante('su-voce-' + i, o.c + ' — ' + o.posto, 'neutro', () => { chiudiMenuSu(); vaiSu(o); });
    v.setAttribute('role', 'menuitem');
    m.appendChild(v);
  });
  $('azioni').appendChild(m);
  if (m.firstChild) m.firstChild.focus();
}
document.addEventListener('click', (ev) => { if (ev.target !== $('b-su')) chiudiMenuSu(); });
document.addEventListener('keydown', (ev) => { if (ev.key === 'Escape') chiudiMenuSu(); });
function nodoDelPosto(parte) {
  var kc = chiaveCorrente();
  var n = kc ? nodiAlbero[kc + '/' + parte] : null;
  if (n) return n;
  var ec = entita(corrente);
  return {tipo: 'posto', entita: ec ? tipoDi(ec, parte) : parte, posto: parte, contenitore: corrente, chiave: null, mancante: !(ec && entita(tipoDi(ec, parte)))};
}
// il percorso in alto: la catena dell'albero fino all'entità mostrata, ogni elemento (tranne l'ultimo) riporta lì
function ridisegnaPercorso(cartellaBreve) {
  var box = $('percorso');
  svuota(box);
  box.title = M.cartella + (corrente ? ' / ' + corrente : '');
  box.appendChild(el('span', null, cartellaBreve));
  if (!corrente) return;
  var kc = chiaveCorrente();
  var segs = kc ? kc.split('/') : [corrente];
  var catena = [];
  for (var i = 0; i < segs.length; i++) {
    var chiave = segs.slice(0, i + 1).join('/');
    var n = nodiAlbero[chiave];
    catena.push({nome: n ? n.entita : corrente, nodo: n});
  }
  catena.forEach((c, i) => {
    box.appendChild(el('span', 'sep', ' / '));
    if (i === catena.length - 1 || !c.nodo) box.appendChild(el('span', i === catena.length - 1 ? 'pc-ora' : null, c.nome));
    else {
      var b = el('button', 'pc', c.nome);
      b.type = 'button';
      b.setAttribute('data-id', 'pc:' + i);
      b.title = T('torna_a', c.nome);
      b.addEventListener('click', () => apriNodo(c.nodo));
      box.appendChild(b);
    }
  });
}
function scegliNodo(n) {
  if (n.tipo === 'csc') { chiudiModulo(); scegliCsc(n.entita); return; }
  if (n.tipo === 'profilo' || n.tipo === 'blocco') { chiudiModulo(); sel = {tipo: n.tipo, nome: n.entita}; ling = ''; ridisegna(); return; }
  if (n.tipo === 'entita') { scegliEntita(n.entita, n.chiave); return; }
  var c = entita(n.contenitore);
  if (!c) return;
  albSel = n.chiave;
  corrente = n.contenitore;
  vista = 'dentro';
  chiudiModulo();
  puntato = {tipo: 'parte', parte: n.posto};
  sel = {tipo: 'entita', nome: entita(n.entita) ? n.entita : n.contenitore};
  ridisegna();
}
// la tastiera sull'albero: su e giù fra le righe, destra e sinistra per aprire e chiudere, Invio sceglie
function tastoNodo(ev, n, haFigli, aperto) {
  var righe = Array.prototype.slice.call(document.querySelectorAll('#albero .nodo'));
  var i = righe.indexOf(ev.currentTarget);
  var vai = (k) => { if (k >= 0 && k < righe.length) { righe[k].tabIndex = 0; ev.currentTarget.tabIndex = -1; righe[k].focus(); } };
  if (ev.key === 'ArrowDown') { vai(i + 1); ev.preventDefault(); }
  else if (ev.key === 'ArrowUp') { vai(i - 1); ev.preventDefault(); }
  else if (ev.key === 'ArrowRight' && haFigli && !aperto && !filtro) { aperti[n.chiave] = true; ridisegnaAlbero(); ev.preventDefault(); }
  else if (ev.key === 'ArrowLeft' && haFigli && aperto && !filtro) { aperti[n.chiave] = false; ridisegnaAlbero(); ev.preventDefault(); }
  else if (ev.key === 'Enter' && n.tipo === 'posto' && !n.mancante) { apriNodo(n); ev.preventDefault(); }
  else if (ev.key === 'Enter' || ev.key === ' ') { scegliNodo(n); ev.preventDefault(); }
}
(function () {
  var c = $('albero-cerca');
  c.addEventListener('input', () => { filtro = c.value.trim().toLowerCase(); ridisegnaAlbero(); });
  c.addEventListener('keydown', (ev) => {
    if (ev.key === 'Enter') { if (filtro && primoTrovato) scegliNodo(primoTrovato); ev.preventDefault(); }
    else if (ev.key === 'Escape') { c.value = ''; filtro = ''; ridisegnaAlbero(); ev.preventDefault(); }
  });
})();
// il bottone che chiude e riapre il riquadro (a 1024 px lo spazio serve al Banco)
function applicaAlbero() {
  $('entita-pannello').hidden = alberoChiuso;
  $('divisore-e').hidden = alberoChiuso;
  var b = $('b-albero');
  b.textContent = T(alberoChiuso ? 'entita_btn_chiuso' : 'entita_btn_aperto');
  b.title = T(alberoChiuso ? 'mostra_entita' : 'nascondi_entita');
  b.setAttribute('aria-expanded', alberoChiuso ? 'false' : 'true');
}
$('b-albero').addEventListener('click', () => { alberoChiuso = !alberoChiuso; applicaAlbero(); });

// ---- mettere dentro, spostare, togliere: la pagina controlla prima di scrivere, scrive il programma
function dentroDi(radice, cercata) {
  var visti = {}, pila = [radice];
  while (pila.length) {
    var x = pila.pop();
    if (x === cercata) return true;
    if (visti[x]) continue;
    visti[x] = true;
    var e = entita(x);
    if (e) partiTutte(e).forEach((p) => pila.push(p.entita));
  }
  return false;
}
function erroreDentro(ent, contenitore) {
  if (ent === contenitore) return T('non_dentro_se_stessa', ent);
  if (dentroDi(ent, contenitore)) return T('gia_dentro_giro', contenitore, ent);
  return '';
}
function proponiPosto(ent) { return ent.charAt(0).toLowerCase() + ent.slice(1); }
function erroreNomePosto(c, nome) {
  if (!nome) return T('scrivi_nome_posto');
  if (!NOME.test(nome)) return T('nome_non_valido', nome);
  if (M.riservate.indexOf(nome) >= 0) return T('parola_riservata', nome);
  var e = entita(c);
  if (e) for (var i = 0; i < partiTutte(e).length; i++) if (partiTutte(e)[i].parte === nome) return T('posto_gia_esiste', c, nome);
  return '';
}
// il trascinamento: un'entità (riga in cima) si mette dentro quella su cui si lascia, un posto (riga sotto un'altra) si sposta
function bersaglioValido(d, n) {
  if (!d || !M || n.mancante) return false;
  if (d.tipo === 'entita') return erroreDentro(d.entita, n.entita) === '';
  if (n.entita === d.contenitore) return false;
  return erroreDentro(d.entita, n.entita) === '';
}
function lasciaSu(d, n) {
  scegliNodo(d);
  if (d.tipo === 'entita') apriMettiDentro(d.entita, n.entita);
  else apriSposta(d.contenitore, d.posto, n.entita);
}
function schedaVuota(titolo) {
  chiudiModulo();
  var m = $('scheda-modulo');
  svuota(m);
  notaScheda('');
  m.hidden = false;
  m.className = 'modulo';
  moduloScheda = {tipo: sel ? sel.tipo : 'entita', nome: sel ? sel.nome : ''};
  m.appendChild(el('div', 'titolo', titolo));
  return m;
}
// l'elenco per scegliere dove: le entità che vanno bene, con la ricerca
function elencoDove(m, valide, scelto, dopoScelta) {
  var cerca = campo(m, 'f-cerca', T('dove_entita'));
  var lista = el('div', 'lista-csc');
  lista.id = 'f-elenco';
  m.insertBefore(lista, cerca.parentNode.nextSibling);
  var ridisegnaLista = () => {
    var scorso = lista.scrollTop;
    svuota(lista);
    var f = cerca.value.trim().toLowerCase(), n = 0;
    valide.forEach((nome) => {
      if (f && nome.toLowerCase().indexOf(f) < 0) return;
      n++;
      var b = el('button', 'btn neutro voce-csc' + (scelto.v === nome ? ' scelto' : ''), nome);
      b.id = 'f-dove-' + nome;
      b.type = 'button';
      b.setAttribute('aria-pressed', scelto.v === nome ? 'true' : 'false');
      b.addEventListener('click', () => { scelto.v = nome; ridisegnaLista(); dopoScelta(); });
      lista.appendChild(b);
    });
    if (n === 0) lista.appendChild(el('div', 'muto piccolo', T(valide.length === 0 ? 'nessuna_entita_dove' : 'nessuna_entita_nome')));
    if (scorso > 0 && lista.scrollTop !== scorso) lista.scrollTop = scorso;
  };
  cerca.addEventListener('input', ridisegnaLista);
  ridisegnaLista();
  return cerca;
}
// il modulo comune di «Metti dentro…» e «Sposta in…»: la frase, il nome del posto, Sì e No
function moduloPosto(m, scelto, frase, proposto, ent, invio) {
  var fr = el('div', null, '');
  fr.id = 'f-frase';
  m.appendChild(fr);
  var cp = campoV(m, 'f-posto', T('nome_del_posto'), proposto, () => '');
  var ok = null;
  var aggiorna = () => {
    fr.textContent = frase(scelto.v);
    var errC = scelto.v ? erroreDentro(ent, scelto.v) : '';
    var errN = scelto.v && !errC ? erroreNomePosto(scelto.v, cp.campo.value.trim()) : '';
    $('e-f-posto').textContent = errC || errN;
    if (ok) ok.disabled = !scelto.v || errC !== '' || errN !== '';
  };
  cp.campo.addEventListener('input', aggiorna);
  var riga = el('div', 'riga-btn');
  ok = pulsante('f-ok', T('si'), 'primario', () => {
    var nuovo = cp.campo.value.trim();
    if (!scelto.v || erroreDentro(ent, scelto.v) !== '' || erroreNomePosto(scelto.v, nuovo) !== '') { aggiorna(); return; }
    chiudiScheda();
    invia(invio(scelto.v, nuovo));
  });
  riga.appendChild(ok);
  riga.appendChild(pulsante('f-annulla', T('no'), '', () => chiudiScheda()));
  m.appendChild(riga);
  aggiorna();
  return aggiorna;
}
function apriMettiDentro(ent, dentro) {
  if (!entita(ent)) return;
  var valide = M.entita.map((e) => e.nome).filter((n) => erroreDentro(ent, n) === '').sort(cmpNome);
  var m = schedaVuota(T('metti_dentro_titolo', ent));
  var scelto = {v: dentro || ''};
  var aggiorna = null;
  if (!dentro) m.appendChild(el('div', 'muto piccolo', T('metti_dentro_nota', ent)));
  if (!dentro) elencoDove(m, valide, scelto, () => { if (aggiorna) aggiorna(); });
  aggiorna = moduloPosto(m, scelto, (c) => c ? T('metto_dentro', ent, c) : T('scegli_dentro'), proponiPosto(ent), ent,
    (c, nuovo) => ({azione: 'metti_dentro', entita: ent, dentro: c, posto: nuovo}));
}
function apriSposta(da, posto, verso) {
  var e0 = entita(da);
  if (!e0) return;
  var ent = tipoDi(e0, posto);
  if (e0.approvata) {
    var m0 = schedaVuota(T('sposta_titolo', posto));
    var f0 = el('div', null, T('righe_approvate_posto', da, posto));
    f0.id = 'f-frase';
    m0.appendChild(f0);
    var rb = el('div', 'riga-btn');
    rb.appendChild(pulsante('f-annulla', T('chiudi'), '', () => chiudiScheda()));
    var o0 = nbBottone('nb-offerta', [{tipo: 'entita', nome: da, ids: null}], T('sposta_titolo', posto), ['sposta', posto, da]);
    if (o0) rb.appendChild(o0);
    m0.appendChild(rb);
    return;
  }
  var valide = M.entita.map((e) => e.nome).filter((n) => n !== da && erroreDentro(ent, n) === '').sort(cmpNome);
  var m = schedaVuota(T('sposta_titolo_lungo', posto, ent, da));
  var scelto = {v: verso || ''};
  var aggiorna = null;
  if (!verso) elencoDove(m, valide, scelto, () => { if (aggiorna) aggiorna(); });
  aggiorna = moduloPosto(m, scelto, (c) => c ? T('sposto_posto', posto, ent, da, c) : T('scegli_spostarlo'), posto, ent,
    (c, nuovo) => ({azione: 'sposta', da: da, posto: posto, a: c, nuovo: nuovo}));
}
// «Crea il connettore X» di una proposta «a parte» (10.3): lo scopo parte dalla prima frase del motivo dell'LLM, modificabile
function primaFrase(motivo) {
  var t = String(motivo || '').replace(/[\u0000-\u001f\u007f]+/g, ' ').replace(/"/g, '\'').replace(/\s+/g, ' ').trim();
  var k = t.search(/\.(\s|$)/);
  if (k >= 0) t = t.substring(0, k);
  return t.substring(0, 200).trim();
}
function apriCreaCsc(nome, motivo) {
  var m = schedaVuota(T('crea_connettore_titolo', nome));
  var cs = campoV(m, 'f-scopo', T('scopo_una_frase'), primaFrase(motivo), vFrase(200, false));
  m.appendChild(el('div', 'muto piccolo', T('motivo_llm', motivo)));
  var riga = el('div', 'riga-btn');
  riga.appendChild(pulsante('f-ok', T('crea'), 'primario', () => {
    if (!cs.verifica()) return;
    chiudiScheda();
    invia({azione: 'csc_nuova', nome: nome, scopo: cs.campo.value.trim()});
  }));
  riga.appendChild(pulsante('f-annulla', T('no'), '', () => chiudiScheda()));
  m.appendChild(riga);
  cs.verifica();
}
// «Togli il connettore…» (10.2): solo per un connettore che nessuna entità nomina; righe approvate: niente si scrive
function apriTogliCsc(nome) {
  var c = cscDi(nome);
  if (!c) return;
  var m = schedaVuota(T('togli_connettore_titolo', nome));
  var riga = el('div', 'riga-btn');
  var fr = el('div', null, T(c.approvata ? 'csc_approvata_non_si_toglie' : 'togli_connettore_frase', nome));
  fr.id = 'f-frase';
  m.appendChild(fr);
  if (c.approvata) {
    riga.appendChild(pulsante('f-annulla', T('chiudi'), '', () => chiudiScheda()));
    var oc = nbBottone('nb-offerta', [{tipo: 'csc', nome: nome, ids: null}], T('togli_connettore_titolo', nome), ['togli_csc', nome]);
    if (oc) riga.appendChild(oc);
  } else {
    riga.appendChild(pulsante('f-ok', T('si'), 'primario', () => { chiudiScheda(); invia({azione: 'togli_csc', nome: nome}); }));
    riga.appendChild(pulsante('f-annulla', T('no'), '', () => chiudiScheda()));
  }
  m.appendChild(riga);
}
// «Porta fuori…» (8.8): toglie la riga del posto dall'entità che lo contiene; se quella ha righe approvate non si scrive niente
function apriPortaFuori(da, posto) {
  var e0 = entita(da);
  if (!e0) return;
  var ent = tipoDi(e0, posto);
  var m = schedaVuota(T('porta_fuori_titolo', posto));
  var testo, riga = el('div', 'riga-btn');
  if (e0.approvata) testo = T('righe_approvate_posto', da, posto);
  else {
    testo = T('porto_fuori', ent, da, posto);
    var resta = [];
    postiDi(ent).forEach((q) => { if (!(q.c === da && q.posto === posto) && resta.indexOf(q.c) < 0) resta.push(q.c); });
    if (resta.length > 0) testo += T('resta_in', ent, resta.join(', '));
  }
  var fr = el('div', null, testo);
  fr.id = 'f-frase';
  m.appendChild(fr);
  if (e0.approvata) {
    riga.appendChild(pulsante('f-annulla', T('chiudi'), '', () => chiudiScheda()));
    var of0 = nbBottone('nb-offerta', [{tipo: 'entita', nome: da, ids: null}], T('porta_fuori_titolo', posto), ['porta_fuori', posto, da]);
    if (of0) riga.appendChild(of0);
  } else {
    riga.appendChild(pulsante('f-ok', T('si'), 'primario', () => { chiudiScheda(); invia({azione: 'porta_fuori', entita: da, parte: posto}); }));
    riga.appendChild(pulsante('f-annulla', T('no'), '', () => chiudiScheda()));
  }
  m.appendChild(riga);
}
// «Togli l'entità…»: la conferma elenca i posti; se un'entità coinvolta ha righe approvate non si scrive niente e si dice perché
function elencoPosti(posti) {
  var perC = {}, ordine = [];
  posti.forEach((q) => { if (!(q.c in perC)) { perC[q.c] = []; ordine.push(q.c); } perC[q.c].push(q.posto); });
  return ordine.map((c) => {
    var l = perC[c];
    return T('posti_in', l.length > 1 ? l.slice(0, -1).join(', ') + T('e_congiunzione') + l[l.length - 1] : l[0], c);
  }).join(', ');
}
function apriTogliEntita(nome) {
  var e = entita(nome);
  if (!e) return;
  var posti = postiDi(nome).filter((q) => q.c !== nome);
  var m = schedaVuota(T('togli_entita_titolo', nome));
  var riga = el('div', 'riga-btn');
  var blocco = '';
  // tutti i bloccanti, non il primo: l'entità e ogni entità che la contiene con righe approvate
  var bloccanti = [], primoPosto = null;
  if (e.approvata) bloccanti.push(nome);
  posti.forEach((q) => {
    var c = entita(q.c);
    if (c && c.approvata && bloccanti.indexOf(c.nome) < 0) {
      bloccanti.push(c.nome);
      if (!primoPosto) primoPosto = q;
    }
  });
  if (bloccanti.length === 1) blocco = e.approvata ? T('csc_approvata_non_si_toglie', nome) : T('togli_entita_non_si_toglie_posto', bloccanti[0], primoPosto.posto, nome);
  else if (bloccanti.length > 1) blocco = T('nb_togli_bloccata', nome, bloccanti.join(', '));
  if (blocco) {
    var fb = el('div', null, blocco);
    fb.id = 'f-frase';
    m.appendChild(fb);
    riga.appendChild(pulsante('f-annulla', T('chiudi'), '', () => chiudiScheda()));
    var ob = nbBottone('nb-offerta', bloccanti.map((n) => ({tipo: 'entita', nome: n, ids: null})), T('togli_entita_titolo', nome), ['togli_entita', nome]);
    if (ob) riga.appendChild(ob);
  } else {
    var frase;
    if (posti.length === 0) frase = T('togli_entita_frase', nome);
    else frase = T('togli_entita_posti', nome, posti.length === 1 ? T('occupa_un_posto') : T('occupa_posti', posti.length), elencoPosti(posti), T(posti.length === 1 ? 'questo_posto' : 'questi_posti'));
    var fr = el('div', null, frase);
    fr.id = 'f-frase';
    m.appendChild(fr);
    riga.appendChild(pulsante('f-ok', T('si'), 'primario', () => { chiudiScheda(); invia({azione: 'togli_entita', entita: nome}); }));
    riga.appendChild(pulsante('f-annulla', T('no'), '', () => chiudiScheda()));
  }
  m.appendChild(riga);
}
applicaAlbero();

function ridisegnaAzioni() {
  var a = $('azioni');
  svuota(a);
  var e = entita(corrente);
  if (e) {
    // «↑ Contenitore» porta all'entità che contiene quella mostrata; solo navigazione, non scrive niente
    var su = opzioniSu();
    var bsu = pulsante('b-su', T('su_testo'), '', () => { chiudiMenuSu(); if (su.length === 1) vaiSu(su[0]); else apriMenuSu(bsu, su); }, su.length === 0);
    bsu.title = su.length === 0 ? T('su_nessuno', e.nome) : (su.length === 1 ? T('su_uno', su[0].c, e.nome, su[0].posto) : T('su_piu', e.nome));
    if (su.length > 1) bsu.setAttribute('aria-haspopup', 'menu');
    a.appendChild(bsu);
  }
  a.appendChild(pulsante('b-nuova', T('b_nuova_entita'), '', () => apriModulo('nuova')));
  if (!e) { aggiungiAnnulla(a); if (inAttesa()) for (var j = 0; j < a.childNodes.length; j++) a.childNodes[j].disabled = true; return; }
  var bp = pulsante('b-pubblico', T('b_connettore_pubblico'), '', () => apriModulo('pubblico'));
  bp.title = T('b_connettore_pubblico_aiuto');
  a.appendChild(bp);
  if (vista === 'fuori') {
    var bc = pulsante('b-collega', T('b_collega'), '', () => apriModulo('collega'), M.entita.length < 2);
    bc.title = T('b_collega_aiuto');
    a.appendChild(bc);
    a.appendChild(pulsante('b-scomponi', T('b_dividi'), 'primario', () => { scomposte[e.nome] = true; vista = 'dentro'; puntato = null; ridisegna(); }));
  } else {
    a.appendChild(pulsante('b-parte', T('b_parte'), '', () => apriModulo('parte')));
    // «Nuova variante…» è acceso per ogni entità mostrata da dentro; spento con Completa aperto, come gli altri bottoni che scrivono
    var bva = pulsante('b-variante', T('b_variante'), '', () => apriModuloVariante(e.varianti && e.varianti.length ? 'scelta' : 'gruppo'), occ());
    bva.title = T('b_variante_aiuto');
    a.appendChild(bva);
    // le azioni scrivono per riga, quindi valgono per le parti della configurazione mostrata, comuni o di variante
    var bpa = pulsante('b-passa', T('b_affida'), '', () => apriModulo('passa'), e.parti.length === 0 || daPassare(e).length === 0);
    var bcn = pulsante('b-connettore', T('b_nuovo_conn_parti'), 'primario', () => apriModulo('connettore'), e.parti.length < 2);
    a.appendChild(bpa);
    a.appendChild(bcn);
  }
  if (puntatoValido(e)) {
    var t = perTogliere(e);
    if (puntato.tipo === 'parte') {
      // : il posto puntato si rinomina dal Banco, accanto a «Togli la parte»
      var spPosto = {kind: 'part', vecchio: puntato.parte, blocco: e.nome, dove: 'entita'};
      var inVar = parteInVariante(e, puntato.parte);          // BCDD/: la parte sta dentro una VARIANT
      var bpr = pulsante('b-rinomina-posto', T('b_rinomina_posto'), '', () => avviaRinomina(spPosto), occ() || inVar);
      bpr.title = inVar ? T('b_variante_non_qui') : T('b_rinomina_aiuto');
      a.appendChild(bpr);
      // le copie della parte puntata, accanto a «Rinomina la parte…» e a «Togli la parte»
      var bco = pulsante('b-copie', T('b_copie'), '', () => apriModulo('copie'), occ());          // per riga, anche dentro una variante
      bco.title = T('b_copie_aiuto');
      a.appendChild(bco);
      // «Sposta prima» / «Sposta dopo» scambiano la riga della parte con quella vicina dello stesso gruppo
      [['prima', 'b-sposta-prima', 'b_sposta_prima', -1], ['dopo', 'b-sposta-dopo', 'b_sposta_dopo', 1]].forEach((x) => {
        var v = parteVicina(e, puntato.parte, x[3]);
        var bs = pulsante(x[1], T(x[2]), '', () => {
          var me = e.parti[idxPuntata(e)];
          ripunta = {entita: e.nome, parte: puntato.parte};
          invia({azione: 'sposta_parte', entita: e.nome, parte: me.parte, verso: x[0], riga: String(me.riga)});
        }, occ() || v < 0);
        bs.title = T('b_ordine_aiuto');
        a.appendChild(bs);
      });
    }
    // togliere una parte o scollegare ciò che passa da una parte di una VARIANT scrive per riga: il bottone resta acceso (l'ultima riga di una scelta la rifiuta il programma)
    var btg = pulsante('b-togli', t.testo, 'togli dx', () => apriConferma(t.frase, t.msg));
    a.appendChild(btg);
  }
  aggiungiAnnulla(a);
  if (inAttesa()) for (var k = 0; k < a.childNodes.length; k++) a.childNodes[k].disabled = true;
  azOrdine = Array.prototype.slice.call(a.children);
  adattaAzioni();
}

// ---- la barra dei bottoni del Banco sta su una riga: quelli che non ci stanno passano in «Altro…»
// Restano gli stessi bottoni, con le stesse parole, gli stessi id e gli stessi gestori: cambia solo dove stanno.
// Si lasciano per primi quelli di sotto, nell'ordine; «Nuova entità», «Dividi in parti» e «Nuovo connettore fra due parti» restano sempre in barra.
var azOrdine = [];
var azCedi = ['b-passa', 'b-togli', 'b-sposta-prima', 'b-sposta-dopo', 'b-copie', 'b-rinomina-posto', 'b-annulla', 'b-pubblico', 'b-collega', 'b-variante', 'b-parte'];
var azLarg = -1;
function adattaAzioni() {
  var a = $('azioni');
  if (!a) return;
  var vecchio = $('b-altro');
  if (vecchio) vecchio.remove();
  var vm = $('menu-altro');
  if (vm) vm.remove();
  azOrdine.forEach((b) => a.appendChild(b));
  var gap = 8;
  var larghi = (lista) => lista.reduce((s, b) => s + b.offsetWidth, 0) + gap * Math.max(0, lista.length - 1);
  azLarg = a.clientWidth;
  if (azOrdine.length < 2 || larghi(azOrdine) <= azLarg) return;
  var menu = el('div', 'menu-altro');
  menu.id = 'menu-altro';
  menu.hidden = true;
  var altro = pulsante('b-altro', T('b_altro'), '', () => { menu.hidden = !menu.hidden; });
  altro.setAttribute('aria-haspopup', 'true');
  a.appendChild(altro);
  a.appendChild(menu);
  var inBarra = azOrdine.slice();
  var ceduti = [];
  for (var i = 0; i < azCedi.length && larghi(inBarra) + gap + altro.offsetWidth > azLarg; i++) {
    var b = $(azCedi[i]);
    if (!b || inBarra.indexOf(b) < 0) continue;
    inBarra.splice(inBarra.indexOf(b), 1);
    ceduti.push(b);
  }
  // se nemmeno così ci sta, passano anche gli altri, dall'ultimo
  while (inBarra.length > 1 && larghi(inBarra) + gap + altro.offsetWidth > azLarg) ceduti.push(inBarra.pop());
  azOrdine.forEach((b) => { if (ceduti.indexOf(b) >= 0) menu.appendChild(b); });
  if (!ceduti.length) { altro.remove(); menu.remove(); }
}
document.addEventListener('click', (ev) => {
  var m = $('menu-altro');
  if (m && !m.hidden && ev.target !== $('b-altro')) m.hidden = true;
});
document.addEventListener('keydown', (ev) => {
  var m = $('menu-altro');
  if (m && !m.hidden && ev.key === 'Escape') m.hidden = true;
});
if (window.ResizeObserver) new ResizeObserver(() => {
  var a = $('azioni');
  if (M && a && a.clientWidth !== azLarg) adattaAzioni();
}).observe($('azioni') || document.body);

function aggiungiAnnulla(a) {
  var d = ultimoEsito && ultimoEsito.annulla ? ultimoEsito.annulla : '';
  var b = pulsante('b-annulla', T('b_indietro'), a.querySelector('.togli') ? 'neutro' : 'neutro dx', () => apriConferma(T('conferma_annulla', d), {azione: 'annulla'}), d === '');
  if (d) b.title = d;
  // l'annullamento non è un'azione che distrugge: un bottone neutro, con la freccia che torna indietro
  var fr = sv('svg', {width: 14, height: 14, viewBox: '0 0 24 24', fill: 'none', stroke: 'currentColor', 'stroke-width': 2.2, 'stroke-linecap': 'round', 'stroke-linejoin': 'round', 'aria-hidden': 'true'});
  fr.appendChild(sv('path', {d: 'M9 14L4 9l5-5'}));
  fr.appendChild(sv('path', {d: 'M4 9h10.5a5.5 5.5 0 0 1 0 11H11'}));
  b.insertBefore(fr, b.firstChild);
  a.appendChild(b);
}

// le parti di `e` che non hanno ancora la CSC `csc` dal lato `lato` (una parte la cui entità manca non si può servire)
// la parte puntata di `e` (indice in e.parti) e la sua vicina dello stesso gruppo (-1 prima, 1 dopo); -1 se non c'è
function idxPuntata(e) {
  for (var i = 0; i < e.parti.length; i++) if (e.parti[i].parte === puntato.parte) return i;
  return -1;
}
function parteVicina(e, parte, verso) {
  var i = idxPuntata(e), k = i + verso;
  if (i < 0 || k < 0 || k >= e.parti.length) return -1;
  return e.parti[k].segmento === e.parti[i].segmento ? k : -1;
}
var ripunta = null;      // dopo «Sposta prima/dopo» la parte resta puntata nel disegno che segue
function partiSenza(e, lato, csc) {
  return e.parti.filter((p) => p.trovata !== false && (lato === 'OFFERS' ? p.offre : p.usa).indexOf(csc) < 0);
}
// i connettori pubblici di `e` (OFFERS e USES) che almeno una parte può ancora avere: lo stesso connettore si affida a più parti
function daPassare(e) {
  var r = [];
  var l = [];
  for (var i = 0; i < e.offre.length; i++) l.push(['OFFERS', e.offre[i]]);
  for (i = 0; i < e.usa.length; i++) l.push(['USES', e.usa[i]]);
  for (i = 0; i < l.length; i++) if (partiSenza(e, l[i][0], l[i][1]).length > 0) r.push(l[i]);
  return r;
}

// le copie di una parte, come E19: due interi senza punto né segno, minimo >= 0, massimo >= 1, massimo >= minimo.
// Vuoti tutti e due = nessuna molteplicità. Dà {molt: 'm .. n' o '', errore: '' o il testo}.
function moltDaCampi(da, a) {
  da = da.trim();
  a = a.trim();
  if (da === '' && a === '') return {molt: '', errore: ''};
  if (da === '' || a === '') return {molt: '', errore: T('copie_una_sola')};
  if (!/^[0-9]{1,9}$/.test(da) || !/^[0-9]{1,9}$/.test(a)) return {molt: '', errore: T('copie_non_intere')};
  var m = parseInt(da, 10), n = parseInt(a, 10);
  if (n < 1) return {molt: '', errore: T('copie_massimo_zero')};
  if (n < m) return {molt: '', errore: T('copie_massimo_minore')};
  return {molt: m === n ? String(m) : m + ' .. ' + n, errore: ''};   // minimo e massimo uguali = forma breve, `[n]`
}
// i due campi «copie: da … a …», con i valori di partenza di `molt` (`m .. n`, `n` o '')
function campiCopie(m, molt) {
  var q = molt.split(' .. ');
  var l = el('label', null, T('f_copie'));
  var da = el('input'), a = el('input');
  da.id = 'f-copie-da';
  a.id = 'f-copie-a';
  da.type = a.type = 'text';
  da.size = a.size = 4;
  if (q.length === 2) { da.value = q[0]; a.value = q[1]; }
  else if (/^[0-9]+$/.test(molt)) { da.value = molt; a.value = molt; }   // `4` vuol dire `4 .. 4`
  l.appendChild(da);
  l.appendChild(document.createTextNode(' ' + T('f_copie_a') + ' '));
  l.appendChild(a);
  m.appendChild(l);
  m.appendChild(el('div', 'muto piccolo', T('f_copie_aiuto')));
  return {da: da, a: a};
}

// ---- i moduli delle azioni
function chiudiModulo() {
  moduloAperto = null;
  sporco = false;
  aggiornaLingua();
  var m = $('modulo');
  m.hidden = true;
  svuota(m);
}
function campo(m, id, etichetta, tipo, valore) {
  var l = el('label', null, etichetta);
  var i = el('input');
  i.id = id;
  i.type = 'text';
  if (valore) i.value = valore;
  l.appendChild(i);
  m.appendChild(l);
  return i;
}
function scelta(m, id, etichetta, opzioni) {
  var l = el('label', null, etichetta);
  var s = el('select');
  s.id = id;
  for (var i = 0; i < opzioni.length; i++) {
    var o = el('option', null, opzioni[i][1]);
    o.value = opzioni[i][0];
    s.appendChild(o);
  }
  l.appendChild(s);
  m.appendChild(l);
  return s;
}
function nomiParti(e) { return e.parti.map((p) => [p.parte, p.parte + ' : ' + p.entita]); }

// : chi offre e chi usa una CSC fra le entità della cartella, letto dal banco già calcolato
function chiHa(csc) {
  var o = [], u = [];
  for (var i = 0; i < M.entita.length; i++) {
    if (M.entita[i].offre.indexOf(csc) >= 0) o.push(M.entita[i].nome);
    if (M.entita[i].usa.indexOf(csc) >= 0) u.push(M.entita[i].nome);
  }
  return {offre: o, usa: u};
}
function descrizioneCsc(csc) {
  var h = chiHa(csc);
  return T('descrizione_csc', csc, h.offre.length ? T('offerto_da', h.offre.join(', ')) : T('nessuno_offre'), h.usa.length ? T('usato_da', h.usa.join(', ')) : T('nessuno_usa'));
}
// il lato che manca: offerta e non usata -> Usa; usata e non offerta -> Offre; altrimenti nessuna proposta
function latoProposto(csc) {
  var h = chiHa(csc);
  if (h.offre.length && !h.usa.length) return 'USES';
  if (h.usa.length && !h.offre.length) return 'OFFERS';
  return '';
}
function elencoCsc(m, campoNome, campoLato) {
  var box = el('div', 'lista-csc');
  box.id = 'f-elenco';
  if (M.csc.length === 0) box.appendChild(el('div', 'muto piccolo', T('cartella_senza_connettori')));
  for (var i = 0; i < M.csc.length; i++) {
    var nome = M.csc[i].nome;
    var b = el('button', 'btn neutro voce-csc', descrizioneCsc(nome));
    b.id = 'f-el-' + nome;
    b.type = 'button';
    b.addEventListener('click', ((n) => () => {
      campoNome.value = n;
      var l = latoProposto(n);
      if (l) campoLato.value = l;
    })(nome));
    box.appendChild(b);
  }
  return box;
}
// la regola di «Collega a…»: chi offre (m.offre) e l'altra entità che usa; ritorna {errore} oppure {frase}
function pianoCollega(m) {
  var usa = m.offre === m.entita ? m.altra : m.entita;
  var O = entita(m.offre), U = entita(usa);
  if (!O || !U || O === U) return {errore: T('scegli_due_entita')};
  var oO = O.offre.indexOf(m.csc) >= 0, oU = O.usa.indexOf(m.csc) >= 0, uO = U.offre.indexOf(m.csc) >= 0, uU = U.usa.indexOf(m.csc) >= 0;
  if (oO && uU) return {errore: T('gia_collegate', O.nome, U.nome, m.csc)};
  if (uO) return {errore: T('offre_gia', U.nome, m.csc)};
  if (oU) return {errore: T('usa_gia', O.nome, m.csc)};
  return {frase: T('collego_frase', m.entita, m.altra, m.csc, O.nome, U.nome) + (cscDi(m.csc) ? '' : T('collego_crea', m.csc))};
}
function riempi(sel, opzioni) {
  svuota(sel);
  for (var i = 0; i < opzioni.length; i++) {
    var o = el('option', null, opzioni[i][1]);
    o.value = opzioni[i][0];
    sel.appendChild(o);
  }
}

function apriModulo(quale) {
  var e = entita(corrente);
  chiudiScheda();
  var m = $('modulo');
  svuota(m);
  m.hidden = false;
  moduloAperto = quale;
  var en0 = e ? e.nome : '';
  var titoli = {nuova: T('mod_nuova'), pubblico: T('mod_pubblico', en0), parte: T('mod_parte', en0),
    passa: T('b_affida'), copie: T('mod_copie', puntato && puntato.tipo === 'parte' ? puntato.parte : ''), collega: T('mod_collega', en0), connettore: T('mod_connettore', en0)};
  m.appendChild(el('div', 'titolo', titoli[quale]));
  var err = el('div', 'errore-modulo');
  err.id = 'f-err';
  var invio = null;
  var controllo = null;   // un controllo in più prima di inviare: dà il testo del rifiuto, '' se va bene
  if (quale === 'nuova') {
    campo(m, 'f-nome', T('f_nome'));
    campo(m, 'f-scopo', T('scopo_una_frase'));
    invio = () => ({azione: 'nuova_entita', nome: $('f-nome').value.trim(), scopo: $('f-scopo').value.trim()});
  } else if (quale === 'pubblico') {
    var fc = campo(m, 'f-csc', T('f_nome_connettore'));
    var fl = scelta(m, 'f-lato', T('f_offre_usa'), [['OFFERS', T('f_lato_offre')], ['USES', T('f_lato_usa')]]);
    m.insertBefore(el('div', 'muto piccolo', T('f_scegline')), fc.parentNode);
    m.insertBefore(elencoCsc(m, fc, fl), fc.parentNode);
    invio = () => ({azione: 'pubblico', entita: e.nome, csc: $('f-csc').value.trim(), lato: $('f-lato').value});
  } else if (quale === 'parte') {
    campo(m, 'f-parte', T('f_nome_parte'));
    var opz = [['', T('f_entita_nuova_opz')]];
    for (var i = 0; i < M.entita.length; i++) if (M.entita[i].nome !== e.nome) opz.push([M.entita[i].nome, M.entita[i].nome]);
    var s = scelta(m, 'f-tipo', T('f_di_che_entita'), opz);
    var nuova = campo(m, 'f-nuova', T('f_nome_entita_nuova'));
    var scopo = campo(m, 'f-scopo', T('f_scopo_entita_nuova'));
    var mostra = () => { nuova.parentNode.hidden = scopo.parentNode.hidden = s.value !== ''; };
    s.addEventListener('change', mostra);
    mostra();
    var cp = campiCopie(m, '');
    invio = () => ({azione: 'parte', entita: e.nome, parte: $('f-parte').value.trim(),
      tipo: s.value !== '' ? s.value : nuova.value.trim(), scopo: s.value !== '' ? '' : scopo.value.trim(), molt: moltDaCampi(cp.da.value, cp.a.value).molt});
    controllo = () => moltDaCampi(cp.da.value, cp.a.value).errore;
  } else if (quale === 'copie') {
    // cambiare o togliere le copie della parte puntata; i due campi vuoti tolgono la molteplicità
    var pc = null;
    for (var ic = 0; ic < e.parti.length; ic++) if (puntato && e.parti[ic].parte === puntato.parte) pc = e.parti[ic];
    var cc = campiCopie(m, pc ? pc.molteplicita : '');
    invio = () => ({azione: 'molteplicita', entita: e.nome, parte: pc ? pc.parte : '', molt: moltDaCampi(cc.da.value, cc.a.value).molt, riga: pc ? String(pc.riga) : '0'});
    controllo = () => moltDaCampi(cc.da.value, cc.a.value).errore;
  } else if (quale === 'passa') {
    var dp = daPassare(e);
    var sp = scelta(m, 'f-passa', T('f_quale_connettore'), dp.map((x) => [x[0] + ' ' + x[1], x[1] + ' (' + latoPart(x[0]) + ')']));
    var spa = scelta(m, 'f-parte', T('f_a_quale_parte'), []);
    // per il connettore scelto, le parti che non lo hanno ancora dallo stesso lato
    var rifaiParti = () => {
      var q = sp.value.split(' ');
      riempi(spa, partiSenza(e, q[0], q[1]).map((p) => [p.parte, p.parte + ' : ' + p.entita]));
    };
    sp.addEventListener('change', rifaiParti);
    rifaiParti();
    invio = () => {
      var q = $('f-passa').value.split(' ');
      return {azione: 'passa', entita: e.nome, csc: q[1], lato: q[0], parte: $('f-parte').value, riga: rigaParte(e, $('f-parte').value)};
    };
  } else if (quale === 'collega') {
    var altre = [];
    for (var ia = 0; ia < M.entita.length; ia++) if (M.entita[ia].nome !== e.nome) altre.push([M.entita[ia].nome, M.entita[ia].nome]);
    var sb = scelta(m, 'f-altra', T('f_con_quale_entita'), altre);
    var sc = scelta(m, 'f-conn', T('f_con_quale_connettore'), []);
    var nuovoC = campo(m, 'f-csc', T('f_nome_connettore_nuovo'));
    var chi = scelta(m, 'f-chi', T('f_chi_offre'), []);
    var rifai = () => {
      var b = entita(sb.value), op = [];
      var aggiungi = (x, dove, nome) => {
        for (var q = 0; q < x.offre.length; q++) op.push([dove + ':OFFERS:' + x.offre[q], T('x_offre', x.offre[q], nome)]);
        for (q = 0; q < x.usa.length; q++) op.push([dove + ':USES:' + x.usa[q], T('x_usa', x.usa[q], nome)]);
      };
      aggiungi(e, 'a', e.nome);
      if (b) aggiungi(b, 'b', b.nome);
      op.push(['', T('un_connettore_nuovo')]);
      riempi(sc, op);
      riempi(chi, [[e.nome, T('chi_offre_voce', e.nome)], [sb.value, T('chi_offre_voce', sb.value)]]);
      var nuovo = sc.value === '';
      nuovoC.parentNode.hidden = chi.parentNode.hidden = !nuovo;
    };
    sb.addEventListener('change', rifai);
    sc.addEventListener('change', () => { nuovoC.parentNode.hidden = chi.parentNode.hidden = sc.value !== ''; });
    rifai();
    invio = () => {
      var b = sb.value, v = sc.value, csc, offre;
      if (v === '') { csc = nuovoC.value.trim(); offre = chi.value; }
      else {
        var q = v.split(':');
        csc = q[2];
        var di = q[0] === 'a' ? e.nome : b, altro = q[0] === 'a' ? b : e.nome;
        offre = q[1] === 'OFFERS' ? di : altro;
      }
      return {azione: 'collega', entita: e.nome, altra: b, csc: csc, offre: offre};
    };
  } else if (quale === 'connettore') {
    campo(m, 'f-csc', T('f_nome_connettore'));
    scelta(m, 'f-offre', T('f_chi_offre'), nomiParti(e));
    scelta(m, 'f-usa', T('f_chi_usa'), nomiParti(e));
    if (e.parti.length > 1) $('f-usa').selectedIndex = 1;
    invio = () => ({azione: 'connettore', entita: e.nome, csc: $('f-csc').value.trim(), offre: $('f-offre').value, usa: $('f-usa').value,
      riga_offre: rigaParte(e, $('f-offre').value), riga_usa: rigaParte(e, $('f-usa').value)});
  }
  m.appendChild(err);
  var riga = el('div', 'riga-btn');
  var ok = pulsante('f-ok', T('ok'), 'primario', () => {
    var msg = invio();
    var rif = controllo ? controllo() : '';
    if (rif) { err.textContent = rif; return; }
    var campi = ['nome', 'entita', 'altra', 'csc', 'parte', 'tipo', 'offre', 'usa'];
    for (var k = 0; k < campi.length; k++) {
      if (campi[k] in msg && msg[campi[k]] !== undefined && !NOME.test(msg[campi[k]])) {
        err.textContent = T('nome_non_valido', msg[campi[k]]);
        return;
      }
    }
    if ('scopo' in msg && (msg.scopo.indexOf('"') >= 0 || (msg.azione === 'nuova_entita' && msg.scopo === '') ||
        (msg.azione === 'parte' && msg.tipo !== '' && !entita(msg.tipo) && msg.scopo === ''))) {
      err.textContent = T('serve_scopo');
      return;
    }
    if (msg.azione === 'collega') {
      var pc = pianoCollega(msg);
      if (pc.errore) { err.textContent = pc.errore; return; }
      chiudiModulo();
      apriConferma(pc.frase, msg);
      return;
    }
    chiudiModulo();
    invia(msg);
  });
  riga.appendChild(ok);
  riga.appendChild(pulsante('f-annulla', T('annulla'), '', () => chiudiModulo()));
  m.appendChild(riga);
}

// ---- «Nuova variante…»: il segmento `VARIANT gruppo = scelta` nuovo, scritto dal programma con una sola save
var varDopo = null;       // dopo la scrittura il selettore mostra la scelta nuova: {entita, gruppo, scelta}
// la riga di una parte che può stare insieme alla scelta nuova di `gruppo` (comuni e parti degli altri gruppi) e porta `nome`; 0 se non c'è (NV7)
function rigaConflitto(e, gruppo, nome) {
  var tutte = partiTutte(e);
  for (var i = 0; i < tutte.length; i++) {
    var p = tutte[i];
    if (p.parte === nome && !(p.variante && p.variante.dimensione === gruppo)) return p.riga;
  }
  return 0;
}
// l'entità della parte, come in «+ Parte»: una delle cartelle aperte oppure una nuova con nome e scopo (NV6)
function selettoreEntita(m, i, e) {
  var opz = [['', T('f_entita_nuova_opz')]];
  for (var k = 0; k < M.entita.length; k++) if (M.entita[k].nome !== e.nome) opz.push([M.entita[k].nome, M.entita[k].nome]);
  var s = scelta(m, 'f-t' + i, T('v_entita'), opz);
  var nuova = campo(m, 'f-nuova' + i, T('f_nome_entita_nuova'));
  var scopo = campo(m, 'f-scopo' + i, T('f_scopo_entita_nuova'));
  var mostra = () => { nuova.parentNode.hidden = scopo.parentNode.hidden = s.value !== ''; };
  s.addEventListener('change', mostra);
  mostra();
  return {tipo: () => s.value !== '' ? s.value : nuova.value.trim(), scopo: () => s.value !== '' ? '' : scopo.value.trim()};
}
function apriModuloVariante(modo) {
  var e = entita(corrente);
  if (!e) return;
  chiudiScheda();
  var m = $('modulo');
  svuota(m);
  m.hidden = false;
  moduloAperto = 'variante';
  var haVar = !!(e.varianti && e.varianti.length);
  m.appendChild(el('div', 'titolo', T('v_titolo', e.nome)));
  var modi = el('div', 'riga-btn');
  modi.setAttribute('role', 'radiogroup');
  [['gruppo', 'v_modo_gruppo', 'v-modo-gruppo'], ['scelta', 'v_modo_scelta', 'v-modo-scelta']].forEach((x) => {
    var on = modo === x[0];
    var b = pulsante(x[2], T(x[1]), 'neutro mini' + (on ? ' on' : ''), () => { if (!on) apriModuloVariante(x[0]); }, x[0] === 'scelta' && !haVar);
    b.setAttribute('role', 'radio');
    b.setAttribute('aria-checked', on ? 'true' : 'false');
    modi.appendChild(b);
  });
  m.appendChild(modi);
  var err = el('div', 'errore-modulo');
  err.id = 'f-err';
  var gruppoVal, scelteDi = [];          // scelteDi: per ogni scelta nuova, i campi {sc, p, ent}
  if (modo === 'gruppo') {
    var fg = campo(m, 'f-gruppo', T('v_nome_gruppo'));
    gruppoVal = () => fg.value.trim();
    var scs = [campo(m, 'f-sc1', T('v_prima_scelta')), campo(m, 'f-sc2', T('v_seconda_scelta'))];
    var pDue = false;
    [0, 1].forEach((i) => {
      var tit = el('div', 'muto piccolo', T('v_parte_di', ''));
      m.appendChild(tit);
      scs[i].addEventListener('input', () => { tit.textContent = T('v_parte_di', scs[i].value.trim()); });
      var fp = campo(m, 'f-p' + (i + 1), T('v_nome_parte'));
      var ent = selettoreEntita(m, i + 1, e);
      scelteDi.push({sc: scs[i], p: fp, ent: ent});
    });
    // la seconda parte parte con il nome della prima, finché non la si cambia a mano
    scelteDi[1].p.addEventListener('input', () => { pDue = true; });
    scelteDi[0].p.addEventListener('input', () => { if (!pDue) scelteDi[1].p.value = scelteDi[0].p.value; });
    if (!haVar && e.parti.length > 0) m.appendChild(el('div', 'muto piccolo', T('v_nota_comuni')));
  } else {
    var sg = scelta(m, 'f-gruppo', T('v_gruppo'), e.varianti.map((d) => [d.dimensione, d.dimensione]));
    gruppoVal = () => sg.value;
    var fs = campo(m, 'f-sc1', T('v_scelta'));
    var tit1 = el('div', 'muto piccolo', T('v_parte_di', ''));
    m.appendChild(tit1);
    fs.addEventListener('input', () => { tit1.textContent = T('v_parte_di', fs.value.trim()); });
    var fp1 = campo(m, 'f-p1', T('v_nome_parte'));
    // il nome propone, con un menu, i nomi delle parti delle altre scelte del gruppo
    var dl = el('datalist');
    dl.id = 'f-p1-nomi';
    fp1.setAttribute('list', 'f-p1-nomi');
    fp1.parentNode.appendChild(dl);
    var proponi = () => {
      svuota(dl);
      var visti = {};
      partiTutte(e).forEach((p) => { if (p.variante && p.variante.dimensione === sg.value && !visti[p.parte]) { visti[p.parte] = true; var o = el('option'); o.value = p.parte; dl.appendChild(o); } });
    };
    sg.addEventListener('change', proponi);
    proponi();
    scelteDi.push({sc: fs, p: fp1, ent: selettoreEntita(m, 1, e)});
  }
  var cp = campiCopie(m, '');
  m.appendChild(el('div', 'muto piccolo', T('v_aiuto_vuota')));
  m.appendChild(err);
  var riga = el('div', 'riga-btn');
  riga.appendChild(pulsante('f-ok', T('v_aggiungi'), 'primario', () => {
    var g = gruppoVal();
    var scelte = scelteDi.map((x) => ({scelta: x.sc.value.trim(), parte: x.p.value.trim(), tipo: x.ent.tipo(), scopo: x.ent.scopo()}));
    var nomi = [g];
    scelte.forEach((x) => { nomi.push(x.scelta, x.parte, x.tipo); });
    for (var k = 0; k < nomi.length; k++) if (!NOME.test(nomi[k])) { err.textContent = T('nome_non_valido', nomi[k]); return; }
    for (k = 0; k < scelte.length; k++) {
      var x = scelte[k];
      if (x.scopo.indexOf('"') >= 0 || (x.scopo === '' && !entita(x.tipo))) { err.textContent = T('serve_scopo'); return; }
    }
    var mc = moltDaCampi(cp.da.value, cp.a.value);
    if (mc.errore) { err.textContent = mc.errore; return; }
    // NV7: gli stessi controlli del programma, per il messaggio immediato (il programma li rifà e decide)
    var dimEs = (e.varianti || []).filter((d) => d.dimensione === g)[0];
    if (modo === 'gruppo') {
      if (dimEs) { err.textContent = T('v_e_gruppo_usato', e.nome, g); return; }
      if (scelte[0].scelta === scelte[1].scelta) { err.textContent = T('v_e_scelte_uguali'); return; }
    } else if (dimEs && dimEs.scelte.indexOf(scelte[0].scelta) >= 0) { err.textContent = T('v_e_scelta_usata', g, scelte[0].scelta); return; }
    for (k = 0; k < scelte.length; k++) {
      var rc = rigaConflitto(e, g, scelte[k].parte);
      if (rc) { err.textContent = T('v_e_nome_parte', scelte[k].parte, rc); return; }
    }
    chiudiModulo();
    varDopo = {entita: e.nome, gruppo: g, scelta: scelte[0].scelta};
    invia({azione: 'variante', entita: e.nome, modo: modo, gruppo: g, scelte: scelte, molt: mc.molt});
  }));
  riga.appendChild(pulsante('f-annulla', T('annulla'), '', () => chiudiModulo()));
  m.appendChild(riga);
}

// ---- la tela: il disegno si calcola sulla larghezza e sull'altezza reali del riquadro, in pixel e senza viewBox.
// I testi hanno la dimensione che dichiara il CSS (mai sotto 11 px) e le scatole si misurano sul testo che contengono.
var PAD = 16;                // margine del disegno
var SR = 7;                  // raggio di una presa (cerchio dell'offerta, semicerchio dell'uso)
var memoMisure = {};
function misura(svg, testo, cls) {
  var k = cls + '|' + testo;
  if (memoMisure[k] !== undefined) return memoMisure[k];
  var t = svt({x: 0, y: 0, 'class': cls}, testo);
  svg.appendChild(t);
  var w = t.getComputedTextLength();
  svg.removeChild(t);
  if (!(w > 0)) return testo.length * 7;           // riquadro non ancora disposto: stima, e non si ricorda
  memoMisure[k] = w;
  return w;
}
function maxLarg(svg, lista, cls) {
  var m = 0;
  for (var i = 0; i < lista.length; i++) m = Math.max(m, misura(svg, lista[i], cls));
  return m;
}
function tronca(svg, testo, cls, maxW) {
  if (misura(svg, testo, cls) <= maxW) return testo;
  var lo = 0, hi = testo.length;
  while (lo < hi) {
    var mid = (lo + hi + 1) >> 1;
    if (misura(svg, testo.slice(0, mid) + '…', cls) <= maxW) lo = mid; else hi = mid - 1;
  }
  return lo > 0 ? testo.slice(0, lo) + '…' : '…';
}
function aCapo(svg, testo, cls, maxW, maxRighe) {
  var parole = testo.split(/\s+/).filter((x) => x), righe = [], cur = '', i;
  for (i = 0; i < parole.length; i++) {
    var prova = cur ? cur + ' ' + parole[i] : parole[i];
    if (cur && misura(svg, prova, cls) > maxW) { righe.push(cur); cur = parole[i]; } else cur = prova;
  }
  if (cur) righe.push(cur);
  if (righe.length > maxRighe) {
    righe = righe.slice(0, maxRighe);
    righe[maxRighe - 1] = tronca(svg, righe[maxRighe - 1] + '…', cls, maxW);
  }
  return righe.map((r) => tronca(svg, r, cls, maxW));
}
function gruppoTela(id, onclick) {
  var g = sv('g', {'class': 'cliccabile'});
  g.setAttribute('data-id', id);
  if (onclick) g.addEventListener('click', onclick);
  return g;
}
// la presa di un connettore: cerchio pieno se lo offre, semicerchio aperto verso sinistra se lo usa (come ◗ nella legenda)
function presa(g, lato, x, y, rosso) {
  if (lato === 'OFFERS') {
    g.appendChild(sv('circle', {cx: x, cy: y, r: SR, 'stroke-width': 2.5, fill: rosso ? 'var(--surface)' : 'var(--offer)', stroke: rosso ? 'var(--bad)' : 'var(--offer)'}));
  } else {
    g.appendChild(sv('path', {d: 'M ' + x + ' ' + (y - SR) + ' A ' + SR + ' ' + SR + ' 0 0 1 ' + x + ' ' + (y + SR), fill: 'none',
      stroke: rosso ? 'var(--bad)' : 'var(--use)', 'stroke-width': 3.5}));
  }
}
function selCsc(nome) { return sel && sel.tipo === 'csc' && sel.nome === nome; }
function selEnt(nome) { return sel && sel.tipo === 'entita' && sel.nome === nome; }
function connettore(g, x, y, lato, csc, rosso, conAnello, puntabile, idParte) {
  var gc = sv('g', {'class': 'cliccabile'});
  gc.setAttribute('data-id', idParte ? 'cp-' + idParte + '-' + csc : 'c-' + csc);
  gc.setAttribute('data-csc', csc);                   // a quale connettore appartiene, per evidenziarlo quando è scelto
  if (conAnello) gc.appendChild(sv('circle', {cx: x, cy: y, r: SR + 6, 'class': 'sel-anello'}));
  gc.appendChild(sv('circle', {cx: x, cy: y, r: SR + 6, fill: 'transparent', 'class': 'zona'}));
  presa(gc, lato, x, y, rosso);
  gc.addEventListener('click', () => { if (puntabile) puntato = {tipo: 'pubblico', csc: csc, lato: lato}; scegliCsc(csc); });
  g.appendChild(gc);
}
function ripartisci(n, centro, passo) {
  var r = [];
  for (var i = 0; i < n; i++) r.push(centro + (i - (n - 1) / 2) * passo);
  return r;
}
// una linea ad angoli retti con gli spigoli arrotondati
function percorso(pts, r) {
  var p = [pts[0]], i;
  for (i = 1; i < pts.length; i++) if (pts[i][0] !== p[p.length - 1][0] || pts[i][1] !== p[p.length - 1][1]) p.push(pts[i]);
  var d = 'M ' + p[0][0] + ' ' + p[0][1];
  for (i = 1; i < p.length - 1; i++) {
    var a = p[i - 1], b = p[i], c = p[i + 1];
    var l1 = Math.abs(b[0] - a[0]) + Math.abs(b[1] - a[1]), l2 = Math.abs(c[0] - b[0]) + Math.abs(c[1] - b[1]);
    var rr = Math.min(r, l1 / 2, l2 / 2);
    var u1 = [Math.sign(b[0] - a[0]), Math.sign(b[1] - a[1])], u2 = [Math.sign(c[0] - b[0]), Math.sign(c[1] - b[1])];
    d += ' L ' + (b[0] - u1[0] * rr) + ' ' + (b[1] - u1[1] * rr) + ' Q ' + b[0] + ' ' + b[1] + ' ' + (b[0] + u2[0] * rr) + ' ' + (b[1] + u2[1] * rr);
  }
  return d + ' L ' + p[p.length - 1][0] + ' ' + p[p.length - 1][1];
}

// Le funzioni di tracciamento ritornano {w, h}: la misura che serve davvero (più grande del riquadro = scorre)
// con un connettore scelto, nel disegno si evidenziano tutti i suoi elementi (fili, etichette, prese, passaggi) con la classe `evid`, che il
// CSS colora come l'anello dell'entità scelta (var(--offer)); gli elementi evidenziati si portano in cima e i fili degli altri connettori si attenuano.
// Se il connettore non compare nel disegno non cambia niente. Solo presentazione: nessun messaggio, nessuna scrittura.
function evidenziaCsc(svg) {
  if (!sel || sel.tipo !== 'csc') return;
  var tutti = svg.querySelectorAll('[data-csc]'), ev = [], i;
  for (i = 0; i < tutti.length; i++) if (tutti[i].getAttribute('data-csc') === sel.nome) ev.push(tutti[i]);
  if (!ev.length) return;
  for (i = 0; i < tutti.length; i++) if (tutti[i].getAttribute('data-filo') && ev.indexOf(tutti[i]) < 0) tutti[i].classList.add('attenua');
  ev.forEach((x) => { x.classList.add('evid'); svg.appendChild(x); });
}

function tracciaCartella(svg, W, H) {
  // senza un'entità scelta: le entità della cartella in vista da fuori, in una griglia che segue la larghezza
  var n = M.entita.length, i;
  if (n === 0) {
    var righe = aCapo(svg, T('cartella_vuota_tela'), 'nota', W - 2 * PAD, 3);
    for (i = 0; i < righe.length; i++) svg.appendChild(svt({x: W / 2, y: H / 2 + i * 18, 'text-anchor': 'middle', 'class': 'nota'}, righe[i]));
    return {w: W, h: H};
  }
  var nomeW = 0;
  for (i = 0; i < n; i++) nomeW = Math.max(nomeW, misura(svg, M.entita[i].nome, 'cartella-n'));
  var w = Math.max(130, Math.min(Math.max(170, nomeW + 32), 210, W - 2 * PAD)), h = 84, gap = 12;
  var cols = Math.max(1, Math.floor((W - 2 * PAD + gap) / (w + gap)));
  cols = Math.min(cols, n);
  var rows = Math.ceil(n / cols);
  var x0 = (W - (cols * w + (cols - 1) * gap)) / 2;
  var y0 = Math.max(PAD, (H - (rows * h + (rows - 1) * gap)) / 2 - 20);
  for (i = 0; i < n; i++) {
    var en = M.entita[i], x = x0 + (i % cols) * (w + gap), y = y0 + Math.floor(i / cols) * (h + gap);
    var g = gruppoTela('x-' + en.nome, ((nm) => () => scegliEntita(nm))(en.nome));
    g.appendChild(sv('rect', {x: x, y: y, width: w, height: h, rx: 12, fill: 'var(--box)', stroke: 'var(--boxb)', 'stroke-width': 2, 'class': 'bordo'}));
    g.appendChild(svt({x: x + w / 2, y: y + 20, 'text-anchor': 'middle', 'class': 'scatola-e'}, (statoEntitaTesto(en.stato)).toUpperCase()));
    g.appendChild(svt({x: x + w / 2, y: y + 40, 'text-anchor': 'middle', 'class': 'cartella-n'}, tronca(svg, en.nome, 'cartella-n', w - 24)));
    var sc = aCapo(svg, en.scopo || '', 'scatola-s', w - 24, 2);
    for (var j = 0; j < sc.length; j++) g.appendChild(svt({x: x + w / 2, y: y + 58 + j * 13, 'text-anchor': 'middle', 'class': 'scatola-s'}, sc[j]));
    svg.appendChild(g);
  }
  return {w: W, h: y0 + rows * h + (rows - 1) * gap + PAD};
}

function etichettaPubblica(svg, g, testo, x, y, ancora, csc, lato, puntabile) {
  var t = svtSegno({x: x, y: y + 4, 'text-anchor': ancora, 'class': 'cliccabile conn'}, testo, cscDi(csc), false);
  t.setAttribute('data-id', 'l-' + csc);
  t.setAttribute('data-csc', csc);
  t.addEventListener('click', () => { if (puntabile) puntato = {tipo: 'pubblico', csc: csc, lato: lato}; scegliCsc(csc); });
  g.appendChild(t);
}

function tracciaFuori(svg, W, H, e) {
  var labMax = Math.max(70, Math.floor(W * 0.22)), i;
  var etU = e.usa.map((c) => conSegno(tronca(svg, c, 'conn', labMax), cscDi(c))), etO = e.offre.map((c) => conSegno(tronca(svg, c, 'conn', labMax), cscDi(c)));
  // accanto a ogni connettore pubblico, l'entità (o le entità) che lo prende dall'altro lato
  var dal = (c, lato) => { var h = chiHa(c), l = (lato === 'USES' ? h.offre : h.usa).filter((n) => n !== e.nome); return l.length ? tronca(svg, T('con_elenco', l.join(', ')), 'nota', labMax) : ''; };
  var noU = e.usa.map((c) => dal(c, 'USES')), noO = e.offre.map((c) => dal(c, 'OFFERS'));
  var Lw = Math.max(maxLarg(svg, etU, 'conn'), maxLarg(svg, noU, 'nota')), Rw = Math.max(maxLarg(svg, etO, 'conn'), maxLarg(svg, noO, 'nota'));
  var latoS = Lw ? Lw + SR + 14 : SR + 6, latoD = Rw ? Rw + SR + 14 : SR + 6;
  var voglio = Math.max(190, misura(svg, e.nome, 'scatola') + 44);
  var w = Math.max(140, Math.min(voglio, W - 2 * PAD - latoS - latoD));
  var tot = latoS + w + latoD;
  var bx = Math.max(PAD, (W - tot) / 2) + latoS;
  var scopo = aCapo(svg, e.scopo || '', 'scatola-s', w - 40, 3);
  var nr = Math.max(e.usa.length, e.offre.length);
  var h = Math.max(104, 22 + 34 + scopo.length * 15 + 22, nr * 36 + 28);
  var by = Math.max(PAD, (H - h) / 2 - 16);
  var box = gruppoTela('x-' + e.nome, () => selezionaScheda('entita', e.nome));
  if (selEnt(e.nome)) box.appendChild(sv('rect', {x: bx - 6, y: by - 6, width: w + 12, height: h + 12, rx: 17, 'class': 'sel-anello'}));
  box.appendChild(sv('rect', {x: bx, y: by, width: w, height: h, rx: 12, fill: 'var(--box)', stroke: 'var(--boxb)', 'stroke-width': 2, 'class': 'bordo'}));
  box.appendChild(svt({x: bx + w / 2, y: by + 24, 'text-anchor': 'middle', 'class': 'scatola-e'}, T('scatola_entita')));
  box.appendChild(svt({x: bx + w / 2, y: by + 52, 'text-anchor': 'middle', 'class': 'scatola'}, tronca(svg, e.nome, 'scatola', w - 32)));
  for (i = 0; i < scopo.length; i++) box.appendChild(svt({x: bx + w / 2, y: by + 72 + i * 15, 'text-anchor': 'middle', 'class': 'scatola-s'}, scopo[i]));
  svg.appendChild(box);
  var ys = ripartisci(e.usa.length, by + h / 2, 36);
  for (i = 0; i < e.usa.length; i++) {
    connettore(svg, bx, ys[i], 'USES', e.usa[i], false, selCsc(e.usa[i]), true);
    etichettaPubblica(svg, svg, etU[i], bx - SR - 10, ys[i], 'end', e.usa[i], 'USES', true);
    if (noU[i]) svg.appendChild(svt({x: bx - SR - 10, y: ys[i] + 20, 'text-anchor': 'end', 'class': 'nota', 'data-id': 'n-' + e.usa[i], 'data-csc': e.usa[i]}, noU[i]));
  }
  ys = ripartisci(e.offre.length, by + h / 2, 36);
  for (i = 0; i < e.offre.length; i++) {
    connettore(svg, bx + w, ys[i], 'OFFERS', e.offre[i], false, selCsc(e.offre[i]), true);
    etichettaPubblica(svg, svg, etO[i], bx + w + SR + 10, ys[i], 'start', e.offre[i], 'OFFERS', true);
    if (noO[i]) svg.appendChild(svt({x: bx + w + SR + 10, y: ys[i] + 20, 'text-anchor': 'start', 'class': 'nota', 'data-id': 'n-' + e.offre[i], 'data-csc': e.offre[i]}, noO[i]));
  }
  var fine = by + h + PAD;
  if (e.usa.length === 0 && e.offre.length === 0) {
    svg.appendChild(svt({x: bx + w / 2, y: by + h + 30, 'text-anchor': 'middle', 'class': 'nota'}, T('nessun_pubblico')));
    fine += 30;
  }
  return {w: W, h: fine};
}

function tracciaDentro(svg, W, H, e) {
  var n = e.parti.length, i, k, c, r;
  var RIGA = 22, TESTA = 44;
  var labMax = Math.max(60, Math.floor(W * 0.16));
  var etU = e.usa.map((x) => conSegno(tronca(svg, x, 'conn', labMax), cscDi(x))), etO = e.offre.map((x) => conSegno(tronca(svg, x, 'conn', labMax), cscDi(x)));
  var Lw = maxLarg(svg, etU, 'conn'), Rw = maxLarg(svg, etO, 'conn');
  var margS = Lw ? Lw + SR + 12 : SR + 6, margD = Rw ? Rw + SR + 12 : SR + 6;
  var fx0 = PAD + margS, fx1 = W - PAD - margD;
  // le parti, misurate sul testo che contengono (i nomi delle prese si accorciano a labW pixel)
  var P = [];
  function costruisciParti(labW) {
    P = e.parti.map((p) => {
      var u = p.usa.map((x) => tronca(svg, x, 'dentro-s', labW)), o = p.offre.map((x) => tronca(svg, x, 'dentro-s', labW));
      var wTesta = Math.max(misura(svg, conSegno(p.entita, p.trovata ? entita(p.entita) : null), 'parte-n'), misura(svg, T('parte_et', p.parte + (p.molteplicita ? ' [' + p.molteplicita + ']' : '')), 'parte-et')) + 28;
      var wPrese = maxLarg(svg, u, 'dentro-s') + maxLarg(svg, o, 'dentro-s') + 2 * (SR + 8) + 16;
      var nr = Math.max(p.usa.length, p.offre.length);
      return {p: p, u: u, o: o, w: Math.max(120, Math.min(260, Math.max(wTesta, wPrese))), h: Math.max(76, TESTA + 14 + nr * RIGA)};
    });
  }
  costruisciParti(110);
  function idxParte(nome) { for (var j = 0; j < n; j++) if (e.parti[j].parte === nome) return j; return -1; }
  // i fili: collegamenti fra due parti e connettori pubblici affidati a una parte
  var fili = [];
  for (i = 0; i < e.accoppiamenti.length; i++) {
    var a = e.accoppiamenti[i], ia = idxParte(a.da), ib = idxParte(a.a);
    if (ia < 0 || ib < 0) continue;
    var sa = e.parti[ia].offre.indexOf(a.csc), sb = e.parti[ib].usa.indexOf(a.csc);
    if (sa < 0 || sb < 0) continue;
    fili.push({t: 'acc', csc: a.csc, da: a.da, a: a.a, ia: ia, ib: ib, sa: sa, sb: sb, lw: misura(svg, conSegno(a.csc, cscDi(a.csc)), 'filo-et')});
  }
  for (i = 0; i < e.passaggi.length; i++) {
    var ps = e.passaggi[i], ip = idxParte(ps.parte);
    if (ip < 0) continue;
    var pl = ps.lato === 'OFFERS' ? e.parti[ip].offre : e.parti[ip].usa, sp = pl.indexOf(ps.csc);
    var pub = (ps.lato === 'OFFERS' ? e.offre : e.usa).indexOf(ps.csc);
    if (sp < 0 || pub < 0) continue;
    fili.push({t: 'pas', csc: ps.csc, lato: ps.lato, parte: ps.parte, ip: ip, sp: sp, pub: pub, lw: 0});
  }
  // la disposizione per C colonne: classifica i fili, conta quanti passano in ogni corridoio, somma le larghezze
  function disponi(C) {
    var R = Math.ceil(n / C), colW = [], minCor = [], uso = [];
    for (c = 0; c < C; c++) colW[c] = 0;
    for (i = 0; i < n; i++) colW[i % C] = Math.max(colW[i % C], P[i].w);
    for (c = 0; c <= C; c++) { minCor[c] = (c === 0 || c === C) ? 44 : 64; uso[c] = 0; }
    fili.forEach((f) => {
      var cA, rA, cB, rB;
      if (f.t === 'acc') {
        cA = f.ia % C; rA = Math.floor(f.ia / C); cB = f.ib % C; rB = Math.floor(f.ib / C);
        f.sCor = cA + 1; f.eCor = cB; f.ch = -1;
        if (rA === rB && cB === cA + 1) f.tipo = 'diretto';
        else if (f.sCor === f.eCor) f.tipo = 'verticale';
        else {
          f.tipo = 'canale';
          f.ch = rB > rA ? rA + 1 : (rB < rA ? rA : (cB > cA + 1 ? rA : rA + 1));
        }
      } else if (f.lato === 'USES') {
        cB = f.ip % C; rB = Math.floor(f.ip / C);
        f.sCor = 0; f.eCor = cB; f.ch = -1;
        if (f.sCor === f.eCor) f.tipo = 'verticale'; else { f.tipo = 'canale'; f.ch = rB; }
      } else {
        cA = f.ip % C; rA = Math.floor(f.ip / C);
        f.sCor = cA + 1; f.eCor = C; f.ch = -1;
        if (f.sCor === f.eCor) f.tipo = 'verticale'; else { f.tipo = 'canale'; f.ch = rA + 1; }
      }
      f.slotS = uso[f.sCor]++;
      f.slotE = f.eCor === f.sCor ? f.slotS : uso[f.eCor]++;
      if (f.t === 'acc' && f.tipo !== 'canale') minCor[f.sCor] = Math.max(minCor[f.sCor], f.lw + 34);
    });
    var tot = 0;
    for (c = 0; c < C; c++) tot += colW[c];
    for (c = 0; c <= C; c++) { minCor[c] = Math.max(minCor[c], 26 + 9 * uso[c]); tot += minCor[c]; }
    return {C: C, R: R, colW: colW, minCor: minCor, tot: tot};
  }
  var L = {C: 1, R: 0, colW: [], minCor: [44, 44], tot: 88};
  function provaColonne() {
    for (var C0 = n; C0 >= 1; C0--) { var Lc = disponi(C0); if (Lc.tot <= fx1 - fx0 || C0 === 1) return Lc; }
  }
  if (n > 0) {
    L = provaColonne();
    if (L.C === 1 && n > 1) {                          // una colonna sola: con i nomi delle prese più corti forse ne entrano due
      costruisciParti(64);
      var L2 = provaColonne();
      if (L2.C > 1) L = L2; else { costruisciParti(110); L = provaColonne(); }
    }
  }
  var C = L.C, R = L.R;
  var extra = Math.max(0, fx1 - fx0 - L.tot);
  if (L.tot > fx1 - fx0) fx1 = fx0 + L.tot;                       // non entra nemmeno in una colonna: il disegno scorre di lato
  var Wsvg = Math.max(W, fx1 + margD + PAD);
  var cw = [], xl = [], colX = [], x = fx0;
  for (c = 0; c <= C; c++) {
    cw[c] = L.minCor[c] + extra / (C + 1);
    xl[c] = x;
    x += cw[c];
    if (c < C) { colX[c] = x; x += L.colW[c]; }
  }
  function xv(cor, slot) { return xl[cor] + 13 + slot * 9; }
  // le corsie nei canali (il canale k sta sopra la riga k): intervalli che non si toccano dividono la stessa corsia
  var corsie = [], nCors = [];
  for (k = 0; k <= R; k++) { corsie.push([]); nCors.push(0); }
  var canali = fili.filter((f) => f.tipo === 'canale');
  canali.forEach((f) => {
    var x1 = xv(f.sCor, f.slotS), x2 = xv(f.eCor, f.slotE);
    f.lo = Math.min(x1, x2); f.hi = Math.max(x1, x2);
    if (f.t === 'acc') {
      var mid = (f.lo + f.hi) / 2;
      f.lo = Math.min(f.lo, mid - f.lw / 2 - 6); f.hi = Math.max(f.hi, mid + f.lw / 2 + 6);
    }
  });
  canali.sort((p, q) => p.lo - q.lo);
  canali.forEach((f) => {
    var fine = corsie[f.ch], j = 0;
    while (j < fine.length && fine[j] + 10 > f.lo) j++;
    fine[j] = f.hi;
    f.corsia = j;
    nCors[f.ch] = Math.max(nCors[f.ch], j + 1);
  });
  // le altezze: canali (con le loro corsie) e righe
  var chH = [], rowH = [];
  for (k = 0; k <= R; k++) chH[k] = (k === 0 ? 40 : 30) + (nCors[k] ? nCors[k] * 18 + 6 : 0);
  for (r = 0; r < R; r++) {
    rowH[r] = 0;
    for (i = r * C; i < Math.min(n, (r + 1) * C); i++) rowH[r] = Math.max(rowH[r], P[i].h);
  }
  var nPub = Math.max(e.usa.length, e.offre.length);
  var alt = 0;
  for (k = 0; k <= R; k++) alt += chH[k] + (k < R ? rowH[k] : 0);
  var minAlt = n === 0 ? Math.max(180, nPub * 40 + 70) : nPub * 40 + 70;
  if (alt < minAlt) { chH[R] += minAlt - alt; alt = minAlt; }
  var fy0 = PAD + Math.max(0, (H - alt - 2 * PAD) / 2 * 0.85), fy1 = fy0 + alt;
  var chTop = [], rowTop = [], cur = fy0;
  for (k = 0; k <= R; k++) { chTop[k] = cur; cur += chH[k]; if (k < R) { rowTop[k] = cur; cur += rowH[k]; } }
  function laneY(f) { return chTop[f.ch] + (f.ch === 0 ? 34 : 12) + f.corsia * 18 + 6; }
  // il telaio dell'entità
  svg.appendChild(sv('rect', {x: fx0, y: fy0, width: fx1 - fx0, height: alt, rx: 12, fill: 'none', stroke: 'var(--frame)', 'stroke-width': 2, 'stroke-dasharray': '7 6'}));
  var tit = svt({x: fx0 + 14, y: fy0 + 24, 'class': 'nota cliccabile'}, T('vista_da_dentro_titolo', e.nome));
  tit.setAttribute('data-id', 'x-' + e.nome);
  tit.addEventListener('click', () => selezionaScheda('entita', e.nome));
  svg.appendChild(tit);
  // le parti
  var pos = [];                                       // per parte: {x, y, w, h}
  for (i = 0; i < n; i++) {
    var pc = i % C, pr = Math.floor(i / C), q = P[i], p = q.p;
    var px = colX[pc] + (L.colW[pc] - q.w) / 2, py = rowTop[pr];
    pos.push({x: px, y: py, w: q.w, h: q.h});
    var g = gruppoTela('p-' + p.parte, ((en, pa) => () => punta({tipo: 'parte', parte: pa}, () => selezionaScheda('entita', en)))(p.entita, p.parte));
    if (selEnt(p.entita)) g.appendChild(sv('rect', {x: px - 5, y: py - 5, width: q.w + 10, height: q.h + 10, rx: 15, 'class': 'sel-anello'}));
    g.appendChild(sv('rect', {x: px, y: py, width: q.w, height: q.h, rx: 10, fill: 'var(--surface)', stroke: p.trovata ? 'var(--text)' : 'var(--bad)', 'stroke-width': 2, 'class': 'bordo'}));
    g.appendChild(svt({x: px + q.w / 2, y: py + 19, 'text-anchor': 'middle', 'class': 'parte-et'}, tronca(svg, T('parte_et', p.parte + (p.molteplicita ? ' [' + p.molteplicita + ']' : '')), 'parte-et', q.w - 16)));
    var eP = p.trovata ? entita(p.entita) : null;
    g.appendChild(svtSegno({x: px + q.w / 2, y: py + 38, 'text-anchor': 'middle', 'class': 'parte-n'}, conSegno(tronca(svg, p.entita, 'parte-n', q.w - 16 - (matLivello(eP) ? misura(svg, ' ' + GLIFI_MAT[matLivello(eP)], 'parte-n') : 0)), eP), eP, true));
    for (k = 0; k < p.usa.length; k++) g.appendChild(svt({x: px + SR + 8, y: py + TESTA + 14 + k * RIGA + 4, 'class': 'dentro-s', 'data-csc': p.usa[k]}, q.u[k]));
    for (k = 0; k < p.offre.length; k++) g.appendChild(svt({x: px + q.w - SR - 8, y: py + TESTA + 14 + k * RIGA + 4, 'text-anchor': 'end', 'class': 'dentro-s', 'data-csc': p.offre[k]}, q.o[k]));
    svg.appendChild(g);
  }
  function presaParte(i2, lato, idx) { var b = pos[i2]; return [lato === 'OFFERS' ? b.x + b.w : b.x, b.y + TESTA + 14 + idx * RIGA]; }
  // le prese pubbliche sul bordo del telaio: USES a sinistra, OFFERS a destra, al centro dell'altezza
  var mezzo = fy0 + alt / 2, yU = ripartisci(e.usa.length, mezzo, 40), yO = ripartisci(e.offre.length, mezzo, 40);
  // i fili, sotto le prese
  fili.forEach((f) => {
    var S, E, pts, g2, lp;
    if (f.t === 'acc') {
      S = presaParte(f.ia, 'OFFERS', f.sa); E = presaParte(f.ib, 'USES', f.sb);
    } else if (f.lato === 'USES') {
      S = [fx0, yU[f.pub]]; E = presaParte(f.ip, 'USES', f.sp);
    } else {
      S = presaParte(f.ip, 'OFFERS', f.sp); E = [fx1, yO[f.pub]];
    }
    var xs = xv(f.sCor, f.slotS), xe = xv(f.eCor, f.slotE);
    if (f.tipo === 'canale') { var ly = laneY(f); pts = [S, [xs, S[1]], [xs, ly], [xe, ly], [xe, E[1]], E]; }
    else pts = [S, [xs, S[1]], [xs, E[1]], E];
    var d = percorso(pts, 7);
    if (f.t === 'acc') {
      lp = ((x2) => () => punta({tipo: 'acc', csc: x2.csc, da: x2.da, a: x2.a}, () => scegliCsc(x2.csc)))(f);
      g2 = gruppoTela('acc-' + f.csc, lp);
      g2.setAttribute('data-csc', f.csc); g2.setAttribute('data-filo', '1');
      g2.appendChild(sv('path', {d: d, fill: 'none', stroke: 'var(--text)', 'stroke-width': 2.5, 'class': 'filo'}));
      g2.appendChild(sv('path', {d: d, fill: 'none', stroke: 'transparent', 'stroke-width': 14}));
      svg.appendChild(g2);
      var lx, ly2, anc = 'middle';
      if (f.tipo === 'canale') { lx = (Math.min(xs, xe) + Math.max(xs, xe)) / 2; ly2 = laneY(f) - 6; }
      else if (f.tipo === 'diretto') { lx = (xs + E[0]) / 2 + 4; ly2 = Math.min(S[1], E[1]) - 7; }
      else { lx = xs + 7; ly2 = (S[1] + E[1]) / 2 + 4; anc = 'start'; }
      var t = svtSegno({x: lx, y: ly2, 'text-anchor': anc, 'class': 'cliccabile filo-et'}, conSegno(f.csc, cscDi(f.csc)), cscDi(f.csc), false);
      t.setAttribute('data-id', 'l-' + f.csc);
      t.setAttribute('data-csc', f.csc); t.setAttribute('data-filo', '1');
      t.addEventListener('click', lp);
      svg.appendChild(t);
    } else {
      g2 = gruppoTela('pas-' + f.csc + '-' + f.parte, ((x2) => () => punta({tipo: 'passaggio', csc: x2.csc, lato: x2.lato, parte: x2.parte}, () => scegliCsc(x2.csc)))(f));
      g2.setAttribute('data-csc', f.csc); g2.setAttribute('data-filo', '1');
      g2.appendChild(sv('path', {d: d, fill: 'none', stroke: 'var(--offer)', 'stroke-width': 2, 'stroke-dasharray': '6 5', 'class': 'filo'}));
      g2.appendChild(sv('path', {d: d, fill: 'none', stroke: 'transparent', 'stroke-width': 14}));
      svg.appendChild(g2);
    }
  });
  // le prese delle parti, in rosso se libere e non pubbliche
  var rossi = {};
  for (i = 0; i < e.liberi.length; i++) if (!e.liberi[i].pubblico) rossi[e.liberi[i].parte + '|' + e.liberi[i].lato + '|' + e.liberi[i].csc] = true;
  for (i = 0; i < n; i++) {
    var pp = e.parti[i];
    for (k = 0; k < pp.offre.length; k++) { var so = presaParte(i, 'OFFERS', k); connettore(svg, so[0], so[1], 'OFFERS', pp.offre[k], !!rossi[pp.parte + '|OFFERS|' + pp.offre[k]], false, false, pp.parte); }
    for (k = 0; k < pp.usa.length; k++) { var su = presaParte(i, 'USES', k); connettore(svg, su[0], su[1], 'USES', pp.usa[k], !!rossi[pp.parte + '|USES|' + pp.usa[k]], false, false, pp.parte); }
  }
  // le prese pubbliche, con il nome fuori dal telaio
  function tenuta(csc, lato) { for (var j = 0; j < e.passaggi.length; j++) if (e.passaggi[j].csc === csc && e.passaggi[j].lato === lato) return true; return false; }
  for (i = 0; i < e.usa.length; i++) {
    connettore(svg, fx0, yU[i], 'USES', e.usa[i], !tenuta(e.usa[i], 'USES'), selCsc(e.usa[i]), true);
    etichettaPubblica(svg, svg, etU[i], fx0 - SR - 10, yU[i], 'end', e.usa[i], 'USES', true);
  }
  for (i = 0; i < e.offre.length; i++) {
    connettore(svg, fx1, yO[i], 'OFFERS', e.offre[i], !tenuta(e.offre[i], 'OFFERS'), selCsc(e.offre[i]), true);
    etichettaPubblica(svg, svg, etO[i], fx1 + SR + 10, yO[i], 'start', e.offre[i], 'OFFERS', true);
  }
  if (n === 0) {
    var righe = aCapo(svg, T('nessuna_parte'), 'nota', Math.max(120, fx1 - fx0 - 40), 2);
    for (i = 0; i < righe.length; i++) svg.appendChild(svt({x: (fx0 + fx1) / 2, y: fy0 + alt / 2 + i * 18, 'text-anchor': 'middle', 'class': 'nota'}, righe[i]));
  }
  return {w: Wsvg, h: fy1 + PAD};
}

// la legenda sta sotto il disegno, in HTML (va a capo da sola) con le stesse forme del disegno
function voceLegenda(forma, testo) {
  var s = el('span', 'leg-voce');
  var g = sv('svg', {width: 28, height: 16, viewBox: '0 0 28 16'});
  if (forma === 'offre') g.appendChild(sv('circle', {cx: 14, cy: 8, r: 5.5, fill: 'var(--offer)', stroke: 'var(--offer)', 'stroke-width': 2}));
  else if (forma === 'usa') g.appendChild(sv('path', {d: 'M 14 2.5 A 5.5 5.5 0 0 1 14 13.5', fill: 'none', stroke: 'var(--use)', 'stroke-width': 3.5}));
  else if (forma === 'filo') g.appendChild(sv('path', {d: 'M 2 8 L 26 8', stroke: 'var(--text)', 'stroke-width': 2.5}));
  else if (forma === 'pas') g.appendChild(sv('path', {d: 'M 2 8 L 26 8', stroke: 'var(--offer)', 'stroke-width': 2, 'stroke-dasharray': '5 4'}));
  else g.appendChild(sv('circle', {cx: 14, cy: 8, r: 5.5, fill: 'var(--surface)', stroke: 'var(--bad)', 'stroke-width': 2.5}));
  s.appendChild(g);
  s.appendChild(el('span', null, testo));
  return s;
}
function ridisegnaLegenda(e) {
  var l = $('legenda-tela');
  svuota(l);
  l.hidden = !e;
  if (!e) return;
  l.appendChild(voceLegenda('offre', T('leg_offre')));
  l.appendChild(voceLegenda('usa', T('leg_usa')));
  if (vista === 'dentro') {
    l.appendChild(voceLegenda('filo', T('leg_filo')));
    l.appendChild(voceLegenda('pas', T('leg_pas')));
    l.appendChild(voceLegenda('rosso', T('leg_rosso')));
  }
}

var telaChiave = '';       // che cosa mostrava la tela l'ultima volta (entità e vista): se è lo stesso, lo scorrimento si tiene
function ridisegnaTela() {
  var t = $('tela'), s = $('tela-scroll');
  // svuotare la tela accorcia il contenitore, e il motore riporta lo scorrimento in cima: si ricorda prima di svuotare e si rimette
  // finito il disegno, ma solo se la tela mostra ancora la stessa entità nella stessa vista (altrimenti è un disegno nuovo e parte dall'alto)
  var chiaveT = (corrente || '') + '|' + vista;
  var stessa = chiaveT === telaChiave, sy = s.scrollTop, sx = s.scrollLeft;
  telaChiave = chiaveT;
  svuota(t);
  if (!M) return;
  var e = entita(corrente);
  ridisegnaLegenda(e);
  var W = s.offsetWidth - 2, H = s.offsetHeight - 2;
  if (W < 200 || H < 100) return;                     // il riquadro non è ancora disposto
  if (Object.keys(memoMisure).length > 3000) memoMisure = {};
  function una(w) {
    svuota(t);
    var svg = sv('svg', {width: w, height: H});
    t.appendChild(svg);
    var m = !e ? tracciaCartella(svg, w, H) : (vista === 'dentro' ? tracciaDentro(svg, w, H, e) : tracciaFuori(svg, w, H, e));
    svg.setAttribute('width', Math.max(w, m.w));
    svg.setAttribute('height', Math.max(H, m.h));
    disegnaSegniSvg(svg);
    evidenziaCsc(svg);
    return m;
  }
  var m = una(W);
  if (m.h > H) una(W - 12);                           // comparirà la barra verticale: il disegno si ricalcola senza di essa
  if (stessa) { if (sy > 0) s.scrollTop = sy; if (sx > 0) s.scrollLeft = sx; }
}
(function () {
  var s = $('tela-scroll');
  if (window.ResizeObserver) new ResizeObserver(() => { if (M) ridisegnaTela(); }).observe(s);
})();

// ---- la scheda e lo stato
function ridisegnaScheda() {
  var nome = '', tipo = '', lati = '';
  var chiave = chiaveSel();
  if (chiave !== chiaveScheda) { chiaveScheda = chiave; chiudiScheda(); appr = null; }
  var base = sel ? oggettoDi(sel.tipo, sel.nome) : null;
  ridisegnaLinguette(base && sel.tipo === 'csc' ? base : null);
  var oggetto = oggettoSel();
  if (oggetto && esBlocco(oggetto)) {
    nome = titoloBlocco(oggetto);
    tipo = tipoBlocco(oggetto);
    lati = latiBlocco(oggetto);
  } else if (oggetto && sel.tipo === 'entita') {
    nome = oggetto.nome;
    tipo = T(oggetto.nome === corrente ? 'tipo_entita_nera' : 'tipo_entita_parte');
    var s = [];
    oggetto.offre.forEach((x) => s.push(T('x_offre_lato', x)));
    oggetto.usa.forEach((x) => s.push(T('x_usa_lato', x)));
    lati = s.length ? T('espone', s.length > 1 ? s.slice(0, -1).join(', ') + T('e_congiunzione') + s[s.length - 1] : s[0]) : T('non_espone');
  } else if (oggetto) {
    nome = oggetto.nome;
    tipo = T('tipo_csc');
    lati = T('lati_csc', oggetto.offerta_da.length ? oggetto.offerta_da.join(', ') : T('nessuno'), oggetto.usata_da.length ? oggetto.usata_da.join(', ') : T('nessuno'));
  }
  $('scheda-tipo').textContent = tipo;
  $('scheda-tipo').title = tipo;
  $('scheda-nome').textContent = nome;
  $('scheda-lati').textContent = lati;
  var mr = $('scheda-mat');
  svuota(mr);
  var mrig = oggetto && !esBlocco(oggetto) ? matRiepilogo(oggetto, sel.tipo === 'entita') : [];
  mr.hidden = mrig.length === 0;
  mrig.forEach((t, i) => {
    var d = el('div', i === 0 ? 'mat-r1' : 'mat-r');
    var k = i === 0 ? t.indexOf(GLIFI_MAT[matLivello(oggetto)]) : -1;
    if (k < 0) d.textContent = t;
    else {                                            // la prima riga: il glifo diventa il segno disegnato
      d.appendChild(document.createTextNode(t.slice(0, k)));
      d.appendChild(matSegno(oggetto, sel.tipo === 'entita'));
      d.appendChild(document.createTextNode(t.slice(k + 1)));
    }
    mr.appendChild(d);
  });
  if (!mr.hidden) mr.title = matTitolo(oggetto, sel.tipo === 'entita');
  var vn = $('scheda-vers');
  vn.hidden = !(oggetto && oggetto.scheda.versione_nuova);
  vn.textContent = vn.hidden ? '' : T('versione_nuova');
  ridisegnaAzioniScheda(oggetto);
  ridisegnaDomande(oggetto);
  ridisegnaRotti(oggetto);
  schedaNote = noteScheda(oggetto);
  ridisegnaNoteContatore();
  var c = $('scheda-righe');
  svuota(c);
  if (oggetto) {
    for (var i = 0; i < oggetto.scheda.righe.length; i++) c.appendChild(creaRiga(oggetto, oggetto.scheda.righe[i]));
  } else {
    c.appendChild(el('div', 'vuoto', T('fai_clic_scheda')));
  }
  ridisegnaRapporto(oggetto);
  ridisegnaCompleta();
  ridisegnaCoerenza(oggetto);
  ridisegnaSemplifica(oggetto);
  ridisegnaApprova();
}

// ---- la scheda che scrive: moduli, mai la grammatica
var chiaveScheda = '';
var moduloScheda = null;     // {tipo, nome}: la scheda a cui appartiene il modulo aperto
function tipiD() { return [['Boolean', T('tipo_bool')], ['Integer', T('tipo_int')], ['Real', T('tipo_real')], ['String', T('tipo_str')], ['Duration', T('tipo_dur')]]; }

function notaScheda(testo) {
  var n = $('scheda-nota');
  n.hidden = !testo;
  n.textContent = testo || '';
}
function chiudiScheda() {
  moduloScheda = null;
  sporco = false;
  aggiornaLingua();
  var m = $('scheda-modulo');
  m.hidden = true;
  svuota(m);
  notaScheda('');
}
function oggettoDi(tipo, nome) {
  if (tipo === 'entita') return entita(nome);
  if (tipo === 'csc') return cscDi(nome);
  if (tipo === 'profilo') return profiloDi(nome);
  if (tipo === 'blocco') return bloccoSenzaCsc(nome);
  return null;
}
function oggettoSel() {
  if (!sel) return null;
  return bloccoAttivo() || oggettoDi(sel.tipo, sel.nome);
}
function dichiarazioni() {
  var o = oggettoSel();
  return o ? o.scheda.dich : [];
}
function lunghezza(s) { return Array.from(s).length; }   // i caratteri, non i byte: lo stesso conto di edazioni.nim (runeLen)
function vFrase(max, vuotoOk) {
  return (s) => {
    var t = s.trim();
    if (!t) return vuotoOk ? '' : T('v_scrivi_frase');
    if (lunghezza(t) > max) return T('v_troppo_lunga', max);
    if (t.indexOf('"') >= 0) return T('v_virgolette');
    if (/[\u0000-\u001f\u007f]/.test(t)) return T('v_una_riga');
    return '';
  };
}
function vNomeD(altri) {
  return (s) => {
    if (!s) return T('scrivi_nome');
    if (!NOME.test(s)) return T('nome_non_valido', s);
    if (M.riservate.indexOf(s) >= 0) return T('parola_riservata', s);
    if (s === 's' || s === 'ms') return T('unita_tempo', s);
    if (altri.indexOf(s) >= 0) return T('nome_gia_esiste');
    return '';
  };
}
function vValore(tipo, v, unita) {
  var num = /^[0-9]+(\.[0-9]+)?$/;
  var numS = /^-?[0-9]+(\.[0-9]+)?$/;   // con segno (GRAMMATICA_F1 1.20): solo Integer e Real; il tempo resta senza segno
  if (tipo === 'Boolean') return v === 'true' || v === 'false' ? '' : T('v_scegli_si_no');
  if (tipo === 'Integer') return /^-?[0-9]{1,18}$/.test(v) ? '' : T('v_intero');
  if (tipo === 'Real') return numS.test(v) && v.length <= 24 ? '' : T('v_reale');
  if (tipo === 'String') return v.indexOf('"') >= 0 ? T('v_virgolette') :
    (/[\u0000-\u001f\u007f]/.test(v) ? T('v_una_riga') : (lunghezza(v) > 400 ? T('v_troppo_lungo_400') : ''));
  if (tipo === 'Duration') return !num.test(v) || v.length > 24 ? T('v_numero_60') : (unita !== 's' && unita !== 'ms' ? T('v_scegli_unita') : '');
  return T('v_scegli_tipo');
}
// un campo di testo con il suo controllo sotto: il messaggio compare mentre si scrive e di nuovo prima di salvare
function campoV(m, id, etichetta, valore, controlla) {
  var l = el('label', null, etichetta);
  var i = el('input');
  i.id = id;
  i.type = 'text';
  if (valore) i.value = valore;
  l.appendChild(i);
  var e = el('div', 'campo-err');
  e.id = 'e-' + id;
  l.appendChild(e);
  var verifica = () => { var t = controlla(i.value); e.textContent = t; return t === ''; };
  i.addEventListener('input', verifica);
  m.appendChild(l);
  return {campo: i, riga: l, verifica: verifica};
}

// la frase e la verifica di una promessa o di un'ipotesi sono testi lunghi (fino a 1560 caratteri nel caso reale): una casella a più righe, alta quanto
// il testo entro un massimo, poi con la barra di scorrimento; Invio non va a capo (nel .csc la frase sta in una riga sola)
function campoVLungo(m, id, etichetta, valore, controlla) {
  var l = el('label', null, etichetta);
  var i = el('textarea', 'casella-riga');
  i.id = id;
  i.rows = 1;
  if (valore) i.value = valore;
  l.appendChild(i);
  var e = el('div', 'campo-err');
  e.id = 'e-' + id;
  l.appendChild(e);
  var adatta = () => { i.style.height = 'auto'; i.style.height = Math.min(i.scrollHeight + 2, 240) + 'px'; };
  var verifica = () => { var t = controlla(i.value); e.textContent = t; return t === ''; };
  i.addEventListener('keydown', (ev) => { if (ev.key === 'Enter') ev.preventDefault(); });
  i.addEventListener('input', () => { adatta(); verifica(); });
  m.appendChild(l);
  adatta();
  return {campo: i, riga: l, verifica: verifica, adatta: adatta};
}
function ridisegnaAzioniScheda(oggetto) {
  var a = $('scheda-azioni');
  svuota(a);
  if (!oggetto) return;
  if (esBlocco(oggetto)) { azioniBlocco(a, oggetto); return; }
  var ec0 = entita(corrente);
  if (ec0 && puntato && puntato.tipo === 'parte' && puntatoValido(ec0) && sel && sel.tipo === 'entita') {
    var ent0 = tipoDi(ec0, puntato.parte), pp0 = puntato.parte;
    if (sel.nome === ent0 || !entita(ent0)) {
      var mancaE = !entita(ent0);
      var bo = pulsante('b-apri', T('b_apri', ent0), '', () => apriNodo(nodoDelPosto(pp0)), mancaE);
      bo.title = mancaE ? T('b_apri_manca', ent0) : T('b_apri_aiuto', ent0, pp0);
      a.appendChild(bo);
    }
  }
  a.appendChild(pulsante('b-completa', T('b_completa'), 'accento', avviaCompleta, occ()));
  var gm = el('span', 'gruppo-modello');
  gm.setAttribute('role', 'group');
  gm.setAttribute('aria-label', T('modello_gruppo'));
  gm.title = T('modello_aiuto');
  ['veloce', 'accurato'].forEach((k) => {
    var bm = el('button', 'scelta' + (modelloScelto === k ? ' on' : ''), T('modello_nome_' + k));
    bm.id = 'm-' + k;
    bm.type = 'button';
    bm.title = T('modello_aiuto');
    bm.setAttribute('aria-pressed', modelloScelto === k ? 'true' : 'false');
    bm.disabled = occ();
    bm.addEventListener('click', () => { modelloScelto = k; ridisegna(); });
    gm.appendChild(bm);
  });
  a.appendChild(gm);
  var bco = pulsante('b-coerenza', T('b_coerenza'), '', avviaCoerenza, coSpento(oggetto) !== '');      // dopo Completa e Veloce/Accurato (la scelta vale per tutti)
  bco.title = coSpento(oggetto) !== '' ? coSpento(oggetto) : T('b_coerenza_aiuto');
  a.appendChild(bco);
  var gsm = el('span', 'sm-motivo');                  // «Semplifica», con il motivo per cui è spento scritto sotto
  var msp = smSpento(oggetto);
  var bsm = pulsante('b-semplifica', T('b_semplifica'), '', avviaSemplifica, occ() || msp.spento);
  bsm.title = msp.motivo !== '' ? msp.motivo : T('b_semplifica_aiuto');
  gsm.appendChild(bsm);
  if (msp.motivo !== '') { var mm = el('span', 'cc-nota', msp.motivo); mm.id = 'b-semplifica-motivo'; gsm.appendChild(mm); }
  a.appendChild(gsm);
  a.appendChild(pulsante('b-scopo', T('b_scopo'), '', () => {
    var d = null, ds = dichiarazioni();
    for (var i = 0; i < ds.length; i++) if (ds[i].genere === 'scopo') d = ds[i];
    apriModuloScheda('scopo', d);
  }));
  a.appendChild(pulsante('b-promessa', T('b_promessa'), '', () => apriModuloScheda('promessa', null)));
  if (sel.tipo === 'csc') {
    a.appendChild(pulsante('b-ipotesi', T('b_ipotesi'), '', () => apriModuloScheda('ipotesi', null)));
    a.appendChild(pulsante('b-evento', T('b_evento'), '', () => apriModuloScheda('evento', null)));
    a.appendChild(pulsante('b-stato', T('b_stato'), '', () => apriModuloScheda('stato', null)));
    var nomeCsc0 = sel.nome;
    a.appendChild(pulsante('b-forme-nuove', T('b_forme'), '', () => apriNuoveForme(nomeCsc0)));
    a.appendChild(pulsante('b-piano-nuovo', T('b_piano'), '', () => apriNuovoPiano(nomeCsc0)));
  }
  if (sel.tipo === 'csc') {
    var bi = pulsante('b-approva-intero', T('b_approva_intero'), '', () => {
      chiudiScheda();
      appr = {chiave: sel.tipo + ':' + sel.nome, modo: 'intero', scelte: {}, ids: [], numero: ''};
      ridisegna();
    }, oggetto.scheda.intero === null);
    if (oggetto.scheda.intero === null) bi.title = T('intestazione_gia');
    a.appendChild(bi);
  }
  if (oggetto.scheda.nv || (sel.tipo === 'entita' && oggetto.collegati && oggetto.collegati.length > 0)) {
    var bv = pulsante('b-versione', T('b_nuova_versione'), '', () => apriVersione(oggettoSel()));
    bv.title = T('b_nuova_versione_aiuto');
    a.appendChild(bv);
  }
  // : «Rinomina…» accanto a «Nuova versione»: il nome del connettore o dell'entità
  var spRin = {kind: sel.tipo === 'csc' ? 'csc' : 'entity', vecchio: sel.nome, blocco: '', dove: ''};
  var br = pulsante('b-rinomina', T('b_rinomina'), '', () => avviaRinomina(spRin));
  br.title = T('b_rinomina_aiuto');
  a.appendChild(br);
  if (sel.tipo === 'entita') {
    // : mettere dentro, spostare il posto scelto sul Banco, togliere l'entità
    var nomeS = sel.nome;
    var possibili = M.entita.filter((x) => erroreDentro(nomeS, x.nome) === '').length;
    var bm = pulsante('b-metti', T('b_metti_dentro'), '', () => apriMettiDentro(nomeS, ''), possibili === 0);
    bm.title = T('b_metti_aiuto', nomeS);
    a.appendChild(bm);
    var ec = entita(corrente);
    if (ec && puntato && puntato.tipo === 'parte' && puntatoValido(ec) && (nomeS === tipoDi(ec, puntato.parte) || !entita(tipoDi(ec, puntato.parte)))) {
      var pp = puntato.parte, cc = ec.nome;
      var bs = pulsante('b-sposta', T('b_sposta'), '', () => apriSposta(cc, pp, ''));
      bs.title = T('b_sposta_aiuto', pp, cc);
      a.appendChild(bs);
      var bf = pulsante('b-porta-fuori', T('b_porta_fuori'), '', () => apriPortaFuori(cc, pp));
      bf.title = T('b_porta_fuori_aiuto', pp, cc);
      a.appendChild(bf);
    }
    a.appendChild(pulsante('b-togli-entita', T('b_togli_entita'), 'togli', () => apriTogliEntita(nomeS)));
  } else if (sel.tipo === 'csc' && oggetto.offerta_da && oggetto.offerta_da.length === 0 && oggetto.usata_da.length === 0) {
    var nomeCsc = sel.nome;
    var bt = pulsante('b-togli-csc', T('b_togli_csc'), 'togli', () => apriTogliCsc(nomeCsc));
    bt.title = T('b_togli_csc_aiuto', nomeCsc);
    a.appendChild(bt);
  }
  if (occ()) for (var k = 0; k < a.childNodes.length; k++) a.childNodes[k].disabled = true;
}

function GIA_APPROVATA() { return T('gia_approvata'); }
function clicRiga(oggetto, r) {
  if (r.g >= 0) {
    var d = oggetto.scheda.dich[r.g];
    if (d.contratto) { chiudiScheda(); notaScheda(GIA_APPROVATA()); return; }
    apriModuloScheda(d.genere, d);
    return;
  }
  if (r.nota === 'testo') { apriCasella(oggetto, r.ca, r.cb); return; }
  chiudiScheda();
  notaScheda(r.nota === 'contratto' ? GIA_APPROVATA() : T('riga_dal_banco'));
}

// ---- la casella di testo: dove i moduli non arrivano, si cambia il testo delle righe di una dichiarazione
var MAX_CASELLA = 8000;
function apriCasella(o, da, a, iniz, titolo) {
  var testi = [];
  for (var n = da; n <= a; n++) {
    var t = null;
    for (var i = 0; i < o.scheda.righe.length; i++) if (o.scheda.righe[i].n === n) t = o.scheda.righe[i].testo;
    if (t === null) return;
    testi.push(t);
  }
  chiudiModulo();
  var m = $('scheda-modulo');
  svuota(m);
  notaScheda('');
  m.hidden = false;
  m.className = 'modulo';
  moduloScheda = {tipo: sel.tipo, nome: sel.nome};
  var base = {tipo: sel.tipo, nome: sel.nome};
  var prima = testi.join('\n');
  var chi = titolo || ((da === a ? T('casella_riga', da, esBlocco(o) ? titoloBlocco(o) : o.nome) : T('casella_righe', da, a, esBlocco(o) ? titoloBlocco(o) : o.nome)));
  m.appendChild(el('div', 'titolo', chi));
  var l = el('label', null, T('casella_testo'));
  var ta = el('textarea', 'casella');
  ta.id = 'f-testo';
  ta.rows = Math.min(14, Math.max(2, testi.length + 1));
  ta.spellcheck = false;
  ta.value = iniz !== undefined ? iniz : prima;
  l.appendChild(ta);
  var err = el('div', 'campo-err');
  err.id = 'e-f-testo';
  l.appendChild(err);
  m.appendChild(l);
  // A-3: il testo colorato si vede sotto, in anteprima, mentre si scrive; A-6: l'avviso della riga che chiede un seguito
  var seguito = el('div', 'cc-nota');
  seguito.id = 'f-seguito';
  m.appendChild(seguito);
  var anteprima = el('div', 'codice anteprima');
  anteprima.id = 'f-anteprima';
  m.appendChild(anteprima);
  var primaRiga = o.scheda.righe.length ? o.scheda.righe[0].n : 0;
  var controlla = () => {
    var t = '';
    if (ta.value.length > MAX_CASELLA) t = T('casella_troppo_lungo', MAX_CASELLA);
    else if (da === primaRiga && !esBlocco(o)) {
      var mm = /^\s*(?:CSC|ENTITY)\s+(\S+)/.exec(ta.value.split('\n')[0]);
      if (mm && mm[1] !== o.nome) t = T('casella_nome_cambiato', o.file);
    }
    err.textContent = t;
    var sg = chiedeSeguito(ta.value);
    seguito.textContent = sg ? T('casella_seguito', sg) : '';
    svuota(anteprima);
    coloraTesto(ta.value).forEach((segs) => { var d = el('div'); if (segs.length === 1 && segs[0][0] === '') d.textContent = ' '; else spanSegmenti(d, segs); anteprima.appendChild(d); });
    return ta.value.length <= MAX_CASELLA;
  };
  ta.addEventListener('input', controlla);
  var riga = el('div', 'riga-btn');
  riga.appendChild(pulsante('f-ok', T('b_scrivi'), 'primario', () => {
    if (!controlla()) return;
    var testo = ta.value;
    if (testo === prima) { chiudiScheda(); notaScheda(T('testo_non_cambiato')); return; }
    var msg = esBlocco(o) ? {azione: 'blocco_scrivi', 'file': o.file, da: String(da), a: String(a), prima: prima, testo: testo} :
      {azione: 'casella_scrivi', tipo: base.tipo, nome: base.nome, da: String(da), a: String(a), prima: prima, testo: testo};
    if (testo.trim() === '') {
      confermaScheda(da === a ? T('casella_togli_una', da, esBlocco(o) ? titoloBlocco(o) : o.nome) : T('casella_togli_piu', da, a, esBlocco(o) ? titoloBlocco(o) : o.nome), msg);
    } else {
      chiudiScheda();
      invia(msg);
    }
  }));
  var mi = /^\s*(GUARANTEE|ASSUME|SCENARIO)\s+([A-Za-z][A-Za-z0-9_-]*)/.exec(testi[0]);
  if (mi && !esBlocco(o) && (base.tipo === 'csc' || base.tipo === 'entita')) {
    // : una riga che il modulo non conosce (una storia) si rinomina da qui
    var spId2 = {kind: 'id', vecchio: mi[2], blocco: o.nome, dove: base.tipo === 'csc' ? 'csc' : 'entita'};
    riga.appendChild(pulsante('f-rinomina-id', T('b_rinomina_id'), '', () => avviaRinomina(spId2), occ()));
  }
  riga.appendChild(pulsante('f-annulla', T('annulla'), '', () => chiudiScheda()));
  m.appendChild(riga);
  controlla();
}

// ---- Nuova versione: una cosa approvata non si cambia, se ne prepara una versione nuova nello stesso file
var NUMERO_VERSIONE = /^[0-9]{1,6}(\.[0-9]{1,6})*$/;
function apriVersione(o) {
  // il blocco della scheda (se ha righe approvate) e, per un'entità, i suoi file collegati con righe approvate
  var voci = [];
  if (o.scheda.nv) voci.push({tipo: sel.tipo, nome: sel.nome, fl: o.file, nv: o.scheda.nv, incluso: true, pre: [], richieste: []});
  if (sel.tipo === 'entita' && o.collegati) o.collegati.forEach((c) => {
    var oc = oggettoDi(c.tipo, c.nome);
    if (oc && oc.scheda && oc.scheda.nv) voci.push({tipo: c.tipo, nome: c.nome, fl: oc.file, nv: oc.scheda.nv, incluso: false, pre: [], richieste: [], collegato: true});
  });
  if (voci.length === 0) return;
  apriVersioneVoci({voci: voci, blocca: null, ripeti: null});
}
// Il modulo «Nuova versione» su uno o più blocchi. `spec.voci`: {tipo, nome, file, nv, incluso, pre (righe già scelte), richieste
// (righe che devono tornare da approvare perché l'azione bloccata si sblocchi)}; `spec.blocca`: il nome dell'azione bloccata, se il modulo viene da un'offerta;
// `spec.ripeti`: la chiave e gli argomenti dell'azione da ripetere, per il messaggio d'esito. Con un blocco solo il modulo è quello di sempre.
function apriVersioneVoci(spec) {
  var voci = spec.voci;
  var multi = voci.length > 1;
  chiudiModulo();
  var m = $('scheda-modulo');
  svuota(m);
  notaScheda('');
  m.hidden = false;
  m.className = 'modulo';
  moduloScheda = {tipo: sel.tipo, nome: sel.nome};
  var distinti = [];
  voci.forEach((v) => { if (distinti.indexOf(v.fl) < 0) distinti.push(v.fl); });
  m.appendChild(el('div', 'titolo', multi ? T('nv_titolo_n', distinti.length) : T('versione_titolo', voci[0].nome)));
  if (!multi) m.appendChild(el('div', 'muto piccolo', T(voci[0].nv.intestazione ? 'versione_nota_int' : 'versione_nota')));
  else m.appendChild(el('div', 'muto piccolo', T('versione_nota_n')));
  var cf = campoV(m, 'f-frase', T('che_cosa_cambia'), spec.frase || '', (s) => {
    var t = s.trim();
    if (!t) return T('v_scrivi_cambia');
    if (lunghezza(t) > 200) return T('v_troppo_lunga_200');
    if (/[\u0000-\u001f\u007f]/.test(t)) return T('v_una_riga');
    return '';
  });
  var stati = [];            // per voce: incluso, campo del numero, scelte
  var collegatiIntestati = false;
  var avvisa = () => {};
  voci.forEach((v, k) => {
    var nv = v.nv;
    var st = {v: v, incluso: v.incluso, scelte: {}, campi: [], caselle: {}};
    (v.pre || []).forEach((id) => { st.scelte[id] = true; });
    stati.push(st);
    var box = multi ? el('div', 'nv-voce') : m;
    if (multi && v.collegato && !collegatiIntestati) {
      collegatiIntestati = true;
      var hc = el('div', 'titolo', T('nv_collegati'));
      hc.id = 'nv-collegati';
      hc.title = T('nv_collegati_aiuto');
      m.appendChild(hc);
      m.appendChild(el('div', 'muto piccolo', T('nv_collegati_aiuto')));
    }
    if (multi) {
      box.id = 'nv-voce-' + v.nome;
      var li = el('label', 'ap-voce');
      var ci = el('input');
      ci.type = 'checkbox';
      ci.id = 'v-inc-' + v.nome;
      ci.checked = v.incluso;
      li.appendChild(ci);
      li.appendChild(el('span', 'nv-nome', T('nv_includi') + ' ' + v.nome + ' (' + v.fl + ')'));
      box.appendChild(li);
      st.inc = ci;
      m.appendChild(box);
    }
    var idV = multi ? 'f-versione-' + v.nome : 'f-versione';
    st.cv = campoV(box, idV, T('numero_versione'), nv.proposta, (s) => {
      var t = s.trim();
      if (!NUMERO_VERSIONE.test(t) || t.length > 24) return T('v_numero_versione');
      if (t === nv.attuale) return T('v_numero_attuale', nv.attuale);
      return '';
    });
    if (nv.righe.length > 0) {
      box.appendChild(el('div', null, T('rimetti_da_approvare')));
      var lista = el('div', 'ap-elenco');
      if (multi) {
        var lt = el('label', 'ap-voce');
        var ct = el('input');
        ct.type = 'checkbox';
        ct.id = 'v-tutte-' + v.nome;
        ct.addEventListener('change', () => {
          nv.righe.forEach((x) => { st.scelte[x.id] = ct.checked; st.caselle[x.id].checked = ct.checked; });
          avvisa();
        });
        lt.appendChild(ct);
        lt.appendChild(el('span', null, T('nv_tutte')));
        lista.appendChild(lt);
        st.tutte = ct;
      }
      nv.righe.forEach((x) => {
        var lb = el('label', 'ap-voce');
        var c = el('input');
        c.type = 'checkbox';
        c.id = multi ? 'v-sel-' + v.nome + '-' + x.id : 'v-sel-' + x.id;
        c.checked = !!st.scelte[x.id];
        c.addEventListener('change', () => {
          st.scelte[x.id] = c.checked;
          if (st.tutte) st.tutte.checked = nv.righe.every((y) => st.scelte[y.id]);
          avvisa();
        });
        st.caselle[x.id] = c;
        lb.appendChild(c);
        lb.appendChild(el('span', null, T(x.genere === 'promessa' ? 'voce_promessa' : 'voce_presupposto', x.id, x.frase ? ': «' + x.frase + '»' : '')));
        lista.appendChild(lb);
      });
      if (st.tutte) st.tutte.checked = nv.righe.every((y) => st.scelte[y.id]);
      box.appendChild(lista);
    }
    if (multi) {
      var abilita = () => {
        st.incluso = st.inc.checked;
        box.classList.toggle('nv-fuori', !st.incluso);
        Array.prototype.forEach.call(box.querySelectorAll('input[type=text], input[type=checkbox]'), (x) => { if (x !== st.inc) x.disabled = !st.incluso; });
        avvisa();
      };
      st.inc.addEventListener('change', abilita);
      abilita();
    }
  });
  // NB3: con le scelte fatte l'azione resterebbe ancora bloccata?
  var av = el('div', 'campo-err');
  av.id = 'nv-blocca';
  if (spec.blocca) {
    avvisa = () => {
      var resta = [];
      stati.forEach((st) => {
        var manca = !st.incluso || (st.v.richieste || []).some((id) => !st.scelte[id]);
        if (manca) resta.push(st.v.nome);
      });
      av.textContent = resta.length ? T('nv_resta_bloccata', spec.blocca, resta.join(', ')) : '';
    };
    m.appendChild(av);
    avvisa();
  }
  var riga = el('div', 'riga-btn');
  riga.appendChild(pulsante('f-ok', T('b_prepara_versione'), 'primario', () => {
    var invio = [];
    var ok = cf.verifica();
    stati.forEach((st) => {
      if (!st.incluso) return;
      if (!st.cv.verifica()) ok = false;
      var ids = [];
      st.v.nv.righe.forEach((x) => { if (st.scelte[x.id]) ids.push(x.id); });
      invio.push({tipo: st.v.tipo, nome: st.v.nome, 'file': st.v.fl, versione: st.cv.campo.value.trim(), righe: ids});
    });
    if (invio.length === 0) {
      var en = $('e-f-frase');
      if (en) en.textContent = T('nv_nessuna_voce');
      return;
    }
    if (!ok) return;
    var msg;
    if (!multi && !spec.ripeti) msg = {azione: 'nuova_versione', tipo: invio[0].tipo, nome: invio[0].nome, versione: invio[0].versione, frase: cf.campo.value.trim(), righe: invio[0].righe};
    else {
      msg = {azione: 'nuova_versione', frase: cf.campo.value.trim(), voci: invio};
      if (spec.ripeti) msg.ripeti = spec.ripeti;
    }
    chiudiScheda();
    correggiDopo = spec.dopo || null;           // scritta la versione si apre il modulo della riga; se la persona annulla non si arriva qui
    invia(msg);
  }));
  riga.appendChild(pulsante('f-annulla', T('annulla'), '', () => chiudiScheda()));
  m.appendChild(riga);
}

// L'offerta della nuova versione quando un'azione è bloccata da righe approvate. `blocchi`: {tipo, nome, ids} con le righe che devono
// tornare da approvare (null: tutte). Ritorna {voci, aMano}: le voci del modulo e le righe che «Nuova versione» non rimette (vanno rimesse a mano nel file).
function nbVoci(blocchi) {
  var voci = [], aMano = [];
  blocchi.forEach((b) => {
    var o = oggettoDi(b.tipo, b.nome);
    if (!o) return;
    if (o.manuali && o.manuali.length) aMano.push(b.nome + ' (' + o.manuali.join(', ') + ')');
    var nv = o.scheda && o.scheda.nv;
    if (!nv) { if (!(o.manuali && o.manuali.length)) aMano.push(b.nome); return; }
    var ids = b.ids === null ? nv.righe.map((x) => x.id) : b.ids;
    (b.mano || []).forEach((x) => aMano.push(x));
    voci.push({tipo: b.tipo, nome: b.nome, fl: o.file, nv: nv, incluso: true, pre: ids, richieste: ids});
  });
  return {voci: voci, aMano: aMano};
}
function nbBottone(id, blocchi, azione, ripeti, extraMano, prima) {
  var r = nbVoci(blocchi);
  (extraMano || []).forEach((x) => r.aMano.push(x));
  if (r.aMano.length > 0) {
    var e = el('div', 'muto piccolo', T('nb_a_mano', r.aMano.join('; ')));
    e.id = id + '-mano';
    return e;
  }
  if (r.voci.length === 0) return null;
  var distinti = [];
  r.voci.forEach((v) => { if (distinti.indexOf(v.fl) < 0) distinti.push(v.fl); });
  var testo = distinti.length === 1 ? T('nb_offerta_1', distinti[0]) : T('nb_offerta_n', distinti.length);
  return pulsante(id, testo, 'primario', () => { if (prima) prima(); apriVersioneVoci({voci: r.voci, blocca: azione, ripeti: ripeti}); });
}
// per la rinomina: i bloccanti di `bcdd rename` (file, riga, motivo) riportati ai blocchi e alle righe del modello
function nbBloccantiRinomina(bloccanti, kind) {
  var blocchi = [], mano = [];
  bloccanti.forEach((b) => {
    var trovato = null, tipo = '';
    M.entita.forEach((x) => { if (x.file === b.file && x.riga <= b.riga && b.riga <= x.fine) { trovato = x; tipo = 'entita'; } });
    M.csc.forEach((x) => { if (x.file === b.file && x.riga <= b.riga && b.riga <= x.fine) { trovato = x; tipo = 'csc'; } });
    if (!trovato) { mano.push(b.file + ':' + b.riga); return; }
    var bl = null;
    blocchi.forEach((x) => { if (x.tipo === tipo && x.nome === trovato.nome) bl = x; });
    if (!bl) { bl = {tipo: tipo, nome: trovato.nome, ids: []}; blocchi.push(bl); }
    var nv = trovato.scheda && trovato.scheda.nv;
    var conIntest = !!(nv && nv.intestazione);
    // `bcdd rename` di un connettore o di un'entità dopo l'intestazione approvata applica la regola «il blocco ha righe approvate» (B1 c): riportata a da approvare
    // l'intestazione, restano bloccanti le righe approvate con una loro decisione. Per il nome di un blocco servono quindi tutte (la rinomina di un id, no)
    if ((kind === 'csc' || kind === 'entity') && !/^profilo/.test(b.motivo)) bl.ids = null;          // con l'intestazione approvata «Nuova versione» la rimette da approvare e con lei le righe del blocco senza una decisione propria
    if (/^intestazione/.test(b.motivo)) { if (!conIntest) mano.push(b.file + ':' + b.riga); return; }
    if (/^blocco/.test(b.motivo)) { bl.ids = null; return; }
    if (/^riga/.test(b.motivo)) {
      var id = null;
      if (nv) nv.righe.forEach((x) => { if (x.riga === b.riga) id = x.id; });
      if (id !== null) { if (bl.ids !== null && bl.ids.indexOf(id) < 0) bl.ids.push(id); }
      else if (!conIntest) mano.push(b.file + ':' + b.riga);
      return;
    }
    mano.push(b.file + ':' + b.riga);
  });
  return {blocchi: blocchi, mano: mano};
}

function confermaScheda(frase, msg) {
  var m = $('scheda-modulo');
  svuota(m);
  m.className = 'modulo';
  m.appendChild(el('div', 'titolo', frase));
  var riga = el('div', 'riga-btn');
  riga.appendChild(pulsante('f-ok', T('si'), 'primario', () => { chiudiScheda(); invia(msg); }));
  riga.appendChild(pulsante('f-annulla', T('no'), '', () => chiudiScheda()));
  m.appendChild(riga);
}

function apriModuloScheda(genere, d) {
  var o = oggettoSel();
  if (!o) return;
  chiudiModulo();
  var m = $('scheda-modulo');
  svuota(m);
  notaScheda('');
  m.hidden = false;
  m.className = 'modulo' + (genere === 'promessa' || genere === 'ipotesi' ? ' dich' : '');
  moduloScheda = {tipo: sel.tipo, nome: sel.nome};
  var base = {tipo: sel.tipo, nome: sel.nome};
  var nuovo = !d;
  var tit = genere === 'scopo' ? T('mod_scopo', o.nome) : (nuovo ? T('mod_nuovo_' + genere, o.nome) : T('mod_vecchio_' + genere, o.nome, d.id));
  m.appendChild(el('div', 'titolo', tit));
  var verifiche = [];
  var invio = null;
  var altri = [];
  dichiarazioni().forEach((x) => { if ((x.genere === 'evento' || x.genere === 'stato') && !(d && x.da === d.da)) altri.push(x.id); });
  if (genere === 'scopo') {
    var cs = campoV(m, 'f-frase', T('scopo_una_frase'), d ? d.frase : (o.scopo || ''), vFrase(200, false));
    verifiche.push(cs.verifica);
    invio = () => ({azione: 'scheda_scopo', tipo: base.tipo, nome: base.nome, frase: cs.campo.value.trim()});
  } else if (genere === 'promessa' || genere === 'ipotesi') {
    // i limiti sono quelli di bcdd (1000 e 500); se il testo di partenza è già più lungo il limite è la sua lunghezza: una riga lunga si corregge senza allungarla
    var limF = Math.max(MAX_CAMPO.testo, d ? lunghezza(d.frase) : 0), limC = Math.max(MAX_CAMPO.verifica_testo, d ? lunghezza(d.chi) : 0);
    var cf = campoVLungo(m, 'f-frase', T(genere === 'promessa' ? 'f_cosa_promette' : 'f_cosa_si_suppone'), d ? d.frase : '', vFrase(limF, false));
    var opzioni = [['JUDGEMENT', T('come_giudizio')], ['INSPECTION', T('come_ispezione')]];
    if (nuovo) opzioni.push(['FORMULA', T('come_formula')]);      // A-15
    var sc = scelta(m, 'f-come', T('f_come_si_controlla'), opzioni);
    if (d) sc.value = d.come;
    var cc = campoVLungo(m, 'f-chi', T('f_chi_giudica'), d ? d.chi : '', vFrase(limC, false));
    // la formula: campo a spaziatura fissa su più righe; il campo «Chi lo giudica» sparisce (una formula non ha VERIFY)
    var lf = el('label', null, T('f_formula'));
    var tf = el('textarea', 'casella');
    tf.id = 'f-formula';
    tf.rows = 3;
    tf.spellcheck = false;
    lf.appendChild(tf);
    var ef = el('div', 'campo-err');
    ef.id = 'e-f-formula';
    lf.appendChild(ef);
    var verFormula = () => {
      var t = tf.value, r = '';
      if (t.trim() === '') r = T('v_scrivi_formula');
      else if (lunghezza(t) > 400) r = T('v_troppo_lunga_400');
      else if (/[\u0000-\u0009\u000b-\u001f\u007f]/.test(t)) r = T('v_formula_carattere');
      else if (t.replace(/^\n+|\n+$/g, '').split('\n').some((x) => x.trim() === '')) r = T('v_formula_vuote');
      ef.textContent = r;
      return r === '';
    };
    tf.addEventListener('input', verFormula);
    var comeFormula = () => sc.value === 'FORMULA';
    var mostraFormula = () => {
      cf.riga.hidden = comeFormula();
      cc.riga.hidden = comeFormula();
      lf.hidden = !comeFormula();
      if (!comeFormula()) { cf.adatta(); cc.adatta(); }
    };
    sc.addEventListener('change', mostraFormula);
    m.appendChild(lf);
    mostraFormula();
    verifiche.push(() => comeFormula() ? verFormula() : cf.verifica(), () => comeFormula() || cc.verifica());
    invio = () => ({azione: nuovo ? 'scheda_aggiungi' : 'scheda_cambia', tipo: base.tipo, nome: base.nome, genere: genere,
      riga: d ? String(d.da) : '', vecchio: d ? d.id : '', frase: comeFormula() ? tf.value.replace(/^\n+|\n+$/g, '') : cf.campo.value.trim(), come: sc.value,
      chi: comeFormula() ? '' : cc.campo.value.trim(), nomeD: '', verso: '', tipoD: '', valore: '', unita: ''});
  } else if (genere === 'evento') {
    var cn = campoV(m, 'f-nome-d', T('f_nome_evento'), d ? d.id : '', vNomeD(altri));
    var sv2 = scelta(m, 'f-verso', T('f_direzione'), [['IN', T('dir_in')], ['OUT', T('dir_out')]]);
    if (d) sv2.value = d.verso;
    verifiche.push(cn.verifica);
    invio = () => ({azione: nuovo ? 'scheda_aggiungi' : 'scheda_cambia', tipo: base.tipo, nome: base.nome, genere: genere,
      riga: d ? String(d.da) : '', vecchio: d ? d.id : '', frase: '', come: '', chi: '', nomeD: cn.campo.value, verso: sv2.value,
      tipoD: '', valore: '', unita: ''});
  } else {
    var cn2 = campoV(m, 'f-nome-d', T('f_nome_stato'), d ? d.id : '', vNomeD(altri));
    var st = scelta(m, 'f-tipo-d', T('f_tipo'), tipiD());
    var vb = scelta(m, 'f-valore-b', T('f_valore_iniziale'), [['true', T('si_min')], ['false', T('no_min')]]);
    var vt = campoV(m, 'f-valore', T('f_valore_iniziale'), d ? d.valore : '', (v) => vValore(st.value, st.value === 'Boolean' ? vb.value : v, un.value));
    var un = scelta(m, 'f-unita', T('f_unita'), [['s', T('secondi')], ['ms', T('millisecondi')]]);
    if (d) { st.value = d.tipoDato; if (d.tipoDato === 'Boolean') vb.value = d.valore; if (d.unita) un.value = d.unita; }
    var mostra = () => {
      vb.parentNode.hidden = st.value !== 'Boolean';
      vt.riga.hidden = st.value === 'Boolean';
      un.parentNode.hidden = st.value !== 'Duration';
      vt.verifica();
    };
    st.addEventListener('change', () => { vt.campo.value = ''; mostra(); document.getElementById('e-f-valore').textContent = ''; });
    un.addEventListener('change', () => vt.verifica());
    mostra();
    document.getElementById('e-f-valore').textContent = '';
    verifiche.push(cn2.verifica, () => st.value === 'Boolean' || vt.verifica());
    invio = () => ({azione: nuovo ? 'scheda_aggiungi' : 'scheda_cambia', tipo: base.tipo, nome: base.nome, genere: genere,
      riga: d ? String(d.da) : '', vecchio: d ? d.id : '', frase: '', come: '', chi: '', nomeD: cn2.campo.value, verso: '',
      tipoD: st.value, valore: st.value === 'Boolean' ? vb.value : vt.campo.value, unita: st.value === 'Duration' ? un.value : ''});
  }
  var riga = el('div', 'riga-btn');
  riga.appendChild(pulsante('f-ok', T('salva'), 'primario', () => {
    var ok = true;
    verifiche.forEach((v) => { if (!v()) ok = false; });
    if (!ok) return;
    var msg = invio();
    chiudiScheda();
    invia(msg);
  }));
  if (d && (genere === 'promessa' || genere === 'ipotesi')) {
    riga.appendChild(pulsante('f-approva', T('b_approva'), 'accento', () => {
      chiudiScheda();
      appr = {chiave: base.tipo + ':' + base.nome, modo: 'riga', scelte: {}, ids: [d.id], numero: ''};
      ridisegna();
      var ab = $('scheda-approva');          // il riquadro dell'approvazione, con l'avviso se c'è, si porta in vista
      if (ab && !ab.hidden && ab.scrollIntoView) ab.scrollIntoView({block: 'nearest'});
    }));
  }
  if (d && (genere === 'promessa' || genere === 'ipotesi')) {
    // : l'identificativo di una riga si cambia con la rinomina, non con il modulo
    var spId = {kind: 'id', vecchio: d.id, blocco: o.nome, dove: base.tipo === 'csc' ? 'csc' : 'entita'};
    riga.appendChild(pulsante('f-rinomina-id', T('b_rinomina_id'), '', () => avviaRinomina(spId), occ()));
  }
  if (d && genere !== 'scopo') {
    riga.appendChild(pulsante('f-togli', T('b_togli'), 'togli', () => {
      confermaScheda(T('togli_dich_' + genere, d.id, o.nome),
        {azione: 'scheda_togli', tipo: base.tipo, nome: base.nome, genere: genere, riga: String(d.da), vecchio: d.id});
    }));
  }
  riga.appendChild(pulsante('f-annulla', T('annulla'), '', () => chiudiScheda()));
  m.appendChild(riga);
}

function ridisegnaStato(esito) {
  var e = entita(corrente);
  var chip = $('stato-chip');
  var msg = '';
  var problemi = [];
  chip.className = 'chip';
  if (!e) {
    chip.textContent = T('nessuna_entita_scelta');
    msg = T(M.entita.length === 0 ? 'cartella_senza_entita' : 'n_entita_scegline', M.entita.length);
  } else {
    var np = e.offre.length + e.usa.length;
    var st = e.stato;
    var gia = [];
    // Scomposta a mano ma ancora senza parti: nel file non c'è un gruppo, quindi bcdd non segnala niente;
    // ogni connettore pubblico è però senza nessuno che lo mantenga (il disegno lo mostra in rosso)
    if (st === 'non_scomposta' && scomposte[e.nome] && np > 0) {
      st = 'zoppa';
      e.offre.forEach((x) => gia.push(T('pub_non_affidato_offerto', x, e.nome)));
      e.usa.forEach((x) => gia.push(T('pub_non_affidato_usato', x, e.nome)));
    }
    chip.textContent = statoEntitaTesto(st);
    if (st !== 'non_scomposta') chip.className = 'chip ' + st;
    gia.forEach((m) => problemi.push(m));
    if (st === 'non_scomposta') msg = T(np === 1 ? 'stato_da_fuori_uno' : 'stato_da_fuori', e.nome, np);
    else if (e.stato === 'chiusa') msg = T('stato_chiusa_msg', e.nome);
    else if (e.stato === 'sospesa') msg = T('stato_sospesa_msg');
    else msg = T('stato_zoppa_msg', e.nome);
    e.messaggi.forEach((m) => problemi.push(m));
    e.errori.forEach((x) => problemi.push(T('riga_n_msg', x.riga, x.messaggio)));
  }
  if (sel && sel.tipo === 'csc') {
    var cs = cscDi(sel.nome);
    if (cs) cs.errori.forEach((x) => problemi.push(T('csc_riga_n_msg', cs.nome, x.riga, x.messaggio)));
  }
  if (problemi.length === 0 && formuleNonValutate()) msg += (msg ? ' ' : '') + T('nessun_errore_formule', T('sez_non_eseguiti'));
  $('stato-msg').textContent = msg;
  var p = $('stato-problemi');
  svuota(p);
  problemi.forEach((t) => p.appendChild(el('div', null, '● ' + t)));
  var ex = $('esito');
  if (esito && esito.testo) {
    ex.hidden = false;
    ex.className = esito.ok ? 'esito' : 'esito no';
    ex.textContent = esito.ok ? esito.testo : T('non_riuscito', esito.testo);
    // un rifiuto del programma che «Nuova versione» può sbloccare (l'ordine delle parti) porta l'offerta
    if (!esito.ok && esito.offerta && sel) {
      var ob = nbBottone('nb-offerta', esito.offerta.voci.map((x) => ({tipo: x.tipo, nome: x.nome, ids: null})), T('nb_az_ordine', esito.offerta.ripeti[1]), esito.offerta.ripeti);
      if (ob) ex.appendChild(ob);
    }
  } else {
    ex.hidden = true;
    ex.textContent = '';
  }
}

var ultimoEsito = null;
// W-25 (9): lo scorrimento sopravvive al ridisegno. Ogni ridisegno svuota e riempie i riquadri: se il motore (WebView2 su Windows) ricalcola il
// layout a metà, un contenitore scorso oltre l'altezza di quel momento torna in cima e, finito il ridisegno, la lista che si stava
// decidendo (Accetta, Scarta, Salta...) si trova all'inizio. Si ricorda la posizione dei contenitori che scorrono e la si rimette alla fine.
function contenitoriChePassano() {
  var l = [$('scheda'), $('banco'), $('albero')];
  Array.prototype.forEach.call(document.querySelectorAll('.colonne'), (c) => l.push(c));
  return l.filter((x) => x);
}
function ricordaScorrimento() { return contenitoriChePassano().map((c) => [c, c.scrollTop, c.scrollLeft]); }
function rimettiScorrimento(memo) {
  memo.forEach((m) => { if (m[1] > 0 && m[0].scrollTop !== m[1]) m[0].scrollTop = m[1]; if (m[2] > 0 && m[0].scrollLeft !== m[2]) m[0].scrollLeft = m[2]; });
}
function ridisegna() {
  if (!M) return;
  var memo = ricordaScorrimento();
  ridisegnaTutto();
  rimettiScorrimento(memo);
  coPortaSu();
  // il modulo «Modifica e accetta» appena aperto (o riaperto da bcdd) si porta in vista, dopo che lo scorrimento è stato rimesso:
  // il riquadro non è nel documento finché il ridisegno non è finito, quindi non si può farlo mentre lo si costruisce
  if (completa && completa.scorriA) {
    var mo = $('c-modulo-' + completa.scorriA);
    completa.scorriA = null;
    if (mo && mo.scrollIntoView) mo.scrollIntoView({block: 'nearest'});
  }
}
function ridisegnaTutto() {
  rifNascondi();
  if (corrente && !entita(corrente)) corrente = null;
  if (sel && !oggettoDi(sel.tipo, sel.nome)) sel = null;
  // il riquadro di Completa appartiene a ciò che è scelto; scegliendo altro si chiude (il giro resta in FILE.giro: si riprende
  // con Completa, «Riprendi»). Una chiamata all'LLM in corso non si interrompe: il riquadro si nasconde e, a risposta arrivata, si chiude.
  if (completa !== null && completa.fase !== 'attesa' && !completaQui()) completa = null;
  if (coerenza !== null && coerenza.fase !== 'attesa' && !coQui()) coerenza = null;       // lo stesso per il riquadro «Coerenza»
  if (semp !== null && semp.fase !== 'attesa' && !smQui()) semp = null;                  // e per «Semplifica»
  var e = entita(corrente);
  if (vista === 'dentro' && !haVistaDentro(e)) vista = 'fuori';
  var cartellaBreve = M.cartella.replace(/\/+$/, '').split('/').pop() || M.cartella;
  $('banco-hint').textContent = !e ? T('banco_hint_scegli') : (vista === 'fuori' ?
    T('fai_clic_scheda') : T('banco_hint_dentro', e.nome));
  $('banco-hint').title = $('banco-hint').textContent;
  ridisegnaVariante(e);          // BCDD/
  $('t-fuori').className = 'tab' + (vista === 'fuori' ? ' on' : '');
  $('t-dentro').className = 'tab' + (vista === 'dentro' ? ' on' : '');
  $('t-fuori').disabled = !e;
  $('t-dentro').disabled = !haVistaDentro(e);
  ridisegnaAlbero();
  ridisegnaCartelle();
  ridisegnaPercorso(cartellaBreve);
  ridisegnaAzioni();
  if (moduloAperto && !e && moduloAperto !== 'nuova') chiudiModulo();
  ridisegnaTela();
  ridisegnaScheda();
  ridisegnaDecisione();
  ridisegnaStato(ultimoEsito);
  aggiornaLingua();
  spegniScritture();
}

$('t-fuori').addEventListener('click', () => { vista = 'fuori'; puntato = null; chiudiModulo(); ridisegna(); });
$('t-dentro').addEventListener('click', () => { if (haVistaDentro(entita(corrente))) { vista = 'dentro'; puntato = null; chiudiModulo(); ridisegna(); } });

// ---- le chiamate dal programma
// l'avanzamento della schermata di avvio: `n` file letti su `m`. La barra si muove per passi veri, uno per file letto dal programma.
function bcddAvvio(n, m) {
  var av = $('avvio');
  if (!av || av.hidden) return;
  var p = m > 0 ? Math.round(n * 100 / m) : 0;
  $('avvio-riempi').style.width = p + '%';
  av.querySelector('.avvio-barra').setAttribute('aria-valuenow', String(p));
  $('avvio-conto').textContent = T('avvio_file', n, m);
}
function bcddDisegna(testo, ora, esito, seleziona) {
  M = JSON.parse(testo);
  if (varDopo) {          // dopo «Nuova variante…» il selettore mostra la scelta nuova (in gruppo nuovo, la prima)
    var ev = M.entita.filter((x) => x.nome === varDopo.entita)[0];
    if (ev && ev.varianti) ev.varianti.forEach((d, ix) => {
      if (d.dimensione === varDopo.gruppo && d.scelte.indexOf(varDopo.scelta) >= 0) { var s0 = selVar[ev.nome] || []; s0[ix] = varDopo.scelta; selVar[ev.nome] = s0; }
    });
    varDopo = null;
  }
  M.entita.forEach(applicaVariante);          // BCDD/
  if (M.lingua && M.lingua !== LINGUA) {
    // il cambio di lingua: i moduli aperti (senza modifiche, altrimenti il comando era spento) si chiudono, la pagina prende il dizionario nuovo
    LINGUA = M.lingua;
    chiudiModulo();
    chiudiScheda();
    appr = null;
    memoMisure = {};
    applicaLingua();
  }
  puntato = null;
  if (ripunta) {
    var er = entita(ripunta.entita);
    if (er && corrente === er.nome && vista === 'dentro' && er.parti.some((p) => p.parte === ripunta.parte)) puntato = {tipo: 'parte', parte: ripunta.parte};
    ripunta = null;
  }
  ultimoEsito = esito ? JSON.parse(esito) : null;
  coNuovoModello();
  smNuovoModello();
  esitoDecisione(ultimoEsito);
  if (ultimoEsito && ultimoEsito.completa) esitoCompleta(ultimoEsito.completa);
  scegliRigheNuove();
  if (ultimoEsito && ultimoEsito.rinomina) applicaRinomina(ultimoEsito.rinomina);
  if (seleziona && entita(seleziona)) {
    albSel = null;
    corrente = seleziona;
    sel = {tipo: 'entita', nome: seleziona};
    vista = ultimoEsito && ultimoEsito.dentro && haVistaDentro(entita(seleziona)) ? 'dentro' : 'fuori';
  } else if (!corrente && M.entita.length === 1) {
    corrente = M.entita[0].nome;
    sel = {tipo: 'entita', nome: corrente};
  }
  $('letto').textContent = T('letto_alle', ora);
  $('controllato').textContent = '';
  $('avviso').hidden = true;
  mostraDoppi();
  mostraGiornale();
  // un file cambiato fuori non si scrive: il modulo aperto si chiude e i suoi valori si perdono (nessuno stato non salvato oltre il modulo stesso)
  if (ultimoEsito && ultimoEsito.cambiato) { chiudiModulo(); chiudiScheda(); }
  ridisegna();
  if (ultimoEsito) {
    var cdo = correggiDopo;
    correggiDopo = null;
    if (cdo && ultimoEsito.ok) coApriRiga(cdo.tipo, cdo.nome, cdo.id, cdo.vincono);
  }
  // dopo «Scrivi le righe accettate» riuscito (anche il tempo 3 di un giro di risposta a domande tenute) la Scheda scorre all'inizio, dove c'è «Da approvare»:
  // le righe nuove si vedono subito. Con un errore, «Lascia stare» o un giro chiuso senza scrivere (`scritto` assente) la vista non si sposta.
  if (ultimoEsito && ultimoEsito.ok && ultimoEsito.completa && ultimoEsito.completa.scritto) $('scheda').scrollTop = 0;
  mostraSaltati();
  $('avvio').hidden = true;                 // il disegno è pronto, la schermata di avvio sparisce subito (nessun tempo minimo)
  if (rinominaDopo) { var rd = rinominaDopo; rinominaDopo = null; if (rinomEsiste(rd)) apriRinomina(rd); }
  // un errore che parla di righe precise: la casella di testo si apre su quelle righe
  if (ultimoEsito && ultimoEsito.casella) {
    var cz = ultimoEsito.casella;
    var ob = oggettoDi(cz.tipo, cz.nome);
    if (ob) {
      sel = {tipo: cz.tipo, nome: cz.nome};
      ridisegna();
      apriCasella(ob, cz.da, cz.a);
    }
  }
}
function bcddControllato(ora) {
  $('controllato').textContent = T('controllato_alle', ora);
}
function bcddAvviso(msg) {
  var a = $('avviso');
  a.hidden = false;
  a.textContent = msg;
}

// ---- Completa: domande, proposte, scrittura. Le righe le compone bcdd: da qui partono solo
// i numeri delle proposte accettate e le risposte. Parole di 4.3; le parole della grammatica compaiono solo nel testo delle righe proposte.
var modelloScelto = 'veloce';   // vale per la finestra aperta, nessun file di stato
function modelloNome(k) { return T('modello_nome_' + k); }
var completa = null;   // {tipo, nome, fase, ...}; fasi: bloccato, attesa, domande, proposte, precisa, aperto, fallita, copia, errore
function completaQui() { return completa !== null && sel !== null && sel.tipo === completa.tipo && sel.nome === completa.nome; }
function inAttesa() { return completa !== null && completa.fase === 'attesa'; }
function cosa(c) { return T(c.tipo === 'entita' ? 'cosa_entita' : 'cosa_csc', c.nome); }
function elencoErrori(o) {
  var r = [], i;
  for (i = 0; i < o.errori.length; i++) r.push(T('riga_n_msg', o.errori[i].riga, o.errori[i].messaggio));
  if (o.messaggi) for (i = 0; i < o.messaggi.length; i++) r.push(o.messaggi[i]);
  return r;
}
function avviaCompleta() {
  var o = oggettoSel();
  if (!o || occ()) return;
  if (sel.tipo === 'csc' && o.scopo_da_compilare) { apriScopoPrima(); return; }
  chiudiScheda();
  chiudiModulo();
  completa = {tipo: sel.tipo, nome: sel.nome, fase: 'attesa', tempo: 1, nota: '', messaggio: '', elenco: [], domande: [], risp: [],
    proposte: [], sostituzioni: [], cscAParte: [], interfaccia: [], scelta: {}, copia: null, giroAperto: false};
  var errs = (o.errori.length > 0 || o.stato === 'zoppa') ? elencoErrori(o) : [];
  if (errs.length > 0) {
    completa.fase = 'bloccato';
    completa.elenco = errs;
    ridisegna();
    return;
  }
  ridisegna();
  completa.modello = modelloScelto;
  invia({azione: 'completa_avvia', tipo: completa.tipo, nome: completa.nome, modello: modelloScelto});
}
// Completa parte dallo scopo; se è ancora quello di `bcdd new` si apre «Cambia lo scopo» con la frase che dice perché
function apriScopoPrima() {
  var d = null, ds = dichiarazioni();
  for (var i = 0; i < ds.length; i++) if (ds[i].genere === 'scopo') d = ds[i];
  apriModuloScheda('scopo', d);
  var m = $('scheda-modulo');
  var f = el('div', 'cc-msg', T('scopo_prima'));
  f.id = 'f-scopo-prima';
  m.insertBefore(f, m.children.length > 1 ? m.children[1] : null);
}
function chiudiCompleta() { completa = null; ridisegna(); }
function nuoveRisposte(domande) {
  var r = [];
  for (var i = 0; i < domande.length; i++) r.push({scelta: 0, testo: '', salta: false, dopo: false});
  return r;
}
function riempiProposte(u) {
  completa.proposte = u.proposte;
  completa.sostituzioni = u.sostituzioni;
  completa.cscAParte = u.csc_a_parte;
  completa.interfaccia = u.interfaccia || [];
  completa.scelta = {};
  completa.corr = {};        // n -> {testo, verifica, verifica_testo, fatta}: la riga come l'ha modificata la persona
  completa.bozza = {};       // n -> i campi del modulo «Modifica e accetta» mentre è aperto
  completa.apri = null;      // il numero della proposta il cui modulo è aperto
  completa.rifiuto = {};     // n -> {campo, ragione}: ciò che bcdd ha risposto a una corretta rifiutata
  completa.fase = 'proposte';
}
function dopoTempo1(u) {
  if (u.precisa) completa.fase = 'precisa';
  else if (u.domande && u.domande.length > 0) {
    completa.fase = 'domande';
    completa.domande = u.domande;
    completa.risp = nuoveRisposte(u.domande);
  } else riempiProposte(u);
}
// la risposta di bcdd a un tempo che chiama l'LLM (tempo 1 o 2), arrivata dal programma
function bcddCompleta(testo) {
  var p = JSON.parse(testo);
  if (completa === null) return;
  var u = p.uscita;
  if (p.tempo === 1 && p.codice === 1 && u && u.errore === 'scopo_da_scrivere') { completa = null; ridisegna(); apriScopoPrima(); return; }
  if (u && (u.modello === 'veloce' || u.modello === 'accurato')) completa.modello = u.modello, completa.modelloGiro = true;
  var msg = p.errore || T('bcdd_non_ha_risposto');
  var fd = u && u.errore === 'fase_diversa' ? u.fase : '';       // C-11: la fase che non va, dal campo di bcdd (mai dal testo del messaggio)
  completa.nota = '';
  if (p.fermato || p.codice === 130) {
    if (p.tempo === 2) {
      completa.fase = 'domande';
      completa.nota = T('fermato_risposte');
    } else {
      completa.fase = 'errore';
      completa.messaggio = T('fermato');
    }
  } else if (p.tempo === 0) {
    // «Riprendi» (`bcdd refine --json --show`): rimostra il punto a cui il giro era fermo, senza chiamare l'LLM
    if (p.codice === 0 && u && u.tempo === 1) dopoTempo1(u);
    else if (p.codice === 0 && u && u.tempo === 2) {
      riempiProposte(u);
      if (u.domande_ignorate > 0) completa.nota = T('domande_ignorate', u.domande_ignorate);
    } else if (p.codice === 1 && u && u.errore === 'file_cambiato' && u.domande && u.domande.length > 0) {
      // : il giro è fermo alle domande e il file è cambiato: il giro resta aperto, le domande si possono solo tenere per dopo
      completa.fase = 'domande';
      completa.domande = u.domande;
      completa.risp = nuoveRisposte(u.domande);
      completa.cambiato = true;
    } else if (p.codice === 1 && u && u.errore === 'file_cambiato') {
      completa.fase = 'copia';
      completa.copia = u;
      completa.messaggio = T('file_cambiato_giro');
    } else if (p.codice === 2 && fd === 'risposte_fallite') {
      completa.fase = 'fallita';
      completa.giroAperto = true;
      completa.messaggio = T('giro_rimasto');
    } else {
      completa.fase = 'errore';
      completa.messaggio = msg;
    }
  } else if (p.tempo === 1) {
    if (p.codice === 1 && u && u.errore === 'giro_aperto') {
      completa.fase = 'aperto';
    } else if (p.codice === 0 && u && u.tempo === 1) {
      if (u.ripresa) {
        // : il giro di risposta a domande tenute: subito le proposte (passo 3), sul testo attuale
        riempiProposte(u);
        completa.cambiata = !!u.cambiata;
        if (u.domande_ignorate > 0) completa.nota = T('domande_ignorate', u.domande_ignorate);
      } else dopoTempo1(u);
    } else {
      completa.fase = 'errore';
      completa.messaggio = msg;
    }
  } else {
    if (completa.cambiato && p.codice === 1 && u && u.errore === 'file_cambiato') {
      // «Chiudi il giro» con delle domande tenute: bcdd le ha scritte e ha chiuso il giro; non c'è altro da mostrare (l'esito dice quante sono)
      completa = null;
    } else if (p.codice === 0 && u && u.tempo === 2) {
      riempiProposte(u);
      if (u.domande_ignorate > 0) completa.nota = T('domande_ignorate', u.domande_ignorate);
    } else if (p.codice === 4 || fd === 'risposte_fallite') {
      completa.fase = 'fallita';
      completa.messaggio = msg;
    } else if (p.codice === 1 && u && u.errore === 'file_cambiato') {
      completa.fase = 'copia';
      completa.copia = u;
      completa.messaggio = T('file_cambiato_attesa');
    } else if (fd === 'proposte') {
      completa.fase = 'errore';
      completa.giroAperto = true;
      completa.messaggio = T('giro_gia_proposte');
    } else {
      completa.fase = 'errore';
      completa.giroAperto = true;
      completa.messaggio = msg;
    }
  }
  ridisegna();
}
// l'esito di un'azione che riguarda Completa (scrittura, chiusura del giro)
function esitoCompleta(c) {
  if (completa === null) return;
  if (c.stato === 'chiuso') completa = null;
  else if (c.stato === 'corretta_rifiutata' && c.uscita && completa.fase === 'proposte') {
    // niente è stato scritto e il giro è aperto: si riapre il modulo di quella riga con ciò che bcdd ha detto
    var u = c.uscita, n = u.n;
    if (completa.corr[n]) {
      completa.bozza[n] = {testo: completa.corr[n].testo, verifica: completa.corr[n].verifica, verifica_testo: completa.corr[n].verifica_testo};
      completa.corr[n].fatta = false;
    }
    delete completa.scelta[n];
    completa.rifiuto[n] = {campo: u.campo, ragione: ragionePiana(u)};
    completa.apri = n;
    completa.scorriA = n;
  } else if (c.stato === 'copia') {
    completa.fase = 'copia';
    completa.copia = c.uscita;
    completa.messaggio = c.uscita.errore === 'file_cambiato' ?
      T('file_cambiato_righe') :
      T('dialogo_non_scritto');
  }
}
// le righe proposte per intero e il modulo «Modifica e accetta». I campi interi vengono da bcdd (`testo_intero`, `verifica_intera`,
// `verifica_testo_intero`), il campo a cui si riferisce la ragione da `campo`: la pagina non lo ricava dal testo.
var MAX_CAMPO = {testo: 1000, verifica_testo: 500};
function datiOriginali(x) { return {testo: x.testo_intero || '', verifica: x.verifica_intera || 'JUDGEMENT', verifica_testo: x.verifica_testo_intero || ''}; }
function correttaFatta(n) { return !!(completa.corr[n] && completa.corr[n].fatta); }
function datiDi(x) { return correttaFatta(x.n) ? completa.corr[x.n] : datiOriginali(x); }
// le righe come diventeranno: dal modello delle righe valide (proposta o sostituzione) se c'è, se no dalla forma di una proposta di bcdd
function componiRighe(x, d) {
  var modello = x.valida ? (x.righe && x.righe.length > 0 ? x.righe : (x.diventa || [])) : null;
  var out = null;
  if (modello && modello.length > 0) {
    out = modello.slice();
    var i1 = -1, i2 = -1;
    for (var i = 0; i < out.length; i++) {
      if (i1 < 0 && out[i].indexOf('VERBAL "') >= 0) i1 = i;
      else if (i1 >= 0 && i2 < 0 && out[i].indexOf('VERIFY BY') >= 0) i2 = i;
    }
    if (i1 >= 0 && i2 >= 0) {
      out[i1] = out[i1].substring(0, out[i1].indexOf('VERBAL "')) + 'VERBAL "' + d.testo + '"';
      out[i2] = out[i2].substring(0, out[i2].indexOf('VERIFY BY')) + 'VERIFY BY ' + d.verifica + ' "' + d.verifica_testo + '"';
      return out;
    }
  }
  if (x.tipo && x.id) {
    var testa = x.tipo + ' ' + x.id + (x.dettaglia ? ' DETAILS ' + x.dettaglia : '') + ' STATUS HYPOTHESIS: ';
    return [testa + 'VERBAL "' + d.testo + '"', ' '.repeat(testa.length) + 'VERIFY BY ' + d.verifica + ' "' + d.verifica_testo + '"'];
  }
  return null;
}
// la frase e la verifica per intero, a capo dove serve; il campo che la ragione indica col bordo di avviso e il conteggio
function righeInterePiane(carta, x) {
  var d = datiOriginali(x);
  var b = el('div', 'cc-int');
  b.id = 'c-int-' + x.n;
  [['testo', T('f_cosa_promette'), d.testo], ['verifica', T('f_come_si_controlla'), verificaParole(d.verifica)], ['verifica_testo', T('f_chi_giudica'), d.verifica_testo]].forEach((k) => {
    var r = el('div', 'cc-campo' + (x.campo === k[0] ? ' cc-avviso' : ''));
    r.id = 'c-int-' + x.n + '-' + k[0];
    r.textContent = k[2];
    r.title = k[1];
    b.appendChild(r);
    if (x.campo === k[0] && MAX_CAMPO[k[0]] !== undefined && lunghezza(k[2]) > MAX_CAMPO[k[0]]) {
      var nt = el('div', 'cc-nota', T('cc_campo_lungo', lunghezza(k[2]), MAX_CAMPO[k[0]]));
      nt.id = 'c-lung-' + x.n;
      b.appendChild(nt);
    }
  });
  carta.appendChild(b);
}
function campoModulo(m, n, k, etichetta, valore, controlla, max) {
  var l = el('label', null, etichetta);
  var t = el('textarea');
  t.id = 'c-m-' + n + '-' + k;
  t.rows = 3;
  t.spellcheck = false;
  t.value = valore;
  l.appendChild(t);
  var cont = el('div', 'cc-nota');
  cont.id = 'c-n-' + n + '-' + k;
  l.appendChild(cont);
  var e = el('div', 'campo-err');
  e.id = 'c-e-' + n + '-' + k;
  l.appendChild(e);
  var verifica = () => {
    var r = controlla(t.value);
    e.textContent = r;
    cont.textContent = T('cc_campo_lungo', lunghezza(t.value.trim()), max);
    t.classList.toggle('cc-avviso', r !== '');
    return r === '';
  };
  m.appendChild(l);
  return {campo: t, verifica: verifica, err: e};
}
// il modulo di §4.1 dentro il riquadro, compilato con la proposta; controlla mentre si scrive ciò che controllerà bcdd (i controlli 6-11 di)
function moduloModifica(carta, x) {
  var c = completa, n = x.n;
  var m = el('div', 'cc-mod');
  m.id = 'c-modulo-' + n;
  var b = c.bozza[n] || datiDi(x);
  c.bozza[n] = {testo: b.testo, verifica: b.verifica, verifica_testo: b.verifica_testo};
  var ass = /\bASSUME\b/.test(x.tipo || (x.adesso || []).join(' '));
  m.appendChild(el('div', 'cc-nota', T('cc_id_fisso', x.id)));
  if (x.dettaglia) m.appendChild(el('div', 'cc-nota', T(ass ? 'cc_precisa_fisso_ass' : 'cc_precisa_fisso_gar', x.dettaglia)));
  else if (x.tipo) m.appendChild(el('div', 'cc-nota', T(ass ? 'cc_ass_nuovo' : 'cc_gar_nuova')));
  var ct = campoModulo(m, n, 'testo', T(ass ? 'f_cosa_si_suppone' : 'f_cosa_promette'), b.testo, vFrase(MAX_CAMPO.testo, false), MAX_CAMPO.testo);
  var lc = el('label', null, T('f_come_si_controlla'));
  var sc = el('select');
  sc.id = 'c-m-' + n + '-verifica';
  [['JUDGEMENT', T('come_giudizio')], ['INSPECTION', T('come_ispezione')]].forEach((o) => {
    var op = el('option', null, o[1]);
    op.value = o[0];
    sc.appendChild(op);
  });
  sc.value = b.verifica === 'INSPECTION' ? 'INSPECTION' : 'JUDGEMENT';
  lc.appendChild(sc);
  m.appendChild(lc);
  var cv = campoModulo(m, n, 'verifica_testo', T('f_chi_giudica'), b.verifica_testo, vFrase(MAX_CAMPO.verifica_testo, false), MAX_CAMPO.verifica_testo);
  var rif = c.rifiuto[n];
  var ok;
  var aggiorna = () => {
    var a1 = ct.verifica(), a2 = cv.verifica();
    c.bozza[n] = {testo: ct.campo.value.trim(), verifica: sc.value, verifica_testo: cv.campo.value.trim()};
    if (ok) ok.disabled = !(a1 && a2);
  };
  if (rif) {
    var er = rif.campo === 'testo' ? ct : (rif.campo === 'verifica_testo' ? cv : null);
    if (er) { er.campo.classList.add('cc-avviso'); }
  }
  ct.campo.addEventListener('input', () => { delete c.rifiuto[n]; aggiorna(); });
  cv.campo.addEventListener('input', () => { delete c.rifiuto[n]; aggiorna(); });
  sc.addEventListener('change', aggiorna);
  var msg = el('div', 'campo-err');
  msg.id = 'c-rifiuto-' + n;
  if (rif) msg.textContent = T('cc_corretta_rifiutata', rif.ragione);
  m.appendChild(msg);
  var rb = el('div', 'riga-btn');
  ok = pulsante('c-ok-' + n, T('b_accetta_questa'), 'primario', () => {
    aggiorna();
    c.corr[n] = {testo: c.bozza[n].testo, verifica: c.bozza[n].verifica, verifica_testo: c.bozza[n].verifica_testo, fatta: true};
    c.scelta[n] = 'acc';
    delete c.bozza[n];
    delete c.rifiuto[n];
    c.apri = null;
    ridisegna();
  });
  rb.appendChild(ok);
  rb.appendChild(pulsante('c-annulla-' + n, T('annulla'), '', () => { delete c.bozza[n]; delete c.rifiuto[n]; c.apri = null; ridisegna(); }));
  m.appendChild(rb);
  carta.appendChild(m);
  var lt = ct.verifica(), lv = cv.verifica();
  if (ok) ok.disabled = !(lt && lv);
  if (rif) { msg.textContent = T('cc_corretta_rifiutata', rif.ragione); }
}
function cartaCompleta(cls, titolo) {
  var d = el('div', 'cc-carta ' + cls);
  d.appendChild(el('div', 'cc-titolo', titolo));
  return d;
}
function righeBlocco(righe) {
  var b = el('div', 'cc-righe');
  var cs = coloraTesto(righe.join('\n'));
  for (var i = 0; i < righe.length; i++) {
    var d = el('div');
    if (righe[i] === '') d.textContent = ' ';
    else spanSegmenti(d, cs[i]);
    b.appendChild(d);
  }
  return b;
}
// le ragioni con cui bcdd scarta una proposta, con le parole dell'interfaccia al posto di quelle della grammatica
function ragionePiana(x) {
  // C-12: la frase per la persona dalla chiave della ragione (ragione_chiave) e dai suoi argomenti; chiave senza frase propria: il testo di bcdd com'è
  var k = 'rg_' + (x.ragione_chiave || '');
  var tab = TESTI[LINGUA] || TESTI.en;
  if (!x.ragione_chiave || tab[k] === undefined) return x.ragione;
  return T.apply(null, [k].concat(x.ragione_argomenti || []));
}
function verificaParole(v) { return v === 'JUDGEMENT' ? T('come_giudizio') : (v === 'INSPECTION' ? T('come_ispezione') : v); }

function ridisegnaCompleta() {
  var box = $('scheda-completa');
  svuota(box);
  if (completa === null || !completaQui() || bloccoAttivo() !== null) { box.hidden = true; return; }
  box.hidden = false;
  var c = completa, i, k, b;
  box.appendChild(el('div', 'cc-testa', T('cc_testa', cosa(c))));
  if (c.ripresa) {
    // il giro nato da domande tenute per dopo
    var th = el('div', 'cc-eti', T('dom_testa_giro'));
    th.id = 'c-testa-giro';
    box.appendChild(th);
    if (c.cambiata) { var tc = el('div', 'cc-nota', T('dom_testo_cambiato')); tc.id = 'c-testo-cambiato'; box.appendChild(tc); }
  }
  if (c.modelloGiro && c.fase !== 'attesa') box.appendChild(el('div', 'cc-eti', T('cc_modello_giro', modelloNome(c.modello))));
  if (c.nota) box.appendChild(el('div', 'cc-nota', c.nota));
  var riga = el('div', 'riga-btn');
  if (c.fase === 'bloccato') {
    box.appendChild(el('div', 'cc-msg', T('cc_bloccato', cosa(c))));
    var l = el('div', 'cc-elenco');
    c.elenco.forEach((x) => l.appendChild(el('div', null, '● ' + x)));
    box.appendChild(l);
    riga.appendChild(pulsante('c-chiudi', T('chiudi'), '', chiudiCompleta));
  } else if (c.fase === 'attesa') {
    var mod = c.modello ? ' (' + modelloNome(c.modello) + ')' : '';
    if (c.tempo === 0) box.appendChild(el('div', 'cc-msg', T('cc_riprendo')));
    else {
      box.appendChild(el('div', 'cc-msg', T(c.tempo === 1 ? 'cc_chiedo' : 'cc_chiedo_risposte', mod)));
      box.appendChild(el('div', 'cc-nota', T('cc_un_po')));
      riga.appendChild(pulsante('c-ferma', T('b_ferma'), 'togli', () => invia({azione: 'completa_ferma'})));
    }
  } else if (c.fase === 'precisa') {
    box.appendChild(el('div', 'cc-fatto', T(c.tipo === 'entita' ? 'cc_precisa_entita' : 'cc_precisa_csc', c.nome)));
    riga.appendChild(pulsante('c-chiudi', T('chiudi'), '', chiudiCompleta));
  } else if (c.fase === 'aperto') {
    box.appendChild(el('div', 'cc-msg', T('cc_aperto', cosa(c))));
    riga.appendChild(pulsante('c-riprendi', T('b_riprendi'), 'primario', () => {
      c.fase = 'attesa';
      c.tempo = 0;
      ridisegna();
      invia({azione: 'completa_riprendi', tipo: c.tipo, nome: c.nome});
    }));
    riga.appendChild(pulsante('c-chiudi-giro', T('b_chiudi_giro'), '', () => invia({azione: 'completa_chiudi', tipo: c.tipo, nome: c.nome})));
  } else if (c.fase === 'errore') {
    box.appendChild(el('div', 'cc-msg cc-err', c.messaggio));
    if (c.giroAperto) riga.appendChild(pulsante('c-chiudi-giro', T('b_chiudi_giro'), '', () => invia({azione: 'completa_chiudi', tipo: c.tipo, nome: c.nome})));
    riga.appendChild(pulsante('c-chiudi', T('chiudi'), '', chiudiCompleta));
  } else if (c.fase === 'fallita') {
    box.appendChild(el('div', 'cc-msg cc-err', T('cc_fallita', c.messaggio)));
    box.appendChild(el('div', 'cc-nota', T('cc_fallita_nota')));
    riga.appendChild(pulsante('c-scrivi', T('b_scrivi_risposte'), 'primario', () => invia({azione: 'completa_scrivi', tipo: c.tipo, nome: c.nome, accettate: []})));
    riga.appendChild(pulsante('c-lascia', T('b_lascia'), '', () => invia({azione: 'completa_chiudi', tipo: c.tipo, nome: c.nome})));
  } else if (c.fase === 'copia') {
    box.appendChild(el('div', 'cc-msg cc-err', c.messaggio));
    var u = c.copia;
    if (u.risposte && u.risposte.length > 0) {
      var cr = cartaCompleta('cc-q', T('cc_le_tue_risposte'));
      u.risposte.forEach((x) => { cr.appendChild(el('div', 'cc-testo', x.domanda)); cr.appendChild(righeBlocco(['→ ' + x.risposta])); });
      box.appendChild(cr);
    }
    (u.proposte_accettate || []).forEach((x) => {
      var cp = cartaCompleta('cc-p', T('cc_riga_accettata', x.n));
      cp.appendChild(righeBlocco(x.righe));
      box.appendChild(cp);
    });
    (u.interfaccia_accettate || []).forEach((x) => {
      var cf = cartaCompleta('cc-p', T('cc_riga_if_accettata', x.n));
      cf.appendChild(righeBlocco([x.riga]));
      box.appendChild(cf);
    });
    (u.sostituzioni_accettate || []).forEach((x) => {
      var cs = cartaCompleta('cc-p', T('cc_riga_cambiare_accettata', x.n));
      cs.appendChild(el('div', 'cc-testo', T('cc_diventa', x.id, x.testo, verificaParole(x.verifica), x.verifica_testo)));
      box.appendChild(cs);
    });
    riga.appendChild(pulsante('c-chiudi', T('chiudi'), '', chiudiCompleta));
  } else if (c.fase === 'domande') {
    if (c.cambiato) { var rc = el('div', 'cc-msg', T('dom_riprendi_cambiato')); rc.id = 'c-riprendi-cambiato'; box.appendChild(rc); }
    for (i = 0; i < c.domande.length; i++) {
      var q = c.domande[i], r = c.risp[i];
      var titoloQ = c.domande.length > 1 ? T('cc_domanda_n', i + 1, c.domande.length) : T('cc_domanda_llm');
      if (r.dopo) {
        // : la carta ridotta a una riga: il testo tagliato, «Tenuta per dopo» e «Annulla», che la riporta com'era
        var cd = cartaCompleta('cc-q cc-salta cc-dopo', titoloQ);
        cd.id = 'c-carta-' + (i + 1);
        var tq = Array.from(q.testo);
        cd.appendChild(el('div', 'cc-nota', (tq.length > 80 ? tq.slice(0, 80).join('') + '…' : q.testo) + ' · ' + T('dom_tenuta')));
        var rd = el('div', 'riga-btn');
        rd.appendChild(pulsante('c-dopo-annulla-' + (i + 1), T('dom_annulla_tenuta'), '', ((ii) => () => { c.risp[ii] = {scelta: 0, testo: '', salta: false, dopo: false}; ridisegna(); })(i)));
        cd.appendChild(rd);
        box.appendChild(cd);
        continue;
      }
      var carta = cartaCompleta('cc-q' + (r.salta ? ' cc-salta' : ''), titoloQ);
      carta.appendChild(el('div', 'cc-domanda', q.testo));
      var sc = el('div', 'cc-scelte');
      for (k = 0; k < q.scelte.length; k++) {
        b = el('button', 'cc-scelta' + (r.scelta === k + 1 ? ' on' : ''), q.scelte[k]);
        b.id = 'c-scelta-' + (i + 1) + '-' + (k + 1);
        if (c.cambiato) b.disabled = true;
        b.addEventListener('click', ((ii, kk) => () => { c.risp[ii] = {scelta: kk, testo: '', salta: false, dopo: false}; ridisegna(); })(i, k + 1));
        sc.appendChild(b);
      }
      carta.appendChild(sc);
      var lab = el('label', null, T('cc_oppure'));
      var inp = el('input');
      inp.type = 'text';
      inp.id = 'c-testo-' + (i + 1);
      inp.value = r.testo;
      inp.maxLength = 400;
      if (c.cambiato) inp.disabled = true;
      // niente ridisegno mentre si scrive (si perderebbero il fuoco e il clic): si aggiorna a mano ciò che si vede
      inp.addEventListener('input', ((ii, campo, scelte, cartaQ) => () => {
        c.risp[ii].testo = campo.value;
        if (campo.value !== '') {
          c.risp[ii].scelta = 0;
          c.risp[ii].salta = false;
          for (var m = 0; m < scelte.childNodes.length; m++) scelte.childNodes[m].className = 'cc-scelta';
          cartaQ.className = cartaQ.className.replace(' cc-salta', '');
          var bs = $('c-salta-' + (ii + 1));
          if (bs) bs.textContent = T('b_salta');
        }
      })(i, inp, sc, carta));
      lab.appendChild(inp);
      carta.appendChild(lab);
      var rb = el('div', 'riga-btn');
      if (!c.cambiato) rb.appendChild(pulsante('c-salta-' + (i + 1), T(r.salta ? 'b_saltata' : 'b_salta'), '', ((ii) => () => { c.risp[ii] = {scelta: 0, testo: '', salta: true, dopo: false}; ridisegna(); })(i)));
      rb.appendChild(pulsante('c-dopo-' + (i + 1), T('dom_tieni'), '', ((ii) => () => { c.risp[ii] = {scelta: 0, testo: '', salta: false, dopo: true}; ridisegna(); })(i)));
      carta.appendChild(rb);
      box.appendChild(carta);
    }
    var nDopo = 0;
    for (i = 0; i < c.risp.length; i++) if (c.risp[i].dopo) nDopo++;
    if (c.cambiato) {
      // «Chiudi il giro» manda il tempo 2 con le sole voci `dopo` (bcdd scrive le tenute e chiude il giro), oppure `--cancel` se nessuna è tenuta
      riga.appendChild(pulsante('c-chiudi-giro', T('b_chiudi_giro'), 'primario', () => {
        var voci = [];
        for (var j = 0; j < c.domande.length; j++) if (c.risp[j].dopo) voci.push({n: j + 1, dopo: true});
        if (voci.length === 0) { invia({azione: 'completa_chiudi', tipo: c.tipo, nome: c.nome}); return; }
        c.fase = 'attesa';
        c.tempo = 2;
        ridisegna();
        invia({azione: 'completa_risposte', tipo: c.tipo, nome: c.nome, risposte: voci});
      }));
    } else {
      riga.appendChild(pulsante('c-avanti', T('b_avanti'), 'primario', () => {
        var ris = [];
        for (var j = 0; j < c.domande.length; j++) {
          var x = c.risp[j];
          if (x.dopo) ris.push({n: j + 1, dopo: true});
          else if (x.scelta > 0) ris.push({n: j + 1, scelta: x.scelta});
          else if (x.testo.trim() !== '') ris.push({n: j + 1, testo: x.testo.trim()});
        }
        c.fase = 'attesa';
        c.tempo = 2;
        ridisegna();
        invia({azione: 'completa_risposte', tipo: c.tipo, nome: c.nome, risposte: ris});
      }));
      riga.appendChild(pulsante('c-lascia', T('b_lascia'), '', () => invia({azione: 'completa_chiudi', tipo: c.tipo, nome: c.nome})));
    }
  } else if (c.fase === 'proposte') {
    var nAcc = 0;
    // sceltaBtn: i bottoni di una riga proposta. `x` è la proposta o la sostituzione (con `campo`), `modificabile` dice se «Modifica e accetta» c'è
    var sceltaBtn = (n, valida, carta, x) => {
      if (!x && !valida) return;
      var rr = el('div', 'riga-btn');
      var corr = x ? correttaFatta(n) : false;
      if (valida || corr) {
        var ba = pulsante('c-acc-' + n, T(c.scelta[n] === 'acc' ? 'b_accettata' : 'b_accetta'), c.scelta[n] === 'acc' ? 'primario' : '', () => { c.scelta[n] = 'acc'; ridisegna(); });
        ba.setAttribute('aria-pressed', c.scelta[n] === 'acc' ? 'true' : 'false');
        rr.appendChild(ba);
      }
      if (x && (valida || x.campo !== null && x.campo !== undefined) && c.apri !== n)
        rr.appendChild(pulsante('c-mod-' + n, T('b_modifica_accetta'), '', () => { c.apri = n; c.scorriA = n; ridisegna(); }));
      var bs = pulsante('c-sca-' + n, T(c.scelta[n] === 'sca' ? 'b_scartata' : 'b_scarta'), '', () => { c.scelta[n] = 'sca'; ridisegna(); });
      bs.setAttribute('aria-pressed', c.scelta[n] === 'sca' ? 'true' : 'false');
      rr.appendChild(bs);
      carta.appendChild(rr);
    };
    // la riga come è ora: l'originale, o la corretta con la nota «modificata da te»; ritorna true se è una corretta accettabile
    var righeDi = (x, carta) => {
      if (!correttaFatta(x.n)) return false;
      var rg = componiRighe(x, completa.corr[x.n]);
      if (rg) carta.appendChild(righeBlocco(rg));
      else carta.appendChild(righeBlocco(['«' + completa.corr[x.n].testo + '»', completa.corr[x.n].verifica + ' «' + completa.corr[x.n].verifica_testo + '»']));
      carta.appendChild(el('div', 'cc-nota', T('cc_modificata')));
      return true;
    };
    for (i = 0; i < c.sostituzioni.length; i++) {
      var s = c.sostituzioni[i];
      var cs2 = cartaCompleta('cc-p' + (c.scelta[s.n] === 'sca' ? ' cc-salta' : ''), T('cc_riga_da_cambiare'));
      if (s.valida || correttaFatta(s.n)) {
        cs2.appendChild(el('div', 'cc-testo', T('cc_cambia_riga', s.id)));
        cs2.appendChild(el('div', 'cc-eti', T('cc_adesso')));
        cs2.appendChild(righeBlocco(s.adesso || []));
        cs2.appendChild(el('div', 'cc-eti', T('cc_diventa_eti')));
        if (!righeDi(s, cs2)) cs2.appendChild(righeBlocco(s.diventa));
        if ((s.dettagli || []).length > 0) cs2.appendChild(el('div', 'cc-nota', T('cc_da_rileggere', s.dettagli.join(', '))));
        if (c.scelta[s.n] === 'acc') nAcc++;
      } else {
        cs2.appendChild(el('div', 'cc-testo', T('cc_cambierebbe', s.id, s.testo_intero !== undefined ? s.testo_intero : s.testo, ragionePiana(s))));
        if (s.testo_intero !== undefined) righeInterePiane(cs2, s);
      }
      if (c.apri === s.n) moduloModifica(cs2, s);
      sceltaBtn(s.n, s.valida, cs2, s);
      box.appendChild(cs2);
    }
    for (i = 0; i < c.interfaccia.length; i++) {
      var f = c.interfaccia[i];
      var ci = cartaCompleta('cc-p' + (c.scelta[f.n] === 'sca' ? ' cc-salta' : ''), T('cc_riga_if'));
      if (f.valida) {
        ci.appendChild(righeBlocco([f.riga]));
        ci.appendChild(el('div', 'cc-nota', f.motivo));
        if (c.scelta[f.n] === 'acc') nAcc++;
      } else {
        ci.appendChild(el('div', 'cc-testo', T('cc_if_no', ragionePiana(f))));
        ci.appendChild(righeBlocco(['«' + f.riga + '»']));
      }
      sceltaBtn(f.n, f.valida, ci);
      box.appendChild(ci);
    }
    for (i = 0; i < c.proposte.length; i++) {
      var p = c.proposte[i];
      var base = p.dettaglia === '';
      var cp2 = cartaCompleta('cc-p' + (c.scelta[p.n] === 'sca' ? ' cc-salta' : ''), base ? T(p.tipo === 'ASSUME' ? 'cc_ass_nuovo' : 'cc_gar_nuova') : T('cc_riga_proposta'));
      if (p.valida || correttaFatta(p.n)) {
        if (!base) cp2.appendChild(el('div', 'cc-testo', T(p.tipo === 'ASSUME' ? 'cc_precisa_ass' : 'cc_precisa_gar', p.dettaglia)));
        if (!righeDi(p, cp2)) cp2.appendChild(righeBlocco(p.righe));
        if (c.scelta[p.n] === 'acc') nAcc++;
      } else {
        cp2.appendChild(el('div', 'cc-testo', T('cc_proposta_no', ragionePiana(p))));
        if (p.testo_intero !== undefined) righeInterePiane(cp2, p);
        else cp2.appendChild(righeBlocco(['«' + p.testo + '»']));
      }
      if (c.apri === p.n) moduloModifica(cp2, p);
      sceltaBtn(p.n, p.valida, cp2, p);
      box.appendChild(cp2);
    }
    for (i = 0; i < c.cscAParte.length; i++) {
      var cn = c.cscAParte[i];
      var cc3 = cartaCompleta('cc-q', T('cc_csc_a_parte', cn.nome));
      cc3.appendChild(el('div', 'cc-testo', cn.motivo));
      var esiste = cscDi(cn.nome) !== null || !NOME.test(cn.nome);
      var rb2 = el('div', 'riga-btn');
      rb2.appendChild(pulsante('c-crea-' + cn.nome, cscDi(cn.nome) !== null ? T('cc_csc_c_e_gia', cn.nome) : T('cc_crea_csc', cn.nome), '',
        ((nn, mm) => () => apriCreaCsc(nn, mm))(cn.nome, cn.motivo), esiste));
      cc3.appendChild(rb2);
      box.appendChild(cc3);
    }
    if (c.sostituzioni.length + c.proposte.length + c.cscAParte.length + c.interfaccia.length === 0)
      box.appendChild(el('div', 'cc-msg', T('cc_nessuna_riga')));
    var nR = 0;
    for (i = 0; i < c.risp.length; i++) if (c.risp[i].scelta > 0 || c.risp[i].testo.trim() !== '') nR++;
    box.appendChild(el('div', 'cc-nota', nAcc === 0 ? T('cc_nessuna_acc') + (nR > 0 ? T('cc_nessuna_acc_risp') : '') :
      (nAcc === 1 ? T('cc_una_acc') : T('cc_n_acc', nAcc))));
    riga.appendChild(pulsante('c-scrivi', T('b_scrivi_accettate'), 'primario', () => {
      var acc = [], corr = [];
      var prendi = (x) => {
        if (c.scelta[x.n] !== 'acc') return;
        if (correttaFatta(x.n)) corr.push({n: x.n, testo: c.corr[x.n].testo, verifica: c.corr[x.n].verifica, verifica_testo: c.corr[x.n].verifica_testo});
        else if (x.valida) acc.push(x.n);
      };
      c.sostituzioni.forEach(prendi);
      c.interfaccia.forEach((x) => { if (x.valida && c.scelta[x.n] === 'acc') acc.push(x.n); });
      c.proposte.forEach(prendi);
      ricordaPerApprova(c, acc.concat(corr.map((x) => x.n)));
      var msg = {azione: 'completa_scrivi', tipo: c.tipo, nome: c.nome, accettate: acc};
      if (corr.length > 0) msg.corrette = corr;
      invia(msg);
    }, nAcc === 0 && nR === 0));
    riga.appendChild(pulsante('c-lascia', T('b_lascia'), '', () => invia({azione: 'completa_chiudi', tipo: c.tipo, nome: c.nome})));
  }
  box.appendChild(riga);
}

// ---- : le domande dell'LLM tenute per dopo. Il file `NOME.csc.domande.json` lo scrive solo bcdd; qui si leggono i dati del modello
// (`M.domande[file]`, già col loro stato) e si lanciano le azioni: «Chiedi all'LLM con queste risposte» (giro di risposta) e «Scarta». Tutto il testo che viene dal file
// entra come testo (`textContent`), mai come HTML (ED15).
var domAperte = {};     // file NUL id -> {scelta, testo}: le carte aperte con «Rispondi»
var domConferma = {};   // file NUL id -> true: la conferma di «Scarta» è aperta
function domChiave(o, id) { return o.file + '\0' + id; }
function domandeScheda(o) {
  var r = {proprie: [], orfane: [], avviso: '', fx: null, tipo: ''};
  var fx = o && M && M.domande ? M.domande[o.file] : null;
  if (!fx || !o.scheda) return r;
  r.fx = fx;
  r.tipo = sel && sel.tipo === 'csc' ? 'CSC' : (sel && sel.tipo === 'entita' ? 'ENTITY' : '');
  var righe = {};
  o.scheda.righe.forEach((x) => { righe[x.n] = true; });
  var primo = fx.primo > 0 && righe[fx.primo];          // ciò che non si lega a un blocco sta nella scheda del primo blocco del file
  if (primo && !fx.valido) r.avviso = fx.nonFile ? T('dom_nonfile', o.file + '.domande.json') : T('dom_file', o.file + '.domande.json', fx.motivo);
  fx.domande.forEach((d) => {
    if (d.stato === 'orfana') { if (primo) r.orfane.push(d); }
    else if (r.tipo !== '' && d.tipo === r.tipo && d.blocco === o.nome) r.proprie.push(d);
  });
  return r;
}
// perché Rispondi, Chiedi all'LLM e Scarta sono spenti ('' se accesi); `perRisposta` per i due che chiamano l'LLM (stesse regole di Completa, §5.2, §13.2)
function domSpento(o, perRisposta) {
  if (giornalePresente()) return T('giornale_spento');
  var fx = M && M.domande ? M.domande[o.file] : null;
  if (occ() || (fx && fx.giro)) return T('dom_spento_giro');
  if (perRisposta) {
    if (o.errori && (o.errori.length > 0 || o.stato === 'zoppa')) return T('cc_bloccato', cosa({tipo: sel.tipo, nome: sel.nome}));
    if (sel.tipo === 'csc' && o.scopo_da_compilare) return T('scopo_prima');
  }
  return '';
}
function domRisposte(o, lista) {
  var ris = [];
  lista.forEach((d) => {
    var a = domAperte[domChiave(o, d.id)];
    if (!a) return;
    if (a.scelta > 0) ris.push({id: d.id, scelta: a.scelta});
    else if (a.testo.trim() !== '') ris.push({id: d.id, testo: a.testo.trim()});
  });
  return ris;
}
function chiediDomande(o, lista) {
  var ris = domRisposte(o, lista);
  if (ris.length === 0 || domSpento(o, true) !== '') return;
  chiudiScheda();
  chiudiModulo();
  completa = {tipo: sel.tipo, nome: sel.nome, fase: 'attesa', tempo: 1, nota: '', messaggio: '', elenco: [], domande: [], risp: [],
    proposte: [], sostituzioni: [], cscAParte: [], interfaccia: [], scelta: {}, copia: null, giroAperto: false, ripresa: true, modello: modelloScelto};
  domAperte = {};
  domConferma = {};
  ridisegna();
  invia({azione: 'completa_domande', tipo: completa.tipo, nome: completa.nome, modello: modelloScelto, risposte: ris});
}
function cartaDomanda(o, d, lista) {
  var k = domChiave(o, d.id);
  var carta = el('div', 'cc-carta cc-q dom-carta');
  carta.setAttribute('data-id', 'dom-' + d.id);
  var orf = d.stato === 'orfana';
  if (orf) carta.appendChild(el('div', 'cc-nota', d.tipo + ' ' + d.blocco));
  carta.appendChild(el('div', 'cc-domanda', d.testo));
  var segnale = d.stato === 'cambiata' ? T(d.tipo === 'CSC' ? 'dom_cambiata_csc' : 'dom_cambiata_ent') :
    (d.stato === 'ignota' ? T(d.tipo === 'CSC' ? 'dom_ignota_csc' : 'dom_ignota_ent') : '');
  if (segnale !== '') { var sg = el('div', 'cc-nota dom-segnale', segnale); sg.id = 'dom-seg-' + d.id; carta.appendChild(sg); }
  var info = el('div', 'cc-nota', (d.data || '').substring(0, 10) + ' · ' + T('modello_nome_' + d.modello) + ' · ' + d.fornitore);
  carta.appendChild(info);
  var motivo = domSpento(o, false), motivoR = domSpento(o, true);
  var ap = domAperte[k];
  if (!orf && ap) {
    var sc = el('div', 'cc-scelte');
    d.scelte.forEach((t, kk) => {
      var b = el('button', 'cc-scelta' + (ap.scelta === kk + 1 ? ' on' : ''), t);
      b.id = 'dom-scelta-' + d.id + '-' + (kk + 1);
      b.addEventListener('click', () => { domAperte[k] = {scelta: kk + 1, testo: ''}; ridisegna(); });
      sc.appendChild(b);
    });
    carta.appendChild(sc);
    var lab = el('label', null, T('cc_oppure'));
    var inp = el('input');
    inp.type = 'text';
    inp.id = 'dom-testo-' + d.id;
    inp.value = ap.testo;
    inp.maxLength = 400;
    // niente ridisegno mentre si scrive (si perderebbero il fuoco e il clic): si aggiorna a mano ciò che si vede
    inp.addEventListener('input', () => {
      ap.testo = inp.value;
      if (inp.value !== '') { ap.scelta = 0; for (var m = 0; m < sc.childNodes.length; m++) sc.childNodes[m].className = 'cc-scelta'; }
      domAggiornaChiedi(o, lista);
    });
    lab.appendChild(inp);
    carta.appendChild(lab);
  }
  var rb = el('div', 'riga-btn');
  if (!orf) {
    var br = pulsante('dom-rispondi-' + d.id, T('dom_rispondi'), '', () => {
      if (domAperte[k]) delete domAperte[k];
      else {
        // la bozza (la risposta data e non usata, O-2) compila in anticipo: una scelta se coincide con una scelta della domanda, se no il testo
        var a = {scelta: 0, testo: ''};
        if (d.bozza !== null && d.bozza !== undefined) { var ix = d.scelte.indexOf(d.bozza); if (ix >= 0) a.scelta = ix + 1; else a.testo = d.bozza; }
        domAperte[k] = a;
      }
      ridisegna();
    }, motivoR !== '');
    if (motivoR !== '') br.title = motivoR;
    rb.appendChild(br);
  }
  var bs = pulsante('dom-scarta-' + d.id, T('dom_scarta'), '', () => { domConferma[k] = true; ridisegna(); }, motivo !== '' || !!domConferma[k]);
  if (motivo !== '') bs.title = motivo;
  rb.appendChild(bs);
  carta.appendChild(rb);
  if (domConferma[k]) {
    var cf = el('div', 'cc-msg', T('dom_scarta_conferma'));
    cf.id = 'dom-conferma-' + d.id;
    carta.appendChild(cf);
    var rc = el('div', 'riga-btn');
    rc.appendChild(pulsante('dom-scarta-ok-' + d.id, T('dom_scarta'), 'togli', () => {
      delete domConferma[k];
      delete domAperte[k];
      invia({azione: 'domanda_scarta', 'file': o.file, id: d.id});
    }, motivo !== ''));
    rc.appendChild(pulsante('dom-scarta-no-' + d.id, T('annulla'), '', () => { delete domConferma[k]; ridisegna(); }));      // una rinuncia, non la revoca di un'azione: la chiave `annulla`
    carta.appendChild(rc);
  }
  return carta;
}
function domAggiornaChiedi(o, lista) {
  var b = $('dom-chiedi');
  if (!b) return;
  var n = domRisposte(o, lista).length;
  b.textContent = T('dom_chiedi', n);
  b.disabled = n === 0 || domSpento(o, true) !== '';
}
function ridisegnaDomande(o) {
  var box = $('scheda-domande'), cont = $('scheda-domande-cont');
  svuota(box);
  var ds = o ? domandeScheda(o) : {proprie: [], orfane: [], avviso: ''};
  var n = ds.proprie.length;
  cont.hidden = n === 0;
  cont.textContent = n === 0 ? '' : T('dom_contatore', n);
  cont.onclick = () => { var q = $('rq-domande'); if (q && q.scrollIntoView) q.scrollIntoView({block: 'nearest'}); };
  box.hidden = n === 0 && ds.orfane.length === 0 && ds.avviso === '';
  if (box.hidden) return;
  if (ds.avviso !== '') { var av = el('div', 'cc-msg cc-err', ds.avviso); av.id = 'dom-avviso'; box.appendChild(av); }
  if (n > 0) {
    var q = el('div', 'dom-gruppo');
    q.id = 'rq-domande';
    q.appendChild(el('div', 'cc-testa', T('dom_riquadro', n)));
    ds.proprie.forEach((d) => q.appendChild(cartaDomanda(o, d, ds.proprie)));
    var rr = el('div', 'riga-btn');
    var bc = pulsante('dom-chiedi', T('dom_chiedi', 0), 'primario', () => chiediDomande(o, ds.proprie), true);
    rr.appendChild(bc);
    q.appendChild(rr);
    box.appendChild(q);
    domAggiornaChiedi(o, ds.proprie);
    var mc = domSpento(o, true);
    if (mc !== '') bc.title = mc;
  }
  if (ds.orfane.length > 0) {
    var g = el('div', 'dom-gruppo');
    g.id = 'rq-domande-orfane';
    g.appendChild(el('div', 'cc-testa', T('dom_orfane', ds.orfane.length)));
    ds.orfane.forEach((d) => g.appendChild(cartaDomanda(o, d, [])));
    box.appendChild(g);
  }
}

// ---- : «Verifica la coerenza». Una chiamata all'LLM (come Completa, con «Ferma»); l'esito sta in `NOME.csc.coerenza.json`, che scrive solo bcdd.
// Qui si leggono i dati (`consistency --show`, tenuti in `coCache` finché la «generazione» del programma non cambia) e si lanciano `--decide` e la nuova versione.
// Tutto il testo che viene dall'LLM o dai file entra come testo (`textContent`), mai come HTML (ED15). Un solo riquadro lavora alla volta: `occ `.
var coerenza = null;       // {tipo, nome, fase: attesa | errore | grande, messaggio, uscita}: la verifica in corso o finita male
var coCache = {};          // 'tipo:nome' -> l'uscita di `consistency` (bcdd-coerenza-esito), o {illeggibile: messaggio}
var coChiesto = {};        // 'tipo:nome' -> true: un `--show` chiesto e non ancora tornato
var coGen = -1;            // la generazione del programma con cui `coCache` è valida
var coEsclusiAperti = false;
function occ() { return completa !== null || (coerenza !== null && coerenza.fase === 'attesa') || (semp !== null && semp.fase === 'attesa'); }
function coKey(tipo, nome) { return tipo + ':' + nome; }
function coQui() { return coerenza !== null && sel !== null && sel.tipo === coerenza.tipo && sel.nome === coerenza.nome; }
function coTipoPagina(t) { return t === 'CSC' ? 'csc' : 'entita'; }
// perché «Verifica la coerenza» è spenta ('' se accesa): come Completa, errori del file e rinomina interrotta
function coSpento(o) {
  if (!o || esBlocco(o) || !sel || (sel.tipo !== 'csc' && sel.tipo !== 'entita')) return '';
  if (giornalePresente()) return T('giornale_spento');
  if (o.errori && (o.errori.length > 0 || o.stato === 'zoppa')) return T('co_bloccato', cosa({tipo: sel.tipo, nome: sel.nome}));
  return '';
}
function avviaCoerenza() {
  var o = oggettoSel();
  if (!o || occ() || coSpento(o) !== '') return;
  chiudiScheda();
  chiudiModulo();
  coerenza = {tipo: sel.tipo, nome: sel.nome, fase: 'attesa', messaggio: '', uscita: null, modello: modelloScelto};
  coChiesto = {};
  ridisegna();
  invia({azione: 'coerenza_avvia', tipo: sel.tipo, nome: sel.nome, modello: modelloScelto});
}
function coEsitoDi(p) {
  var u = p.uscita;
  if (p.codice === 0 && u && u.forma === 'bcdd-coerenza-esito') return u;
  return {illeggibile: p.errore || T('bcdd_non_ha_risposto')};
}
// la risposta del programma: `mostra` (`--show`, subito) o `avvia` (la verifica con l'LLM)
function bcddCoerenza(testo) {
  var p = JSON.parse(testo), k = coKey(p.tipo, p.nome), u = p.uscita;
  coGen = p.gen;
  if (p.quale === 'mostra') {
    delete coChiesto[k];
    coCache[k] = coEsitoDi(p);
    ridisegna();
    return;
  }
  coChiesto = {};
  if (coerenza === null) return;
  if (p.codice === 0 && u && u.forma === 'bcdd-coerenza-esito') {
    coCache = {};
    coCache[k] = u;
    coerenza = null;
  } else if (p.fermato || p.codice === 130) {
    coerenza.fase = 'errore';
    coerenza.messaggio = T('fermato');
  } else if (p.codice === 1 && u && u.errore === 'troppo_grande') {
    coerenza.fase = 'grande';
    coerenza.uscita = u;
  } else {
    coerenza.fase = 'errore';
    coerenza.messaggio = p.errore || T('bcdd_non_ha_risposto');
  }
  ridisegna();
}
// a ogni disegno del programma: una generazione nuova butta ciò che si sapeva; l'esito di `--decide` porta già l'uscita nuova del blocco mostrato
function coNuovoModello() {
  if (!M || !M.coerenza) return;
  if (M.coerenza.gen !== coGen) { coCache = {}; coChiesto = {}; coGen = M.coerenza.gen; }
  var c = ultimoEsito && ultimoEsito.coerenza;
  if (c) { if (c.uscita) coCache[c.chiave] = c.uscita; else delete coCache[c.chiave]; coGen = c.gen; }
}
// la Scheda mostra un blocco che ha, forse, una verifica: se nelle cartelle c'è un file della coerenza e non lo si è ancora letto, si chiede `--show`
function coRichiedi(o) {
  if (!M || !M.coerenza || !M.coerenza.presente || !o || esBlocco(o) || !sel || (sel.tipo !== 'csc' && sel.tipo !== 'entita')) return;
  if (coerenza !== null && coerenza.fase === 'attesa') return;
  var k = coKey(sel.tipo, sel.nome);
  if (coCache[k] !== undefined || coChiesto[k]) return;
  coChiesto[k] = true;
  invia({azione: 'coerenza_mostra', tipo: sel.tipo, nome: sel.nome});
}
function coContrasti(u) {          // tutti, con «dove sta la verifica» (per `--decide`): propri e trovati da altre verifiche
  var r = [];
  (u.contrasti || []).forEach((c) => r.push({c: c, altro: false, 'file': u.file, blocco: u.blocco}));
  (u.altri || []).forEach((c) => r.push({c: c, altro: true, 'file': c.verifica_file, blocco: c.verifica_blocco}));
  return r;
}
function coDecidi(x, esito) {
  invia({azione: 'coerenza_decidi', tipo: sel.tipo, nome: sel.nome, 'file': x.file, blocco: x.blocco, id: x.c.id, esito: esito});
}
function coVai(r) {            // il clic su una riga: la Scheda del suo blocco, alla riga
  selezionaScheda(coTipoPagina(r.tipo_blocco), r.blocco);
  if (oggettoDi(coTipoPagina(r.tipo_blocco), r.blocco)) portaARiga(r.riga);
}
// tutte le righe che vincono su `perde` nei contrasti `deciso` del blocco mostrato (propri e trovati da altre verifiche)
function coVincenti(perde, vale) {
  var u = coCache[coKey(sel.tipo, sel.nome)], r = [];
  if (u && !u.illeggibile) coContrasti(u).forEach((x) => {
    var c = x.c;
    if (c.stato !== 'deciso') return;
    var v = c.esito === 'vale1' ? c.riga1 : (c.esito === 'vale2' ? c.riga2 : null), p = c.esito === 'vale1' ? c.riga2 : c.riga1;
    if (v && p.id === perde.id && p.blocco === perde.blocco && !r.some((y) => y.id === v.id && y.blocco === v.blocco)) r.push(v);
  });
  if (r.length === 0 && vale) r.push(vale);
  return r;
}
// i testi per intero delle righe che vincono, sopra il modulo della riga da correggere
function coSopraModulo(vincono) {
  var m = $('scheda-modulo');
  if (!m || m.hidden || !vincono || vincono.length === 0) return;
  var box = el('div', 'co-gruppo');
  box.id = 'co-sopra';
  vincono.forEach((v, k) => {
    box.appendChild(el('div', 'cc-eti', T('co_sopra', v.id, v.blocco)));
    var t = el('div', 'cc-righe co-testo');
    t.id = 'co-sopra-' + (k + 1);
    t.appendChild(el('div', null, v.testo));
    box.appendChild(t);
  });
  m.insertBefore(box, m.firstChild);
}
var correggiDopo = null;   // {tipo, nome, id, vincono}: dopo la nuova versione scritta si apre il modulo di quella riga
function coApriRiga(tipo, nome, id, vincono) {
  selezionaScheda(tipo, nome);
  var o = oggettoDi(tipo, nome);
  if (!o || !o.scheda) return;
  var d = null;
  o.scheda.dich.forEach((x) => { if (x.id === id && !x.contratto) d = x; });
  if (d) {
    apriModuloScheda(d.genere, d);
    coSopraModulo(vincono);
    var mo = $('scheda-modulo');          // il modulo si apre in vista, sopra i testi delle righe che vincono
    if (mo && mo.scrollIntoView) mo.scrollIntoView({block: 'start'});
  }
}
// «Correggi X…»: riga da approvare = il modulo della riga; riga approvata = «Nuova versione» (§21.2) con quel blocco incluso, quella riga scelta e la frase,
// poi, scritta la versione, il modulo della riga (2.9, punti 4-5)
function coCorreggi(altra, vale) {
  var vincono = coVincenti(altra, vale);
  var tipo = coTipoPagina(altra.tipo_blocco);
  selezionaScheda(tipo, altra.blocco);
  var o = oggettoDi(tipo, altra.blocco);
  if (!o || !o.scheda) return;
  if (altra.approvata && o.scheda.nv) {
    var nv = o.scheda.nv;
    var pre = nv.righe.filter((x) => x.id === altra.id).map((x) => x.id);
    var frase = vincono.length === 1 ? T('co_frase', altra.id, vincono[0].id, vincono[0].blocco) :
      T('co_frase_n', altra.id, coElencoRighe(vincono));
    apriVersioneVoci({voci: [{tipo: tipo, nome: altra.blocco, fl: o.file, nv: nv, incluso: true, pre: pre, richieste: []}], blocca: null, ripeti: null,
      frase: frase, dopo: {tipo: tipo, nome: altra.blocco, id: altra.id, vincono: vincono}});
    return;
  }
  var d = null;
  o.scheda.dich.forEach((x) => { if (x.id === altra.id && !x.contratto) d = x; });
  if (d) { apriModuloScheda(d.genere, d); coSopraModulo(vincono); }
  portaARiga(altra.riga);
}
function coRigaCarta(pref, n, r, tieni, spento, onVale) {
  var box = el('div', 'co-riga' + (tieni ? ' co-vale' : ''));
  box.setAttribute('data-id', pref + '-r' + n);
  var et = T('co_riga_di', r.id, r.blocco) + ' · ' + r.file + ' · ' + T(r.approvata ? 'co_approvata' : 'co_da_approvare') + (r.presente ? '' : ' · ' + T('co_non_c_e'));
  box.appendChild(el('div', 'cc-eti', et));
  var tx = el('div', 'cc-righe co-testo');
  tx.appendChild(el('div', null, r.testo));
  tx.title = T('co_vai_aiuto');
  tx.addEventListener('click', () => coVai(r));
  box.appendChild(tx);
  box.appendChild(pulsante(pref + '-vale-' + n, T('co_vale'), tieni ? 'primario' : '', onVale, spento || tieni));
  return box;
}
function coCarta(x, esclusa) {
  var c = x.c, pref = 'co-' + (x.altro ? 'a-' : '') + c.id;
  var cl = 'cc-carta cc-c' + (c.stato === 'deciso' ? ' deciso' : (c.stato === 'cambiato' ? ' cambiato' : ''));
  var carta = el('div', cl);
  carta.setAttribute('data-id', pref);
  carta.appendChild(el('div', 'cc-domanda', c.domanda));
  carta.appendChild(el('div', 'cc-testo', c.motivo));
  var spento = occ() || giornalePresente();
  var vince = c.esito === 'vale1' ? c.riga1 : (c.esito === 'vale2' ? c.riga2 : null);
  var perde = c.esito === 'vale1' ? c.riga2 : (c.esito === 'vale2' ? c.riga1 : null);
  var cam = c.stato === 'cambiato';
  carta.appendChild(coRigaCarta(pref, 1, c.riga1, vince === c.riga1 && !cam, spento || cam || esclusa, () => coDecidi(x, 'vale1')));
  carta.appendChild(coRigaCarta(pref, 2, c.riga2, vince === c.riga2 && !cam, spento || cam || esclusa, () => coDecidi(x, 'vale2')));
  if (cam) {
    var nc = el('div', 'cc-msg cc-err', T('co_cambiato'));
    nc.id = pref + '-cambiato';
    carta.appendChild(nc);
    return carta;
  }
  var rb = el('div', 'riga-btn');
  if (esclusa) {
    rb.appendChild(pulsante(pref + '-riapri', T('co_riapri'), '', () => coDecidi(x, 'aperto'), spento));
  } else {
    if (vince) {
      var dm = el('div', 'cc-fatto');
      dm.id = pref + '-deciso';
      dm.textContent = T('co_deciso', vince.id, perde.id);
      carta.appendChild(dm);
      rb.appendChild(pulsante(pref + '-correggi', T('co_correggi', perde.id), 'primario', () => coCorreggi(perde, vince), spento));
    }
    rb.appendChild(pulsante(pref + '-no', T('co_non_contrasto'), '', () => coDecidi(x, 'no'), spento));
  }
  carta.appendChild(rb);
  return carta;
}
// le righe che compaiono in più di un contrasto; si toglie via via il gruppo più grande
function coOrdine(lista) { return lista.filter((x) => x.c.stato !== 'cambiato').concat(lista.filter((x) => x.c.stato === 'cambiato')); }
function coGruppi(lista) {
  var resto = lista.slice(), gruppi = [];
  for (;;) {
    var conta = {}, chiavi = [];
    resto.forEach((x) => [x.c.riga1, x.c.riga2].forEach((r) => {
      var k = r.blocco + ':' + r.id;
      if (!conta[k]) { conta[k] = {n: 0, r: r}; chiavi.push(k); }
      conta[k].n++;
    }));
    var best = null;
    chiavi.forEach((k) => { if (conta[k].n >= 2 && (best === null || conta[k].n > conta[best].n)) best = k; });
    if (best === null) break;
    var g = {riga: conta[best].r, lista: []}, rimasti = [];
    resto.forEach((x) => { if ([x.c.riga1, x.c.riga2].some((r) => r.blocco + ':' + r.id === best)) g.lista.push(x); else rimasti.push(x); });
    gruppi.push(g);
    resto = rimasti;
  }
  return {gruppi: gruppi, liberi: resto};
}
// «Torna ai contrasti di X»: la Scheda di quel blocco, sul riquadro «Coerenza»
var coVaiSu = false;       // «Torna ai contrasti»: il riquadro può arrivare dopo (la rilettura `--show`): si porta in cima appena c'è
function coPortaSu() {
  if (!coVaiSu) return;
  var q = $('rq-coerenza'), s = $('scheda');
  if (q && s && !q.closest('[hidden]')) { s.scrollTop += q.getBoundingClientRect().top - s.getBoundingClientRect().top; coVaiSu = false; return; }
  if (!sel || coCache[coKey(sel.tipo, sel.nome)] !== undefined) coVaiSu = false;      // i dati ci sono e il riquadro no: non arriverà
}
function coTorna(nome) {
  var t = oggettoDi('csc', nome) ? 'csc' : 'entita';
  coVaiSu = true;
  selezionaScheda(t, nome);
  coPortaSu();
}
// le righe `ids` del blocco scelto che perdono in un contrasto `deciso` (propri e trovati da altre verifiche): {id, vincono}
function coAvvisi(o, ids) {
  var u = sel ? coCache[coKey(sel.tipo, sel.nome)] : undefined, r = [];
  if (!u || u.illeggibile) return r;
  ids.forEach((id) => {
    var v = coVincenti({id: id, blocco: o.nome}, null);
    if (v.length > 0) r.push({id: id, vincono: v});
  });
  return r;
}
// le righe che vincono, raggruppate per blocco: «ac1h e ac1e di X», «a, b e c di X»; blocchi diversi separati da una virgola
function coElencoRighe(v) {
  var blocchi = [], per = {};
  v.forEach((r) => { if (!per[r.blocco]) { per[r.blocco] = []; blocchi.push(r.blocco); } per[r.blocco].push(r.id); });
  return blocchi.map((b) => {
    var ids = per[b];
    return ids.length === 1 ? T('co_riga_di', ids[0], b) : T('co_righe_di', ids.slice(0, -1).join(', '), ids[ids.length - 1], b);
  }).join(', ');
}
// con un modulo, «Nuova versione» o un'approvazione aperti nella Scheda, «Coerenza» e «Semplifica» si riducono (titolo, contatore, «Mostra»)
var coMostra = false;
function schedaAperta() {
  var m = $('scheda-modulo');
  if (m !== null && !m.hidden) return true;
  if (appr === null) return false;
  if (appr.modo !== 'elenco' || appr.numero !== '') return true;      // l'elenco «Da approvare» c'è sempre: conta solo se la persona ha già scelto qualcosa
  for (var k in appr.scelte) if (appr.scelte[k]) return true;
  return false;
}
function coRidotto() {
  if (!schedaAperta()) coMostra = false;
  return schedaAperta() && !coMostra;
}
function coBottoneMostra(id) {
  var r = el('div', 'riga-btn');
  r.appendChild(pulsante(id, T('co_mostra'), '', () => { coMostra = true; ridisegna(); }));
  return r;
}
function coAttesa() {
  return !!(sel && M && M.coerenza && M.coerenza.presente && (sel.tipo === 'csc' || sel.tipo === 'entita') && coCache[coKey(sel.tipo, sel.nome)] === undefined);
}
function coNumero(u) {         // i contrasti aperti e decisi, per il contatore della Scheda
  var n = 0;
  coContrasti(u).forEach((x) => { if (x.c.stato === 'aperto' || x.c.stato === 'deciso') n++; });
  return n;
}
function ridisegnaCoerenza(oggetto) {
  var box = $('scheda-coerenza'), cont = $('scheda-coerenza-cont');
  svuota(box);
  coRichiedi(oggetto);
  var ok = oggetto && !esBlocco(oggetto) && sel && (sel.tipo === 'csc' || sel.tipo === 'entita');
  var u = ok && coCache[coKey(sel.tipo, sel.nome)] !== undefined ? coCache[coKey(sel.tipo, sel.nome)] : null;
  var vista = u !== null && !u.illeggibile && (u.stato !== 'assente' || (u.altri || []).length > 0);      // senza verifica propria, il riquadro c'è se altre verifiche hanno trovato contrasti
  var solaltri = vista && u.stato === 'assente';
  var n = vista ? coNumero(u) : 0;
  cont.hidden = n === 0;
  cont.textContent = n === 0 ? '' : T('co_contatore', n);
  cont.onclick = () => { var q = $('rq-coerenza'); if (q && q.scrollIntoView) q.scrollIntoView({block: 'nearest'}); };
  var inCorso = ok && coerenza !== null && coQui();
  if (bloccoAttivo() !== null || !ok || (!vista && !inCorso && !(u !== null && u.illeggibile))) { box.hidden = true; return; }
  box.hidden = false;
  var q = el('div', 'co-gruppo');
  q.id = 'rq-coerenza';
  box.appendChild(q);
  q.appendChild(el('div', 'cc-testa', T('co_testa', sel.nome)));
  var riga = el('div', 'riga-btn');
  if (inCorso && coerenza.fase === 'attesa') {
    q.appendChild(el('div', 'cc-msg', T('co_chiedo')));
    q.appendChild(el('div', 'cc-nota', T('cc_un_po')));
    riga.appendChild(pulsante('co-ferma', T('b_ferma'), 'togli', () => invia({azione: 'completa_ferma'})));
    q.appendChild(riga);
    return;
  }
  if (inCorso && coerenza.fase === 'errore') {
    var er = el('div', 'cc-msg cc-err', coerenza.messaggio);
    er.id = 'co-errore';
    q.appendChild(er);
  } else if (inCorso && coerenza.fase === 'grande') {
    var g = coerenza.uscita, lunghi = (g.byte || []).slice().sort((a, b) => b.byte - a.byte).slice(0, 3).map((b) => b.nome + ' (' + b.byte + ')').join(', ');
    var gm = el('div', 'cc-msg cc-err', T('co_troppo', g.totale, g.limite, lunghi));
    gm.id = 'co-troppo';
    q.appendChild(gm);
  }
  if (inCorso) {
    riga.appendChild(pulsante('co-chiudi', T('chiudi'), '', () => { coerenza = null; ridisegna(); }));
    q.appendChild(riga);
    if (!vista) return;
  }
  if (u !== null && u.illeggibile) {
    var il = el('div', 'cc-msg cc-err', u.illeggibile);
    il.id = 'co-illeggibile';
    q.appendChild(il);
    return;
  }
  if (coRidotto()) {
    var tutti0 = coContrasti(u);
    if (n > 0) { var cn = el('div', 'cc-nota', T('co_contatore', n)); cn.id = 'co-ridotto-n'; q.appendChild(cn); }
    var vis0 = [];
    tutti0.forEach((x) => { if (x.altro && x.c.stato !== 'non_contrasto' && vis0.indexOf(x.blocco) < 0) vis0.push(x.blocco); });
    var rt0 = el('div', 'riga-btn');
    vis0.forEach((bl) => rt0.appendChild(pulsante('co-torna-' + bl, T('co_torna', bl), '', () => coTorna(bl))));
    if (vis0.length > 0) q.appendChild(rt0);
    q.appendChild(coBottoneMostra('co-mostra'));
    return;
  }
  if (!solaltri) {
    q.appendChild(el('div', 'cc-nota', (u.data || '').substring(0, 10) + ' · ' + T('modello_nome_' + u.modello)));
    var st = el('div', u.stato === 'attuale' ? 'cc-eti' : 'cc-msg cc-err');
    st.id = 'co-stato';
    st.textContent = u.stato === 'attuale' ? T('co_attuale') : T('co_superata', (u.cambiamenti || []).map((x) => x.nome).join(', '));
    q.appendChild(st);
    var nb = (u.blocchi || []).length;
    var ln = el('div', 'cc-nota', T('co_lette', T(u.righe_lette === 1 ? 'co_n_riga' : 'co_n_righe', u.righe_lette), T(nb === 1 ? 'co_n_blocco' : 'co_n_blocchi', nb)));
    ln.id = 'co-lette';
    q.appendChild(ln);
    if ((u.non_confrontati || []).length > 0) {
      var nf = el('div', 'cc-nota', T('co_fuori', u.non_confrontati.map((x) => x.nome).join(', ')));
      nf.id = 'co-fuori';
      q.appendChild(nf);
    }
    if (u.limite_raggiunto) { var lm = el('div', 'cc-nota', T('co_limite')); lm.id = 'co-limite'; q.appendChild(lm); }
  }
  var tutti = coContrasti(u);
  if (tutti.length === 0) { var nn = el('div', 'cc-msg', T('co_nessuno')); nn.id = 'co-nessuno'; q.appendChild(nn); return; }
  var ordine = ['aperto', 'deciso', 'cambiato'];
  var propri = tutti.filter((x) => !x.altro && x.c.stato !== 'non_contrasto');
  var ordinati = coOrdine;                 // l'ordine dell'esito; decidere non sposta la carta, solo i `cambiato` vanno in fondo
  var gr = coGruppi(propri);                // i contrasti che hanno una riga in comune stanno insieme, sotto un titolo con quella riga
  gr.gruppi.forEach((g) => {
    var gb = el('div', 'co-gruppo');
    gb.id = 'co-g-' + g.riga.id;
    gb.appendChild(el('div', 'cc-eti', T('co_gruppo', g.riga.id, g.riga.blocco, g.lista.length)));
    ordinati(g.lista).forEach((x) => gb.appendChild(coCarta(x, false)));
    q.appendChild(gb);
  });
  ordinati(gr.liberi).forEach((x) => q.appendChild(coCarta(x, false)));
  var altri = tutti.filter((x) => x.altro && x.c.stato !== 'non_contrasto');
  if (altri.length > 0) {
    var ga = el('div', 'co-gruppo');
    ga.id = 'co-altri';
    ga.appendChild(el('div', 'cc-eti', T('co_altri')));
    var visti = [];
    altri.forEach((x) => { if (visti.indexOf(x.blocco) < 0) visti.push(x.blocco); });      // 2.9, punto 3: un bottone per ogni blocco verificato
    var rt = el('div', 'riga-btn');
    visti.forEach((bl) => rt.appendChild(pulsante('co-torna-' + bl, T('co_torna', bl), '', () => coTorna(bl))));
    ga.appendChild(rt);
    coOrdine(altri).forEach((x) => ga.appendChild(coCarta(x, false)));
    q.appendChild(ga);
  }
  var esclusi = tutti.filter((x) => x.c.stato === 'non_contrasto');
  if (esclusi.length > 0) {
    var be = pulsante('co-esclusi', T('co_esclusi', esclusi.length), '', () => { coEsclusiAperti = !coEsclusiAperti; ridisegna(); });
    be.setAttribute('aria-expanded', coEsclusiAperti ? 'true' : 'false');
    q.appendChild(be);
    if (coEsclusiAperti) esclusi.forEach((x) => q.appendChild(coCarta(x, true)));
  }
}

// ---- : «Semplifica». Le proposte stanno in `NOME.csc.semplifica`, che scrive solo `bcdd simplify`; la finestra le legge con `--show` e manda solo numeri (`--accept`).
// `bcdd` prova che ogni parte del testo ha una destinazione dichiarata, non che il testo nuovo la dica: lo giudica la persona, per questo la carta mostra tutto affiancato.
// Niente è accettato da sé. Tutto ciò che viene dall'LLM o dai file entra come testo (`textContent`), mai come HTML.
var semp = null;           // {tipo, nome, fase: attesa | errore | grande | vuota, messaggio, uscita}: la chiamata in corso o finita male
var smCache = {};          // file -> l'uscita di `simplify --show` (bcdd-semplifica), con le proposte da giudicare
var smScelte = {};         // file -> {p1: true | false}: ciò che la persona ha deciso (assente = non ancora)
var smCampi = {};          // file -> {frase, versione}: ciò che sta scrivendo in fondo
function smQui() { return semp !== null && sel !== null && sel.tipo === semp.tipo && sel.nome === semp.nome; }
function smAperta(f) { return !!(M && M.coerenza && M.coerenza.semplifica && M.coerenza.semplifica.indexOf(f) >= 0); }
// perché «Semplifica» è spenta: {spento, motivo}; il motivo si scrive sotto il bottone (§4), vuoto se non c'è niente da dire
function smSpento(o) {
  var no = {spento: false, motivo: ''};
  if (!o || esBlocco(o) || !sel || (sel.tipo !== 'csc' && sel.tipo !== 'entita')) return no;
  var c = coSpento(o);
  if (c !== '') return {spento: true, motivo: c};
  if (smCache[o.file] || smAperta(o.file)) return {spento: true, motivo: ''};      // ci sono già proposte: le gestisce il riquadro
  var u = coCache[coKey(sel.tipo, sel.nome)];
  if (u === undefined) return {spento: true, motivo: (M && M.coerenza && M.coerenza.presente) ? '' : T('sm_prima')};
  if (u.illeggibile) return {spento: true, motivo: u.illeggibile};
  var sp = u.semplifica, m = sp ? (sp.si_puo ? '' : sp.motivo) : (u.stato === 'assente' ? 'verifica_assente' : '');
  if (m === '') return no;
  if (m === 'verifica_superata') return {spento: true, motivo: T('sm_rifai')};
  if (m === 'contrasti_aperti') return {spento: true, motivo: T('sm_contrasti', coNumero(u))};
  if (m === 'collegato_con_errori') return {spento: true, motivo: T('sm_errori', (u.non_confrontati || []).map((x) => x.nome).join(', '))};
  return {spento: true, motivo: T('sm_prima')};
}
function avviaSemplifica() {
  var o = oggettoSel();
  if (!o || occ() || smSpento(o).spento) return;
  chiudiScheda();
  chiudiModulo();
  semp = {tipo: sel.tipo, nome: sel.nome, fase: 'attesa', messaggio: '', uscita: null};
  ridisegna();
  invia({azione: 'semplifica_avvia', tipo: sel.tipo, nome: sel.nome, modello: modelloScelto});
}
function smMessaggio(p) {
  var u = p.uscita;
  if (u && u.errore === 'file_cambiato') return T('sm_cambiato');
  return p.errore || T('bcdd_non_ha_risposto');
}
// la risposta del programma: `mostra` (`--show`, «Riprendi») o `avvia` (le proposte, con l'LLM)
function bcddSemplifica(testo) {
  var p = JSON.parse(testo), u = p.uscita;
  coGen = p.gen;
  if (p.quale === 'mostra') {
    if (p.codice === 0 && u && u.forma === 'bcdd-semplifica' && Array.isArray(u.proposte)) {
      smCache[u.file] = u;
      semp = null;
      var t = coTipoPagina(u.tipo_blocco);
      if (sel === null || t !== sel.tipo || u.blocco !== sel.nome) selezionaScheda(t, u.blocco);
    } else {
      semp = {tipo: p.tipo, nome: p.nome, fase: 'errore', messaggio: smMessaggio(p), uscita: null};
    }
    ridisegna();
    return;
  }
  if (semp === null) return;
  if (p.codice === 0 && u && u.forma === 'bcdd-semplifica' && Array.isArray(u.proposte)) {
    if (u.proposte.length === 0) semp.fase = 'vuota';
    else { smCache[u.file] = u; smScelte[u.file] = {}; delete smCampi[u.file]; semp = null; }
  } else if (p.fermato || p.codice === 130) {
    semp.fase = 'errore';
    semp.messaggio = T('fermato');
  } else if (p.codice === 1 && u && u.errore === 'troppo_grande') {
    semp.fase = 'grande';
    semp.uscita = u;
  } else {
    semp.fase = 'errore';
    semp.messaggio = smMessaggio(p);
  }
  ridisegna();
}
// a ogni disegno del programma: un file senza più proposte le butta; l'esito di una scrittura o di una chiusura toglie quelle del suo file
function smNuovoModello() {
  if (!M || !M.coerenza) return;
  var ap = M.coerenza.semplifica || [];
  Object.keys(smCache).forEach((f) => { if (ap.indexOf(f) < 0) { delete smCache[f]; delete smScelte[f]; delete smCampi[f]; } });
  var s = ultimoEsito && ultimoEsito.semplifica;
  if (!s) return;
  var k = s.chiave.indexOf(':'), o = oggettoDi(s.chiave.substring(0, k), s.chiave.substring(k + 1));
  if (o && s.stato !== 'errore') { delete smCache[o.file]; delete smScelte[o.file]; delete smCampi[o.file]; }
  if (s.stato === 'chiusa') semp = null;
}
function smCarta(f, pr) {
  var st = smScelte[f] || (smScelte[f] = {});
  var id = 'sm-' + pr.n, sc = st[pr.n];
  var carta = el('div', 'cc-carta ' + (pr.valida ? 'sm-p' + (sc === true ? ' accettata' : (sc === false ? ' scartata' : '')) : 'sm-invalida'));
  carta.setAttribute('data-id', id);
  var par = pr.partenza || [], ris = pr.risultato || [];
  var ti = el('div', 'cc-testa', pr.tipo === 'unione' ? T('sm_unisce', par.length) : T('sm_divide', par.length > 0 ? par[0].id : '', ris.length));
  ti.id = id + '-titolo';
  carta.appendChild(ti);
  if (pr.motivo) carta.appendChild(el('div', 'cc-nota', pr.motivo));
  if (!pr.valida) {
    var rg = el('div', 'cc-msg cc-err', T('sm_non_valida', pr.ragione || pr.codice || ''));
    rg.id = id + '-ragione';
    carta.appendChild(rg);
  }
  if (par.length > 0 || ris.length > 0) {
    var lati = el('div', 'sm-lati');
    var l1 = el('div', 'sm-lato');
    l1.id = id + '-partenza';
    l1.appendChild(el('div', 'cc-eti', T('sm_partenza')));
    par.forEach((r) => {
      l1.appendChild(el('div', 'cc-eti', r.id + ' · ' + T(r.approvata ? 'co_approvata' : 'co_da_approvare')));
      var bx = el('div', 'cc-righe');
      bx.id = id + '-p-' + r.id;
      bx.appendChild(el('div', null, r.testo));
      if (r.verifica_testo) bx.appendChild(el('div', 'cc-nota', r.verifica_testo));
      l1.appendChild(bx);
    });
    var l2 = el('div', 'sm-lato');
    l2.id = id + '-risultato';
    l2.appendChild(el('div', 'cc-eti', T('sm_risultato')));
    ris.forEach((x, k) => {
      l2.appendChild(el('div', 'cc-eti', x.id + (x.dettaglia ? ' · ' + x.dettaglia : '')));
      var by = el('div', 'cc-righe');
      by.id = id + '-r-' + (k + 1);
      (x.righe || []).forEach((rr) => by.appendChild(el('div', null, rr)));
      l2.appendChild(by);
    });
    lati.appendChild(l1);
    lati.appendChild(l2);
    carta.appendChild(lati);
  }
  if ((pr.pezzi || []).length > 0) {
    carta.appendChild(el('div', 'cc-eti', T('sm_dove')));
    var tb = el('table', 'sm-tab');
    tb.id = id + '-dove';
    var th = el('tr');
    th.appendChild(el('th', null, T('sm_col_parte')));
    th.appendChild(el('th', null, T('sm_col_dove')));
    tb.appendChild(th);
    pr.pezzi.forEach((z) => {
      var tr = el('tr', z.uguale === false ? 'diverso' : null);
      tr.id = id + '-pz-' + z.pezzo;
      tr.appendChild(el('td', null, z.testo));
      var td = el('td');
      td.appendChild(el('div', null, z.ripete ? T('sm_tolta', '«' + (z.ripete_testo || z.ripete) + '»') : (z.finisce_in || []).join(', ')));
      if (z.uguale === false) td.appendChild(el('div', 'cc-msg cc-err', T('sm_diverso')));
      tr.appendChild(td);
      tb.appendChild(tr);
    });
    carta.appendChild(tb);
  }
  if ((pr.dettagli_spostati || []).length > 0) {
    var dt = el('div', 'cc-nota', T('sm_dettagli', pr.dettagli_spostati.join(', ')));
    dt.id = id + '-dettagli';
    carta.appendChild(dt);
  }
  var cit = pr.citazioni || [];
  if (cit.length > 0) {
    var ids = [];
    cit.forEach((c) => { if (ids.indexOf(c.id) < 0) ids.push(c.id); });
    var cb = el('div', 'cc-msg');
    cb.id = id + '-citazioni';
    cb.appendChild(el('div', null, T('sm_citano', ids.join(', '))));
    cit.forEach((c) => cb.appendChild(el('div', 'sm-cita', c.file + ' · ' + c.riga + ' · ' + c.testo)));
    carta.appendChild(cb);
  }
  if (pr.valida) {
    var spento = occ() || giornalePresente();
    var rb = el('div', 'riga-btn');
    if (sc !== undefined) {
      var lb = el('span', 'cc-fatto', T(sc ? 'b_accettata' : 'b_scartata'));
      lb.id = id + '-stato';
      rb.appendChild(lb);
    }
    if (sc !== true) rb.appendChild(pulsante(id + '-accetta', T('b_accetta'), 'primario', () => { st[pr.n] = true; ridisegna(); }, spento));
    if (sc !== false) rb.appendChild(pulsante(id + '-scarta', T('b_scarta'), '', () => { st[pr.n] = false; ridisegna(); }, spento));
    carta.appendChild(rb);
  }
  return carta;
}
function ridisegnaSemplifica(oggetto) {
  var box = $('scheda-semplifica');
  svuota(box);
  var ok = oggetto && !esBlocco(oggetto) && sel && (sel.tipo === 'csc' || sel.tipo === 'entita');
  if (bloccoAttivo() !== null || !ok) { box.hidden = true; return; }
  var f = oggetto.file, u = smCache[f] || null;
  var qui = semp !== null && smQui();
  var suo = u !== null && coTipoPagina(u.tipo_blocco) === sel.tipo && u.blocco === sel.nome;
  var ripresa = smAperta(f) && u === null;            // proposte rimaste da una volta prima (o da fuori): prima si chiede se riprenderle
  if (!qui && !suo && !ripresa) { box.hidden = true; return; }
  box.hidden = false;
  var q = el('div', 'co-gruppo');
  q.id = 'rq-semplifica';
  box.appendChild(q);
  q.appendChild(el('div', 'cc-testa', T('sm_testa', sel.nome)));
  var riga = el('div', 'riga-btn');
  if (!(qui && semp.fase === 'attesa') && coRidotto()) { q.appendChild(coBottoneMostra('sm-mostra')); return; }
  if (qui && semp.fase === 'attesa') {
    q.appendChild(el('div', 'cc-msg', T('sm_chiedo')));
    q.appendChild(el('div', 'cc-nota', T('cc_un_po')));
    riga.appendChild(pulsante('sm-ferma', T('b_ferma'), 'togli', () => invia({azione: 'completa_ferma'})));
    q.appendChild(riga);
    return;
  }
  if (qui) {
    var mx;
    if (semp.fase === 'errore') { mx = el('div', 'cc-msg cc-err', semp.messaggio); mx.id = 'sm-errore'; }
    else if (semp.fase === 'grande') {
      var g = semp.uscita, lunghi = (g.byte || []).slice().sort((a, b) => b.byte - a.byte).slice(0, 3).map((b) => b.nome + ' (' + b.byte + ')').join(', ');
      mx = el('div', 'cc-msg cc-err', T('co_troppo', g.totale, g.limite, lunghi));
      mx.id = 'sm-troppo';
    } else { mx = el('div', 'cc-msg', T('sm_nessuna')); mx.id = 'sm-nessuna'; }
    q.appendChild(mx);
    riga.appendChild(pulsante('sm-chiudi', T('chiudi'), '', () => { semp = null; ridisegna(); }));
    q.appendChild(riga);
  }
  if (ripresa) {
    var rp = el('div', 'cc-msg', T('sm_aperte'));
    rp.id = 'sm-aperte';
    q.appendChild(rp);
    var rr = el('div', 'riga-btn');
    var tipo = sel.tipo, nome = sel.nome;
    rr.appendChild(pulsante('sm-riprendi', T('b_riprendi'), 'primario', () => invia({azione: 'semplifica_mostra', tipo: tipo, nome: nome}), occ()));
    rr.appendChild(pulsante('sm-chiudi-aperte', T('chiudi'), '', () => invia({azione: 'semplifica_chiudi', tipo: tipo, nome: nome}), occ()));
    q.appendChild(rr);
    return;
  }
  if (!suo) return;
  q.appendChild(el('div', 'cc-nota', (u.data || '').substring(0, 10) + ' · ' + T('modello_nome_' + u.modello)));
  var st = smScelte[f] || (smScelte[f] = {});
  var validi = 0;
  u.proposte.forEach((pr) => { q.appendChild(smCarta(f, pr)); if (pr.valida) validi++; });
  var acc = u.proposte.filter((pr) => pr.valida && st[pr.n] === true).map((pr) => pr.n);
  var fine = el('div', 'co-gruppo');
  fine.id = 'sm-fine';
  q.appendChild(fine);
  var sc = smCampi[f] || (smCampi[f] = {frase: '', versione: (oggetto.scheda && oggetto.scheda.nv) ? oggetto.scheda.nv.proposta : ''});
  var scrivi;
  var fraseErr = (s) => {
    var t = s.trim();
    if (!t) return T('v_scrivi_cambia');
    if (lunghezza(t) > 200) return T('v_troppo_lunga_200');
    if (/[\u0000-\u001f\u007f]/.test(t)) return T('v_una_riga');
    return '';
  };
  var verErr = (s) => {
    var t = s.trim();
    if (!NUMERO_VERSIONE.test(t) || t.length > 24) return T('v_numero_versione');
    if (t === u.versione_attuale) return T('v_numero_attuale', u.versione_attuale);
    return '';
  };
  var agg = () => { scrivi.disabled = occ() || giornalePresente() || acc.length === 0 || fraseErr(sc.frase) !== '' || verErr(sc.versione) !== ''; };
  if (validi > 0) {
    fine.appendChild(el('div', 'cc-nota', T('sm_tornano')));
    var cf = campoV(fine, 'sm-frase', T('che_cosa_cambia'), sc.frase, (s) => { sc.frase = s; agg(); return fraseErr(s); });
    var cv = campoV(fine, 'sm-versione', T('numero_versione'), sc.versione, (s) => { sc.versione = s; agg(); return verErr(s); });
    void cf; void cv;
  }
  var rf = el('div', 'riga-btn');
  var tipo2 = sel.tipo, nome2 = sel.nome;
  if (validi > 0) {
    scrivi = pulsante('sm-scrivi', T('sm_scrivi'), 'primario', () => {
      invia({azione: 'semplifica_accetta', tipo: tipo2, nome: nome2, accettate: acc, versione: sc.versione.trim(), frase: sc.frase.trim()});
    }, true);
    rf.appendChild(scrivi);
    agg();
  }
  rf.appendChild(pulsante('sm-lascia', T('b_lascia'), '', () => invia({azione: 'semplifica_chiudi', tipo: tipo2, nome: nome2}), occ()));
  fine.appendChild(rf);
}

// ---- Approva: una riga, le righe scelte, il connettore intero. Il numero della decisione si scrive a mano:
// la pagina non lo propone e non lo ricorda. Gli elenchi vengono dai dati di check (scheda.da_approvare, scheda.intero), mai dal testo.
var appr = null;       // {chiave, modo: 'elenco' | 'riga' | 'intero', scelte: {id: true}, ids: [id], numero}
var preAppr = null;    // dopo «Scrivi le righe accettate» di Completa: {chiave, prima: [id], sost: [id]}
var DECISIONE = /^D-[0-9]{1,6}$/;

function ricordaPerApprova(c, accettate) {
  var o = c.tipo === 'entita' ? entita(c.nome) : cscDi(c.nome);
  var prima = [], sost = [];
  if (o) o.scheda.da_approvare.forEach((x) => prima.push(x.id));
  c.sostituzioni.forEach((x) => { if ((x.valida || correttaFatta(x.n)) && accettate.indexOf(x.n) >= 0) sost.push(x.id); });
  preAppr = {chiave: c.tipo + ':' + c.nome, prima: prima, sost: sost};
}
// dopo la scrittura di Completa: le righe appena scritte (nuove, o cambiate) sono già scelte nell'elenco «Da approvare»
function scegliRigheNuove() {
  if (!preAppr) return;
  var p = preAppr;
  preAppr = null;
  if (!ultimoEsito || !ultimoEsito.ok) return;
  var i = p.chiave.indexOf(':');
  var o = p.chiave.substring(0, i) === 'entita' ? entita(p.chiave.substring(i + 1)) : cscDi(p.chiave.substring(i + 1));
  if (!o) return;
  var scelte = {}, n = 0;
  o.scheda.da_approvare.forEach((x) => {
    if (p.prima.indexOf(x.id) < 0 || p.sost.indexOf(x.id) >= 0) { scelte[x.id] = true; n++; }
  });
  if (n > 0) appr = {chiave: p.chiave, modo: 'elenco', scelte: scelte, ids: [], numero: ''};
}
function voceTesto(x) {
  if (x.genere === 'intestazione') return T('ap_intestazione', x.nome);
  if (x.genere === 'dettaglio') return T('ap_dettaglio', x.id);
  var fr = x.frase ? ': «' + x.frase + '»' : '';
  if (x.genere === 'promessa') return T('ap_voce_promessa', x.id, fr);
  if (x.genere === 'presupposto') return T('ap_voce_presupposto', x.id, fr);
  if (x.genere === 'evento') return T('ap_voce_evento', x.nome);
  if (x.genere === 'stato') return T('ap_voce_stato', x.nome);
  return T('ap_voce_' + x.genere, x.nome);
}
function numeroValido() { return appr !== null && DECISIONE.test(appr.numero.trim()); }
// Approva è acceso solo se il numero è una riga di decisione del registro (in qualunque stato, A8).
// Il caso: 'si' (c'è), 'assente' (A2: registro valido, numero non trovato), 'usato' (A3: già usato, mai registrato), 'senza' (A4: nessun registro),
// 'errore' (A5: registro che non si può usare), 'forma' (il campo non ha ancora la forma D-n: nessun giudizio sul registro).
// RL-6 respinta dall'operatore: una decisione `Superato` scritta a mano è accettata (A8): basta che esista; per rifiutarla si cambia solo questa funzione
// (e la sua gemella `decisioneAccettata` in edfinestra.nim, che rifà il controllo al clic, A6).
function decisioneAccettata(ri, n) { return ri.reg.righe[n] !== undefined; }
function statoNumero(fx) {
  var ri = regInfo(fx), sc = fx ? fx.scrive : null;
  var num = appr ? appr.numero.trim() : '';
  var forma = DECISIONE.test(num);
  var n = forma ? String(parseInt(num.substring(2), 10)) : '';
  var cit = forma && fx && fx.citati ? fx.citati[n] : undefined;
  if (ri.reg) {
    if (!forma) return {caso: 'forma'};
    if (decisioneAccettata(ri, n)) return {caso: 'si'};
    if (cit !== undefined) return {caso: 'usato', 'file': cit};
    return {caso: 'assente'};
  }
  if (fx && fx.regErrore) return {caso: 'errore', motivo: rifMotivo(fx.regErrore)};
  if (sc && sc.stato === 'rifiuto' && !(sc.motivo && sc.motivo.cod === 'u4' && sc.offriRinvio)) return {caso: 'errore', motivo: motivoScrive(sc)};
  if (cit !== undefined) return {caso: 'usato', 'file': cit};
  return {caso: 'senza'};
}
function numeroApprovabile() {
  if (!numeroValido()) return false;
  var o = oggettoSel();
  var fx = o && M && M.ext ? M.ext[o.file] : null;
  return statoNumero(fx).caso === 'si';
}
// : il registro del file, il menu delle decisioni, «Nuova decisione» e il campo del numero.
// `ctx` = {cosa: () => il testo iniziale di «Cosa approva», pronto: () => ci sono le scelte per approvare, base: () => l'azione di approvazione senza `decisione` e `nuova`}.
// Ritorna la funzione che riaccende o spegne «Nuova decisione» (la chiama `aggiorna` del modulo).
// K5, K6, M10: dove è usata una decisione. Gli usi li calcola il programma dai `STATUS RATIFIED BY` dei file letti (`registri[chiave].usi[n]`:
// {righe, file, elenco: [[file, blocco, [ID o '' per l'intestazione]]]}); qui si compone il testo. Non si scrive niente da nessuna parte.
function usiDi(fx, num) {
  var rg = fx && fx.chiaveReg && M.registri ? M.registri[fx.chiaveReg] : null;
  return rg && rg.usi ? (rg.usi[String(num)] || null) : null;
}
function usiAltri(k) { return k === 1 ? T('usi_altro_1') : T('usi_altri', k); }      // K = 1: «… e un altro file» / «… and 1 more file»
function usiNumeri(u) {
  return T('usi_approva', T(u.righe === 1 ? 'usi_riga_1' : 'usi_riga_n', u.righe), T(u.file === 1 ? 'usi_file_1' : 'usi_file_n', u.file));
}
// K6: la riga di conteggio e poi un file per riga (`FILE, NOME: ID1, ID2, …`); T5 (40 righe, 4000 caratteri) contando le `giaRighe` righe e i `giaCar`
// caratteri già mostrati (la riga del registro). Oltre, si tronca a riga intera e l'ultima è «… e altri K file» (K = file con righe non mostrate).
function usiRighe(u, dn, giaRighe, giaCar) {
  var conta = u ? usiNumeri(u) : T('usi_nessuna', dn);
  var righe = (u ? u.elenco : []).map((e) => e[0] + ', ' + e[1] + ': ' + e[2].map((id) => (id === '' ? T('usi_intestazione') : id)).join(', '));
  var lung = (t) => Array.from(t).length;
  var tot = giaRighe + 1, car = giaCar + lung(conta);
  var tutte = righe.reduce((a, r) => a + lung(r), 0);
  var k = righe.length;
  if (tot + righe.length > 40 || car + tutte > 4000) {
    // non ci stanno tutte: ci vuole anche la riga «… e altri K file» (di K cifre)
    k = 0;
    var c = car;
    while (k < righe.length) {
      var rimasti = {};
      for (var h = k + 1; h < righe.length; h++) rimasti[u.elenco[h][0]] = 1;
      var coda = lung(usiAltri(Object.keys(rimasti).length));
      if (tot + k + 1 + 1 > 40 || c + lung(righe[k]) + coda > 4000) break;
      c += lung(righe[k]);
      k++;
    }
  }
  var nascosti = {};
  for (var i = k; i < righe.length; i++) nascosti[u.elenco[i][0]] = 1;
  var out = [conta].concat(righe.slice(0, k));
  if (k < righe.length) out.push(usiAltri(Object.keys(nascosti).length));
  return out;
}
function usiScrivi(box, u, dn, giaRighe, giaCar) {
  var r = usiRighe(u, dn, giaRighe, giaCar);
  box.appendChild(el('div', 'rif-testa', r[0]));
  if (r.length > 1) {
    var cd = el('div', 'rif-testo');
    r.slice(1).forEach((t) => cd.appendChild(el('div', 'rif-riga', t)));      // T7: testo, mai HTML
    box.appendChild(cd);
  }
}
function regInfo(fx) {
  // il registro come lo vede il modulo: {reg: il suo oggetto nel modello o null, motivo: perché il menu è spento, riga: la riga «registro: …»}
  var sc = fx ? fx.scrive : null;
  var r = {reg: null, motivo: '', riga: ''};
  if (!fx) return r;
  if (fx.chiaveReg && M.registri && M.registri[fx.chiaveReg]) {
    r.reg = M.registri[fx.chiaveReg];
    r.riga = fx.rinvio ? T('ap_registro_rinvio', fx.reg, fx.rinvio) : T('ap_registro', fx.reg);
    return r;
  }
  if (fx.regErrore) r.motivo = T('ap_menu_spento') + ' (' + rifMotivo(fx.regErrore) + ')';
  else if (sc && sc.stato === 'rifiuto') r.motivo = T('ap_menu_spento') + ' (' + motivoScrive(sc) + ')';
  else r.motivo = T('ap_menu_spento');
  return r;
}
function motivoScrive(sc) {
  var m = sc.motivo;
  if (!m) return '';
  if (m.cod === 'rf') return rifMotivo(m.err);
  return T('ap_motivo_' + m.cod, m.a);
}
// La tendina delle decisioni sta in un riquadro `fixed` (non lo taglia il riquadro «Da approvare», che scorre): sotto il campo, o sopra
// se sotto manca lo spazio. Si ricalcola a ogni scorrimento o ridimensionamento; un clic fuori dalla tendina la chiude.
function posizionaMenu() {
  var l = $('a-menu'), c = $('a-menu-cerca');
  if (!l || !c || l.hidden) return;
  var r = c.getBoundingClientRect();
  var sotto = window.innerHeight - r.bottom - 8, sopra = r.top - 8;
  var su = sotto < 140 && sopra > sotto;
  l.style.left = Math.round(r.left) + 'px';
  l.style.width = Math.round(r.width + ($('a-menu-freccia') ? $('a-menu-freccia').offsetWidth : 0)) + 'px';
  l.style.maxHeight = Math.max(80, Math.min(208, su ? sopra : sotto)) + 'px';
  if (su) { l.style.top = 'auto'; l.style.bottom = Math.round(window.innerHeight - r.top + 2) + 'px'; }
  else { l.style.bottom = 'auto'; l.style.top = Math.round(r.bottom + 2) + 'px'; }
}
window.addEventListener('resize', posizionaMenu);
document.addEventListener('scroll', posizionaMenu, true);
document.addEventListener('mousedown', (ev) => {
  var l = $('a-menu');
  if (l && !l.hidden && !(ev.target.closest && ev.target.closest('#a-menu, #a-menu-cerca, #a-menu-freccia'))) {
    l.hidden = true;
    var c = $('a-menu-cerca');
    if (c) c.setAttribute('aria-expanded', 'false');
  }
}, true);
function campoNumero(box, aggiorna, ctx) {
  var o = oggettoSel();
  var fx = o && M && M.ext ? M.ext[o.file] : null;
  var ri = regInfo(fx);
  var sc = fx ? fx.scrive : null;
  // il registro (G4, V7) e il menu (M1-M9)
  var riga = el('div', 'muto piccolo', ri.reg ? ri.riga : '');
  riga.id = 'a-reg';
  box.appendChild(riga);
  // il menu è una tendina con campo di ricerca (combobox ARIA): chiusa è una riga sola,
  // aperta mostra l'elenco in un riquadro fisso sotto (o sopra) il campo, che scorre al suo interno; stesse voci, stesso ordine, stessi filtri di M1-M9
  var menu = el('div', 'ap-menu-box');
  var ml = el('label', null, T('ap_menu'));
  ml.htmlFor = 'a-menu-cerca';
  var cerca = el('input');
  cerca.id = 'a-menu-cerca';
  cerca.type = 'text';
  cerca.maxLength = 64;
  cerca.placeholder = T('ap_menu_cerca');
  cerca.setAttribute('autocomplete', 'off');
  cerca.setAttribute('spellcheck', 'false');
  cerca.setAttribute('role', 'combobox');
  cerca.setAttribute('aria-autocomplete', 'list');
  cerca.setAttribute('aria-haspopup', 'listbox');
  cerca.setAttribute('aria-controls', 'a-menu');
  cerca.setAttribute('aria-expanded', 'false');
  var freccia = el('button', 'btn neutro ap-combo-freccia', '▾');
  freccia.type = 'button';
  freccia.id = 'a-menu-freccia';
  freccia.tabIndex = -1;
  freccia.title = T('ap_menu_apri');
  freccia.setAttribute('aria-label', T('ap_menu_apri'));
  var riga1 = el('div', 'ap-combo-riga');
  riga1.appendChild(cerca);
  riga1.appendChild(freccia);
  var lista = el('div', 'ap-menu');
  lista.id = 'a-menu';
  lista.setAttribute('role', 'listbox');
  lista.hidden = true;
  var nota = el('div', 'muto piccolo');
  nota.id = 'a-menu-nota';
  menu.appendChild(ml);
  menu.appendChild(riga1);
  menu.appendChild(lista);
  menu.appendChild(nota);
  var voci = ri.reg ? ri.reg.menu : [];
  var bottoni = [];
  var filtro = '';          // quello che la persona ha scritto: dopo una scelta il campo mostra la voce, ma l'elenco riaperto è intero
  var attiva = -1;          // l'indice (in `bottoni`) della voce evidenziata con la tastiera
  var i = el('input');
  var mostra = () => {};
  var visibili = () => bottoni.filter((x) => !x[0].hidden);
  var evidenzia = (k) => {
    var v = visibili();
    bottoni.forEach((x) => { x[0].classList.remove('att'); x[0].setAttribute('aria-selected', 'false'); });
    attiva = -1;
    cerca.removeAttribute('aria-activedescendant');
    if (k >= 0 && k < v.length) {
      attiva = bottoni.indexOf(v[k]);
      v[k][0].classList.add('att');
      v[k][0].setAttribute('aria-selected', 'true');
      cerca.setAttribute('aria-activedescendant', v[k][0].id);
      if (v[k][0].scrollIntoView) v[k][0].scrollIntoView({block: 'nearest'});
    }
  };
  var chiudi = () => { lista.hidden = true; cerca.setAttribute('aria-expanded', 'false'); evidenzia(-1); };
  var apriTendina = () => {
    if (cerca.disabled || voci.length === 0) return;
    lista.hidden = false;
    cerca.setAttribute('aria-expanded', 'true');
    posizionaMenu();
  };
  var scegli = (v, testo) => {
    appr.numero = v.num;
    i.value = v.num;
    cerca.value = testo;
    filtro = '';
    filtra();
    chiudi();
    mostra();
    aggiorna();
  };
  voci.forEach((v) => {
    var testo = v.num + ' — ' + v.titolo + (v.stato ? ' (' + v.stato + ')' : '') + (v.volte > 1 ? ' ' + T('ap_menu_volte', v.volte) : '') +
      ' · ' + (v.righe > 0 ? T('usi_voce', T(v.righe === 1 ? 'usi_riga_1' : 'usi_riga_n', v.righe), T(v.file === 1 ? 'usi_file_1' : 'usi_file_n', v.file)) : T('usi_voce_nessuna'));   // M10
    var b = el('button', 'btn neutro ap-voce-menu', testo);
    b.type = 'button';
    b.id = 'a-voce-' + v.n;
    b.tabIndex = -1;
    b.setAttribute('role', 'option');
    b.setAttribute('aria-selected', 'false');
    b.setAttribute('data-id', 'a-voce-' + v.n);
    b.title = v.riga;
    b.addEventListener('mousedown', (ev) => ev.preventDefault());       // il campo non perde il fuoco mentre si sceglie col mouse
    b.addEventListener('click', () => scegli(v, testo));
    lista.appendChild(b);
    bottoni.push([b, (v.num + ' ' + v.titolo).toLowerCase()]);
  });
  var filtra = () => {
    var q = filtro.trim().toLowerCase();
    var n = 0;
    bottoni.forEach((x) => { var si = q === '' || x[1].indexOf(q) >= 0; x[0].hidden = !si; if (si) n++; });
    nota.textContent = !ri.reg ? ri.motivo : (voci.length === 0 ? T('ap_menu_vuoto') : (n === 0 ? T('ap_menu_nessuna') : ''));
  };
  cerca.addEventListener('input', () => { filtro = cerca.value; filtra(); evidenzia(-1); apriTendina(); });
  cerca.addEventListener('click', () => { if (lista.hidden) apriTendina(); });
  cerca.addEventListener('keydown', (ev) => {
    var v = visibili();
    var k = v.findIndex((x) => bottoni.indexOf(x) === attiva);
    if (ev.key === 'ArrowDown' || ev.key === 'ArrowUp') {
      ev.preventDefault();
      if (lista.hidden) { apriTendina(); return; }
      if (v.length === 0) return;
      evidenzia(ev.key === 'ArrowDown' ? (k < 0 ? 0 : Math.min(k + 1, v.length - 1)) : (k <= 0 ? 0 : k - 1));
    } else if (ev.key === 'Enter') {
      if (!lista.hidden && k >= 0) { ev.preventDefault(); v[k][0].click(); }
    } else if (ev.key === 'Escape') {
      if (!lista.hidden) { ev.preventDefault(); ev.stopPropagation(); chiudi(); }
    } else if (ev.key === 'Tab') {
      chiudi();
    }
  });
  freccia.addEventListener('mousedown', (ev) => ev.preventDefault());
  freccia.addEventListener('click', () => {
    if (cerca.disabled) return;
    if (lista.hidden) { filtro = ''; filtra(); apriTendina(); cerca.focus(); } else chiudi();
  });
  cerca.disabled = !ri.reg || voci.length === 0;
  freccia.disabled = cerca.disabled;
  filtra();
  box.appendChild(menu);
  // «Nuova decisione»
  var nuova = pulsante('a-nuova', T('ap_nuova'), 'neutro', () => apriDecisione(o, fx, ctx));
  var rinfrescaNuova = () => {
    var puo = sc && (sc.stato !== 'rifiuto' || sc.offriRinvio) && (!ctx.pronto || ctx.pronto());
    nuova.disabled = !puo;
    nuova.title = puo ? T('ap_nuova_aiuto') : (sc && sc.stato === 'rifiuto' && !sc.offriRinvio ? motivoScrive(sc) : T('ap_nuova_scelte'));
    var stn = statoNumero(fx);
    var offri = numeroValido() && (stn.caso === 'assente' || (stn.caso === 'senza' && !(fx && fx.citati && fx.citati[String(parseInt(appr.numero.trim().substring(2), 10))] !== undefined)));
    nuovaNum.hidden = !offri;
    if (offri) {
      nuovaNum.textContent = T('ap_nuova_numero', appr.numero.trim());
      nuovaNum.disabled = !puo;
      nuovaNum.title = nuova.title;
    }
  };
  box.appendChild(nuova);
  // «Nuova decisione D-n» con il numero scritto nel campo (non se il numero è già usato e mai registrato, A3)
  var nuovaNum = pulsante('a-nuova-num', '', 'neutro', () => {
    var numero = appr.numero.trim();
    apriDecisione(o, fx, ctx, numero);
  });
  nuovaNum.hidden = true;
  box.appendChild(nuovaNum);
  // il campo del numero
  var l = el('label', null, T('ap_numero'));
  i.id = 'a-num';
  i.type = 'text';
  i.maxLength = 8;
  i.value = appr.numero;
  var err = el('div', 'campo-err');
  err.id = 'a-num-err';
  // il primo D-nnn libero del registro di questo file, accanto al campo, senza scriverlo nel campo;
  // se il numero scritto è già nel registro se ne mostra la riga, come informazione; se non c'è lo si dice (P4), senza bloccare
  var libero = el('div', 'muto piccolo');
  libero.id = 'a-num-libero';
  libero.textContent = fx ? T('ap_libero', 'D-' + fx.libero) : '';
  var notaReg = el('div', 'muto piccolo');
  notaReg.id = 'a-num-reg';
  var rinfrescaNuovaCorrente = () => { if (typeof rinfrescaNuova === 'function') rinfrescaNuova(); };
  var notaUsi = el('div', 'muto piccolo');       // K6: gli usi della decisione del campo, sotto la riga di P4
  notaUsi.id = 'a-num-usi';
  mostra = () => {
    err.textContent = appr.numero.trim() !== '' && !numeroValido() ? T('ap_numero_err') : '';
    var r = '';
    var stn = statoNumero(fx);
    var numTxt = appr.numero.trim();
    if (stn.caso === 'si') r = T('ap_gia_nel_registro', numTxt, ri.reg.righe[String(parseInt(numTxt.substring(2), 10))]);
    else if (stn.caso === 'assente') r = T('ap_non_nel_registro', numTxt);
    else if (stn.caso === 'usato') r = T('ap_usato_non_registrato', numTxt, stn.file);
    else if (stn.caso === 'senza') r = T('ap_senza_registro');
    else if (stn.caso === 'errore') r = T('ap_registro_errore', '', stn.motivo);
    notaReg.textContent = r;
    rinfrescaNuovaCorrente();
    svuota(notaUsi);
    if (fx && ri.reg && numeroValido()) {
      var n2 = String(parseInt(appr.numero.trim().substring(2), 10));
      if (ri.reg.righe[n2] !== undefined) usiScrivi(notaUsi, usiDi(fx, n2), appr.numero.trim(), 1, Array.from(r).length);
    }
  };
  i.addEventListener('input', () => { appr.numero = i.value; mostra(); aggiorna(); });
  l.appendChild(i);
  l.appendChild(libero);
  l.appendChild(notaReg);
  l.appendChild(notaUsi);
  l.appendChild(err);
  box.appendChild(l);
  mostra();
  rinfrescaNuova();
  return rinfrescaNuova;
}

// ---- la finestra «Nuova decisione» (§6.6.3): modale, sei campi; «Registra e approva» scrive la riga nel registro e poi approva con quel numero
var nd = null;     // {chiave, file, nome, ctx, campi: {id, data, chi, cosa, perche, stato}, modo: 'crea' | 'rinvio'}
function oggiLocale() {
  var d = new Date();
  var z = (n) => (n < 10 ? '0' : '') + n;
  return d.getFullYear() + '-' + z(d.getMonth() + 1) + '-' + z(d.getDate());
}
function dataValida(s) {
  var m = /^([0-9]{4})-([0-9]{2})-([0-9]{2})$/.exec(s);
  if (!m) return false;
  var a = parseInt(m[1], 10), me = parseInt(m[2], 10), g = parseInt(m[3], 10);
  if (a < 1 || me < 1 || me > 12 || g < 1) return false;
  var bis = (a % 4 === 0 && a % 100 !== 0) || a % 400 === 0;
  return g <= [31, bis ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][me - 1];
}
// W2: a capo e tabulatori diventano spazi, altri caratteri di controllo rifiutati (null), spazi ai bordi tolti
function senzaFineRiga(s) {
  var t = s.replace(/\r\n|\r|\n|\t/g, ' ');
  if (/[\u0000-\u001f\u007f]/.test(t)) return null;
  return t.replace(/^ +| +$/g, '');
}
function apriDecisione(o, fx, ctx, idScritto) {
  window.webkit.messageHandlers.nimBridge.postMessage({azione: 'rinvio_azzera'});     // nessun ridisegno in risposta: non si passa da invia()
  nd = {chiave: chiaveSel(), 'file': o.file, ctx: ctx, modo: 'crea', attesa: false, errore: '', idToccato: false, base: ctx.base(),
    campi: {id: 'D-' + fx.libero, data: oggiLocale(), chi: M.chi || '', cosa: ctx.cosa(), perche: '', stato: 'chiuso'}};
  // V19-V21: se la creazione di U3 comincerebbe un secondo registro e un'altra cartella aperta ne ha già uno, «Il registro è in un'altra cartella…»
  // parte selezionato con quel registro (lo sceglie il programma, dal nome del file (mai un percorso dalla pagina)) e l'ID parte dal primo libero del candidato
  var cand = fx.scrive && fx.scrive.stato === 'crea' && fx.scrive.offriRinvio ? fx.scrive.candidato : null;
  if (cand) {
    nd.modo = 'rinvio';
    nd.campi.id = 'D-' + cand.libero;
    invia({azione: 'rinvio_candidato', 'file': o.file});
  }
  // «Nuova decisione D-n» parte col numero scritto nel campo, che conta come scritto dalla persona (V22 non lo ricalcola)
  if (idScritto) { nd.campi.id = idScritto; nd.idToccato = true; }
  ridisegnaDecisione();
  var f = $('nd-chi');
  if (f && nd.campi.chi === '') f.focus();
}
function chiudiDecisione() { nd = null; ridisegnaDecisione(); }
// l'esito dell'azione lanciata da «Registra e approva» (W5, W11): riuscita o con la riga già nel registro, la finestra si chiude; altrimenti resta aperta
function esitoDecisione(esito) {
  if (!nd || !nd.attesa) return;
  nd.attesa = false;
  if (esito && (esito.ok || esito.registrata)) { nd = null; appr = null; return; }
  nd.errore = esito ? esito.testo : '';
  var o = oggettoSel();
  var fx = o && M && M.ext ? M.ext[o.file] : null;
  // un ID preso nel frattempo (da un'altra sessione): il campo riceve il nuovo primo libero, gli altri restano intatti
  var rsx = M.rinvioScelto || {};
  var inRinv = nd.modo === 'rinvio' && rsx.percorso && rsx.file === nd.file && !rsx.errore;
  var usatiX = inRinv ? (rsx.usati || []) : (fx ? (fx.usati || []) : []);
  var liberoX = inRinv ? rsx.libero : (fx ? fx.libero : 0);
  if (liberoX && DECISIONE.test(nd.campi.id.trim()) && usatiX.indexOf(parseInt(nd.campi.id.trim().substring(2), 10)) >= 0) nd.campi.id = 'D-' + liberoX;
}
function ndErrore(fx, c) {
  // i controlli della finestra (un aiuto: quelli che contano si rifanno sul registro riletto, W5): per campo il motivo, o ''
  var e = {};
  var sc = fx.scrive;
  var rs = M.rinvioScelto || {};
  var inRinvio = nd.modo === 'rinvio' && rs.percorso && rs.file === nd.file && !rs.errore;
  var usati = inRinvio ? (rs.usati || []) : (fx.usati || []);       // col registro scelto (V13) i numeri sono quelli di quel registro
  if (!DECISIONE.test(c.id.trim())) e.id = T('nd_err_id');
  else {
    var n = parseInt(c.id.trim().substring(2), 10);
    if (usati.indexOf(n) >= 0) {
      var ri = regInfo(fx);
      var rr = !inRinvio && ri.reg ? ri.reg.righe[String(n)] : undefined;
      e.id = rr !== undefined ? T('nd_err_id_riga', c.id.trim(), rr) : T('nd_err_id_usato', c.id.trim());
    }
  }
  if (!dataValida(c.data.trim())) e.data = T('nd_err_data');
  var campo = (k, max, nome) => {
    var t = senzaFineRiga(c[k]);
    if (t === null) e[k] = T('nd_err_controllo', nome);
    else if (t.length === 0) e[k] = T('nd_err_vuoto', nome);
    else if (Array.from(t).length > max) e[k] = T('nd_err_lungo', nome, max);
  };
  campo('chi', 60, T('nd_chi'));
  campo('cosa', 2000, T('nd_cosa'));
  campo('perche', 1000, T('nd_perche'));
  return e;
}
function ridisegnaDecisione() {
  var vela = $('decisione-vela');
  svuota(vela);
  if (!nd || chiaveSel() !== nd.chiave) { nd = null; vela.hidden = true; return; }
  var o = oggettoSel();
  var fx = o && M && M.ext ? M.ext[o.file] : null;
  if (!fx) { nd = null; vela.hidden = true; return; }
  vela.hidden = false;
  var sc = fx.scrive;
  // scelto il file del registro (V13) l'ID, se la persona non l'ha toccato, passa al primo libero di quel registro
  var rs1 = M.rinvioScelto || {};
  if (nd.modo === 'rinvio' && rs1.percorso && rs1.file === nd.file && !rs1.errore && rs1.libero && !nd.idToccato) nd.campi.id = 'D-' + rs1.libero;
  var box = el('div', 'dec-box modulo');
  box.setAttribute('role', 'dialog');
  box.setAttribute('aria-modal', 'true');
  box.appendChild(el('div', 'titolo', T('nd_titolo')));
  var ok = null;
  var ver = () => {
    var e = ndErrore(fx, nd.campi);
    ['id', 'data', 'chi', 'cosa', 'perche'].forEach((k) => { var x = $('nd-err-' + k); if (x) x.textContent = e[k] || ''; });
    var motivo = '';
    var rs = M.rinvioScelto || {};
    if (nd.modo === 'crea') {
      if (sc.stato === 'rifiuto') motivo = motivoScrive(sc);
    } else {
      if (!rs.percorso || rs.file !== nd.file) motivo = T('nd_rin_nessuno');
      else if (rs.errore) motivo = T('nd_rin_' + rs.errore);
    }
    var m = $('nd-motivo');
    if (m) m.textContent = motivo;
    var buono = motivo === '' && Object.keys(e).length === 0;
    if (ok) ok.disabled = !buono || nd.attesa;
  };
  var campoTesto = (k, etic, multi) => {
    var l = el('label', null, etic);
    var f = el(multi ? 'textarea' : 'input');
    f.id = 'nd-' + k;
    if (!multi) f.type = 'text';
    else f.rows = 2;
    f.value = nd.campi[k];
    f.setAttribute('spellcheck', 'false');
    f.setAttribute('autocomplete', 'off');
    f.addEventListener('input', () => { nd.campi[k] = f.value; if (k === 'id') nd.idToccato = true; ver(); });
    var er = el('div', 'campo-err');
    er.id = 'nd-err-' + k;
    l.appendChild(f);
    l.appendChild(er);
    box.appendChild(l);
  };
  campoTesto('id', T('nd_id'), false);
  campoTesto('data', T('nd_data'), false);
  campoTesto('chi', T('nd_chi'), false);
  campoTesto('cosa', T('nd_cosa'), true);
  campoTesto('perche', T('nd_perche'), true);
  var ls = el('label', null, T('nd_stato'));
  var st = el('select');
  st.id = 'nd-stato';
  [['chiuso', 'nd_s_chiuso'], ['aperto', 'nd_s_aperto'], ['incorso', 'nd_s_incorso']].forEach((x) => {
    var op = el('option', null, T(x[1]));
    op.value = x[0];
    st.appendChild(op);
  });
  st.value = nd.campi.stato;
  st.addEventListener('change', () => { nd.campi.stato = st.value; ver(); });
  ls.appendChild(st);
  box.appendChild(ls);
  // dove va la decisione (V7, U5) e, senza registro, la scelta del rinvio (V12-V18)
  var dove = el('div', 'muto piccolo');
  dove.id = 'nd-dove';
  if (nd.modo === 'rinvio') {
    var rs0 = M.rinvioScelto || {};
    dove.textContent = rs0.percorso && rs0.file === nd.file && !rs0.errore ? T('nd_dove_nuovo_rinvio', rs0.mostra) : '';
  } else if (sc.stato === 'ok') {
    dove.textContent = fx.rinvio ? T('nd_dove_rinvio', fx.reg, fx.rinvio) : T('nd_dove', fx.reg);
  } else if (sc.stato === 'crea') {
    dove.textContent = T('nd_crea_registro', sc.mostra);
  }
  box.appendChild(dove);
  if (sc.offriRinvio) {
    var sce = el('div', 'nd-scelte');
    [['crea', sc.esiste ? 'nd_aggiungi_testo' : 'nd_modo_crea'], ['rinvio', 'nd_altra']].forEach((x) => {
      var lb = el('label', 'nd-modo');
      var r = el('input');
      r.type = 'radio';
      r.name = 'nd-modo';
      r.id = 'nd-modo-' + x[0];
      r.checked = nd.modo === x[0];
      r.addEventListener('change', () => {
        if (!r.checked) return;
        nd.modo = x[0];
        // V22: passando da una scelta all'altra l'ID si ricalcola per il registro della scelta, solo se è ancora il valore proposto dall'editor
        if (!nd.idToccato) {
          var rsm = M.rinvioScelto || {};
          if (x[0] === 'crea') nd.campi.id = 'D-' + fx.libero;
          else if (rsm.percorso && rsm.file === nd.file && !rsm.errore && rsm.libero) nd.campi.id = 'D-' + rsm.libero;
        }
        ridisegnaDecisione();
      });
      lb.appendChild(r);
      lb.appendChild(el('span', null, x[0] === 'crea' ? (sc.stato === 'crea' ? T('nd_crea_registro', sc.mostra) : T('nd_u4_scelta')) : T('nd_altra')));
      sce.appendChild(lb);
    });
    box.appendChild(sce);
    if (sc.candidato) {
      var avv = el('div', 'muto piccolo', T('nd_candidato', sc.candidato.mostra));      // V21, V22: resta visibile anche con la creazione selezionata
      avv.id = 'nd-candidato';
      box.appendChild(avv);
    }
    if (nd.modo === 'rinvio') {
      var rs = M.rinvioScelto || {};
      var scelto = rs.percorso && rs.file === nd.file;
      var sceltoRiga = el('div', 'nd-scelto');
      var testoSc = el('div', 'mono piccolo', scelto ? T('nd_scelto', rs.percorso) : T('nd_nessun_file'));
      testoSc.id = 'nd-scelto';
      sceltoRiga.appendChild(testoSc);
      var sceltoBtn = pulsante('nd-scegli', scelto ? T('nd_cambia') : T('nd_scegli'), 'neutro', () => invia({azione: 'rinvio_scegli', 'file': nd.file}));
      sceltoRiga.appendChild(sceltoBtn);
      box.appendChild(sceltoRiga);
      if (scelto && !rs.errore && sc.esiste) box.appendChild(el('div', 'muto piccolo', T('nd_aggiungo')));
    }
  }
  var motivoEl = el('div', 'campo-err');
  motivoEl.id = 'nd-motivo';
  box.appendChild(motivoEl);
  var esitoEl = el('div', 'campo-err', nd.errore);
  esitoEl.id = 'nd-esito';
  box.appendChild(esitoEl);
  var rg = el('div', 'riga-btn');
  ok = pulsante('nd-ok', T('nd_ok'), 'primario', () => {
    var c = nd.campi;
    var nuova = {id: c.id.trim(), data: c.data.trim(), chi: c.chi, cosa: c.cosa, perche: c.perche, stato: c.stato,
      rinvio: nd.modo === 'rinvio' ? '1' : '', atteso: sc.dove || ''};
    // la finestra resta aperta finché non arriva l'esito: con un rifiuto (un registro cambiato, un ID preso) i campi restano com'erano (W5)
    nd.attesa = true;
    nd.errore = '';
    ok.disabled = true;
    var azione = {};
    for (var kk in nd.base) azione[kk] = nd.base[kk];
    azione.decisione = nuova.id;
    azione.nuova = nuova;
    invia(azione);
  });
  rg.appendChild(ok);
  rg.appendChild(pulsante('nd-annulla', T('annulla'), '', () => chiudiDecisione()));
  box.appendChild(rg);
  vela.appendChild(box);
  ver();
}
$('decisione-vela').addEventListener('keydown', (ev) => { if (ev.key === 'Escape') chiudiDecisione(); });
function elencoVoci(box, voci, cls) {
  var l = el('div', 'ap-elenco' + (cls ? ' ' + cls : ''));
  voci.forEach((x) => l.appendChild(el('div', null, '● ' + voceTesto(x))));
  box.appendChild(l);
}

// il riquadro «da approvare» si riduce e si riapre come il riquadro delle entità (`alberoChiuso`): un bottone, lo stato in memoria
// finché la finestra resta aperta (come `aperti` e `alberoChiuso`: nessun altro riquadro lo scrive su file, e il programma ricorda solo tema e lingua)
var approvaRidotto = false;
function ridisegnaApprova() {
  ridisegnaApprovaCorpo();
  var box = $('scheda-approva');
  if (box.hidden || box.children.length === 0) return;
  var kids = Array.prototype.slice.call(box.children);
  var b = pulsante('b-approva-riduci', T(approvaRidotto ? 'ap_riapri' : 'ap_riduci'), 'neutro mini', () => { approvaRidotto = !approvaRidotto; ridisegnaApprova(); });
  b.setAttribute('aria-expanded', approvaRidotto ? 'false' : 'true');
  b.setAttribute('aria-controls', 'scheda-approva');
  var testa = el('div', 'riga-btn ap-ridotta-testa');
  testa.appendChild(b);
  if (approvaRidotto) {
    kids.forEach((c) => { c.hidden = true; });
    testa.appendChild(el('div', 'muto piccolo', T('ap_ridotto')));
  }
  box.insertBefore(testa, box.firstChild);
}
function ridisegnaApprovaCorpo() {
  var box = $('scheda-approva');
  svuota(box);
  var o = oggettoSel();
  var chiave = chiaveSel();
  if (appr && appr.chiave !== chiave) appr = null;
  if (!o || occ()) { box.hidden = true; return; }
  if (esBlocco(o)) { ridisegnaApprovaBlocco(o, box, chiave); return; }
  var da = o.scheda.da_approvare;
  if (appr && appr.modo === 'elenco') {
    // le righe scelte che non sono più da approvare (approvate da fuori, o tolte) si perdono
    var ancora = {};
    da.forEach((x) => { ancora[x.id] = true; });
    for (var k in appr.scelte) if (!ancora[k]) delete appr.scelte[k];
  }
  var modo = appr ? appr.modo : 'elenco';
  var dip = o.scheda.dipendono || [];   // BCDD/: dichiarazioni che si approvano con l'intestazione, non caselle
  if (modo === 'elenco' && da.length === 0 && dip.length === 0) { box.hidden = true; return; }
  if (modo === 'intero' && o.scheda.intero === null) { appr = null; box.hidden = true; return; }
  box.hidden = false;
  var riga = el('div', 'riga-btn');
  var blocca = o.scheda.blocca;
  var cosaTesto = T(sel.tipo === 'entita' ? 'ap_cosa_entita' : 'ap_cosa_csc', o.nome);
  if (modo === 'riga') {
    var x1 = null;
    da.forEach((x) => { if (x.id === appr.ids[0]) x1 = x; });
    if (x1 === null) { appr = null; box.hidden = true; return; }
    box.appendChild(el('div', 'cc-testa', T(x1.genere === 'promessa' ? 'ap_testa_gar' : 'ap_testa_ass', x1.id, o.nome)));
    if (x1.frase) box.appendChild(el('div', 'cc-testo', '«' + x1.frase + '»'));
  } else if (modo === 'intero') {
    box.appendChild(el('div', 'cc-testa', T('ap_testa_intero', o.nome)));
    if (blocca.length === 0) {
      box.appendChild(el('div', 'cc-msg', T('ap_saranno')));
      elencoVoci(box, o.scheda.intero.diventano, 'ap-si');
      if (o.scheda.intero.restano.length > 0) {
        box.appendChild(el('div', 'cc-msg', T('ap_restano')));
        elencoVoci(box, o.scheda.intero.restano, 'ap-no');
      }
    }
  } else {
    box.appendChild(el('div', 'cc-testa', T('ap_da_approvare')));
    if (dip.length > 0) {
      box.appendChild(el('div', 'cc-msg ap-dip', T('ap_dipendono', dip.map((x) => { var v = voceTesto(x); return v.charAt(0).toLowerCase() + v.slice(1); }).join(', '))));
      if (da.length === 0) return;   // restano solo le dichiarazioni dell'intestazione: niente caselle, niente numero
    }
  }
  if (blocca.length > 0) {
    box.appendChild(el('div', 'cc-msg cc-err', T('ap_prima_errori')));
    var lb = el('div', 'cc-elenco');
    blocca.forEach((t) => lb.appendChild(el('div', null, '● ' + t)));
    box.appendChild(lb);
    if (modo !== 'elenco') riga.appendChild(pulsante('a-annulla', T('chiudi'), '', () => { appr = null; ridisegna(); }));
    box.appendChild(riga);
    return;
  }
  var ok;
  var rn = null;
  var aggG = null;
  var aggiorna = () => {
    if (aggG) aggG();
    if (rn) rn();
    if (!ok) return;
    var n = 0;
    for (var kk in appr.scelte) if (appr.scelte[kk]) n++;
    ok.disabled = !numeroApprovabile() || (modo === 'elenco' && n === 0) || coAttesa();      // i contrasti del blocco si chiedono prima di mostrare la conferma
  };
  if (modo === 'elenco') {
    if (!appr) appr = {chiave: chiave, modo: 'elenco', scelte: {}, ids: [], numero: ''};
    var lista = el('div', 'ap-elenco');
    da.forEach((x) => {
      var l = el('label', 'ap-voce');
      var c = el('input');
      c.type = 'checkbox';
      c.id = 'a-sel-' + x.id;
      c.checked = !!appr.scelte[x.id];
      c.addEventListener('change', () => { appr.scelte[x.id] = c.checked; aggiorna(); });
      l.appendChild(c);
      l.appendChild(el('span', null, voceTesto(x)));
      lista.appendChild(l);
    });
    box.appendChild(lista);
  }
  var scelteIds = () => {
    var ids = [];
    if (modo === 'elenco') da.forEach((x) => { if (appr.scelte[x.id]) ids.push(x.id); });
    else ids = appr.ids;
    return ids;
  };
  var gb = el('div', 'cc-msg ap-giudica');
  gb.id = 'ap-giudica';
  box.appendChild(gb);
  var scelti = () => {
    if (modo === 'intero') {
      var t = [];
      o.scheda.intero.diventano.forEach((x) => { if (x.genere === 'promessa' || x.genere === 'presupposto') t.push(x.nome); });
      return t;
    }
    return scelteIds();
  };
  var cb = el('div', 'cc-msg cc-err');          // la riga perde in un contrasto deciso e il testo non è cambiato
  cb.id = 'ap-contrasti';
  box.insertBefore(cb, box.children[2] || null);          // subito sotto il titolo, in vista anche nel riquadro che scorre
  aggG = () => {
    svuota(cb);
    var av = coAvvisi(o, scelti());
    cb.hidden = av.length === 0;
    av.forEach((a) => cb.appendChild(el('div', null, T('co_avviso', a.id, coElencoRighe(a.vincono)))));
    svuota(gb);
    var ch = dettagliChiusi(o, scelti());
    gb.hidden = ch.length === 0;
    if (ch.length === 0) return;
    gb.appendChild(el('div', null, T('ap_giudica')));
    ch.forEach((x) => gb.appendChild(el('div', 'ap-giudica-voce', '● ' + T('ap_giudica_dettaglio', x[0], x[1]))));
  };
  rn = campoNumero(box, aggiorna, {
    cosa: () => o.file + ', ' + o.nome + ': ' + (modo === 'intero' ? T('nd_cosa_intero') : scelteIds().join(', ')),
    pronto: () => modo === 'intero' || scelteIds().length > 0,
    base: () => (modo === 'intero' ? {azione: 'approva_intero', tipo: sel.tipo, nome: sel.nome} :
      {azione: 'approva_righe', tipo: sel.tipo, nome: sel.nome, righe: scelteIds()})});
  var testoOk = modo === 'elenco' ? T('ap_approva_scelte') : T('b_approva');
  ok = pulsante('a-ok', testoOk, 'primario', () => {
    var ids = [];
    if (modo === 'elenco') da.forEach((x) => { if (appr.scelte[x.id]) ids.push(x.id); });
    else ids = appr.ids;
    var numero = appr.numero.trim();
    ok.disabled = true;
    appr = null;
    if (modo === 'intero') invia({azione: 'approva_intero', tipo: sel.tipo, nome: sel.nome, decisione: numero});
    else invia({azione: 'approva_righe', tipo: sel.tipo, nome: sel.nome, decisione: numero, righe: ids});
  });
  riga.appendChild(ok);
  if (modo !== 'elenco') riga.appendChild(pulsante('a-annulla', T('annulla'), '', () => { appr = null; ridisegna(); }));
  box.appendChild(riga);
  aggiorna();
}

// ==== BCDD 1.0-beta: colorazione, forme concrete, piano di prova, profili, rapporto ====
var ling = '';                // la linguetta aperta nella scheda di un connettore: '' (il connettore) o 'bN' (N-esimo blocco legato)
function chiaveSel() { return sel ? sel.tipo + ':' + sel.nome + (sel.tipo === 'csc' && ling ? ':' + ling : '') : ''; }
function profiloDi(nome) { if (!M || !M.profili) return null; for (var i = 0; i < M.profili.length; i++) if (M.profili[i].nome === nome) return M.profili[i]; return null; }
function chiaveBlocco(b) { return b.file + ':' + b.riga; }
function bloccoSenzaCsc(k) { if (!M || !M.senza_connettore) return null; for (var i = 0; i < M.senza_connettore.length; i++) if (chiaveBlocco(M.senza_connettore[i]) === k) return M.senza_connettore[i]; return null; }
function bloccoAttivo() {
  if (!sel || sel.tipo !== 'csc' || !ling) return null;
  var c = cscDi(sel.nome);
  var i = parseInt(ling.substring(1), 10);
  return c && c.blocchi && c.blocchi[i] ? c.blocchi[i] : null;
}
function esBlocco(o) { return !!o && (o.tipo === 'BINDING' || o.tipo === 'VERIFICATION' || o.tipo === 'PROFILE'); }
function motivoBlocco(b) { return b.trovata ? '' : T('csc_non_in_cartella', b.nome); }
function titoloBlocco(b) {
  if (b.tipo === 'PROFILE') return b.nome;
  return b.tipo === 'BINDING' ? (b.nome_proprio ? T('blocco_forme_np', b.nome_proprio, b.nome) : T('blocco_forme', b.nome)) : T('blocco_piano', b.nome);
}
function tipoBlocco(b) { return b.tipo === 'PROFILE' ? T('tipo_profilo', b.versione) : T(b.tipo === 'BINDING' ? 'tipo_forme' : 'tipo_piano'); }
function statoTesto(b) { return b.stato === 'contratto' ? T('blocco_approvate') : (b.stato === 'ipotesi' ? T('blocco_da_approvare') : ''); }
function latiBlocco(b) {
  if (b.tipo === 'PROFILE') return (b.scopo ? b.scopo + ' · ' : '') + T(b.stato === 'contratto' ? 'profilo_approvato' : 'blocco_da_approvare') + ' · ' + T(b.estensioni.length === 1 ? 'profilo_una_est' : 'profilo_n_est', b.estensioni.length);
  var t = (b.trovata ? T('del_connettore', b.nome) : motivoBlocco(b)) + (b.tipo === 'BINDING' && statoTesto(b) ? ' · ' + statoTesto(b) : '');
  return t;
}
function gradoTesto(g) { return T('grado_' + g); }

// ---- A-3 (14.2): la colorazione. Stessa regola di `coloraRighe` in edmodello.nim, senza i due contesti che chiedono il file intero
// (VERIFY di un'estensione, nomi di estensione importati): qui servono per l'anteprima della casella e per le carte di Completa.
var RITIRATE = ['REFINED', 'REFINES', 'FACE', 'LINK', 'MAP', 'REFINEMENT', 'VIEW'];
function coloraTesto(testo) {
  var ris = {}, i;
  ((M && M.riservate) || []).forEach((w) => { ris[w] = true; });
  var righe = testo.split('\n'), out = [], inStr = false;
  righe.forEach((r) => {
    var segs = [], cur = '', cls = '';
    var emetti = (t, c) => { if (c !== cls) { if (cur) segs.push([cur, cls]); cur = ''; cls = c; } cur += t; };
    i = 0;
    while (i < r.length) {
      var ch = r.charAt(i);
      if (inStr) {
        var z = r.indexOf('"', i);
        if (z < 0) { emetti(r.substring(i), 'stringa'); i = r.length; } else { emetti(r.substring(i, z + 1), 'stringa'); i = z + 1; inStr = false; }
        continue;
      }
      if (ch === '"') { inStr = true; emetti('"', 'stringa'); i++; }
      else if (ch === '-' && r.charAt(i + 1) === '-') { emetti(r.substring(i), 'commento'); i = r.length; }
      else if (/[A-Za-z_]/.test(ch)) {
        var k = i;
        while (k < r.length && (/[A-Za-z0-9_]/.test(r.charAt(k)) || (r.charAt(k) === '-' && k > i && /[A-Za-z0-9_]/.test(r.charAt(k + 1) || '')))) k++;
        var w = r.substring(i, k);
        emetti(w, RITIRATE.indexOf(w) >= 0 ? 'ritirata' : (ris[w] ? 'chiave' : ''));
        i = k;
      } else if (/[0-9]/.test(ch)) {
        var n = i;
        while (n < r.length && /[0-9]/.test(r.charAt(n))) n++;
        if (r.charAt(n) === '.' && /[0-9]/.test(r.charAt(n + 1) || '')) { n++; while (n < r.length && /[0-9]/.test(r.charAt(n))) n++; }
        var u = n;
        while (u < r.length && r.charAt(u) === ' ') u++;
        var uz = u;
        while (uz < r.length && /[a-z]/.test(r.charAt(uz))) uz++;
        var un = r.substring(u, uz);
        if ((un === 's' || un === 'ms') && !(uz < r.length && /[A-Za-z0-9_]/.test(r.charAt(uz)))) n = uz;
        emetti(r.substring(i, n), 'numero');
        i = n;
      } else if ('<>+-*/^;'.indexOf(ch) >= 0) {
        var e2 = i + 1, nx = r.charAt(i + 1);
        if ((ch === '<' && (nx === '=' || nx === '>')) || (ch === '>' && nx === '=') || (ch === '-' && nx === '>')) e2 = i + 2;
        emetti(r.substring(i, e2), 'segno');
        i = e2;
      } else { emetti(ch, ''); i++; }
    }
    if (cur) segs.push([cur, cls]);
    if (segs.length === 0) segs.push(['', '']);
    out.push(segs);
  });
  return out;
}
function spanSegmenti(box, segs) {
  segs.forEach((s) => {
    if (s[1]) box.appendChild(el('span', 'hl-' + s[1], s[0]));
    else box.appendChild(document.createTextNode(s[0]));
  });
}
// A-6 (14.3.1, U5): l'ultima riga (senza commento) chiede un seguito: una delle parole o dei segni di U5
var SEGUITO_PAROLE = ['THEN', 'WITHIN', 'AND', 'OR', 'IMPLIES', 'NOT', 'IN'];
var SEGUITO_SEGNI = [':=', '->', '<=', '>=', '<>', ':', ',', '=', '<', '>', '+', '-', '*', '/', '^', ';'];
function chiedeSeguito(testo) {
  var righe = testo.split('\n'), i = righe.length - 1;
  var cs = coloraTesto(testo), ultimo = null;
  for (; i >= 0; i--) {
    var segs = cs[i].filter((s) => s[1] !== 'commento');
    var t = segs.map((s) => s[0]).join('').replace(/\s+$/, '');
    if (t.trim() !== '') { ultimo = {t: t, segs: segs}; break; }
  }
  if (!ultimo) return '';
  var graffe = 0;
  cs.forEach((segs) => segs.forEach((s) => { if (s[1] !== 'stringa' && s[1] !== 'commento') for (var k = 0; k < s[0].length; k++) { var c = s[0].charAt(k); if ('([{'.indexOf(c) >= 0) graffe++; else if (')]}'.indexOf(c) >= 0) graffe--; } }));
  var m = /([A-Za-z]+)$/.exec(ultimo.t);
  if (m && SEGUITO_PAROLE.indexOf(m[1]) >= 0 && ultimo.segs[ultimo.segs.length - 1][1] !== 'stringa') return m[1];
  for (var q = 0; q < SEGUITO_SEGNI.length; q++) if (ultimo.t.slice(-SEGUITO_SEGNI[q].length) === SEGUITO_SEGNI[q] && ultimo.segs[ultimo.segs.length - 1][1] !== 'stringa') return SEGUITO_SEGNI[q];
  if (graffe > 0) return '(';
  return '';
}

// ---- le righe della scheda: colorate, con le etichette di grado, di ripetizione, di citazione, e la marca di quelle non riconosciute
// C-13: la citazione trovata o no dai dati di check (trovata, tipo, dove, stato_blocco, motivo, nome), la frase qui
function testoCita(c) {
  if (c.trovata) {
    var s = T('cita_trovato_in', c.dove ? c.dove : T('in_questo_file'));
    if (c.tipo !== 'LEGATA') s += ', ' + T(c.stato_blocco === 'contratto' ? 'cita_stato_contratto' : (c.stato_blocco === 'ipotesi' ? 'cita_stato_ipotesi' : (c.stato_blocco === 'non_valido' ? 'cita_stato_non_valido' : 'cita_stato_senza')));
    return s;
  }
  if (c.tipo === 'IMPORT') return T('cita_non_trovato', T('cita_profilo', c.nome));
  return T('cita_non_trovato', c.motivo ? c.motivo : c.nome);
}
// ---- i riferimenti interni: in una stringa o in un commento, una parola che è un nome dichiarato nelle cartelle aperte
// (M.nomi: connettori, entità, tipi, eventi, promesse e presupposti) mostra la dichiarazione al passaggio del mouse e porta lì con un clic.
// Solo il confronto esatto sulla parola intera (con i trattini interni, come i nomi del linguaggio); mai parole comuni, mai testo come HTML.
var rifDi = null, rifIndice = null;
function rifTabella() {
  if (rifDi !== M || !rifIndice) {
    rifDi = M;
    rifIndice = Object.create(null);
    ((M && M.nomi) || []).forEach((o) => { (rifIndice[o.nome] = rifIndice[o.nome] || []).push(o); });
  }
  return rifIndice;
}
// il pezzo di testo diviso in [testo, nome|null]: nome se la parola intera è dichiarata
function rifSpezza(testo) {
  var tab = rifTabella(), out = [], i = 0, cur = '';
  var parola = (c) => /[A-Za-z0-9_]/.test(c);
  while (i < testo.length) {
    var c = testo.charAt(i);
    if (!parola(c)) { cur += c; i++; continue; }
    var k = i;
    while (k < testo.length && (parola(testo.charAt(k)) || (testo.charAt(k) === '-' && k > i && parola(testo.charAt(k + 1) || '')))) k++;
    var w = testo.substring(i, k);
    if (tab[w]) { if (cur) out.push([cur, null]); cur = ''; out.push([w, w]); } else cur += w;
    i = k;
  }
  if (cur) out.push([cur, null]);
  return out;
}
// le dichiarazioni di un nome, la più vicina per prima: stessa voce del file, stesso file, stessa cartella, le altre
function rifOrdina(nome, oggetto) {
  var l = (rifTabella()[nome] || []).slice(), cart = null;
  ((M && M.nomi) || []).forEach((o) => { if (cart === null && o.file === oggetto.file) cart = o.cartella; });
  var peso = (o) => (o.file === oggetto.file && o.blocco === oggetto.nome && o.blocco_tipo === (sel && sel.tipo === 'entita' ? 'ENTITY' : 'CSC') ? 0 : (o.file === oggetto.file ? 1 : (o.cartella === cart ? 2 : 3)));
  return l.map((o, i) => [peso(o), i, o]).sort((a, b) => a[0] - b[0] || a[1] - b[1]).map((x) => x[2]);
}
// un pezzo di testo libero: le parole che sono nomi dichiarati diventano riferimenti interni (W-20), il resto è testo
function rifPezzo(cont, testo, libero, oggetto) {
  if (!testo) return;
  if (!libero) { cont.appendChild(document.createTextNode(testo)); return; }
  rifSpezza(testo).forEach((p) => {
    if (p[1] === null) { cont.appendChild(document.createTextNode(p[0])); return; }
    var r = el('span', 'rif', p[0]);
    r.setAttribute('data-rif', p[1]);
    r.addEventListener('click', (ev) => { ev.stopPropagation(); rifNascondi(); rifVai(rifOrdina(p[1], oggetto)[0]); });
    cont.appendChild(r);
  });
}
// / : i riferimenti esterni e le decisioni di una riga li ha trovati il programma (M.ext[file].linee[riga] = [colonna, lunghezza, chiave],
// in unità di JavaScript); qui si disegnano. Dentro un riferimento esterno non si riconoscono quelli interni (R5).
function spanRiferimenti(box, segs, oggetto, n) {
  var fx = M && M.ext ? M.ext[oggetto.file] : null;
  var lista = fx && fx.linee && fx.linee[n] ? fx.linee[n].slice().sort((x, y) => x[0] - y[0]) : [];
  var pos = 0;
  segs.forEach((s) => {
    var da = pos, a = pos + s[0].length;
    pos = a;
    var libero = s[1] === 'stringa' || s[1] === 'commento';
    var mie = lista.filter((x) => x[0] >= da && x[0] + x[1] <= a);
    if (!libero && mie.length === 0) { spanSegmenti(box, [s]); return; }
    var cont = s[1] ? el('span', 'hl-' + s[1]) : box;
    var cur = da;
    mie.forEach((x) => {
      if (x[0] < cur) return;
      rifPezzo(cont, s[0].substring(cur - da, x[0] - da), libero, oggetto);
      var v = fx.voci[x[2]];
      var r = el('span', 'rife' + (v && v.ok ? '' : ' rotto'), s[0].substring(x[0] - da, x[0] + x[1] - da));
      r.setAttribute('data-ext', x[2]);
      r.addEventListener('click', (ev) => { ev.stopPropagation(); rifEsterno(r, oggetto, x[2], ev); });
      cont.appendChild(r);
      cur = x[0] + x[1];
    });
    rifPezzo(cont, s[0].substring(cur - da), libero, oggetto);
    if (cont !== box) box.appendChild(cont);
  });
}
function rifVai(d) {
  if (!d) return;
  var qui = sel && ((d.blocco_tipo === 'ENTITY' && sel.tipo === 'entita') || (d.blocco_tipo === 'CSC' && sel.tipo === 'csc')) && sel.nome === d.blocco;
  if (!qui) {
    chiudiModulo();
    if (d.blocco_tipo === 'ENTITY') scegliEntita(d.blocco, null); else scegliCsc(d.blocco);
  }
  portaARiga(d.riga);
}
var rifMax = 4;
function rifFinestrella(nome, oggetto, ev) {
  var tip = $('rif-tip');
  svuota(tip);
  tip.classList.remove('nota-tip');
  var l = rifOrdina(nome, oggetto);
  var piu = M.cartelle && M.cartelle.length > 1;
  l.slice(0, rifMax).forEach((d) => {
    var box = el('div', 'rif-voce');
    box.appendChild(el('div', 'rif-testa', T('rif_testa', T('rif_tipo_' + d.genere), d.nome, d.blocco, d.file + (piu && d.cartella ? ' · ' + etichetta(d.cartella) : ''))));
    if (d.testo) box.appendChild(el('div', 'rif-testo', d.testo));
    tip.appendChild(box);
  });
  if (l.length > rifMax) tip.appendChild(el('div', 'rif-testa', (l.length - rifMax === 1 ? T('rif_altra') : T('rif_altre', l.length - rifMax))));
  tip.hidden = false;
  var w = tip.offsetWidth, h = tip.offsetHeight;
  var x = ev.clientX + 12, y = ev.clientY + 18;
  if (x + w > window.innerWidth - 8) x = Math.max(8, window.innerWidth - w - 8);
  if (y + h > window.innerHeight - 8) y = Math.max(8, ev.clientY - h - 10);
  tip.style.left = x + 'px';
  tip.style.top = y + 'px';
}
var rifFissa = false;
function rifNascondi() { var t = $('rif-tip'); if (t) { t.hidden = true; t.classList.remove('fissa'); t.classList.remove('nota-tip'); } rifFissa = false; }
// ---- i riferimenti a documenti esterni: la resa minima del testo mostrato (T6) e la finestrella (E2, E3)
// Resa: `**x**` in grassetto, `x` in carattere di codice, [t](u) come t, il resto com'è; sempre testo (T7), mai HTML.
function rifInline(box, testo) {
  var re = /\*\*([^*]+)\*\*|`([^`]+)`|\[([^\]]*)\]\([^)]*\)/g, cur = 0, m;
  var aggiungi = (t, tag) => {
    if (!t) return;
    box.appendChild(tag ? el(tag, null, t) : document.createTextNode(t));
  };
  while ((m = re.exec(testo)) !== null) {
    aggiungi(testo.substring(cur, m.index), null);
    if (m[1] !== undefined) { var b = el('b'); rifInline(b, m[1]); box.appendChild(b); }
    else if (m[2] !== undefined) aggiungi(m[2], 'code');
    else aggiungi(m[3], null);
    cur = m.index + m[0].length;
  }
  aggiungi(testo.substring(cur), null);
}
function rifResa(box, testo) {
  testo.split('\n').forEach((r) => {
    var d = el('div', /^\s*\|/.test(r) ? 'rif-riga rif-tab' : 'rif-riga');
    if (r === '') d.textContent = ' ';
    else rifInline(d, r);
    box.appendChild(d);
  });
}
function rifMotivo(v) {
  var a = v.a, b = v.b;
  switch (v.cod) {
    case 'RF-1': return T('rf1', a);
    case 'RF-2': return T('rf2', a);
    case 'RF-3': return T('rf3', a);
    case 'RF-4': return T('rf4', a, b);
    case 'RF-5': return T('rf5', a, b);
    case 'RF-6': return T('rf6', T('rf6_' + a, b));
    case 'RF-7': return T('rf7', 'D-' + v.num, a);
    case 'RF-8': return T('rf8', a, b);          // il file e fino a dove si è cercato
    case 'RF-13': return T('rf13', a, T('rf13_' + b));
    case 'RF-9': return T('rf9', a);
    case 'RF-10': return T('rf10', a, b);
    case 'RF-11': return T('rf11', T('rf11_' + a), b);
    case 'RF-12': return T('rf12', a, b);
  }
  return v.cod;
}
function rifVoceEsterna(tip, v, fissa, oggetto, chiave) {
  var box = el('div', 'rif-voce');
  if (!v) return;
  if (!v.ok) {
    box.appendChild(el('div', 'rif-testa rif-rotto', T('rife_rotto', v.cod)));
    box.appendChild(el('div', 'rif-testo', rifMotivo(v)));
  } else if (v.t === 'dec') {
    box.appendChild(el('div', 'rif-testa', T('rife_dec_testa', 'D-' + v.num, v.reg) + (v.rinvio ? ' ' + T('rife_dec_rinvio', v.rinvio) : '')));
    var cd = el('div', 'rif-testo');
    rifResa(cd, v.testo);
    box.appendChild(cd);
    if (v.oltre) box.appendChild(el('div', 'rif-testa', '…'));
    if (v.volte > 1) box.appendChild(el('div', 'rif-testa', T('rife_dec_volte', 'D-' + v.num, v.volte)));
    // K6: dove è citata la decisione nelle cartelle aperte
    var fxu = M && M.ext ? M.ext[oggetto.file] : null;
    usiScrivi(box, usiDi(fxu, v.num), 'D-' + v.num, 1, Array.from(v.testo).length);
  } else if (v.t === 'url') {
    box.appendChild(el('div', 'rif-testa', T('rife_url_testa', v.eti)));
    box.appendChild(el('div', 'rif-testo', v.dest));
    if (fissa) box.appendChild(pulsante('rife-apri', T('rife_apri_browser'), 'mini', () => { invia({azione: 'apri_rif', 'file': oggetto.file, chiave: chiave}); }));
  } else {
    box.appendChild(el('div', 'rif-testa', T('rife_testa', v.eti, v.dest, v.riga)));
    if (v.testo) {
      var ct = el('div', 'rif-testo');
      rifResa(ct, v.testo);
      box.appendChild(ct);
    }
    if (v.oltre) box.appendChild(el('div', 'rif-testa', T('rife_continua', v.nomefile, v.oltre)));
    if (fissa) box.appendChild(pulsante('rife-apri', T('rife_apri_file'), 'mini', () => { invia({azione: 'apri_rif', 'file': oggetto.file, chiave: chiave}); }));
  }
  tip.appendChild(box);
}
function rifPosiziona(tip, ev) {
  tip.hidden = false;
  var w = tip.offsetWidth, h = tip.offsetHeight;
  var x = ev.clientX + 12, y = ev.clientY + 18;
  if (x + w > window.innerWidth - 8) x = Math.max(8, window.innerWidth - w - 8);
  if (y + h > window.innerHeight - 8) y = Math.max(8, ev.clientY - h - 10);
  tip.style.left = x + 'px';
  tip.style.top = y + 'px';
}
function rifEsternaFinestrella(chiave, oggetto, ev, fissa) {
  var fx = M && M.ext ? M.ext[oggetto.file] : null;
  if (!fx) return;
  var tip = $('rif-tip');
  svuota(tip);
  rifVoceEsterna(tip, fx.voci[chiave], fissa, oggetto, chiave);
  tip.classList.remove('nota-tip');
  tip.classList.toggle('fissa', fissa);
  rifFissa = fissa;
  rifPosiziona(tip, ev);
}
// il clic: la finestrella resta aperta, con il pulsante che apre il file o l'indirizzo (E3); si chiude con un clic fuori o con Esc
function rifEsterno(r, oggetto, chiave, ev) { rifEsternaFinestrella(chiave, oggetto, ev, true); }
document.addEventListener('click', (ev) => { if (rifFissa && !$('rif-tip').contains(ev.target)) rifNascondi(); });
document.addEventListener('keydown', (ev) => { if (rifFissa && ev.key === 'Escape') rifNascondi(); });
// una sola coppia di ascoltatori sul riquadro della scheda (le righe si rifanno a ogni disegno); niente timer
$('scheda-righe').addEventListener('mouseover', (ev) => {
  if (rifFissa) return;
  var r = ev.target.closest ? ev.target.closest('.rif, .rife, .nota-et') : null;
  if (!r) { rifNascondi(); return; }
  var o = oggettoSel();
  if (!o) return;
  if (r.classList.contains('nota-et')) notaFinestrella(r.getAttribute('data-nota'), o, ev, false);
  else if (r.classList.contains('rife')) rifEsternaFinestrella(r.getAttribute('data-ext'), o, ev, false);
  else rifFinestrella(r.getAttribute('data-rif'), o, ev);
});
$('scheda-righe').addEventListener('mouseleave', () => { if (!rifFissa) rifNascondi(); });
// E7: «link rotti: N» per il file della scheda; il clic porta al primo che la scheda mostra
function ridisegnaRotti(oggetto) {
  var b = $('scheda-rotti');
  var fx = oggetto && M && M.ext ? M.ext[oggetto.file] : null;
  var n = fx && fx.rotti ? fx.rotti.length : 0;
  b.hidden = n === 0;
  b.textContent = n === 0 ? '' : T('rotti_n', n);
  b.title = n === 0 ? '' : T('rotti_aiuto');
  b.onclick = () => {
    var primo = null;
    if (fx) fx.rotti.forEach((x) => { if (primo === null && document.querySelector('#scheda-righe [data-id="r-' + x + '"]')) primo = x; });
    if (primo !== null) portaARiga(primo);
  };
}
// ---- : le note di riscontro col codice. Le ha controllate il programma (M.note[file]); qui si disegnano, sempre come testo (ED15).
var schedaNote = null;       // le note della scheda mostrata: {righe: {n: [note]}, bordo: {n: true}, elenco, fuori: [voci], nf}
var NOTE_ORDINE = ['smentita', 'incompleta', 'prova_non_trovata', 'superata', 'non_verificabile', 'confermata'];   // ED8: l'ordine di importanza; orfana e non_valida non hanno riga
function noteScheda(oggetto) {
  var r = {righe: {}, bordo: {}, elenco: [], fuori: [], nf: null};
  var fx = oggetto && M && M.note ? M.note[oggetto.file] : null;
  if (!fx || !oggetto.scheda) return r;
  r.nf = fx;
  var righe = {};
  oggetto.scheda.righe.forEach((x) => { righe[x.n] = true; });
  fx.note.forEach((n) => {
    if (NOTE_ORDINE.indexOf(n.stato) >= 0 && n.da > 0 && righe[n.da]) {
      if (!r.righe[n.da]) r.righe[n.da] = [];
      r.righe[n.da].push(n);
      r.elenco.push(n);
      if (n.stato === 'smentita' || n.stato === 'incompleta') for (var k = n.da; k <= n.a; k++) r.bordo[k] = true;
    }
  });
  var ordina = (a, b) => (NOTE_ORDINE.indexOf(a.stato) - NOTE_ORDINE.indexOf(b.stato)) || (a.indice - b.indice);
  r.elenco.sort(ordina);
  Object.keys(r.righe).forEach((k) => r.righe[k].sort(ordina));
  // ED18: ciò che non si lega a una riga sta nella scheda del primo blocco del file
  if (fx.primo > 0 && righe[fx.primo]) {
    if (fx.avviso) r.fuori.push(fx.avviso);
    if (fx.troppe) r.fuori.push(fx.troppe);
    fx.note.forEach((n) => { if (NOTE_ORDINE.indexOf(n.stato) < 0 || n.da <= 0) r.fuori.push(T('nota_n', n.indice, n.motivoStato)); });
  }
  return r;
}
function notaEtichetta(lista, oggetto) {
  var prima = lista[0];
  var e = el('span', 'et nota-et n-' + prima.stato, T('nota_stato_' + prima.stato) + (lista.length > 1 ? ' +' + (lista.length - 1) : ''));
  e.setAttribute('data-nota', String(prima.da));
  e.addEventListener('click', (ev) => { ev.stopPropagation(); notaFinestrella(String(prima.da), oggetto, ev, true); });
  return e;
}
function notaTitolo(n) {
  return T('nota_stato_' + n.stato) + (n.esito && n.esito !== n.stato ? ' ' + T('nota_dice', T('nota_stato_' + n.esito)) : '');
}
function notaVoce(tip, n, fissa, oggetto) {
  var box = el('div', 'rif-voce');
  box.appendChild(el('div', 'rif-testa', notaTitolo(n)));
  box.appendChild(el('div', 'rif-testa', n.fonte + ' · ' + n.data));
  box.appendChild(el('div', 'rif-testo', n.motivo));
  if (n.proposta) box.appendChild(el('div', 'rif-testo', T('nota_proposta', n.proposta)));
  n.prove.forEach((p, k) => {
    box.appendChild(el('div', 'rif-testa nota-cod', p.file + ':' + p.riga));
    if (p.trovata) {
      box.appendChild(el('div', 'rif-testa', T('nota_trovata_alla', p.rigaTrovata)));
      var cx = el('div', 'nota-ctx');
      p.contesto.forEach((c) => cx.appendChild(el('div', c.n === p.rigaTrovata ? 'evid' : null, c.n + '  ' + c.testo)));
      box.appendChild(cx);
    } else box.appendChild(el('div', 'rif-testo rif-rotto', p.motivo));
    if (fissa && p.apribile) {
      var b = pulsante('nota-apri-' + n.indice + '-' + (k + 1), T('nota_apri'), 'mini', () => { invia({azione: 'apri_nota', 'file': oggetto.file, nota: String(n.indice), prova: String(k + 1)}); });
      box.appendChild(b);
    }
  });
  if (!n.haTestoCsc) box.appendChild(el('div', 'rif-testa', T('nota_senza_testo')));
  tip.appendChild(box);
}
// ED12-ED13: la finestrella delle note di una riga (la stessa dei riferimenti): al passaggio del mouse, al clic resta fissa con «Apri il file»
function notaFinestrella(riga, oggetto, ev, fissa) {
  var lista = schedaNote && schedaNote.righe[riga] ? schedaNote.righe[riga] : null;
  if (!lista) return;
  var tip = $('rif-tip');
  svuota(tip);
  lista.slice(0, 4).forEach((n) => notaVoce(tip, n, fissa, oggetto));
  if (lista.length > 4) tip.appendChild(el('div', 'rif-testa', T(lista.length - 4 === 1 ? 'nota_altre_una' : 'nota_altre', lista.length - 4)));
  tip.appendChild(el('div', 'rif-testa riq-sotto', T('nota_controllata')));
  tip.classList.add('nota-tip');          // larghezza fissa: la misura di rifPosiziona non cambia dopo lo spostamento a destra
  tip.classList.toggle('fissa', fissa);
  rifFissa = fissa;
  rifPosiziona(tip, ev);
}
// ED19: «note: S smentite, I incomplete, R da rivedere» per la scheda; il clic porta al riquadro
function noteConteggi(sn) {
  var c = {s: 0, i: 0, r: 0};
  sn.elenco.forEach((n) => { if (n.stato === 'smentita') c.s++; else if (n.stato === 'incompleta') c.i++; else if (n.stato === 'prova_non_trovata' || n.stato === 'superata') c.r++; });
  if (sn.nf) sn.nf.note.forEach((n) => { if (NOTE_ORDINE.indexOf(n.stato) < 0 || n.da <= 0) { if (sn.fuori.length > 0) c.r++; } });
  return c;
}
function ridisegnaNoteContatore() {
  var b = $('scheda-note');
  var c = noteConteggi(schedaNote);
  var parti = [];
  if (c.s > 0) parti.push(T(c.s === 1 ? 'nota_smentite_una' : 'nota_smentite', c.s));
  if (c.i > 0) parti.push(T(c.i === 1 ? 'nota_incomplete_una' : 'nota_incomplete', c.i));
  if (c.r > 0) parti.push(T(c.r === 1 ? 'nota_da_rivedere_una' : 'nota_da_rivedere', c.r));
  b.hidden = parti.length === 0;
  b.textContent = parti.length === 0 ? '' : T('nota_contatore', parti.join(', '));
  b.title = parti.length === 0 ? '' : T('nota_aiuto');
  b.onclick = () => { var q = $('rq-note'); if (q && q.scrollIntoView) q.scrollIntoView({block: 'nearest'}); };
}
// ED17, ED18: il riquadro «Note di riscontro (N)» sotto le righe, neutro; le note non legate a una riga in un secondo gruppo
function riquadroNote(o) {
  if (!schedaNote || (schedaNote.elenco.length === 0 && schedaNote.fuori.length === 0)) return null;
  var q = el('div', 'riq riq-note');
  q.id = 'rq-note';
  if (schedaNote.elenco.length > 0) {
    q.appendChild(el('div', 'riq-titolo', T('nota_titolo', schedaNote.elenco.length)));
    schedaNote.elenco.forEach((n) => {
      var d = el('div', 'riq-voce riq-clic');
      d.setAttribute('data-id', 'nota-' + n.indice);
      d.appendChild(el('span', 'nota-eti n-' + n.stato, T('nota_stato_' + n.stato)));
      d.appendChild(document.createTextNode((n.id ? n.id : T('nota_intestazione')) + ' · ' + n.motivo.split('\n')[0] + ' · ' + n.fonte + ' · ' + n.data));
      d.addEventListener('click', (ev) => {
        ev.stopPropagation();
        portaARiga(n.da);
        var et = document.querySelector('#scheda-righe [data-id="r-' + n.da + '"] .nota-et');
        var rc = et ? et.getBoundingClientRect() : d.getBoundingClientRect();
        notaFinestrella(String(n.da), o, {clientX: Math.round(rc.left), clientY: Math.round(rc.bottom)}, true);
      });
      q.appendChild(d);
    });
  }
  if (schedaNote.fuori.length > 0) {
    q.appendChild(el('div', 'riq-titolo', T('nota_da_sistemare', schedaNote.fuori.length)));
    schedaNote.fuori.forEach((t) => q.appendChild(el('div', 'riq-voce', t)));
  }
  return q;
}
function creaRiga(oggetto, r) {
  var cl = r.colore === 'verde' ? 'verde' : (r.colore === 'giallo' ? 'ipo' : (r.colore === 'rosso' ? 'rosso' : ''));
  var rd = el('div', cl + (r.g >= 0 || r.nota ? ' riga-cl' : '') + (r.nonric !== undefined ? ' nonric' : '') + (r.ripetuto ? ' ripetuto' : '') + (schedaNote && schedaNote.bordo[r.n] ? ' nota-bordo' : ''));
  if (r.seg) spanRiferimenti(rd, r.seg, oggetto, r.n);
  else rd.appendChild(document.createTextNode(r.testo === '' ? ' ' : r.testo));
  rd.setAttribute('data-id', 'r-' + r.n);
  if (r.approvata) rd.appendChild(el('span', 'et', T('et_approvata', r.approvata)));
  if (r.grado) rd.appendChild(el('span', 'et grado', gradoTesto(r.grado)));
  if (r.ripete) rd.appendChild(el('span', 'et rip', r.ripete.sempre ? T('rip_sempre', r.ripete.ogni) : T('rip_volte', r.ripete.da, r.ripete.a, r.ripete.ogni)));
  if (r.cita) rd.appendChild(el('span', 'et cita' + (r.cita.trovata ? '' : ' manca'), testoCita(r.cita)));
  if (schedaNote && schedaNote.righe[r.n]) rd.appendChild(notaEtichetta(schedaNote.righe[r.n], oggetto));
  if (r.nonric !== undefined) rd.appendChild(el('div', 'nonric-nota', r.nonric ? T('nonric_nota_motivo', r.nonric) : T('nonric_nota')));
  if (r.g >= 0 || r.nota || r.nonric !== undefined) rd.addEventListener('click', () => clicRiga(oggetto, r));
  return rd;
}
// portare alla riga di una voce di un riquadro: la riga si evidenzia (fino al prossimo ridisegno) e si porta in vista
function portaARighe(righe) {
  var l = document.querySelectorAll('#scheda-righe .evidenza');
  for (var i = 0; i < l.length; i++) l[i].classList.remove('evidenza');
  var primo = null;
  righe.forEach((n) => {
    var e = document.querySelector('#scheda-righe [data-id="r-' + n + '"]');
    if (!e) return;
    e.classList.add('evidenza');
    if (primo === null) primo = e;
  });
  if (primo && primo.scrollIntoView) primo.scrollIntoView({block: 'nearest'});
}
function portaARiga(n) { portaARighe([n]); }
// le righe di una promessa o di un presupposto (dalla prima all'ultima), dalle mappe `ids` e `ids_a` della scheda
function righeDiId(s, id) {
  var r = [];
  if (!s.ids || s.ids[id] === undefined) return r;
  var a = s.ids[id], z = s.ids_a && s.ids_a[id] !== undefined ? s.ids_a[id] : a;
  for (var k = a; k <= z; k++) r.push(k);
  return r;
}
// una voce di «Da giudicare» con le parole dell'interfaccia: il riferimento a ciò che si giudica viene dall'inizio della voce di bcdd (nomi, non parole della lingua)
var VOCE_DETTAGLIO = /^(GUARANTEE|ASSUME) (\S+) DETAILS (\S+):/;
var VOCE_ESTENSIONE = /^EXTENSION (\S+):/;
function voceGiudicare(v, s) {
  var m = VOCE_DETTAGLIO.exec(v.voce || '');
  if (m) return {testo: T('dg_dettaglio', m[2], m[3]), aiuto: T('dg_dettaglio_aiuto', m[2], m[3]), righe: righeDiId(s, m[2]).concat(righeDiId(s, m[3]))};
  m = VOCE_ESTENSIONE.exec(v.voce || '');
  if (m) {
    var k = /REDUCES TO/.test(v.voce) ? 'dg_ext_riduzione' : (/MEANING/.test(v.voce) ? 'dg_ext_meaning' : 'dg_ext_senza_riduzione');
    return {testo: T(k, m[1]), aiuto: T('dg_ext_aiuto'), righe: [v.riga]};
  }
  return {testo: T('riga_n_msg', v.riga, v.voce), aiuto: '', righe: [v.riga]};
}
// O-6: le voci di dettaglio che l'approvazione chiude: tutte e due le righe approvate dopo, e almeno una fra le scelte
function dettagliChiusi(o, scelti) {
  var pend = {}, chiusi = [];
  o.scheda.da_approvare.forEach((x) => { pend[x.id] = true; });
  (o.scheda.da_giudicare || []).forEach((v) => {
    var m = VOCE_DETTAGLIO.exec(v.voce || '');
    if (!m) return;
    var a = m[2], b = m[3];
    var resta = (id) => !!pend[id] && scelti.indexOf(id) < 0;
    if (!resta(a) && !resta(b) && (scelti.indexOf(a) >= 0 || scelti.indexOf(b) >= 0)) chiusi.push([a, b]);
  });
  return chiusi;
}

// ---- le linguette del connettore: il connettore, le sue forme concrete, il suo piano di prova
function ridisegnaLinguette(c) {
  var box = $('scheda-linguette');
  svuota(box);
  var bl = c && c.blocchi ? c.blocchi : [];
  if (!c || bl.length === 0) { box.hidden = true; ling = ''; return; }
  if (ling && !bl[parseInt(ling.substring(1), 10)]) ling = '';
  box.hidden = false;
  var g = el('div', 'gruppo');
  g.setAttribute('role', 'tablist');
  var voci = [['', T('ling_connettore')]];
  bl.forEach((b, i) => voci.push(['b' + i, b.tipo === 'BINDING' ? (b.nome_proprio ? T('ling_forme_np', b.nome_proprio) : T('tipo_forme')) : T('tipo_piano')]));
  voci.forEach((v) => {
    var t = el('button', 'tab' + (ling === v[0] ? ' on' : ''), v[1]);
    t.id = 'lg-' + (v[0] || 'c');
    t.type = 'button';
    t.setAttribute('role', 'tab');
    t.setAttribute('aria-selected', ling === v[0] ? 'true' : 'false');
    t.addEventListener('click', () => { ling = v[0]; ridisegna(); });
    g.appendChild(t);
  });
  box.appendChild(g);
}

// ---- A-11 (14.5): i riquadri delle sezioni 12-15, neutri, nel posto della cosa a cui si riferiscono
function riquadro(titolo, id) {
  var b = el('div', 'riq');
  b.id = id;
  b.appendChild(el('div', 'riq-titolo', titolo));
  return b;
}
function vociRiga(box, voci) { voci.forEach((t) => box.appendChild(el('div', 'riq-voce', t))); }
function ridisegnaRapporto(o) {
  var box = $('scheda-rapporto');
  svuota(box);
  box.hidden = true;
  if (!o) return;
  var aggiungi = (b) => { box.appendChild(b); box.hidden = false; };
  if (o.tipo === 'BINDING') {
    var q = riquadro(T('rq_senza_forma'), 'rq-forme');
    if (!o.trovata) q.appendChild(el('div', 'riq-voce', T('rq_conn_non_trovato_el')));
    else if (o.senza_forma.length === 0) q.appendChild(el('div', 'riq-voce', T('rq_ogni_el')));
    else vociRiga(q, [T('rq_senza_forma_elenco', o.senza_forma.join(', '))]);
    q.removeChild(q.firstChild);
    aggiungi(q);
  } else if (o.tipo === 'VERIFICATION') {
    var qc = riquadro(T('rq_copertura'), 'rq-copertura');
    qc.removeChild(qc.firstChild);
    if (!o.copertura.csc_trovata) qc.appendChild(el('div', 'riq-voce', T('rq_conn_non_trovato_cop')));
    else {
      // C-6: i mezzi e le promesse non eseguite arrivano come dati (copertura.mezzi, copertura.non_eseguite); le frasi si compongono qui
      var riga13 = (testa, ids) => {
        var d = el('div', 'riq-voce');
        d.appendChild(document.createTextNode(testa));
        if (ids.length === 0) d.appendChild(document.createTextNode(T('nessuna_parola')));
        else ids.forEach((id, k) => {
          if (k > 0) d.appendChild(document.createTextNode(', '));
          var bt = el('button', 'btn neutro mini riq-nome', id);
          bt.type = 'button';
          bt.setAttribute('data-id', 'cp-' + id);
          bt.addEventListener('click', () => {
            var c = cscDi(o.nome);
            ling = '';
            ridisegna();
            if (c && c.scheda.ids && c.scheda.ids[id]) portaARiga(c.scheda.ids[id]);
          });
          d.appendChild(bt);
        });
        qc.appendChild(d);
      };
      o.copertura.mezzi.forEach((mz) => riga13(T('cop_osserva', mz.nome), mz.promesse));
      riga13(T('cop_non_eseguite'), o.copertura.non_eseguite);
    }
    aggiungi(qc);
  }
  if (o.tipo === 'PROFILE' && o.estensioni.length > 0) {
    // O-3 (14.7): «specie» per KIND e «livello dell'estensione» per LEVEL, solo come etichette; il testo dei campi è colorato
    var qe = riquadro(T('rq_estensioni', o.estensioni.length), 'rq-estensioni');
    o.estensioni.forEach((e) => {
      var carta = el('div', 'riq-ext');
      var th = el('div', 'riq-voce');
      th.appendChild(el('strong', null, e.nome));
      th.appendChild(document.createTextNode(T('rq_est_dettagli', e.kind, e.level, e.riduzione ? T('rq_est_forma_estesa') : '')));
      carta.appendChild(th);
      var cod = el('div', 'codice');
      var cs = coloraTesto(e.campi.map((c) => c.testo).join('\n'));
      e.campi.forEach((c, k) => { var d = el('div'); spanSegmenti(d, cs[k]); cod.appendChild(d); });
      carta.appendChild(cod);
      qe.appendChild(carta);
    });
    aggiungi(qe);
  }
  var s = o.scheda;
  if (s && s.da_giudicare && s.da_giudicare.length > 0) {
    var qg = riquadro(T('rq_giudicare', s.da_giudicare.length), 'rq-giudicare');
    s.da_giudicare.forEach((v, ix) => {
      var g = voceGiudicare(v, s);
      var d = el('div', 'riq-voce riq-clic');
      d.id = 'dg-' + ix;
      d.appendChild(el('div', 'riq-testo', g.testo));
      if (g.aiuto) d.appendChild(el('div', 'riq-aiuto', g.aiuto));
      d.addEventListener('click', () => portaARighe(g.righe));
      qg.appendChild(d);
    });
    aggiungi(qg);
  }
  var qn2 = riquadroNote(o);
  if (qn2) aggiungi(qn2);
  if (s && s.non_eseguiti && s.non_eseguiti.length > 0 && !esBlocco(o)) {
    var qn = riquadro(T('rq_non_eseguiti', T('sez_non_eseguiti'), s.non_eseguiti.length), 'rq-non-eseguiti');
    s.non_eseguiti.forEach((v) => qn.appendChild(el('div', 'riq-voce', T(v.righe.length === 1 ? 'ne_riga' : 'ne_righe', v.nome, v.righe.join(', ')))));
    aggiungi(qn);
  }
}
// «formule non valutate» accanto a «nessun errore» (14.5, esiti onesti): solo per ciò che la scheda scelta mostra
function formuleNonValutate() {
  var o = oggettoSel();
  return !!(o && o.scheda && o.scheda.non_eseguiti && o.scheda.non_eseguiti.length > 0);
}

// ---- le azioni delle schede dei blocchi
function preparaModuloBlocco(titolo) {
  chiudiModulo();
  var m = $('scheda-modulo');
  svuota(m);
  notaScheda('');
  m.hidden = false;
  m.className = 'modulo';
  moduloScheda = {tipo: sel ? sel.tipo : '', nome: sel ? sel.nome : ''};
  if (titolo) m.appendChild(el('div', 'titolo', titolo));
  return m;
}
function vNomeBlocco(altri) {
  return (s) => {
    var t = s.trim();
    if (!NOME.test(t)) return T('nome_blocco_err');
    if (M.riservate.indexOf(t) >= 0) return T('parola_linguaggio');
    if (altri.indexOf(t) >= 0) return T('nome_esiste_altro');
    return '';
  };
}
function rigaDi(o, n) { for (var i = 0; i < o.scheda.righe.length; i++) if (o.scheda.righe[i].n === n) return o.scheda.righe[i]; return null; }
// scrive UNA riga in un blocco: nuova (dopo l'ultima riga dello stesso genere, o prima di END) o al posto di quella cliccata
function scriviRigaBlocco(o, esistente, ultimaDelGenere, testo) {
  var ra, da, prima, nuovo;
  if (esistente) { da = esistente.n; prima = esistente.testo; nuovo = testo; }
  else if (ultimaDelGenere) { da = ultimaDelGenere; prima = rigaDi(o, da).testo; nuovo = prima + '\n' + testo; }
  else { da = o.a; ra = rigaDi(o, da); if (!ra) return; prima = ra.testo; nuovo = testo + '\n' + prima; }
  chiudiScheda();
  invia({azione: 'blocco_scrivi', 'file': o.file, da: String(da), a: String(da), prima: prima, testo: nuovo});
}
function elementiOpz(o, soloSenza) {
  var senza = o.elementi.filter((e) => e.senza_forma), altri = o.elementi.filter((e) => !e.senza_forma);
  return (soloSenza ? senza : senza.concat(altri));
}
function apriFormaConcreta(o, esistente) {
  var m = preparaModuloBlocco(esistente ? T('fc_di', esistente.elemento) : T('fc_nuova', o.nome));
  var opz = elementiOpz(o).map((e) => [e.nome, e.senza_forma ? T('senza_forma_opz', e.nome) : e.nome]);
  if (opz.length === 0) { m.appendChild(el('div', 'cc-msg', T('nessun_elemento_fc'))); m.appendChild(pulsante('f-annulla', T('chiudi'), '', () => chiudiScheda())); return; }
  var se = scelta(m, 'f-elemento', T('f_elemento'), opz);
  if (esistente) se.value = esistente.elemento;
  var cf = campoV(m, 'f-frase', T('f_cosa_si_vede'), esistente ? esistente.frase : '', vFrase(400, false));
  var riga = el('div', 'riga-btn');
  riga.appendChild(pulsante('f-ok', T('salva'), 'primario', () => {
    if (!cf.verifica()) return;
    var testo = '  BIND ' + se.value + ': VERBAL "' + cf.campo.value.trim() + '"';
    var ult = 0;
    o.righe_forma.forEach((r) => { ult = Math.max(ult, r.n); });
    scriviRigaBlocco(o, esistente ? rigaDi(o, esistente.n) : null, ult, testo);
  }));
  riga.appendChild(pulsante('f-annulla', T('annulla'), '', () => chiudiScheda()));
  m.appendChild(riga);
}
function apriMezzo(o, esistente) {
  var m = preparaModuloBlocco(esistente ? T('mezzo_titolo', esistente.nome) : T('mezzo_nuovo', o.nome));
  var altri = o.righe_forma.filter((r) => !esistente || r.n !== esistente.n).map((r) => r.nome);
  var cn = campoV(m, 'f-nome', T('f_nome'), esistente ? esistente.nome : '', vNomeBlocco(altri));
  m.appendChild(el('div', 'cc-eti', T('f_cosa_osserva')));
  var lista = el('div', 'ap-elenco');
  var caselle = [];
  o.elementi.forEach((e) => {
    var l = el('label', 'ap-voce');
    var c = el('input');
    c.type = 'checkbox';
    c.id = 'f-oss-' + e.nome;
    c.checked = !!esistente && esistente.osserva.indexOf(e.nome) >= 0;
    l.appendChild(c);
    l.appendChild(el('span', null, e.nome));
    lista.appendChild(l);
    caselle.push([e.nome, c]);
  });
  m.appendChild(lista);
  var eo = el('div', 'campo-err');
  eo.id = 'e-f-osserva';
  m.appendChild(eo);
  var cr = campoV(m, 'f-risoluzione', T('f_risoluzione'), esistente ? esistente.risoluzione : '', (v) => /^[0-9]+(\.[0-9]+)?$/.test(v.trim()) && parseFloat(v) > 0 ? '' : T('v_risoluzione'));
  var su = scelta(m, 'f-unita-r', T('f_unita_risoluzione'), [['s', T('secondi')], ['ms', T('millisecondi')]]);
  if (esistente && esistente.unita) su.value = esistente.unita;
  var us = scelta(m, 'f-usando', T('f_con_forme'), [['', T('nessuna_parola')]].concat(o.binding_nomi.map((n) => [n, n])));
  if (esistente && esistente.usando) us.value = esistente.usando;
  var riga = el('div', 'riga-btn');
  riga.appendChild(pulsante('f-ok', T('salva'), 'primario', () => {
    var a1 = cn.verifica(), a2 = cr.verifica();
    var oss = caselle.filter((x) => x[1].checked).map((x) => x[0]);
    eo.textContent = oss.length === 0 ? T('v_almeno_un_elemento') : '';
    if (!a1 || !a2 || oss.length === 0) return;
    var testo = '  MEANS ' + cn.campo.value.trim() + ' OBSERVES ' + oss.join(', ') + ' RESOLUTION ' + cr.campo.value.trim() + ' ' + su.value + (us.value ? ' USING ' + us.value : '');
    var ult = 0;
    o.righe_forma.forEach((r) => { ult = Math.max(ult, r.n); });
    scriviRigaBlocco(o, esistente ? rigaDi(o, esistente.n) : null, ult, testo);
  }));
  riga.appendChild(pulsante('f-annulla', T('annulla'), '', () => chiudiScheda()));
  m.appendChild(riga);
}
function apriNuoveForme(cscNome) {
  var c = cscDi(cscNome);
  if (!c) return;
  var m = preparaModuloBlocco(T('nuove_forme_titolo', cscNome));
  var usati = (c.blocchi || []).filter((b) => b.tipo === 'BINDING' && b.nome_proprio).map((b) => b.nome_proprio);
  var cn = campoV(m, 'f-nome', T('f_nome_forme'), usati.indexOf(T('nome_forme')) < 0 ? T('nome_forme') : '', vNomeBlocco(usati));
  var riga = el('div', 'riga-btn');
  riga.appendChild(pulsante('f-ok', T('crea'), 'primario', () => {
    if (!cn.verifica()) return;
    var nome = cn.campo.value.trim();
    chiudiScheda();
    invia({azione: 'blocco_crea', cosa: 'forme', csc: cscNome, nome: nome});
  }));
  riga.appendChild(pulsante('f-annulla', T('annulla'), '', () => chiudiScheda()));
  m.appendChild(riga);
  cn.verifica();
}
function apriNuovoPiano(cscNome) {
  var m = preparaModuloBlocco(T('nuovo_piano_titolo', cscNome));
  var riga = el('div', 'riga-btn');
  riga.appendChild(pulsante('f-ok', T('si'), 'primario', () => { chiudiScheda(); invia({azione: 'blocco_crea', cosa: 'piano', csc: cscNome, nome: ''}); }));
  riga.appendChild(pulsante('f-annulla', T('no'), '', () => chiudiScheda()));
  m.appendChild(riga);
}
function apriNuovoProfilo() {
  var m = preparaModuloBlocco(T('nuovo_profilo'));
  var usati = (M.profili || []).map((p) => p.nome);
  var cn = campoV(m, 'f-nome', T('f_nome_profilo'), '', vNomeBlocco(usati));
  var cs = campoV(m, 'f-frase', T('scopo_una_frase'), '', vFrase(200, false));
  var riga = el('div', 'riga-btn');
  riga.appendChild(pulsante('f-ok', T('crea'), 'primario', () => {
    var a1 = cn.verifica(), a2 = cs.verifica();
    if (!a1 || !a2) return;
    var msg = {azione: 'profilo_crea', nome: cn.campo.value.trim(), scopo: cs.campo.value.trim()};
    chiudiScheda();
    invia(msg);
  }));
  riga.appendChild(pulsante('f-annulla', T('annulla'), '', () => chiudiScheda()));
  m.appendChild(riga);
}
function scheletroEstensione() {
  return ['  EXTENSION ' + T('sk_nome'), '    KIND     FUNCTION', '    LEVEL    CSC', '    PARAMS   (x: Real) : Boolean', '    FORM     "' + T('sk_nome') + ' x"',
    '    MEANING  "' + T('sk_da_completare') + '"', '    VERIFY   V1 C1', '    SOURCE   "' + T('sk_da_completare') + '"', '  END'].join('\n');
}
function azioniBlocco(a, o) {
  var contratto = o.stato === 'contratto';
  var tolto = (id, testo, perche, fn) => { var b = pulsante(id, testo, 'togli', fn, !!perche); if (perche) b.title = perche; a.appendChild(b); };
  if (o.tipo === 'BINDING') {
    a.appendChild(pulsante('b-forma', T('b_forma'), '', () => apriFormaConcreta(o, null), contratto));
    if (contratto) a.lastChild.title = T('tt_forme_approvate');
    var bi = pulsante('b-approva-forme', T('b_approva_forme'), '', () => {
      chiudiScheda();
      appr = {chiave: chiaveSel(), modo: 'blocco', scelte: {}, ids: [], numero: ''};
      ridisegna();
    }, contratto || !!(o.senza_nome ? T('senza_nome_motivo') : '') || o.stato !== 'ipotesi');
    bi.title = contratto ? T('gia_approvate') : ((o.senza_nome ? T('senza_nome_motivo') : '') || (o.stato !== 'ipotesi' ? T('tt_forme_non_ipotesi') : ''));
    a.appendChild(bi);
    if (!o.nome_proprio && (o.senza_nome ? T('senza_nome_motivo') : '')) {
      a.appendChild(pulsante('b-nome', T('b_dai_nome'), '', () => {
        var r = rigaDi(o, o.riga);
        if (r) apriCasella(o, o.riga, o.riga, r.testo + ' AS ', T('dai_nome_titolo'));
      }));
      var nt = el('div', 'cc-nota', (o.senza_nome ? T('senza_nome_motivo') : ''));
      nt.id = 'nota-senza-nome';
      a.appendChild(nt);
    }
    tolto('b-togli-blocco', T('b_togli_forme'), contratto ? T('tt_forme_righe_appr') : '', () => {
      confermaScheda(T('togli_forme_conf', o.nome_proprio ? T('forme_nome_prefisso', o.nome_proprio) : '', o.nome, o.file),
        {azione: 'blocco_scrivi', 'file': o.file, da: String(o.riga), a: String(o.a), prima: o.scheda.righe.map((r) => r.testo).join('\n'), testo: ''});
    });
  } else if (o.tipo === 'VERIFICATION') {
    a.appendChild(pulsante('b-mezzo', T('b_mezzo'), '', () => apriMezzo(o, null)));
    var np = el('span', 'cc-nota', T('nota_piano'));
    np.id = 'nota-piano';
    a.appendChild(np);
    tolto('b-togli-blocco', T('b_togli_piano'), '', () => {
      confermaScheda(T('togli_piano_conf', o.nome, o.file),
        {azione: 'blocco_scrivi', 'file': o.file, da: String(o.riga), a: String(o.a), prima: o.scheda.righe.map((r) => r.testo).join('\n'), testo: ''});
    });
  } else {
    a.appendChild(pulsante('b-estensione', T('b_estensione'), '', () => {
      var r = rigaDi(o, o.a);
      if (r) apriCasella(o, o.a, o.a, scheletroEstensione() + '\n' + r.testo, T('est_titolo', o.nome));
    }, contratto));
    var bp = pulsante('b-approva-profilo', T('b_approva_profilo'), '', () => {
      chiudiScheda();
      appr = {chiave: chiaveSel(), modo: 'blocco', scelte: {}, ids: [], numero: ''};
      ridisegna();
    }, contratto);
    if (contratto) bp.title = T('gia_approvato');
    a.appendChild(bp);
    var perche = o.importato_da.length > 0 ? T('tt_importato_da', o.importato_da.join(', ')) : (contratto ? T('tt_approvato_no_togli') : '');
    tolto('b-togli-profilo', T('b_togli_profilo'), perche, () => {
      confermaScheda(T('togli_profilo_conf', o.nome, o.file), {azione: 'profilo_togli', nome: o.nome});
    });
  }
}
// click su una riga di un blocco con un modulo (14.3.4): la riga BIND e la riga MEANS aprono il loro modulo; le altre la casella
var clicRigaTesto = clicRiga;
clicRiga = function (oggetto, r) {
  if (esBlocco(oggetto) && r.nota === 'testo' && !(oggetto.stato === 'contratto' && oggetto.tipo !== 'VERIFICATION')) {
    var f = oggetto.righe_forma ? oggetto.righe_forma.filter((x) => x.n === r.n)[0] : null;
    if (f && oggetto.tipo === 'BINDING') { apriFormaConcreta(oggetto, f); return; }
    if (f && oggetto.tipo === 'VERIFICATION') { apriMezzo(oggetto, f); return; }
  }
  if (esBlocco(oggetto) && r.nota === 'testo' && oggetto.stato === 'contratto' && oggetto.tipo !== 'VERIFICATION') { chiudiScheda(); notaScheda(GIA_APPROVATA()); return; }
  if (r.nonric !== undefined && !r.nota && r.g < 0) { chiudiScheda(); return; }
  clicRigaTesto(oggetto, r);
};

// ---- Approva le forme concrete e Approva il profilo (14.6): l'elenco prima del numero
function ridisegnaApprovaBlocco(o, box, chiave) {
  if (!appr || appr.modo !== 'blocco') { box.hidden = true; return; }
  box.hidden = false;
  var profilo = o.tipo === 'PROFILE';
  box.appendChild(el('div', 'cc-testa', profilo ? T('apb_profilo', o.nome) : T('apb_forme', o.nome_proprio ? T('forme_nome_prefisso', o.nome_proprio) : '', o.nome)));
  var riga = el('div', 'riga-btn');
  var blocca = o.scheda.blocca;
  if (blocca.length > 0) {
    box.appendChild(el('div', 'cc-msg cc-err', T('ap_prima_errori')));
    var lb = el('div', 'cc-elenco');
    blocca.forEach((t) => lb.appendChild(el('div', null, '● ' + t)));
    box.appendChild(lb);
    riga.appendChild(pulsante('a-annulla', T('chiudi'), '', () => { appr = null; ridisegna(); }));
    box.appendChild(riga);
    return;
  }
  box.appendChild(el('div', 'cc-msg', T('ap_saranno')));
  var voci = [];
  if (profilo) {
    voci.push(T('apb_voce_profilo', o.nome, o.versione));
    o.estensioni.forEach((e) => voci.push(T('apb_voce_est', e.nome)));
  } else {
    voci.push(T('apb_voce_forme', o.nome_proprio ? T('forme_nome_prefisso', o.nome_proprio) : '', o.nome));
    o.righe_forma.forEach((r) => voci.push(T('apb_voce_fc', r.elemento)));
  }
  var l = el('div', 'ap-elenco ap-si');
  voci.forEach((t) => l.appendChild(el('div', null, '● ' + t)));
  box.appendChild(l);
  var ok;
  var rn = null;
  var aggiorna = () => { if (rn) rn(); if (ok) ok.disabled = !numeroApprovabile(); };
  rn = campoNumero(box, aggiorna, {
    cosa: () => o.file + ', ' + (profilo ? o.nome : (o.nome_proprio || o.nome)) + ': ' + T(profilo ? 'nd_cosa_profilo' : 'nd_cosa_forme'),
    pronto: null,
    base: () => ({azione: 'approva_blocco', 'file': o.file, csc: o.csc_arg, modo: profilo ? 'profilo' : 'forme'})});
  ok = pulsante('a-ok', T(profilo ? 'b_approva_profilo' : 'b_approva_forme'), 'primario', () => {
    var numero = appr.numero.trim();
    ok.disabled = true;
    appr = null;
    invia({azione: 'approva_blocco', 'file': o.file, csc: o.csc_arg, modo: profilo ? 'profilo' : 'forme', decisione: numero});
  });
  riga.appendChild(ok);
  riga.appendChild(pulsante('a-annulla', T('annulla'), '', () => { appr = null; ridisegna(); }));
  box.appendChild(riga);
  aggiorna();
}
$('b-profilo').addEventListener('click', () => apriNuovoProfilo());

// ---- le cartelle di lavoro: tutte uguali; quella evidenziata è dove si creano i file nuovi. Il riquadro si apre dal comando «Cartelle».
function cartelleAperto() { return !$('cartelle-riquadro').hidden; }
function ridisegnaCartelle() {
  var cs = (M && M.cartelle) || [];
  var attuale = '';
  cs.forEach((c) => { if (c.selezionata) attuale = c.percorso; });
  $('b-cartelle').setAttribute('aria-expanded', cartelleAperto() ? 'true' : 'false');
  $('cartelle-nota').textContent = cs.length > 1 ? T('cartelle_nota', attuale) : T('cartelle_nota_una');
  aggiornaBottoneCopia();
  var tg = $('b-cartella-togli');
  tg.disabled = cs.length <= 1;
  tg.title = cs.length <= 1 ? T('cartella_togli_ultima') : T('cartella_togli_aiuto');
  var box = $('cartelle-elenco');
  svuota(box);
  cs.forEach((c, i) => {
    var g = el('div', 'car-gruppo');
    var t = el('button', 'car-testa' + (c.selezionata ? ' on' : ''), etichetta(c.percorso));
    t.type = 'button';
    t.setAttribute('data-id', 'car:' + i);
    t.setAttribute('aria-pressed', c.selezionata ? 'true' : 'false');
    t.title = c.percorso;
    t.addEventListener('click', () => invia({azione: 'cartella_scegli', indice: String(i)}));
    g.appendChild(t);
    g.appendChild(el('div', 'car-percorso mono muto piccolo', c.percorso));
    if (c.file.length === 0) g.appendChild(el('div', 'car-vuoto muto piccolo', T('cartella_senza_file')));
    c.file.forEach((f) => {
      var b = el('button', 'car-file' + (f.fuori ? ' fuori' : '') + (f.saltato !== undefined ? ' saltato' : ''), f.saltato !== undefined ? f.nome + ' — ' + T('saltato_nota') : f.nome);
      b.type = 'button';
      b.setAttribute('data-id', 'fil:' + i + '/' + f.nome);
      if (f.saltato !== undefined) {
        // un file che bcdd non ha controllato resta nell'elenco della sua cartella, con la prima riga dell'errore nel title; un clic non lo apre
        b.title = f.saltato;
        b.setAttribute('aria-disabled', 'true');
      } else if (f.fuori) {
        var d = (M.doppi || []).filter((x) => x.nome === f.nome)[0];
        b.title = T('file_fuori_titolo', d ? d.tenuta : '');
        b.setAttribute('aria-disabled', 'true');
      } else {
        b.addEventListener('click', () => {
          var e = M.entita.filter((x) => x.file === f.nome)[0];
          var k = M.csc.filter((x) => x.file === f.nome)[0];
          if (e) scegliEntita(e.nome, null); else if (k) scegliCsc(k.nome);
          if (!c.selezionata) invia({azione: 'cartella_scegli', indice: String(i)});
        });
      }
      if (f.note !== undefined && f.note > 0) {
        // accanto a un file con note, «N note» e, se ce ne sono, «(S smentite)»
        var pn = T(f.note === 1 ? 'nota_nel_file_una' : 'nota_nel_file', f.note) + (f.smentite > 0 ? ' ' + (f.smentite === 1 ? T('nota_nel_file_smentita') : T('nota_nel_file_smentite', f.smentite)) : '');
        b.appendChild(el('span', 'car-note', ' · ' + pn));
      }
      g.appendChild(b);
    });
    box.appendChild(g);
  });
}
// ---- (FS4, FS5): i file che bcdd non ha controllato: una finestra della pagina (il ciclo ora è libero) con un file per riga,
// `CARTELLA/FILE — PRIMA RIGA DELL'ERRORE`, al più 20 e poi «… e altri K file». Compare solo se nell'insieme c'è un file che prima non c'era (`saltatiNuovi`, deciso dal programma).
function chiudiSaltati() {
  var v = $('saltati-vela');
  svuota(v);
  v.hidden = true;
}
function mostraSaltati() {
  var v = $('saltati-vela');
  var ss = (M && M.saltati) || [];
  if (ss.length === 0) { chiudiSaltati(); return; }
  if (!M.saltatiNuovi) return;
  svuota(v);
  v.hidden = false;
  var box = el('div', 'dec-box modulo');
  box.id = 'saltati-box';
  box.setAttribute('role', 'dialog');
  box.setAttribute('aria-modal', 'true');
  box.appendChild(el('div', 'titolo', T('saltati_titolo')));
  box.appendChild(el('div', 'cc-msg', T('saltati_testo')));
  var lista = el('div', 'rif-testo mono piccolo');
  lista.id = 'saltati-elenco';
  ss.slice(0, 20).forEach((x) => lista.appendChild(el('div', 'rif-riga', rinFile(x.cartella, x.file) + ' \u2014 ' + x.errore)));      // testo, mai HTML
  if (ss.length > 20) lista.appendChild(el('div', 'rif-riga', ss.length - 20 === 1 ? T('saltati_un_altro') : T('saltati_altri', ss.length - 20)));
  box.appendChild(lista);
  var rg = el('div', 'riga-btn');
  rg.appendChild(pulsante('saltati-chiudi', T('saltati_chiudi'), 'primario', chiudiSaltati));
  box.appendChild(rg);
  v.appendChild(box);
  var cb = $('saltati-chiudi');
  if (cb) cb.focus();
}
$('saltati-vela').addEventListener('keydown', (ev) => { if (ev.key === 'Escape') chiudiSaltati(); });
function mostraDoppi() {
  var dd = (M && M.doppi) || [];
  if (dd.length === 0) return;
  var a = $('avviso');
  a.hidden = false;
  a.textContent = dd.map((d) => T('doppio_avviso', d.nome, d.tenuta, d.fuori)).join('\n');
}
function apriChiudiCartelle(apri) {
  $('cartelle-riquadro').hidden = !apri;
  ridisegnaCartelle();
}
$('b-cartelle').addEventListener('click', () => apriChiudiCartelle(!cartelleAperto()));
$('b-cartelle-chiudi').addEventListener('click', () => apriChiudiCartelle(false));
$('b-cartella-aggiungi').addEventListener('click', () => invia({azione: 'cartella_aggiungi', indice: '0'}));
$('b-cartella-sotto').addEventListener('click', () => invia({azione: 'cartella_sotto', indice: '0'}));
$('b-cartella-togli').addEventListener('click', () => {
  var i = (M.cartelle || []).findIndex((c) => c.selezionata);
  if (i >= 0 && M.cartelle.length > 1) invia({azione: 'cartella_togli', indice: String(i)});
});
document.addEventListener('keydown', (ev) => { if (ev.key === 'Escape' && cartelleAperto()) apriChiudiCartelle(false); });

// ---- : «Copia per una nuova progettazione…». Il modulo chiede dove, il nome della cartella, perché e (con un registro) chi decide; l'anteprima
// e ogni rifiuto vengono dal programma (`copia_prova`), che decide anche alla scrittura (`copia`). Testo solo con textContent.
var cp = null;              // il modulo aperto: {campi: {dove, nome, frase, chi}, prova, fase: modulo|attesa|fatto, errore}
var NOME_COPIA = /^[^.\/\\<>:"|?*\u0000-\u001f\u007f][^\/\\<>:"|?*\u0000-\u001f\u007f]*$/;
function copiaSpenta() {
  // CP1: il motivo per cui il comando è spento, o ''
  if (giornalePresente()) return T('giornale_spento');
  if (occ()) return T('cp_spento_completa');
  if (sporco) return T('cp_spento_modifica');
  return '';
}
function aggiornaBottoneCopia() {
  var b = $('b-copia');
  var m = copiaSpenta();
  b.disabled = m !== '';
  b.title = m !== '' ? m : T('b_copia_aiuto');
}
function chiudiCopia() {
  var v = $('copia-vela');
  svuota(v);
  v.hidden = true;
  cp = null;
}
function copiaErrori() {
  // i controlli d'aiuto sul modulo (quelli che contano si rifanno nel programma): per campo il motivo, o ''
  var c = cp.campi, e = {};
  if (c.dove.trim() === '') e.dove = T('cp_dove_vuoto');
  if (c.nome === '') e.nome = T('scrivi_nome');
  else if (!NOME_COPIA.test(c.nome) || c.nome.length > 200) e.nome = T('cp_nome_non_valido');
  var f = c.frase.trim();
  if (f === '') e.frase = T('cp_scrivi_frase');
  else if (lunghezza(f) > 200) e.frase = T('v_troppo_lunga_200');
  else if (/[\u0000-\u001f\u007f]/.test(f)) e.frase = T('v_una_riga');
  if (cp.prova && cp.prova.registro) {
    var t = senzaFineRiga(c.chi);
    if (t === null) e.chi = T('nd_err_controllo', T('nd_chi'));
    else if (t.length === 0) e.chi = T('nd_err_vuoto', T('nd_chi'));
    else if (Array.from(t).length > 60) e.chi = T('nd_err_lungo', T('nd_chi'), 60);
  }
  return e;
}
function copiaMessaggio(azione) {
  var c = cp.campi;
  return {azione: azione, dove: c.dove.trim(), nome: c.nome, frase: c.frase.trim(), chi: c.chi};
}
function copiaProva() {
  if (!cp || cp.fase !== 'modulo') return;
  cp.attesaProva = true;
  invia(copiaMessaggio('copia_prova'));
}
function disegnaCopia() {
  var v = $('copia-vela');
  svuota(v);
  if (!cp) { v.hidden = true; return; }
  v.hidden = false;
  var box = el('div', 'dec-box modulo');
  box.id = 'copia-box';
  box.setAttribute('role', 'dialog');
  box.setAttribute('aria-modal', 'true');
  box.appendChild(el('div', 'titolo', T('cp_titolo')));
  if (cp.fase === 'fatto') {
    box.appendChild(el('div', 'cc-msg', cp.testo)).id = 'cp-esito';
    var rf = el('div', 'riga-btn');
    rf.appendChild(pulsante('cp-apri', T('cp_apri'), 'primario', () => { chiudiCopia(); invia({azione: 'copia_apri'}); }));
    rf.appendChild(pulsante('cp-resta', T('cp_resta'), '', () => { chiudiCopia(); invia({azione: 'copia_resta'}); }));
    box.appendChild(rf);
    v.appendChild(box);
    $('cp-apri').focus();
    return;
  }
  var lavoro = cp.fase === 'attesa';
  var bottone = null;
  var verifica = () => {
    var e = copiaErrori();
    ['dove', 'nome', 'frase', 'chi'].forEach((k) => { var x = $('cp-err-' + k); if (x) x.textContent = e[k] || ''; });
    var locali = Object.keys(e).length === 0;
    var pr = cp.prova;
    var coerente = !!pr && !cp.attesaProva && pr.dove === cp.campi.dove.trim() && pr.nome === cp.campi.nome && pr.frase === cp.campi.frase.trim() && pr.chi === cp.campi.chi;
    var er = $('cp-errore');
    if (er) er.textContent = (locali && coerente && pr.errore) ? pr.errore : (cp.errore || '');
    if (bottone) bottone.disabled = lavoro || !locali || !coerente || !!pr.errore;
  };
  var campoCp = (k, id, etic, multi) => {
    var l = el('label', null, etic);
    l.id = 'cp-riga-' + k;
    var f = el(multi ? 'textarea' : 'input');
    f.id = id;
    if (!multi) f.type = 'text';
    else f.rows = 2;
    f.value = cp.campi[k];
    f.disabled = lavoro;
    f.setAttribute('spellcheck', 'false');
    f.setAttribute('autocomplete', 'off');
    f.addEventListener('input', () => { cp.campi[k] = f.value; cp.errore = ''; verifica(); });
    f.addEventListener('change', () => { cp.campi[k] = f.value; copiaProva(); verifica(); });
    var er = el('div', 'campo-err');
    er.id = 'cp-err-' + k;
    l.appendChild(f);
    l.appendChild(er);
    box.appendChild(l);
    return l;
  };
  var ld = campoCp('dove', 'cp-dove', T('cp_dove'), false);
  var sc = pulsante('cp-scegli', T('cp_scegli'), 'neutro', () => invia({azione: 'copia_scegli', dove: cp.campi.dove.trim()}), lavoro);
  ld.insertBefore(sc, ld.lastChild);
  campoCp('nome', 'cp-nome', T('cp_nome'), false);
  campoCp('frase', 'cp-frase', T('cp_frase'), false);
  var lc = campoCp('chi', 'cp-chi', T('nd_chi'), false);
  lc.hidden = !(cp.prova && cp.prova.registro);
  var an = el('div', 'muto piccolo');
  an.id = 'cp-anteprima';
  var pr0 = cp.prova;
  if (pr0 && !cp.attesaProva) {
    an.appendChild(el('div', null, T('cp_anteprima', pr0.nFile, pr0.nCartelle, pr0.nRighe)));
    an.appendChild(el('div', null, pr0.registro ? T('cp_registro', pr0.registro, pr0.decisione) : T('cp_senza_registro')));
    if (pr0.esclusi && pr0.esclusi.length) an.appendChild(el('div', null, T('cp_esclusi', pr0.esclusi.join(', '))));
  }
  box.appendChild(an);
  var er0 = el('div', 'errore-modulo');
  er0.id = 'cp-errore';
  box.appendChild(er0);
  var rg = el('div', 'riga-btn');
  bottone = pulsante('cp-copia', T('cp_copia'), 'primario', () => {
    var e = copiaErrori();
    if (Object.keys(e).length > 0 || bottone.disabled) return;
    cp.fase = 'attesa';
    cp.errore = '';
    disegnaCopia();
    invia(copiaMessaggio('copia'));
  }, true);
  rg.appendChild(bottone);
  rg.appendChild(pulsante('cp-annulla', T('annulla'), '', () => { if (cp.fase === 'modulo') chiudiCopia(); }, lavoro));
  box.appendChild(rg);
  v.appendChild(box);
  verifica();
}
function apriCopia() {
  if (copiaSpenta() !== '' || !M || !M.copia) return;
  cp = {campi: {dove: M.copia.dove, nome: M.copia.nome, frase: '', chi: M.chi || ''}, prova: null, fase: 'modulo', errore: '', attesaProva: false, testo: ''};
  disegnaCopia();
  copiaProva();
  var f = $('cp-frase');
  if (f) f.focus();
}
function bcddCopia(testo) {
  var p = JSON.parse(testo);
  if (!cp) return;
  if (p.fase === 'dove') {
    if (p.dove) { cp.campi.dove = p.dove; disegnaCopia(); copiaProva(); }
    return;
  }
  if (p.fase === 'prova') {
    var c = cp.campi;
    if (p.dove !== c.dove.trim() || p.nome !== c.nome || p.frase !== c.frase.trim() || p.chi !== c.chi) { copiaProva(); return; }   // il modulo è cambiato dopo la richiesta
    cp.prova = p;
    cp.attesaProva = false;
    var attivo = document.activeElement ? document.activeElement.id : '';
    disegnaCopia();
    if (attivo && $(attivo)) $(attivo).focus();
    return;
  }
  if (p.fase === 'fatto') { cp.fase = 'fatto'; cp.testo = p.testo; disegnaCopia(); return; }
  cp.fase = 'modulo';           // errore: il modulo resta com'è, col motivo
  cp.errore = p.testo || '';
  disegnaCopia();
}
$('copia-vela').addEventListener('keydown', (ev) => {
  if (ev.key !== 'Escape' || !cp) return;
  if (cp.fase === 'modulo') chiudiCopia();
  else if (cp.fase === 'fatto') { chiudiCopia(); invia({azione: 'copia_resta'}); }
});
$('b-copia').addEventListener('click', () => apriCopia());

// ---- : «Rinomina…». La pagina chiede a `bcdd rename` l'anteprima (--dry-run) e poi la scrittura (--expect con
// l'impronta dell'anteprima e i testi scelti); nessuna regola di rinomina è calcolata qui, salvo i controlli d'aiuto N1-N3 sul campo. Testo solo con textContent.
var rinom = null;           // la rinomina aperta: {sp, m, campo, pann, fase, p, scelte, parti}
var rinominaDopo = null;    // la rinomina da aprire quando la Ricarica (fatta perdendo la modifica, E1) ha ridisegnato
var NOME_WINDOWS = /^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$/i;
var ID_RIN = /^[A-Za-z][A-Za-z0-9_-]{0,63}$/;
function giornalePresente() { return !!(M && M.giornali && M.giornali.length > 0); }
function vRinomina(sp) {
  return (s) => {
    if (s === '') return T('scrivi_nome');
    if (sp.kind === 'id') { if (!ID_RIN.test(s) || /-$/.test(s)) return T('rinom_id_non_valido', s); }
    else if (!NOME.test(s)) return T('nome_non_valido', s);
    if (M.riservate.indexOf(s) >= 0) return T('parola_riservata', s);
    if ((sp.kind === 'csc' || sp.kind === 'entity') && NOME_WINDOWS.test(s)) return T('rinom_windows', s);
    if (s === sp.vecchio) return T('rinom_uguale');
    return '';
  };
}
function rinomEsiste(sp) {
  if (sp.kind === 'csc') return !!cscDi(sp.vecchio);
  if (sp.kind === 'entity') return !!entita(sp.vecchio);
  if (sp.kind === 'part') { var e = entita(sp.blocco); return !!e && !!e.parti.filter((x) => x.parte === sp.vecchio).length; }
  return !!oggettoDi(sp.dove === 'csc' ? 'csc' : 'entita', sp.blocco);
}
// E1: con una modifica non salvata la striscia chiede, come Ricarica (e-9): perdere la modifica (si rilegge e si apre il modulo) o tenerla
function avviaRinomina(sp) {
  if (occ() || giornalePresente()) return;
  if (!sporco) { apriRinomina(sp); return; }
  var a = $('avviso');
  svuota(a);
  a.hidden = false;
  a.appendChild(el('span', '', T('rinom_sporco') + ' '));
  a.appendChild(pulsante('f-rinomina-si', T('rinom_sporco_si'), 'primario', () => { chiudiAvvisoRicarica(); rinominaDopo = sp; ricaricaOra(); }));
  a.appendChild(pulsante('f-rinomina-no', T('rinom_sporco_no'), '', chiudiAvvisoRicarica));
}
function chiudiRinomina() { rinom = null; chiudiScheda(); chiudiModulo(); }
function apriRinomina(sp) {
  var inBanco = sp.kind === 'part';
  chiudiModulo();
  chiudiScheda();
  var m = inBanco ? $('modulo') : $('scheda-modulo');
  svuota(m);
  m.hidden = false;
  m.className = 'modulo rinomina';
  if (inBanco) moduloAperto = 'rinomina'; else moduloScheda = {tipo: sel.tipo, nome: sel.nome};
  m.appendChild(el('div', 'titolo', T('rinom_titolo_' + sp.kind, sp.vecchio, sp.blocco)));
  var cn = campoV(m, 'f-rin-nome', T('rinom_nome_nuovo'), sp.vecchio, vRinomina(sp));
  var pann = el('div', 'rin-pannello');
  pann.id = 'rin-pannello';
  m.appendChild(pann);
  var riga = el('div', 'riga-btn');
  var bm = pulsante('rin-mostra', T('rinom_mostra'), 'primario', () => {
    if (!cn.verifica()) return;
    invia({azione: 'rinomina_anteprima', kind: sp.kind, vecchio: sp.vecchio, nuovo: cn.campo.value, blocco: sp.blocco || '', dove: sp.dove || ''});
  }, true);
  riga.appendChild(bm);
  riga.appendChild(pulsante('f-annulla', T('annulla'), '', chiudiRinomina));
  m.appendChild(riga);
  rinom = {sp: sp, m: m, campo: cn.campo, pann: pann, bm: bm, riga: riga, fase: 'modulo', p: null, scelte: {}};
  // cambiando il nome l'anteprima non vale più: sparisce e si rifà con «Mostra che cosa cambia»
  cn.campo.addEventListener('input', () => {
    bm.disabled = !cn.verifica();
    if (rinom && rinom.fase !== 'modulo') { svuota(pann); rinom.fase = 'modulo'; rinom.p = null; }
  });
  cn.campo.focus();
  cn.campo.select();
  spegniScritture();
}
// ---- le etichette delle cartelle (V1-V5): il più breve tratto finale, a segmenti interi, che distingue la cartella da tutte le altre aperte
function sepCartella(p) { return String(p).indexOf('\\') >= 0 && String(p).indexOf('/') < 0 ? '\\' : '/'; }
function senzaSepFinale(p) { var q = String(p).replace(/[\\/]+$/, ''); return q === '' ? String(p) : q; }
function segmentiCartella(p) { return String(p).split(/[\\/]+/).filter((x) => x !== ''); }
function etichetteCartelle() {
  var cs = ((M && M.cartelle) || []).map((c) => senzaSepFinale(c.percorso)), sg = cs.map(segmentiCartella), out = {};
  cs.forEach((p, i) => {
    var sep = sepCartella(p), s = sg[i], et = p;
    for (var k = 1; k <= s.length; k++) {
      var t = s.slice(s.length - k).join('\u0000');
      var uguale = sg.some((o, j) => j !== i && o.length >= k && o.slice(o.length - k).join('\u0000') === t);
      if (!uguale) { et = k === s.length ? p : s.slice(s.length - k).join(sep); break; }
    }
    out[p] = et;
  });
  return out;
}
function etichetta(c) { var p = senzaSepFinale(c), e = etichetteCartelle()[p]; return e === undefined ? p : e; }   // V4: una cartella che non c'è si mostra per intero
function rinFile(c, f) { return etichetta(c) + sepCartella(c) + f; }
function rinTitolo(e, c) { e.title = senzaSepFinale(c); return e; }
function senzaPrefisso(t) { return String(t || '').replace(/^bcdd rename: /, ''); }
// il nome evidenziato dentro una riga: dalla colonna di bcdd (sul testo vecchio) se coincide, se no alla prima occorrenza
function evidenzia(box, testo, col, nome) {
  var i = testo.substr(col, nome.length) === nome ? col : testo.indexOf(nome);
  if (i < 0) { box.textContent = testo; return; }
  box.appendChild(document.createTextNode(testo.substring(0, i)));
  box.appendChild(el('mark', 'rin-nome', nome));
  box.appendChild(document.createTextNode(testo.substring(i + nome.length)));
}
function catTesto(c) { return T('rinom_cat_' + (c === 'stringa' || c === 'commento' || c === 'E20' ? c : 'non_riconosciuta')); }
function bcddRinomina(testo) {
  var p = JSON.parse(testo);
  var q = rinom;
  if (!q || !q.m.isConnected || q.m.hidden || q.sp.kind !== p.kind || q.sp.vecchio !== p.vecchio || (q.sp.blocco || '') !== p.blocco) return;
  mostraRinomina(q, p);
}
function mostraRinomina(q, p) {
  var pn = q.pann, r = p.r, sp = q.sp, i;
  svuota(pn);
  q.p = p;
  q.campo.disabled = false;
  q.fase = 'esito';
  q.riga.querySelectorAll('.rin-ok').forEach((b) => b.remove());
  if (r === null) {
    var er = el('div', 'rin-esito no', p.errore || T('rinom_senza_risposta', ''));
    er.id = 'rin-esito';
    pn.appendChild(er);
    return;
  }
  if (r.esito === 'rifiutato') {
    if (r.motivo === 'approvato') {
      // 8.3: un nome approvato non si cambia con un clic; la spiegazione, i bloccanti e, se stanno tutti nel blocco dell'elemento, «Nuova versione…»
      q.campo.disabled = true;
      q.bm.disabled = true;
      pn.appendChild(el('div', 'rin-esito no', T('rinom_approvato'))).id = 'rin-approvato';
      var lb = el('div', 'rin-bloccanti');
      lb.id = 'rin-bloccanti';
      r.bloccanti.forEach((b) => lb.appendChild(rinTitolo(el('div', 'rin-riga', T('rinom_bloccante', rinFile(b.cartella, b.file), b.riga, b.testo, b.decisione ? b.motivo + ', ' + b.decisione : b.motivo)), b.cartella)));
      pn.appendChild(lb);
      var o = (sp.kind === 'csc' || sp.kind === 'entity') ? oggettoDi(sp.kind === 'csc' ? 'csc' : 'entita', sp.vecchio) : null;
      // l'offerta vale per tutti i blocchi bloccanti, anche di altri file; le righe scelte sono quelle di `bloccanti`
      if (sel && r.bloccanti.length > 0) {
        var rb = nbBloccantiRinomina(r.bloccanti, sp.kind);
        var dopo = q.campo.value.trim();
        var ob = nbBottone('rin-versione', rb.blocchi, T('nb_az_rinomina', sp.vecchio), ['rinomina', sp.vecchio, dopo || sp.vecchio], rb.mano, () => { rinom = null; });
        if (ob) pn.appendChild(ob);
      }
      return;
    }
    var em = el('div', 'rin-esito no', senzaPrefisso(r.messaggio));
    em.id = 'rin-esito';
    pn.appendChild(em);
    if (r.motivo === 'cambiato' || r.motivo === 'scrittura' || r.motivo === 'giornale') {
      q.campo.disabled = true;
      q.bm.disabled = true;
      pn.appendChild(pulsante('rin-ricarica', T('b_ricarica'), 'primario', ricaricaOra));
    }
    return;
  }
  // l'anteprima
  var nr = 0, nf = 0;
  r.file.forEach((f) => { nr += f.modifiche.length; if (f.modifiche.length > 0 || f.nome_nuovo) nf++; });
  var sint = nr === 0 ? T('rinom_sintesi_nessuna') : (nr === 1 && nf === 1 ? T('rinom_sintesi_una') : (nf === 1 ? T('rinom_sintesi_un_file', nr) : T('rinom_sintesi', nr, nf)));
  var sx = el('div', 'rin-sintesi', sint);
  sx.id = 'rin-sintesi';
  pn.appendChild(sx);
  r.file.forEach((f) => {
    if (f.nome_nuovo) pn.appendChild(rinTitolo(el('div', 'rin-file-nuovo', T('rinom_file_diventa', rinFile(f.cartella, f.nome), f.nome_nuovo)), f.cartella));
  });
  r.compagni.forEach((c) => pn.appendChild(rinTitolo(el('div', 'rin-file-nuovo', T('rinom_file_diventa', rinFile(c.cartella, c.da), c.a)), c.cartella)));
  var elf = el('div', 'rin-righe codice');
  elf.id = 'rin-righe';
  r.file.forEach((f) => {
    if (f.modifiche.length === 0) return;
    elf.appendChild(rinTitolo(el('div', 'rin-file', rinFile(f.cartella, f.nome)), f.cartella));
    f.modifiche.forEach((m) => {
      var a1 = el('div', 'rin-riga'), a2 = el('div', 'rin-riga');
      a1.appendChild(el('span', 'rin-n', T('rinom_riga_n', m.riga) + ': '));
      evidenzia(a1, m.prima, m.colonna, r.vecchio);
      a2.appendChild(el('span', 'rin-n', '→ '));
      evidenzia(a2, m.dopo, m.colonna, r.nuovo);
      elf.appendChild(a1);
      elf.appendChild(a2);
    });
  });
  pn.appendChild(elf);
  q.scelte = {};
  if (r.testi.length > 0) {
    pn.appendChild(el('div', 'rin-nei-testi', T('rinom_nei_testi')));
    var lt = el('div', 'ap-elenco');
    lt.id = 'rin-testi';
    r.testi.forEach((t) => {
      var desc = T('rinom_testo_riga', rinFile(t.cartella, t.file), t.riga, catTesto(t.categoria), t.testo);
      if (t.bloccato) {
        var bl = rinTitolo(el('div', 'ap-voce rin-bloccato', t.n + ' [=] ' + desc + ' (' + T('rinom_resta', r.vecchio) + ')'), t.cartella);
        bl.id = 'rin-b-' + t.n;
        lt.appendChild(bl);
        return;
      }
      var lab = rinTitolo(el('label', 'ap-voce'), t.cartella);
      var c = el('input');
      c.type = 'checkbox';
      c.id = 'rin-t-' + t.n;
      c.checked = !!t.scelto;
      q.scelte[t.n] = !!t.scelto;
      c.addEventListener('change', () => { q.scelte[t.n] = c.checked; });
      lab.appendChild(c);
      lab.appendChild(el('span', null, t.n + ' ' + desc));
      lt.appendChild(lab);
    });
    pn.appendChild(lt);
  }
  // (P8-P11): le parti che hanno il nome dell'entità; tutte scelte all'apertura, una senza casella se bcdd ha rifiutato la sua anteprima
  q.parti = {};
  var candidate = p.parti || [];
  var aggSintesi = () => {
    var n = Object.keys(q.parti).filter((k) => q.parti[k]).length;
    sx.textContent = sint + (n === 0 ? '' : ' ' + (n === 1 ? T('rinom_parti_una') : T('rinom_parti_n', n)));
  };
  if (candidate.length > 0) {
    pn.appendChild(el('div', 'rin-nei-testi', T('rinom_parti_titolo'))).id = 'rin-parti-titolo';
    var lp = el('div', 'ap-elenco');
    lp.id = 'rin-parti';
    candidate.forEach((x) => {
      var desc = x.parte + ' → ' + x.nuova + ' (' + x.entita + '), ' + T('rinom_parti_dove', rinFile(x.cartella, x.file), x.riga);
      if (!x.ok) {
        var bp = rinTitolo(el('div', 'ap-voce rin-bloccato', '[=] ' + desc + ': ' + senzaPrefisso(x.errore)), x.cartella);
        bp.id = 'rin-pb-' + x.entita;
        lp.appendChild(bp);
        return;
      }
      var lab2 = rinTitolo(el('label', 'ap-voce'), x.cartella);
      var cp = el('input');
      cp.type = 'checkbox';
      cp.id = 'rin-p-' + x.entita;
      cp.checked = true;
      q.parti[x.entita] = true;
      cp.addEventListener('change', () => { q.parti[x.entita] = cp.checked; aggSintesi(); });
      lab2.appendChild(cp);
      lab2.appendChild(el('span', null, desc));
      lp.appendChild(lab2);
    });
    pn.appendChild(lp);
    aggSintesi();
  }
  pn.appendChild(el('div', 'muto piccolo', T('rinom_cartelle', r.vecchio))).id = 'rin-cartelle';
  if (r.controllo && r.controllo.invariato) pn.appendChild(el('div', 'muto piccolo', T('rinom_controllo', r.controllo.file))).id = 'rin-controllo';
  var ok = pulsante('rin-ok', T('rinom_b_rinomina'), 'primario rin-ok', () => {
    var testi = [];
    r.testi.forEach((t) => { if (!t.bloccato && q.scelte[t.n]) testi.push(t.n); });
    ok.disabled = true;
    var msg = {azione: 'rinomina_scrivi', kind: sp.kind, vecchio: sp.vecchio, nuovo: p.nuovo, blocco: sp.blocco || '', dove: sp.dove || '', impronta: r.impronta, testi: testi};
    if (sp.kind === 'entity') msg.parti = candidate.filter((x) => x.ok && q.parti[x.entita]).map((x) => x.entita);
    invia(msg);
  });
  q.riga.insertBefore(ok, q.riga.firstChild);
  q.fase = 'anteprima';
  spegniScritture();
}
// dopo una rinomina riuscita (8.5): la scelta passa al nome nuovo, nella stessa vista; i moduli aperti e la modifica non salvata non ci sono più
function applicaRinomina(rn) {
  rinom = null;
  chiudiModulo();
  chiudiScheda();
  ling = '';
  appr = null;
  if (rn.kind === 'entity') {
    if (corrente === rn.vecchio) corrente = rn.nuovo;
    if (sel && sel.tipo === 'entita' && sel.nome === rn.vecchio) sel = {tipo: 'entita', nome: rn.nuovo};
    if (scomposte[rn.vecchio]) { scomposte[rn.nuovo] = true; delete scomposte[rn.vecchio]; }
    albSel = null;
  } else if (rn.kind === 'csc') {
    if (sel && sel.tipo === 'csc' && sel.nome === rn.vecchio) sel = {tipo: 'csc', nome: rn.nuovo};
  }
}

// ---- : una rinomina interrotta. La striscia dice quale e offre «Ripristina»; finché il giornale c'è ogni azione che scrive è spenta
function mostraGiornale() {
  if (!giornalePresente()) return;
  var a = $('avviso');
  if (a.hidden) svuota(a);
  a.hidden = false;
  var g = M.giornali[0];
  var rg = el('div', 'rin-giornale');
  rg.id = 'avviso-giornale';
  rg.appendChild(el('span', '', (g.vecchio ? T('giornale_avviso', g.vecchio, g.nuovo) : T('giornale_avviso_senza')) + ' '));
  var b = pulsante('f-ripristina', T('b_ripristina'), 'primario', () => invia({azione: 'rinomina_ripristina', indice: String(g.indice)}));
  b.title = T('b_ripristina_aiuto');
  rg.appendChild(b);
  a.appendChild(rg);
}
var LETTURA = ['nd-annulla', 'nd-scegli', 'f-annulla', 'b-apri', 'b-altro', 'rin-ricarica', 'f-ripristina'];
function spegniScritture() {
  if (!giornalePresente()) return;
  ['azioni', 'scheda-azioni', 'modulo', 'scheda-modulo', 'scheda-approva', 'scheda-completa', 'scheda-domande', 'decisione-vela'].forEach((id) => {
    var c = $(id);
    if (!c) return;
    c.querySelectorAll('button, input, select, textarea').forEach((b) => {
      if (LETTURA.indexOf(b.id) >= 0) return;
      b.disabled = true;
      b.title = T('giornale_spento');
    });
  });
}
// rete di sicurezza: un clic su un bottone che scrive, con il giornale presente, non parte (il programma rifiuterebbe comunque)
document.addEventListener('click', (ev) => {
  var b = ev.target && ev.target.closest ? ev.target.closest('button') : null;
  if (!b || !giornalePresente() || LETTURA.indexOf(b.id) >= 0 || !b.closest('#azioni, #scheda-azioni, #modulo, #scheda-modulo, #scheda-approva, #scheda-completa, #scheda-domande, #decisione-vela')) return;
  ev.preventDefault();
  ev.stopImmediatePropagation();
}, true);

// ---- l'ultima cosa: le etichette fisse nella lingua della pagina (<html lang>)
applicaLingua();
