# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Noli Paolo
# 005:1:1 edfinestra: la finestra, la vista web, la pagina, il ponte, le azioni del banco e la regola della rilettura
# . Le azioni scrivono SOLO con `bcdd save` e `bcdd new`, una scrittura per azione; il resto è
# `bcdd check --json`; Approva (pezzo 5) lancia `bcdd ratify`, una volta per riga. Nessun timer e nessun osservatore di file: si rilegge quando la finestra torna attiva.
# I lanci di bcdd sono sincroni (GSubprocess, argomenti uno per uno, senza shell): sono brevi e ogni azione è una sequenza.
import std/[json, os, strutils, times, algorithm, sequtils, tables, sets, base64]
from std/unicode import Rune, runeAt, toLower, size, runeLen, runes, `$`
import checksums/sha2
import ../src/bcddversione
import ../src/bcddnote
import ../src/bcdddomande
import edfin, edbcdd, edmodello, edazioni, edtesti, edtraccia, edlinea, edrif, edreg, edcopia

const
  paginaHtmlBase = staticRead("pagina/pagina.html").replace("/*STILE*/", staticRead("pagina/pagina.css")).replace("/*LOGO*/", encode(staticRead("pagina/logo.png")))   # il logo (l'icona dell'editor) dentro la pagina, come immagine `data:`
  paginaJs = staticRead("pagina/testi.js") & "\n" & staticRead("pagina/pagina.js")
  nomeBcdd = (when defined(bcddEditorProva): "bcdd_prova" else: "bcdd") & (when defined(windows): ".exe" else: "")

when defined(bcddEditorProva):
  # 005:1:2 Solo la versione di prova: la traccia, i clic simulati e la sonda di rete.
  const provaJs = """
function bcddProvaStato() {
  return '\n\nstato: ' + document.getElementById('stato-chip').textContent + ' tema=' + document.body.className + ' lingua=' + document.documentElement.getAttribute('lang');
}
function azioniMisura() {
  var a = document.getElementById('azioni');
  var t = {}, w = 0, n = 0;
  Array.prototype.forEach.call(a.children, function (b) { if (b.id === 'menu-altro') return; t[Math.round(b.getBoundingClientRect().top)] = 1; w += b.offsetWidth; n++; });
  var mn = document.getElementById('menu-altro');
  var nm = mn ? mn.children.length : 0;
  return ' azioni_h=' + a.offsetHeight + ' azioni_righe=' + Object.keys(t).length + ' azioni_n=' + n + ' azioni_w=' + w + ' azioni_larg=' + a.clientWidth + ' nel_menu=' + nm;
}
function bcddProvaClic(tok) {
  window.__nim = false;
  if (tok.charAt(0) === '@') {
    var e = document.getElementById(tok.substring(1));
    if (!e) return '0';
    e.click();
    return window.__nim ? '1' : '0';
  }
  if (tok.charAt(0) === '>') {
    // come '@', ma non aspetta la risposta del programma: per cliccare mentre l'LLM lavora
    var g = document.getElementById(tok.substring(1));
    if (!g) return '0';
    g.click();
    return '0';
  }
  if (tok.charAt(0) === '=') {
    var i = tok.indexOf(':');
    var f = document.getElementById(tok.substring(1, i));
    if (!f) return '0';
    f.value = tok.substring(i + 1);
    f.dispatchEvent(new Event('input', {bubbles: true}));
    f.dispatchEvent(new Event('change', {bubbles: true}));
    // un campo del modulo della copia (`cp-...`) che al cambio chiede un'anteprima al programma aspetta la risposta, come un clic con '@'
    return (window.__nim && tok.substring(1, 4) === 'cp-') ? '1' : '0';
  }
  if (tok.charAt(0) === '?') {
    var q = document.getElementById(tok.substring(1)) || document.querySelector('[data-id="' + tok.substring(1) + '"]');
    if (!q) return 'Q:' + tok.substring(1) + ' assente';
    return 'Q:' + tok.substring(1) + ' ' + (q.hidden ? 'nascosto' : 'visibile') + ' ' + q.textContent;
  }
  if (tok === '-') {
    // W-25 (9): simula un motore che ricalcola il layout a metà ridisegno (come fa WebView2): ogni svuota() legge l'altezza del
    // contenitore dopo averlo svuotato, e lì uno scorrimento oltre la nuova altezza viene riportato in alto
    window.svuota = function (n) { while (n.firstChild) n.removeChild(n.firstChild); void document.body.offsetHeight; };
    return 'Q:- layout forzato a ogni svuota';
  }
  if (tok.charAt(0) === '_') {
    // W-25 (9): scorre un contenitore a metà: `_SELETTORE:P` mette scrollTop a P per cento dello scorrimento possibile
    var sx = tok.substring(1), sp = sx.lastIndexOf(':');
    var sc1 = document.querySelector(sx.substring(0, sp));
    if (!sc1) return 'Q:_ assente';
    sc1.scrollTop = Math.round((sc1.scrollHeight - sc1.clientHeight) * parseInt(sx.substring(sp + 1), 10) / 100);
    return 'Q:_' + sx.substring(0, sp) + ' scrollTop=' + sc1.scrollTop + ' max=' + (sc1.scrollHeight - sc1.clientHeight);
  }
  if (tok.charAt(0) === '<') {
    // lo scorrimento di un contenitore, e di quanto il bottone indicato (`<SELETTORE>#id`) sta sotto il suo bordo alto
    var sy = tok.substring(1).split('>');
    var sc2 = document.querySelector(sy[0]);
    if (!sc2) return 'Q:< assente';
    var rs = 'Q:<' + sy[0] + ' scrollTop=' + sc2.scrollTop + ' max=' + (sc2.scrollHeight - sc2.clientHeight);
    if (sy.length > 1) { var bb = document.querySelector(sy[1]); rs += ' voce=' + (bb ? Math.round(bb.getBoundingClientRect().top - sc2.getBoundingClientRect().top) : 'assente'); if (bb) { var rb3 = bb.getBoundingClientRect(); rs += ' x=' + Math.round(rb3.left + rb3.width / 2) + ' y=' + Math.round(rb3.top + rb3.height / 2); } }
    return rs;
  }
  if (tok === '++') {
    // W-26 (`++`): la scansione di tutta la pagina: i genitori le cui voci in flusso si sovrappongono (in verticale e in orizzontale) e gli elementi
    // il cui contenuto esce dalla casella (overflow visibile); dice dove, col nome dell'elemento
    var nome = function (x) { return x.tagName.toLowerCase() + (x.id ? '#' + x.id : '') + (x.className && typeof x.className === 'string' ? '.' + x.className.trim().split(/\s+/).join('.') : ''); };
    var cattivi = [];
    Array.prototype.forEach.call(document.body.querySelectorAll('*'), function (g) {
      var cs0 = getComputedStyle(g);
      if (cs0.display === 'none' || g.closest('svg') || g.tagName === 'SCRIPT') return;
      var fl = Array.prototype.filter.call(g.children, function (c) { var cs = getComputedStyle(c); if (cs.display === 'none' || cs.position === 'absolute' || cs.position === 'fixed') return false; var r = c.getBoundingClientRect(); return r.height > 0 && r.width > 0; });
      for (var a = 0; a + 1 < fl.length; a++) {
        var r1 = fl[a].getBoundingClientRect(), r2 = fl[a + 1].getBoundingClientRect();
        var oriz = Math.min(r1.right, r2.right) - Math.max(r1.left, r2.left), vert = Math.min(r1.bottom, r2.bottom) - Math.max(r1.top, r2.top);
        if (oriz > 2 && vert > 1) cattivi.push('sovrapposti ' + nome(g) + ' > ' + nome(fl[a]) + ' / ' + nome(fl[a + 1]));
      }
    });
    Array.prototype.forEach.call(document.body.querySelectorAll('button, label, .voce-csc, .nodo, li, .scelta, .cc-scelta'), function (x) {
      var cs = getComputedStyle(x);
      if (cs.display === 'none' || x.getBoundingClientRect().height === 0) return;
      if (cs.overflowY === 'visible' && x.scrollHeight > x.clientHeight + 1 && x.clientHeight > 0) cattivi.push('esce dalla casella ' + nome(x));
    });
    return 'Q:++ ' + cattivi.length + (cattivi.length ? ' | ' + cattivi.slice(0, 12).join(' | ') : '');
  }
  if (tok.charAt(0) === '+') {
    // W-26: la non-sovrapposizione delle voci di una lista: `+SELETTORE` dice quante voci, quante si sovrappongono alla seguente
    // e quante hanno il contenuto più alto della voce (testo che esce dalla propria casella)
    var vl = Array.prototype.slice.call(document.querySelectorAll(tok.substring(1)));
    var sov = 0, tagl = 0, alt = [];
    vl.forEach(function (x, k) {
      var rc1 = x.getBoundingClientRect();
      if (x.scrollHeight > x.clientHeight + 1) tagl++;
      alt.push(Math.round(rc1.height));
      if (k + 1 < vl.length) { var rc2 = vl[k + 1].getBoundingClientRect(); if (rc2.top < rc1.bottom - 0.5) sov++; }
    });
    return 'Q:+' + tok.substring(1) + ' voci=' + vl.length + ' sovrapposte=' + sov + ' tagliate=' + tagl + ' altezze=' + alt.join(',');
  }
  if (tok.charAt(0) === '*') {
    // i titoli (tooltip) di tutti gli elementi di un selettore, con il loro testo: `*SELETTORE`
    var ql = document.querySelectorAll(tok.substring(1));
    return 'Q:*' + tok.substring(1) + ' ' + ql.length + ' | ' + Array.prototype.map.call(ql, function (x) { return x.textContent + ' => ' + x.title; }).join(' | ');
  }
  if (tok.charAt(0) === '~') {
    // il titolo (tooltip) di un elemento: perché un comando è spento
    var tq = document.getElementById(tok.substring(1)) || document.querySelector('[data-id="' + tok.substring(1) + '"]');
    if (!tq) return 'Q:' + tok.substring(1) + ' assente';
    return 'Q:' + tok.substring(1) + ' titolo=' + tq.title;
  }
  if (tok.charAt(0) === '!') {
    // lo stato di un bottone o di un campo: acceso/spento, e il valore o la casella
    var d = document.getElementById(tok.substring(1));
    if (!d) return 'Q:' + tok.substring(1) + ' assente';
    var r = 'Q:' + tok.substring(1) + ' ' + (d.disabled ? 'spento' : 'acceso');
    if (d.type === 'text' || d.tagName === 'SELECT') r += ' valore=' + d.value;
    if (d.type === 'checkbox') r += ' scelto=' + d.checked;
    if (d.tagName === 'TEXTAREA') r += ' valore=' + d.value.replace(/\n/g, '\u00b6');
    return r;
  }
  if (tok.charAt(0) === '"') {
    // gli elementi di un selettore, con id o data-id: `"SELETTORE` dice quanti sono e quali (le righe evidenziate di una voce di «Da giudicare»)
    var ev = Array.prototype.map.call(document.querySelectorAll(tok.substring(1)), function (x) { return x.getAttribute('data-id') || x.id; });
    return 'Q:" n=' + ev.length + ' ' + ev.join(',');
  }
  if (tok.charAt(0) === '%') {
    // la barra in alto: altezza e posizione dei pezzi, e le righe di testo di ognuno
    var hd = document.querySelector('header');
    var rr = 'Q:%barra larghezza=' + window.innerWidth + ' h=' + hd.offsetHeight;
    var ids = ['percorso', 't-fuori', 't-dentro', 'b-tema'];
    var tops = {};
    var nomi = hd.querySelector('.nome-app');
    var els2 = [nomi].concat(ids.map(function (x) { return document.getElementById(x); }));
    var righe = 0;
    els2.forEach(function (e) {
      var rg = document.createRange();
      rg.selectNodeContents(e);
      var seen = {};
      Array.prototype.forEach.call(rg.getClientRects(), function (q) { seen[Math.round(q.top)] = 1; });
      righe = Math.max(righe, Object.keys(seen).length);
      var rc = e.getBoundingClientRect();
      tops[Math.round(rc.top) + ':' + Math.round(rc.bottom)] = 1;
    });
    // «righe» della barra = gruppi di pezzi con altezze che si sovrappongono (con altezze diverse e centrati, i bordi superiori non coincidono)
    var fasce = Object.keys(tops).map(function (k) { var p = k.split(':'); return [parseInt(p[0], 10), parseInt(p[1], 10)]; }).sort(function (a, b) { return a[0] - b[0]; });
    var nfasce = 0, finoA = -1e9;
    fasce.forEach(function (f) { if (f[0] >= finoA) nfasce++; finoA = Math.max(finoA, f[1]); });
    tops = {x: nfasce};
    var sz = Array.prototype.map.call(document.querySelectorAll('.sez-testa'), function (x) { return x.offsetHeight; });
    return rr + ' righe_testo=' + righe + ' tops=' + nfasce + ' sez_testa=' + sz.join(',') + azioniMisura();
  }
  if (tok.charAt(0) === '(') {
    // : il passaggio del mouse su un riferimento interno, `(NOME` o `(NOME#n` (l'n-esimo, da 0); dice la finestrella
    var hv = tok.substring(1).split('#');
    var hl = document.querySelectorAll('#scheda-righe .rif[data-rif="' + hv[0] + '"], #scheda-righe .rife[data-ext="' + hv[0] + '"]');
    var he = hl[hv.length > 1 ? parseInt(hv[1], 10) : 0];
    if (!he) return 'Q:(' + tok.substring(1) + ' assente';
    var hb = he.getBoundingClientRect();
    he.dispatchEvent(new MouseEvent('mouseover', {bubbles: true, clientX: Math.round(hb.left + 2), clientY: Math.round(hb.top + 2)}));
    var ht = document.getElementById('rif-tip');
    var hr = ht.getBoundingClientRect();
    return 'Q:(' + hv[0] + ' ' + (ht.hidden ? 'nascosta' : 'visibile') + ' dentro=' + (hr.left >= 0 && hr.top >= 0 && hr.right <= window.innerWidth && hr.bottom <= window.innerHeight) + ' | ' + ht.textContent.replace(/\n/g, '\u00b6') + ' [elementi=' + ht.querySelectorAll('script,iframe,img,a,b').length + ']';
  }
  if (tok.charAt(0) === ')') {
    // il clic su un riferimento interno, `)NOME` o `)NOME#n`; dice dove si è finiti (la scheda scelta e la riga evidenziata)
    var cv = tok.substring(1).split('#');
    var cl = document.querySelectorAll('#scheda-righe .rif[data-rif="' + cv[0] + '"], #scheda-righe .rife[data-ext="' + cv[0] + '"]');
    var ce = cl[cv.length > 1 ? parseInt(cv[1], 10) : 0];
    if (!ce) return 'Q:)' + tok.substring(1) + ' assente';
    ce.click();
    if (ce.classList.contains('rife')) {
      // il clic su un riferimento esterno lascia la finestrella fissa, con il suo pulsante
      var ft = document.getElementById('rif-tip');
      return 'Q:)' + cv[0] + ' ' + (ft.hidden ? 'nascosta' : 'visibile') + ' fissa=' + ft.classList.contains('fissa') + ' pulsante=' + (document.getElementById('rife-apri') ? document.getElementById('rife-apri').textContent : 'no');
    }
    var ev2 = document.querySelector('#scheda-righe .evidenza');
    return 'Q:)' + cv[0] + ' riga=' + (ev2 ? ev2.getAttribute('data-id') : 'nessuna') + ' scheda=' + document.getElementById('scheda-nome').textContent;
  }
  if (tok.charAt(0) === '}') {
    // la geometria di un elemento rispetto alla Scheda: `}SELETTORE` dice alto, basso e altezza dell'elemento, e alto, basso, scorrimento della Scheda
    var gq = document.querySelector(tok.substring(1));
    if (!gq) return 'Q:}' + tok.substring(1) + ' assente';
    var gr = gq.getBoundingClientRect(), gs = document.getElementById('scheda'), gsr = gs.getBoundingClientRect();
    return 'Q:}' + tok.substring(1) + ' top=' + Math.round(gr.top) + ' bottom=' + Math.round(gr.bottom) + ' h=' + Math.round(gr.height) + ' scheda_top=' + Math.round(gsr.top) + ' scheda_bottom=' + Math.round(gsr.bottom) +
      ' scheda_scroll=' + gs.scrollTop + ' finestra_h=' + window.innerHeight + ' visibile=' + (gr.top >= gsr.top && gr.top < gsr.bottom - 20 && gr.top < window.innerHeight - 20) + ' scorre=' + (gq.scrollHeight > gq.clientHeight + 1);
  }
  if (tok.charAt(0) === ':') {
    // un tasto su un elemento: :ID:Enter, :ID:Escape (la ricerca nell'albero)
    var kt = tok.substring(1).split(':');
    var tasto = kt[kt.length - 1], idk = kt.slice(0, -1).join(':');
    var ke = document.getElementById(idk) || document.querySelector('[data-id="' + idk + '"]');
    if (!ke) return '0';
    ke.dispatchEvent(new KeyboardEvent('keydown', {key: tasto, bubbles: true, cancelable: true}));
    return '0';
  }
  if (tok.charAt(0) === '/') {
    // il trascinamento nell'albero: /CHIAVE-DA>CHIAVE-A; dice se la riga d'arrivo accetta (dragover annullato) e lascia lì
    var ft = tok.substring(1).split('>');
    var ra = document.querySelector('[data-id="alb:' + ft[0] + '"]'), rb = ft[1] === 'FUORI' ? document.getElementById('fascia-fuori') : document.querySelector('[data-id="alb:' + ft[1] + '"]');
    if (!ra || !rb) return 'Q:/trascina riga assente';
    var dt = new DataTransfer();
    var mk2 = function (t) { return new DragEvent(t, {bubbles: true, cancelable: true, dataTransfer: dt}); };
    var alt0 = document.getElementById('albero').getBoundingClientRect().top + '/' + ra.getBoundingClientRect().top;
    ra.dispatchEvent(mk2('dragstart'));
    var ff2 = document.getElementById('fascia-fuori');
    var fermo = alt0 === document.getElementById('albero').getBoundingClientRect().top + '/' + ra.getBoundingClientRect().top;
    var fvis = !ff2.hidden;
    var fr0 = ff2.getBoundingClientRect();
    var ov = mk2('dragover');
    rb.dispatchEvent(ov);
    var acc = ov.defaultPrevented;
    rb.dispatchEvent(mk2('drop'));
    ra.dispatchEvent(mk2('dragend'));
    return 'Q:/trascina ' + (acc ? 'accettato' : 'rifiutato') + (ft[1] === 'FUORI' ? ' fascia=' + (fvis ? 'visibile' : 'nascosta') + ' layout=' + (fermo ? 'fermo' : 'spostato') + ' fr=' + Math.round(fr0.left) + ',' + Math.round(fr0.top) + ',' + Math.round(fr0.width) + 'x' + Math.round(fr0.height) + ' albero_top=' + Math.round(document.getElementById('albero').getBoundingClientRect().top) : '');
  }
  if (tok === ';;') {
    // la geometria del Banco: i testi di <svg> che si sovrappongono, i nomi di parte che escono dal loro riquadro, le larghezze dei riquadri
    var tx = Array.prototype.slice.call(document.querySelectorAll('#tela text')).filter(function (x) { var b0 = x.getBoundingClientRect(); return b0.width > 0; });
    var sovr = [];
    for (var ia = 0; ia < tx.length; ia++) for (var ib = ia + 1; ib < tx.length; ib++) {
      var q1 = tx[ia].getBoundingClientRect(), q2 = tx[ib].getBoundingClientRect();
      var ox = Math.min(q1.right, q2.right) - Math.max(q1.left, q2.left), oy = Math.min(q1.bottom, q2.bottom) - Math.max(q1.top, q2.top);
      if (ox > 1.5 && oy > 3) sovr.push(tx[ia].textContent + '~' + tx[ib].textContent);
    }
    var fuori = [], larg = [];
    Array.prototype.forEach.call(document.querySelectorAll('#tela g'), function (g) {
      var rc = g.querySelector('rect.bordo');
      if (!rc) return;
      var rb = rc.getBoundingClientRect();
      larg.push(Math.round(rb.width));
      Array.prototype.forEach.call(g.querySelectorAll('text'), function (x) {
        var xb = x.getBoundingClientRect();
        if (xb.width > 0 && (xb.left < rb.left - 1 || xb.right > rb.right + 1)) fuori.push(x.textContent);
      });
    });
    return 'Q:;; testi=' + tx.length + ' sovrapposti=' + sovr.length + (sovr.length ? '[' + sovr.slice(0, 6).join(' | ') + ']' : '') + ' fuori=' + fuori.length + (fuori.length ? '[' + fuori.join(' | ') + ']' : '') + ' larghezze=' + larg.join(',');
  }
  if (tok.charAt(0) === ';') {
    // i segni di maturità di un selettore (`;.mat`, `;#albero .mat`): per ognuno glifo, livello, misura, titolo e se tocca l'elemento che lo precede
    var ml = Array.prototype.slice.call(document.querySelectorAll(tok.substring(1)));
    // i colori calcolati delle forme del segno (riempimento e contorno, senza «nessuno»), in ordine e senza ripetizioni
    var colori = function (e) {
      var v = [];
      Array.prototype.forEach.call(e.querySelectorAll('path,circle'), function (x) {
        var cs = getComputedStyle(x);
        [cs.fill, cs.stroke].forEach(function (c) { if (c && c !== 'none' && c !== 'rgba(0, 0, 0, 0)' && v.indexOf(c) < 0) v.push(c); });
      });
      return v.join('+');
    };
    var mo = ml.map(function (m) {
      var r0 = m.getBoundingClientRect(), pv = m.previousElementSibling, ov = false;
      if (pv && !(m instanceof SVGElement)) { var rp = pv.getBoundingClientRect(); ov = Math.min(r0.right, rp.right) - Math.max(r0.left, rp.left) > 1 && Math.min(r0.bottom, rp.bottom) - Math.max(r0.top, rp.top) > 1; }
      var nm = m.closest('.nodo') ? m.closest('.nodo').querySelector('.nome-nodo').textContent : (m.closest('text') && m.closest('text').firstChild ? m.closest('text').firstChild.textContent.trim() : '');
      var tt = m.title || (m.querySelector && m.querySelector('title') ? m.querySelector('title').textContent : '');
      var nd = m.closest('.nodo'), ord = '';
      if (nd && nd.querySelector('.pallino') && nd.querySelector('.nome-nodo')) ord = '/ordine=' + (nd.querySelector('.pallino').getBoundingClientRect().right <= nd.querySelector('.nome-nodo').getBoundingClientRect().left + 1 && nd.querySelector('.nome-nodo').getBoundingClientRect().right <= r0.left + 1 ? 'ok' : 'storto');
      return nm.replace(/ [○◔◑●]$/, '') + '/' + m.textContent.charAt(0) + '/' + m.getAttribute('data-liv') + '/' + Math.round(r0.width) + 'x' + Math.round(r0.height) + (ov ? '/SOVRAPPOSTO' : '') + ord + '/' + tt + '/col=' + colori(m.__forme || m);
    });
    return 'Q:;' + tok.substring(1) + ' n=' + ml.length + ' | ' + mo.join(' | ');
  }
  if (tok.charAt(0) === '^') {
    // l'albero delle entità: per ogni riga il livello, il testo, '*' se è la scelta, '>' se è aperta, i segni
    var rr2 = Array.prototype.map.call(document.querySelectorAll('#albero .nodo'), function (n) {
      var seg = Array.prototype.map.call(n.querySelectorAll('.segno'), function (x) { return x.textContent + (x.title ? '(' + x.title + ')' : ''); }).join('');
      var pal = n.querySelector('.pallino');
      var ex = n.getAttribute('aria-expanded');
      var mk = Array.prototype.map.call(n.querySelectorAll('mark'), function (x) { return x.textContent; }).join('+');
      return n.getAttribute('aria-level') + ':' + n.querySelector('.nome-nodo').textContent + (n.classList.contains('on') ? '*' : '') +
        (ex === 'true' ? '>' : (ex === 'false' ? '=' : '')) + '[' + (pal ? pal.className.replace('pallino ', '') : '') + ']' + (seg ? '{' + seg + '}' : '') + (mk ? '<' + mk + '>' : '');
    });
    var pn = document.getElementById('entita-pannello');
    return 'Q:^albero ' + (pn.hidden ? 'chiuso' : 'aperto') + ' larg=' + pn.offsetWidth + ' righe=' + rr2.length + ' | ' + rr2.join(' | ');
  }
  if (tok.charAt(0) === '&') {
    // il doppio clic come lo fa il mouse: clic, (la pagina si ridisegna), clic, dblclick sull'elemento com'è adesso
    var idd = tok.substring(1);
    var qd = function () { var l = document.querySelectorAll('[data-id="' + idd + '"]'); return l.length ? l[0] : null; };
    var e1 = qd();
    if (!e1) return 'Q:&' + idd + ' assente';
    e1.dispatchEvent(new MouseEvent('click', {bubbles: true, detail: 1}));
    var e2 = qd();
    if (e2) e2.dispatchEvent(new MouseEvent('click', {bubbles: true, detail: 2}));
    var e3 = qd();
    if (e3) e3.dispatchEvent(new MouseEvent('dblclick', {bubbles: true, detail: 2}));
    return '0';
  }
  if (tok.charAt(0) === '$') {
    // quante righe dell'albero e quante righe della scheda si vedono intere nel loro riquadro, con le altezze usate
    var dentro = function (lista, box) {
      var b = box.getBoundingClientRect(), n = 0;
      Array.prototype.forEach.call(lista, function (x) { var r = x.getBoundingClientRect(); if (r.height > 0 && r.top >= b.top - 1 && r.bottom <= b.bottom + 1) n++; });
      return n;
    };
    var nodi = document.querySelectorAll('#albero .nodo'), rg = document.querySelectorAll('#scheda-righe > div');
    var cs = getComputedStyle(document.body);
    return 'Q:$visibili finestra=' + window.innerWidth + 'x' + window.innerHeight + ' albero=' + dentro(nodi, document.getElementById('albero')) + '/' + nodi.length +
      ' scheda_righe=' + dentro(rg, document.getElementById('scheda')) + '/' + rg.length + ' albero_larg=' + document.getElementById('entita-pannello').offsetWidth +
      ' scheda_larg=' + document.getElementById('scheda').offsetWidth + ' banco_larg=' + document.getElementById('banco').offsetWidth +
      ' riga_albero=' + (nodi.length ? Math.round(nodi[0].getBoundingClientRect().height) : 0) + ' font=' + cs.fontSize;
  }
  if (tok.charAt(0) === '{') {
    // porta il Banco su un'entità senza passare dall'albero (come dopo un salvataggio o un «Vai a»): nessuna riga scelta, nessuna catena
    albSel = null; corrente = tok.substring(1); puntato = null; sel = {tipo: 'entita', nome: corrente}; vista = 'dentro'; ridisegna();
    return 'Q:{' + corrente + ' fatto';
  }
  if (tok.charAt(0) === '`') {
    // un'azione intera dal ponte, senza passare dai moduli (come se la pagina la mandasse): `` `{"azione": ...}``; come '@', aspetta la risposta del programma
    invia(JSON.parse(tok.substring(1)));
    return window.__nim ? '1' : '0';
  }
  if (tok.charAt(0) === 'N') {
    // le etichette delle note di riscontro. `Nh:K` passaggio del mouse sull'etichetta K (da 0), `Nc:K` clic (finestrella fissa, con i pulsanti),
    // `Ns:K` lo stile misurato: etichetta (testo, colore, sfondo, bordo) e riga (classe, bordo destro, sfondo)
    var nv = tok.substring(1).split(':');
    if (nv[0] === 'r') {
      // `Nr:N` la riga N della Scheda com'è (classe, sfondo, bordo destro): la nota non deve cambiare lo sfondo (ED9)
      var nrr = document.querySelector('#scheda-righe [data-id="r-' + nv[1] + '"]');
      if (!nrr) return 'Q:' + tok + ' assente';
      var nrcs = getComputedStyle(nrr);
      return 'Q:' + tok + ' sfondo=' + nrcs.backgroundColor + ' bordo_destro=' + nrcs.borderRightWidth + ' bordo_sinistro=' + nrcs.borderLeftWidth + ' classe=' + nrr.className.replace(' nota-bordo', '');
    }
    var ne = document.querySelectorAll('#scheda-righe .nota-et')[parseInt(nv[1], 10)];
    if (!ne) return 'Q:' + tok + ' assente';
    if (ne.scrollIntoView) ne.scrollIntoView({block: 'center'});          // come la persona: l'etichetta si vede, poi ci si passa sopra
    var nb = ne.getBoundingClientRect();
    if (nv[0] === 's') {
      var ncs = getComputedStyle(ne), nrg = ne.parentNode, nrs = getComputedStyle(nrg);
      return 'Q:' + tok + ' testo=' + ne.textContent + ' col=' + ncs.color + ' bg=' + ncs.backgroundColor + ' bordo=' + ncs.borderTopWidth + '/' + ncs.borderTopStyle + '/' + ncs.borderTopColor +
        ' lab=' + Math.round(nb.left) + ',' + Math.round(nb.top) + ',' + Math.round(nb.right) + ',' + Math.round(nb.bottom) + ' rigarc=' + Math.round(nrg.getBoundingClientRect().left) + ',' + Math.round(nrg.getBoundingClientRect().top) + ',' + Math.round(nrg.getBoundingClientRect().right) + ',' + Math.round(nrg.getBoundingClientRect().bottom) + ' riga=' + nrg.className + ' rbd=' + nrs.borderRightWidth + '/' + nrs.borderRightStyle + '/' + nrs.borderRightColor + ' rbg=' + nrs.backgroundColor;
    }
    if (nv[0] === 'h') ne.dispatchEvent(new MouseEvent('mouseover', {bubbles: true, clientX: Math.round(nb.left + 2), clientY: Math.round(nb.top + 2)}));
    else ne.dispatchEvent(new MouseEvent('click', {bubbles: true, clientX: Math.round(nb.left + 2), clientY: Math.round(nb.top + 2)}));
    var nt = document.getElementById('rif-tip'), nr = nt.getBoundingClientRect();
    return 'Q:' + tok + ' ' + (nt.hidden ? 'nascosta' : 'visibile') + ' fissa=' + nt.classList.contains('fissa') + ' dentro=' + (nr.left >= 0 && nr.top >= 0 && nr.right <= window.innerWidth && nr.bottom <= window.innerHeight) + ' rect=' + Math.round(nr.left) + ',' + Math.round(nr.top) + ',' + Math.round(nr.right) + ',' + Math.round(nr.bottom) + ' finestra=' + window.innerWidth + 'x' + window.innerHeight +
      ' pulsanti=' + Array.prototype.map.call(nt.querySelectorAll('button'), function (x) { return x.id; }).join(',') + ' | ' + nt.textContent.replace(/\n/g, '\u00b6') + ' [elementi=' + nt.querySelectorAll('script,iframe,img,a,b').length + '] evid=' + Array.prototype.map.call(nt.querySelectorAll('.nota-ctx .evid'), function (x) { return x.textContent; }).join('/');
  }
  if (tok.charAt(0) === '#') {
    var els = document.querySelectorAll('[data-id="' + tok.substring(1) + '"]');
    if (!els.length) return '0';
    els[0].dispatchEvent(new MouseEvent('click', {bubbles: true}));
    return window.__nim ? '1' : '0';
  }
  return '0';
}
"""
  proc sondaReteJs(porta: string): string =
    "(() => { var P = '" & porta & "'; var U = 'http://127.0.0.1:' + P + '/';\n" &
    "var i = new Image(); i.src = U + 'img'; document.body.appendChild(i);\n" &
    "try { fetch(U + 'fetch').catch(() => {}); } catch (e) {}\n" &
    "try { var x = new XMLHttpRequest(); x.open('GET', U + 'xhr'); x.send(); } catch (e) {}\n" &
    "try { new WebSocket('ws://127.0.0.1:' + P + '/ws'); } catch (e) {}\n" &
    "var d = document.createElement('div'); d.style.width = '10px'; d.style.height = '10px'; d.style.backgroundImage = 'url(' + U + 'css)'; document.body.appendChild(d);\n" &
    "try { window.open(U + 'open'); } catch (e) {}\n" &
    "location.href = U + 'nav'; })();\n"
  let portaSonda = getEnv("BCDD_EDITOR_SONDA_RETE")
  var attesaAttiva = false               # il token «~» aspetta il prossimo ritorno del fuoco (senza timer)
  var clicDaFare: seq[string] = (let c = getEnv("BCDD_EDITOR_PROVA_CLIC"); if c.len == 0: @[] else: c.split('|'))

var
  programma = ""
  cartella = ""
  titoloCartella = ""
  cartelle: seq[string]                  # le cartelle di lavoro, assolute, nell'ordine dell'elenco (tutte uguali)
  cartellaSel = 0                        # l'indice della cartella evidenziata: ci si creano i file nuovi
  principaleAss = ""                     # la cartella principale (la prima dell'elenco all'apertura, anche se poi tolta), assoluta; "" se non nota
  dove: Table[string, int]               # il file `.csc` -> la cartella (indice) da cui si legge: il primo nome nell'ordine dell'elenco
  doppi: seq[(string, int, int)]         # (nome, cartella tenuta, cartella lasciata fuori) per i nomi che stanno in più cartelle
  tuttiCsc: seq[(int, string)]           # ogni `.csc` di ogni cartella, anche quelli lasciati fuori
  caricati: seq[(string, JsonNode)]      # l'ultima lettura riuscita: (file, JSON di check)
  ultimoTesto = ""                       # il modello dell'ultimo disegno, per accorgersi se è cambiato
  paginaPronta = false
  uscitaSegnata = false
  numDisegno = 0
  daSelezionare = ""                     # il nome da selezionare nel prossimo disegno (dopo «Nuova entità» o all'apertura)
  scritti: seq[string]                   # i file scritti dall'azione in corso
  notaEsito = ""                         # una parola in più per l'esito dell'azione in corso
  idScritto = ""                         # l'id che l'editor ha scelto per una promessa o ipotesi nuova
  tolti: seq[string]                     # i file tolti dall'azione in corso (Togli l'entità)
  dentroDopo = false                     # dopo l'azione la pagina mostra l'entità scelta da dentro (Metti dentro, Sposta in)

var
  saltati: seq[(string, string)]         # (file, prima riga dell'errore) dei file che `bcdd check` non ha controllato: restano fuori dal modello
  saltatiPrima: seq[string]              # (FS5) i nomi dell'ultimo insieme: la finestra ricompare solo se ce n'è uno che prima non c'era
  saltatiNuovi = false                   # c'è un file saltato che prima non c'era: il prossimo disegno lo dice con la finestra
  regVisto: Table[string, string]        # per ogni file, il registro (la sua chiave) del modello che la persona aveva davanti
  fileCambiatoFuori = false              # (CF3) l'azione è stata rifiutata perché un file è cambiato fuori dopo che la persona l'ha letto
  comandoInterrotto = false              # (TM8) l'ultimo `eseguiBcdd` è stato interrotto dalla persona: l'azione non è completata
  vistaFile: Table[string, string]       # (CF1) l'impronta di ogni file com'era nel modello davanti alla persona, prima della rilettura dell'azione in corso
  refTempo = 0
  refFermato = false
  completaEsito: JsonNode = nil          # per la pagina: come è finita un'azione di Completa (chiuso, copia, riprova)
  semplificaEsito: JsonNode = nil        # per la pagina, l'esito di `simplify --accept` o `--cancel` ({chiave, stato, uscita})
  coerenzaEsito: JsonNode = nil          # per la pagina, l'esito di `consistency` dopo «Vale questa riga» o «Non è un contrasto» ({chiave, uscita, gen})
  coTipo, coNome = ""                    # il blocco della verifica in corso
  offertaNb: JsonNode = nil              # il rifiuto di un'azione che «Nuova versione» può sbloccare: i blocchi e l'azione da ripetere

type Modifica = object
  file, prima, dopo: string              # `dopo` è l'impronta di quello che si è scritto; `prima` il testo di prima
  creato: bool                           # il file l'ha creato l'azione: non c'è un «prima», e un file non si cancella
  tolto: bool                            # il file l'ha tolto l'azione (`bcdd save --remove`): `prima` è il testo, `dopo` la sua impronta

var
  rinvioScelto = ""                      # V13: il file del registro scelto con «Il registro è in un'altra cartella…» (percorso assoluto)
  rinvioPerFile = ""                     # il file `.csc` per cui è stato scelto
  rinvioErrore = ""                      # V14: perché non va bene, o ""
  rinvioMostra = ""                      # V15: il percorso che si scriverebbe nel rinvio
  rinvioUsati: seq[int]                  # i numeri già usati nel registro scelto e dai `RATIFIED BY` dei file della cartella (P2), per l'ID di «Nuova decisione»
  rinvioLibero = 0                       # e il primo libero
  registrata = ""                        # la decisione (D-n) che l'azione in corso ha scritto nel registro (W11)
  registrataDove = ""                    # e dove la persona la vede
  ultimaDecisione = ""                   # quella dell'ultima azione: «Torna indietro» non la toglie, e lo dice una volta (W11)
  rispostaGiro = false                   # l'azione in corso è il tempo 3 di un giro di risposta a domande tenute per dopo (l'uscita porta `tolte`)
  ultimaRisposta = false                 # e lo era l'ultima: «Torna indietro» riporta .csc e dialogo ma non rimette le domande, e lo dice
  modifiche: seq[Modifica]               # i file toccati dall'azione in corso
  ultima: seq[Modifica]                  # quelli dell'ultima azione riuscita almeno in parte, solo in questa apertura
  descrUltima = ""
  ultimaVersione = false                 # l'ultima azione è «Nuova versione»: si torna indietro con `bcdd save --undo`
  nvInCorso = false                      # l'azione in corso è «Nuova versione»: se si ferma a metà, `rimettiScritti` rimette con `save --undo`

proc esci(msg: string, codice = 2) =
  segnalaErrore msg
  quit(codice)

proc improntaDi(s: string): string = "sha256:" & toLowerAscii($secureHash(Sha_256, s))

# 005:2:1 Il lancio di bcdd: gli argomenti uno per uno, senza shell (il livello di piattaforma: edgtkfin, edwebview2)
proc cartellaDi(file: string): int =
  ## L'indice della cartella di un file `.csc` letto; un nome nuovo (o che non c'è) è nella cartella evidenziata.
  if file in dove: dove[file] else: cartellaSel

proc percorso(file: string): string =
  ## Il percorso vero di un file della cartella di lavoro (o del suo `.dialogo`, che sta accanto al `.csc`).
  let base = if file.endsWith(".dialogo"): file[0 ..< file.len - 8] else: file
  cartelle[cartellaDi(base)] / file

proc fileSuDisco(nome: string): bool =
  ## Un file `NOME.csc` esiste in una qualunque delle cartelle (anche se è stato lasciato fuori).
  for d in cartelle:
    if fileExists(d / (nome & ".csc")): return true

proc descrizioneComando(args: seq[string]): string =
  ## `bcdd` con il sottocomando e il nome del file, senza le `--dir`: «bcdd check Luce.csc».
  result = "bcdd " & args[0]
  for a in args:
    if a.endsWith(".csc"):
      return result & " " & a
  if args.len > 1 and not args[1].startsWith("-"): result.add " " & args[1]

proc eseguiBcdd(args: seq[string], input = "", cwd = ""): (string, string, int) =
  traccia("lancio --lang " & $lingua & " " & args.join(" "))
  let v = @[programma, "--lang", $lingua] & args           # ogni lancio porta --lang con la lingua effettiva, mai quella dell'ambiente
  # La cartella corrente del lancio è la cartella del file (il primo argomento `.csc`; per `new` e per un file nuovo, la cartella evidenziata):
  # `save`, `refine` e `new` non hanno `--dir`; `check` e `ratify` ricevono tutte le cartelle e cercano prima nella cartella del file.
  var idx = cartellaSel
  for a in args:
    if a.endsWith(".csc"):
      idx = cartellaDi(a)
      break
  try: setCurrentDir(if cwd.len > 0: cwd else: cartelle[idx])         # la copia lancia `save` dentro la cartella di lavoro
  except OSError: discard
  # ogni comando `bcdd` che si aspetta ha il tempo massimo, tranne `refine` (ha il proprio limite verso l'LLM)
  let descr = descrizioneComando(args)
  comandoInterrotto = false
  result = lanciaSincrono(v, input, descr, args[0] != "refine")
  if esitoLancio != elNormale:
    # TM7: all'apertura «Interrompi» chiude l'editor (anche se il processo aveva finito nel frattempo, TM6); fuori dall'apertura ferma l'azione (TM8)
    if inApertura: esci(tx(kAvvioInterrotto, descr, secondiDi(limiteLancioMs())) & "\n")
    if esitoLancio == elInterrotto: comandoInterrotto = true

var leggiSaltabile = false               # l'ultimo `leggiFile` non riuscito è un file che `bcdd` non controlla (non un `bcdd` incompatibile)
var leggiRigaErrore = ""

var memo: MemoCheck                      # i check già letti, validi finché l'impronta di TUTTI i `.csc` di TUTTE le cartelle è la stessa

proc elencoCsc(): seq[(int, string)] =
  ## Tutti i `.csc` (non ricorsivo): cartella per cartella nell'ordine dell'elenco, in ordine di nome dentro ogni cartella.
  ## Una cartella che non si legge (di rete e sparita) non ha file.
  for i, d in cartelle:
    var nomi: seq[string]
    try:
      for k, p in walkDir(d, relative = true):
        if k in {pcFile, pcLinkToFile} and p.endsWith(".csc"): nomi.add p
    except OSError: discard
    nomi.sort()
    for n in nomi: result.add (i, n)

proc digestCartella(): string =
  ## 005:2:8 Impronta di nomi e contenuti di tutti i `.csc` di tutte le cartelle. `check --json --dir ...` di un file guarda anche
  ## gli altri file (chiusura del gruppo, rapporto), quindi un check in memoria vale solo finché tutto è identico: basta un byte diverso in un
  ## file qualsiasi e si rilancia tutto. Leggere i file non lancia niente.
  var tutto = ""
  for (i, f) in elencoCsc():
    try:
      let raw = readFile(cartelle[i] / f)
      tutto.add $i & "/" & f & "\0" & $raw.len & "\0" & raw & "\0"
    except IOError: tutto.add $i & "/" & f & "\0?\0"
  improntaDi($lingua & "\0" & cartelle.join("\1") & "\0" & tutto)          # la lingua è nella chiave: un check letto in un'altra lingua non vale

proc leggiFile(file: string, digest = digestCartella()): (JsonNode, string) =
  ## 005:2:2 `check --json` su un file; (JSON, "") oppure (nil, messaggio). Se tutto è identico a quando il file è stato controllato
  ## l'ultima volta si risponde dalla memoria, senza lanciare bcdd. Il risultato non entra in memoria se qualcosa è cambiato
  ## mentre bcdd lavorava: la memoria non è mai più vecchia delle cartelle.
  let inMemoria = memo.daMemoria(digest, file)
  if inMemoria != nil:
    traccia("check_in_memoria " & file)
    return (inMemoria, "")
  leggiSaltabile = false
  let (o, e, c) = eseguiBcdd(argomentiCheck(file, cartelle, cartellaDi(file)))
  if comandoInterrotto: return (nil, e)                  # TM8: un `check` interrotto non è un file guasto: si tiene il disegno di prima e lo si dice
  if c != 0 and c != 1:
    # FS1: un codice diverso da 0 e da 1 (o un `bcdd` che non parte) è un file che `bcdd` non controlla; con 0 o 1 e un'uscita di forma o versione sbagliata
    # è un `bcdd` incompatibile (sotto), che vale per tutti i file e ferma come prima
    leggiSaltabile = true
    leggiRigaErrore = ""
    for riga in e.splitLines():
      if riga.strip.len > 0:
        leggiRigaErrore = riga.strip
        break
    if leggiRigaErrore.runeLen > 200: leggiRigaErrore = leggiRigaErrore.runes.toSeq[0 ..< 200].mapIt($it).join
    return (nil, file & ": " & e.strip(leading = false, chars = {'\n'}) & " (codice " & $c & ")")
  let l = leggiUscita(programma, file, o, c)
  if not l.ok: return (nil, l.messaggio)
  memo.ricorda(digest, digestCartella(), file, l.json)
  (l.json, "")

var ultimaFirma = ""

# 005:2:9 Il giornale di una rinomina interrotta: una voce `.bcdd-rinomina` in una cartella aperta.
# La regola di presenza è quella di bcdd (K2): una voce di qualunque tipo, anche un collegamento rotto, senza seguire i collegamenti; se
# l'interrogazione fallisce per un motivo diverso da «non esiste» si fa come se ci fosse. Il contenuto serve solo a dire quale rinomina era.
const nomeGiornale = ".bcdd-rinomina"

proc giornaleInCartella(i: int): bool =
  if not dirExists(cartelle[i]): return false
  try:
    discard getFileInfo(cartelle[i] / nomeGiornale, followSymlink = false)
    result = true
  except OSError as e:
    result = e.errorCode notin [2'i32, 3'i32]


proc firmaCartella(): string =
  ## 005:2:5 Cartella, nome, data e dimensione di ogni `.csc`: basta a sapere se qualcosa è cambiato fuori, senza lanciare
  ## `bcdd` e senza bloccare la finestra quando torna attiva (con l'inoltro X di SSH il blocco si vede lampeggiare).
  var righe: seq[string]
  for (i, p) in elencoCsc():
    let f = cartelle[i] / p
    try: righe.add $i & "/" & p & "|" & $getLastModificationTime(f).toUnixFloat() & "|" & $getFileSize(f)
    except OSError: righe.add $i & "/" & p & "|?"
  var senzaNote = false
  when defined(bcddEditorProva): senzaNote = getEnv("BCDD_EDITOR_PROVA_SENZA_FIRMA_NOTE").len > 0     # solo la versione di prova: la firma di prima di W-37, per la «Sonda» di AC-675
  for (i, p) in (if senzaNote: @[] else: elencoCsc()):          # anche il file di note accanto al `.csc` (nome, data, dimensione; assente se manca); i sorgenti citati no (ED3)
    let fn = cartelle[i] / nomeFileNote(p)
    try: righe.add $i & "/" & p & ".note|" & $getLastModificationTime(fn).toUnixFloat() & "|" & $getFileSize(fn)
    except OSError: righe.add $i & "/" & p & ".note|-"
  for (i, p) in elencoCsc():                                      # : anche il file delle domande tenute per dopo (nome, data, dimensione; assente se manca)
    let fn = cartelle[i] / nomeFileDomande(p)
    try: righe.add $i & "/" & p & ".domande|" & $getLastModificationTime(fn).toUnixFloat() & "|" & $getFileSize(fn)
    except OSError: righe.add $i & "/" & p & ".domande|-"
    righe.add $i & "/" & p & ".giro|" & $fileExists(cartelle[i] / (p & ".giro"))                # un giro aperto o chiuso da fuori cambia ciò che si può fare con le domande tenute
  for i in 0 ..< cartelle.len: righe.add $i & "/giornale|" & $giornaleInCartella(i)       # un giornale comparso o sparito da fuori è un cambiamento
  for (i, p) in elencoCsc():                                      # : anche il file della coerenza accanto al `.csc` (righe `.coerenza|`, riconoscibili)
    let fn = cartelle[i] / (p & ".coerenza.json")
    try: righe.add $i & "/" & p & ".coerenza|" & $getLastModificationTime(fn).toUnixFloat() & "|" & $getFileSize(fn)
    except OSError: righe.add $i & "/" & p & ".coerenza|-"
  for (i, p) in elencoCsc():                                      # : anche le proposte di semplificazione aperte (righe `.semplifica|`)
    righe.add $i & "/" & p & ".semplifica|" & $fileExists(cartelle[i] / (p & ".semplifica"))
  righe.sort()
  righe.join("\n")

proc senzaCoerenza(firma: string): string =
  ## la firma senza le righe dei file della coerenza: scrive quei file solo `bcdd consistency`, e scriverli non è un cambiamento dei `.csc`.
  for r in firma.splitLines():
    if ".coerenza|" notin r and ".semplifica|" notin r: result.add r & "\n"

var
  coFirma = ""                           # la firma con cui è stata contata `coGen`
  coGen = 0                              # cambia a ogni cambiamento della firma: la pagina butta ciò che sapeva della coerenza e lo rilegge
  coCacheNim: Table[string, JsonNode]    # `consistency --show` già letto, per `tipo:nome`, valido finché `coGen` non cambia

proc aggiornaGenCoerenza() =
  let f = firmaCartella()
  if f != coFirma:
    coFirma = f
    inc coGen
    coCacheNim.clear()

proc semplificaAperte(): seq[string] =
  ## i `.csc` che hanno accanto `FILE.semplifica` (proposte non ancora scritte né chiuse); la pagina li chiede con `--show` quando mostra il loro blocco.
  for (i, p) in elencoCsc():
    if fileExists(cartelle[i] / (p & ".semplifica")): result.add p

proc coerenzaPresente(): bool =
  for (i, p) in elencoCsc():
    if fileExists(cartelle[i] / (p & ".coerenza.json")): return true

var
  scanDaLeggere: seq[string]             # la scansione a passi: i file ancora da leggere,
  scanPos = 0                            # a quale punto della lista siamo (i file saltati contano come passati),
  scanSaltati: seq[(string, string)]     # (FS1) i saltati finora,
  scanLetti: seq[(string, JsonNode)]     # quelli già letti,
  scanDigest, scanFirma: string          # l'impronta di tutte le cartelle e la firma al momento di cominciare

proc iniziaScansione() =
  ## 005:2:3 Il primo tempo: l'elenco dei `.csc` di tutte le cartelle (non ricorsivo), cartella per cartella, in ordine di nome. Un nome che sta
  ## in più cartelle si legge una volta sola, dalla prima nell'ordine dell'elenco (come lo trova `bcdd` per le citazioni); gli altri restano fuori,
  ## e si ricordano in `doppi` per dirlo.
  scanFirma = firmaCartella()
  scanDigest = digestCartella()
  tuttiCsc = elencoCsc()
  dove = initTable[string, int]()
  doppi = @[]
  scanDaLeggere = @[]
  scanLetti = @[]
  scanSaltati = @[]
  scanPos = 0
  for (i, n) in tuttiCsc:
    if n in dove: doppi.add (n, dove[n], i)
    else:
      dove[n] = i
      scanDaLeggere.add n

proc passoScansione(): string =
  ## Il passo: legge il prossimo file (`check --json`, o la memoria). "" se è andato bene; altrimenti il messaggio, e la scansione è da buttare.
  ## un file che `bcdd` non controlla non ferma la scansione: va fra i saltati e si passa al successivo.
  ## Quando `scanPos == scanDaLeggere.len` la scansione è finita e `ultimaFirma` è aggiornata.
  if scanPos < scanDaLeggere.len:
    let f = scanDaLeggere[scanPos]
    let (j, m) = leggiFile(f, scanDigest)
    if j == nil:
      if not leggiSaltabile: return m
      scanSaltati.add (f, leggiRigaErrore)
    else:
      scanLetti.add (f, j)
    inc scanPos
  if scanPos == scanDaLeggere.len:
    ultimaFirma = scanFirma
    # FS5: la finestra dei file non controllati compare solo se nell'insieme c'è un file che prima non c'era
    saltati = scanSaltati
    let nomi = saltati.mapIt(it[0])
    saltatiNuovi = nomi.anyIt(it notin saltatiPrima)
    saltatiPrima = nomi

proc scansiona(): (seq[(string, JsonNode)], string) =
  ## 005:2:3 Tutti i `.csc` delle cartelle, in una volta sola. Il primo che non si legge ferma la scansione (salvo i file saltati, FS1). All'avvio si usa invece la scansione a passi.
  iniziaScansione()
  while scanPos < scanDaLeggere.len:
    let m = passoScansione()
    if m.len > 0: return (@[], m)
  ultimaFirma = scanFirma
  (scanLetti, "")

proc giornali(): seq[(int, string, string)] =
  ## (indice della cartella, nome vecchio, nome nuovo); i nomi sono vuoti se la terza riga del giornale non è `KIND VECCHIO NUOVO`.
  for i in 0 ..< cartelle.len:
    if not giornaleInCartella(i): continue
    var v, n = ""
    try:
      let f = open(cartelle[i] / nomeGiornale)
      defer: f.close()
      discard f.readLine()
      discard f.readLine()
      let c = f.readLine().splitWhitespace()
      if c.len == 3 and c[0] in ["csc", "entity", "part", "id"] and c[1].len in 1 .. 64 and c[2].len in 1 .. 64 and
          c[1].allCharsInSet({'A'..'Z', 'a'..'z', '0'..'9', '_', '-'}) and c[2].allCharsInSet({'A'..'Z', 'a'..'z', '0'..'9', '_', '-'}):
        v = c[1]
        n = c[2]
    except CatchableError: discard
    result.add (i, v, n)

proc giornaleBlocca(): string =
  ## Il messaggio che rifiuta una scrittura, o "" se nessuna cartella ha il giornale: bcdd rifiuterebbe comunque (K1), l'editor non lo lancia nemmeno.
  for (i, _, _) in giornali(): return tx(kGiornalePresente, cartelle[i])

proc fileInTutti(): seq[FileIn] =
  ## I file `.csc` letti, ognuno con la cartella assoluta da cui si legge (per i riferimenti e per il registro).
  for (f, j) in caricati: result.add (f, absolutePath(cartelle[dove.getOrDefault(f, cartellaSel)]), j)

var
  cacheNote: CacheSorgenti                       # ogni sorgente citato si legge una volta; si dimentica a ogni Ricarica (e dove si dimenticano i `.md`)
  apribiliNote = initTable[string, string]()     # (file NUL nota NUL prova) -> percorso del sorgente che il controllo ha risolto: l'unico che «Apri il file» apre
  noteFile: Table[string, NoteEsito]             # per file: l'ultimo controllo, per l'elenco delle cartelle (ED20)

proc taglia300(s: string): string =
  ## ogni riga del sorgente si taglia a 300 caratteri (non a metà di un carattere).
  if s.runeLen <= 300: return s
  var n = 0
  for r in s.runes:
    if n == 300: break
    result.add $r
    inc n

proc noteJson(): JsonNode =
  ## per ogni `.csc` che entra nel modello e ha un file di note, l'esito del controllo del modulo comune (`src/bcddnote.nim`),
  ## con i dati di `check --json` che l'editor ha già: nessun processo in più. Sola lettura. I testi sono già nella lingua della finestra.
  result = newJObject()
  noteFile.clear()
  apribiliNote.clear()
  for (f, dir, j) in fileInTutti():
    let dich = dichDaCheckJson(j)
    let e = controllaNote(dir / f, righeDaCheckJson(j), dich, cacheNote, $lingua)
    if not e.presente: continue
    noteFile[f] = e
    var primo = 0
    for d in dich:
      if d.intestazione and (primo == 0 or d.da < primo): primo = d.da
    var nn = newJArray()
    for n in e.note:
      var pp = newJArray()
      for k, p in n.prove:
        var ctx = newJArray()
        for c in p.contesto: ctx.add %*{"n": c.n, "testo": taglia300(c.testo)}
        pp.add %*{"file": p.file, "riga": p.riga, "trovata": p.trovata, "rigaTrovata": p.rigaTrovata, "altrove": p.altrove,
          "motivo": p.motivo, "apribile": p.apribile, "contesto": ctx}
        if p.apribile and p.percorsoRisolto.len > 0: apribiliNote[f & "\0" & $n.indice & "\0" & $(k + 1)] = normalizedPath(absolutePath(p.percorsoRisolto))
      nn.add %*{"indice": n.indice, "blocco": n.blocco, "id": n.id, "tipo": n.tipo, "esito": n.esito, "stato": $n.stato, "motivoStato": n.motivoStato,
        "da": n.da, "a": n.a, "haTestoCsc": n.haTestoCsc, "motivo": n.motivo, "proposta": n.proposta, "fonte": n.fonte, "data": n.data, "prove": pp}
    var cn = newJObject()
    for s in StatoNota: cn[$s] = %e.conteggi[s]
    result[f] = %*{"avviso": e.avvisoFile, "troppe": e.avvisoTroppe, "primo": primo, "note": nn, "conteggi": cn}

proc domandeJson(): JsonNode =
  ## : per ogni `.csc` che ha un file di domande tenute per dopo, l'esito del modulo comune (`src/bcdddomande.nim`) con i dati
  ## di `check --json` che l'editor ha già: nessun processo in più. Sola lettura. I motivi sono già nella lingua della finestra; lo stato di ogni domanda è
  ## `orfana`, `cambiata`, `ignota` o `uguale`.
  result = newJObject()
  for (f, dir, j) in fileInTutti():
    let pDom = dir / nomeFileDomande(f)
    let df = leggiDomande(pDom, $lingua)
    if not df.esiste: continue
    let nonFile = df.nonFile          # una cartella, o un collegamento che non porta a un file, al posto del file
    var primo = 0
    for d in dichDaCheckJson(j):
      if d.intestazione and (primo == 0 or d.da < primo): primo = d.da
    var dd = newJArray()
    if df.valido:
      let blocchi = blocchiDaCheckJson(j)
      let righe = righeDaCheckJson(j)
      for d in df.domande:
        var sc = newJArray()
        for x in d.scelte: sc.add %x
        dd.add %*{"id": d.id, "tipo": d.tipoBlocco, "blocco": d.blocco, "testo": d.testo, "scelte": sc, "bozza": (if d.haBozza: %d.bozza else: newJNull()),
          "data": d.data, "modello": d.modello, "fornitore": d.fornitore, "stato": $statoDomanda(d, blocchi, righe)}
    result[f] = %*{"valido": df.valido, "motivo": df.motivo, "primo": primo, "domande": dd, "giro": fileExists(dir / (f & ".giro")), "nonFile": nonFile}

proc oggiTesto(): string = now().format("yyyy-MM-dd")

proc indicePrincipale(): int =
  ## CP8: la cartella principale se è fra le aperte, altrimenti la prima dell'elenco.
  if principaleAss.len > 0:
    for i, c in cartelle:
      if chiaveCartella(c) == chiaveCartella(principaleAss): return i
  0

proc modelloTesto(): string =
  ## Il banco più le cartelle: per ognuna il percorso, i suoi file (quelli lasciati fuori sono segnati) e se è l'evidenziata;
  ## e i nomi che stanno in più cartelle (la cartella tenuta e quella lasciata fuori).
  var m = buildBanco(titoloCartella, caricati)
  m["note"] = noteJson()                # le note di riscontro, per file
  m["domande"] = domandeJson()          # le domande tenute per dopo, per file
  aggiornaGenCoerenza()
  m["coerenza"] = %*{"presente": coerenzaPresente(), "gen": coGen, "semplifica": semplificaAperte()}          # : c'è un file della coerenza? e la «generazione» che dice alla pagina quando rileggere
  var cs = newJArray()
  for i, d in cartelle:
    var fs = newJArray()
    for (k, n) in tuttiCsc:
      if k != i: continue
      var voce = %*{"nome": n, "fuori": dove.getOrDefault(n, -1) != i}
      if not voce["fuori"].getBool:
        if n in noteFile:                              # «N note» e «(S smentite)» accanto al file
          voce["note"] = %noteFile[n].note.len
          voce["smentite"] = %noteFile[n].conteggi[snSmentita]
        for (sf, riga) in saltati:
          if sf == n: voce["saltato"] = %riga            # il file resta nell'elenco della sua cartella, non si apre
      fs.add voce
    cs.add %*{"percorso": d, "selezionata": i == cartellaSel, "file": fs}
  m["cartelle"] = cs
  # : i riferimenti a documenti esterni, le decisioni e il primo D-nnn libero, per file `.csc`
  let (ext, registri) = analisiRiferimenti(fileInTutti(), paroleRiservate, principale = principaleAss)
  m["ext"] = ext
  m["registri"] = registri
  regVisto = initTable[string, string]()
  for f, fx in ext: regVisto[f] = fx["chiaveReg"].getStr          # A6/V10: il registro di ogni file come lo vede la persona in questo disegno
  block:                                # le proposte del modulo «Copia per una nuova progettazione»
    let pr = cartelle[indicePrincipale()]
    m["copia"] = %*{"dove": doveProposto(pr), "nome": nomeProposto(pr, oggiTesto())}
  m["chi"] = %leggiChi()                # l'ultimo «Chi decide», valore iniziale della finestra «Nuova decisione»
  m["rinvioScelto"] = %*{"file": rinvioPerFile, "percorso": rinvioScelto, "mostra": rinvioMostra, "errore": rinvioErrore, "usati": rinvioUsati, "libero": rinvioLibero}
  for o in m["nomi"]:                   # : di quale cartella è la dichiarazione (il percorso: l'etichetta la calcola la pagina) (i file sono unici fra le cartelle lette)
    let i = dove.getOrDefault(o["file"].getStr, cartellaSel)
    o["cartella"] = %cartelle[i]
  var dd = newJArray()
  for (n, t, f) in doppi: dd.add %*{"nome": n, "tenuta": cartelle[t], "fuori": cartelle[f]}
  m["doppi"] = dd
  var gj = newJArray()
  for (i, v, n) in giornali(): gj.add %*{"indice": i, "cartella": cartelle[i], "vecchio": v, "nuovo": n}
  var sj = newJArray()
  for (n, riga) in saltati:
    let i = dove.getOrDefault(n, cartellaSel)
    sj.add %*{"file": n, "cartella": cartelle[i], "errore": riga}
  m["saltati"] = sj                       # i file non controllati da `bcdd`; `saltatiNuovi`: la pagina apre la finestra (solo se ce n'è uno che prima non c'era, FS5)
  m["saltatiNuovi"] = %saltatiNuovi
  m["giornali"] = gj                    # le cartelle con una rinomina interrotta (la striscia «Ripristina», le azioni che scrivono spente)
  $m

# 005:2:4 Nim -> pagina
when defined(bcddEditorProva):
  proc prossimoClic()

proc cbEsito(valore: string, haValore: bool, errore: string, dato: int) {.nimcall.} =
  if errore.len > 0: traccia("errore_js " & errore)

when defined(bcddEditorProva):
  proc cbClic(valore: string, haValore: bool, errore: string, dato: int) {.nimcall.} =
    var r = "0"
    if haValore: r = valore
    if errore.len > 0: traccia("errore_js " & errore)
    if r.startsWith("Q:"):
      traccia("sonda " & r)
      r = "0"
    if r == "0": prossimoClic()

  proc prossimoClic() =
    if clicDaFare.len == 0: return
    let t = clicDaFare[0]
    clicDaFare.delete(0)
    if t == "~":
      traccia("attesa_fuoco")
      attesaAttiva = true
      return
    if t == "ATTESA":
      traccia("attesa_disegno")            # aspetta il prossimo disegno (la risposta di una rilettura che la pagina chiede da sé dopo un disegno)
      return
    traccia("clic " & t)
    valuta("", "bcddProvaClic(" & escapeJson(t) & ")", cbClic)

proc cbDisegno(valore: string, haValore: bool, errore: string, dato: int) {.nimcall.} =
  when defined(bcddEditorProva):
    if haValore and fileTraccia.len > 0:
      writeFile(fileTraccia & ".pagina." & $dato, valore)
      traccia("pagina " & $dato)
  if errore.len > 0: traccia("errore_js " & errore)
  when defined(bcddEditorProva):
    prossimoClic()

proc disegna(testo: string, esito: JsonNode) =
  inApertura = false                      # TM7: il primo disegno chiude l'apertura
  saltatiNuovi = false                    # FS5: la finestra dei file non controllati si apre con questo disegno, una volta
  inc numDisegno
  traccia("disegno " & $numDisegno & " sha256:" & toLowerAscii($secureHash(Sha_256, testo)))
  ultimoTesto = testo.replace("\"saltatiNuovi\":true", "\"saltatiNuovi\":false")        # il confronto di `rinfresca` non vede la finestra dei saltati, che si apre una volta sola
  let ora = now().format("HH:mm:ss")
  let chiamata = "bcddDisegna(" & escapeJson(testo) & ", " & escapeJson(ora) & ", " & escapeJson($esito) & ", " &
    escapeJson(daSelezionare) & ");"
  daSelezionare = ""
  when defined(bcddEditorProva):
    valuta(chiamata, "document.body.textContent + bcddProvaStato()", cbDisegno, numDisegno)
  else:
    valuta(chiamata, "", cbDisegno, numDisegno)

proc esitoJson(ok: bool, testo: string): JsonNode =
  result = newJObject()
  result["ok"] = %ok
  result["testo"] = %testo
  result["annulla"] = %(if ultima.len > 0: descrUltima else: "")
  if registrata.len > 0: result["registrata"] = %registrata          # la riga è nel registro, anche se l'approvazione non è riuscita (W11)
  if dentroDopo: result["dentro"] = %true
  if fileCambiatoFuori: result["cambiato"] = %true             # la pagina chiude il modulo aperto
  if completaEsito != nil: result["completa"] = completaEsito
  if coerenzaEsito != nil: result["coerenza"] = coerenzaEsito
  if semplificaEsito != nil: result["semplifica"] = semplificaEsito
  if not ok and offertaNb != nil: result["offerta"] = offertaNb
  # 005:2:7 (pezzo 6) Se l'errore parla di righe precise, la pagina apre la casella di testo su di esse
  if not ok and rifCasella.da > 0:
    result["casella"] = %*{"tipo": rifCasella.tipo, "nome": rifCasella.nome, "da": rifCasella.da, "a": rifCasella.a}

# 005:2:6 Completa: i tempi 1 e 2 di `bcdd refine --json` chiamano l'LLM e durano. Si lanciano con
# g_subprocess_communicate_async: il ciclo di GTK resta libero e «Ferma» manda SIGINT a bcdd (che esce con 130). Il tempo 3
# e `--cancel` non chiamano l'LLM e sono azioni come le altre (eseguiAzione).
proc aggiornaCompleta(payload: JsonNode) =
  inc numDisegno
  traccia("disegno " & $numDisegno & " completa")
  let chiamata = "bcddCompleta(" & escapeJson($payload) & ");"
  when defined(bcddEditorProva):
    valuta(chiamata, "document.body.textContent + bcddProvaStato()", cbDisegno, numDisegno)
  else:
    valuta(chiamata, "", cbDisegno, numDisegno)

proc consegnaRefine(tempo, codice: int, o, e: string) =
  var p = newJObject()
  p["tempo"] = %tempo
  p["codice"] = %codice
  p["errore"] = %e.strip(leading = false, chars = {'\n'})
  p["fermato"] = %refFermato
  var u: JsonNode = newJNull()
  try:
    let j = parseJson(o)
    if j.kind == JObject and j.hasKey("forma") and j["forma"].kind == JString and j["forma"].getStr == "bcdd-giro": u = j
  except CatchableError: discard
  p["uscita"] = u
  aggiornaCompleta(p)

proc rinfresca(esito: JsonNode)

proc fineRefine(o, e: string, codice: int, segnalato: bool) {.nimcall.} =
  let c = if segnalato and refFermato: 130 else: codice
  traccia("fine refine tempo " & $refTempo & " codice " & $c)
  consegnaRefine(refTempo, c, o, e)
  if refTempo == 2 and c != 130:
    # : il tempo 2 con domande tenute scrive il loro file, anche quando il file è cambiato (codice 1): il riquadro della Scheda si
    # aggiorna (rilettura) e la striscia d'esito dice quante sono. Un tempo 2 senza `tenute` non cambia niente qui.
    try:
      let j = parseJson(o)
      if j.kind == JObject and j.hasKey("tenute") and j["tenute"].kind == JArray and j["tenute"].len > 0:
        let n = j["tenute"].len
        rinfresca(esitoJson(true, if n == 1: tx(kDomEsito) else: tx(kDomEsitoN, n)))
    except CatchableError: discard

proc avviaRefine(tempo: int, args: seq[string], input: string) =
  ## Lancia il tempo 1 o 2; se non parte, lo dice alla pagina come un errore di bcdd (codice 255).
  traccia("lancio --lang " & $lingua & " " & args.join(" "))
  refTempo = tempo
  refFermato = false
  let v = @[programma, "--lang", $lingua] & args           # ogni lancio porta --lang con la lingua effettiva, mai quella dell'ambiente
  var m = ""
  if not avviaAsincrono(v, input, fineRefine, m): consegnaRefine(tempo, 255, "", m)

# 005:2:10 «Verifica la coerenza»: una chiamata all'LLM, come Completa (asincrona, con «Ferma» che manda SIGINT, fuori dai 30 s dei comandi).
# `--show` e `--decide` non chiamano l'LLM e sono comandi come gli altri (eseguiBcdd). L'uscita arriva alla pagina con `bcddCoerenza`.
proc aggiornaCoerenza(payload: JsonNode) =
  inc numDisegno
  traccia("disegno " & $numDisegno & " coerenza")
  let chiamata = "bcddCoerenza(" & escapeJson($payload) & ");"
  when defined(bcddEditorProva):
    valuta(chiamata, "document.body.textContent + bcddProvaStato()", cbDisegno, numDisegno)
  else:
    valuta(chiamata, "", cbDisegno, numDisegno)

proc uscitaCoerenza(o: string): JsonNode =
  ## L'uscita `bcdd-coerenza-esito` (o l'errore con `forma` `bcdd-errore`, se c'è), o nil.
  try:
    let j = parseJson(o)
    if j.kind == JObject: return j
  except CatchableError: discard
  nil

proc coerenzaScritta() =
  ## Il file della coerenza lo scrive solo `bcdd consistency`: se i `.csc` sono quelli di prima, la firma nuova è quella buona (niente «cambiato da fuori»).
  if senzaCoerenza(firmaCartella()) == senzaCoerenza(ultimaFirma): ultimaFirma = firmaCartella()
  aggiornaGenCoerenza()

proc fineCoerenza(o, e: string, codice: int, segnalato: bool) {.nimcall.} =
  let c = if segnalato and refFermato: 130 else: codice
  traccia("fine coerenza codice " & $c)
  coerenzaScritta()
  var p = newJObject()
  p["quale"] = %"avvia"
  p["tipo"] = %coTipo
  p["nome"] = %coNome
  p["codice"] = %c
  p["errore"] = %e.strip(leading = false, chars = {'\n'})
  p["fermato"] = %refFermato
  let u = uscitaCoerenza(o)
  p["uscita"] = if u == nil: newJNull() else: u
  p["gen"] = %coGen
  aggiornaCoerenza(p)

proc argomentiCoerenza(file: string): seq[string] =
  @["consistency", "--json", file] & argomentiDir(cartelle, cartellaDi(file))

proc aggiornaSemplifica(payload: JsonNode) =
  inc numDisegno
  traccia("disegno " & $numDisegno & " semplifica")
  let chiamata = "bcddSemplifica(" & escapeJson($payload) & ");"
  when defined(bcddEditorProva):
    valuta(chiamata, "document.body.textContent + bcddProvaStato()", cbDisegno, numDisegno)
  else:
    valuta(chiamata, "", cbDisegno, numDisegno)

proc avviaLLM(args: seq[string], file: string, fine: FineProcesso, p: JsonNode, riporta: proc (x: JsonNode) {.nimcall.}) =
  ## Il lancio asincrono di una chiamata all'LLM (verifica della coerenza, proposte di semplificazione): `p` è il messaggio per la pagina se il lancio non riesce.
  refFermato = false
  try: setCurrentDir(cartelle[cartellaDi(file)])
  except OSError: discard
  traccia("lancio --lang " & $lingua & " " & args.join(" "))
  let v = @[programma, "--lang", $lingua] & args           # come ogni lancio, con la lingua effettiva
  var m = ""
  if not avviaAsincrono(v, "", fine, m):
    p["codice"] = %255
    p["errore"] = %m
    riporta(p)

proc avviaCoerenza(tipo, nome, file, modello: string) =
  coTipo = tipo
  coNome = nome
  var p = newJObject()
  p["quale"] = %"avvia"
  p["tipo"] = %tipo
  p["nome"] = %nome
  p["fermato"] = %false
  p["uscita"] = newJNull()
  p["gen"] = %coGen
  avviaLLM(argomentiCoerenza(file) & @["--csc", nome, "--modello", modello], file, fineCoerenza, p, aggiornaCoerenza)

# 005:2:11 «Semplifica»: le proposte (una chiamata all'LLM, come Completa e la verifica) stanno in `FILE.semplifica`, che scrive solo `bcdd simplify`;
# la finestra manda numeri (`--accept`, `--cancel`) e legge con `--show`. L'uscita arriva alla pagina con `bcddSemplifica`.
var smTipo, smNome: string

proc fineSemplifica(o, e: string, codice: int, segnalato: bool) {.nimcall.} =
  let c = if segnalato and refFermato: 130 else: codice
  traccia("fine semplifica codice " & $c)
  coerenzaScritta()
  var p = newJObject()
  p["quale"] = %"avvia"
  p["tipo"] = %smTipo
  p["nome"] = %smNome
  p["codice"] = %c
  p["errore"] = %e.strip(leading = false, chars = {'\n'})
  p["fermato"] = %refFermato
  let u = uscitaCoerenza(o)
  p["uscita"] = if u == nil: newJNull() else: u
  p["gen"] = %coGen
  aggiornaSemplifica(p)

proc argomentiSemplifica(file: string): seq[string] =
  @["simplify", "--json", file] & argomentiDir(cartelle, cartellaDi(file))

proc avviaSemplifica(tipo, nome, file, modello: string) =
  smTipo = tipo
  smNome = nome
  var p = newJObject()
  p["quale"] = %"avvia"
  p["tipo"] = %tipo
  p["nome"] = %nome
  p["fermato"] = %false
  p["uscita"] = newJNull()
  p["gen"] = %coGen
  avviaLLM(argomentiSemplifica(file) & @["--csc", nome, "--modello", modello], file, fineSemplifica, p, aggiornaSemplifica)

# 005:3:1 Le azioni del banco: una scrittura per volta, con `bcdd save` o `bcdd new`
proc fileDiEntita(nome: string): string =
  for (f, j) in caricati:
    if bloccoEntita(j, nome) != nil: return f

proc esisteCsc(nome: string): bool =
  for (_, j) in caricati:
    for b in j["blocchi"]:
      if b["tipo"].getStr == "CSC" and b["intestazione_valida"].getBool and b["nome"].getStr == nome: return true

proc nomeLibero(nome: string): bool =
  ## Nessuna entità né CSC della cartella ha già questo nome, e nessun file si chiama così.
  if fileSuDisco(nome) or esisteCsc(nome): return false
  for (_, j) in caricati:
    if bloccoEntita(j, nome) != nil: return false
  true

proc fileSaltato(file: string): bool =
  ## un file che `bcdd` non ha controllato non si scrive.
  for (n, _) in saltati:
    if n == file: return true

proc salva(file, expect, testo: string): string =
  if fileSaltato(file): return tx(kFileSaltato, file)
  var prima = ""
  if expect != "nuovo":
    try: prima = readFile(percorso(file))
    except IOError: discard
  let (_, e, c) = eseguiBcdd(@["save", file, "--expect", expect], testo)
  if c != 0:
    if comandoInterrotto:
      # TM8 (b): un `save` interrotto che ha comunque scritto (il file sul disco non è più quello di prima) conta come fatto, con l'impronta di adesso
      var ora = ""
      var c1 = false
      try:
        ora = readFile(percorso(file))
        c1 = true
      except IOError: discard
      if c1 and (expect == "nuovo" or ora != prima):
        scritti.add file
        modifiche.add Modifica(file: file, prima: prima, dopo: improntaDi(ora), creato: expect == "nuovo")
    return e.strip(leading = false, chars = {'\n'})
  scritti.add file
  modifiche.add Modifica(file: file, prima: prima, dopo: improntaDi(testo), creato: expect == "nuovo")

proc creaCsc(nome: string): string =
  let (_, e, c) = eseguiBcdd(@["new", nome])
  if c != 0:
    if comandoInterrotto and fileSuDisco(nome):               # TM8 (b): un `new` interrotto che il file l'ha creato conta come fatto
      scritti.add nome & ".csc"
      modifiche.add Modifica(file: nome & ".csc", creato: true)
    return e.strip(leading = false, chars = {'\n'})
  scritti.add nome & ".csc"
  modifiche.add Modifica(file: nome & ".csc", creato: true)

proc togliFile(file: string): string =
  ## 005:3:7 Il file di un'entità si toglie solo con `bcdd save --remove --expect IMPRONTA`, che lascia FILE.prima.
  var prima = ""
  try: prima = readFile(percorso(file))
  except IOError: return tx(kNonRiescoLeggere, file)
  let imp = improntaDi(prima)
  if fileSaltato(file): return tx(kFileSaltato, file)
  let atteso = vistaFile.getOrDefault(file, imp)         # CF1: l'impronta com'era davanti alla persona
  if imp != atteso:
    fileCambiatoFuori = true
    return tx(kFileCambiatoLetto, file)
  let (_, e, c) = eseguiBcdd(@["save", file, "--remove", "--expect", imp])
  if c != 0:
    if comandoInterrotto and not fileExists(percorso(file)):   # TM8 (b): un `--remove` interrotto che il file l'ha tolto conta come fatto
      tolti.add file
      modifiche.add Modifica(file: file, prima: prima, dopo: imp, tolto: true)
    return e.strip(leading = false, chars = {'\n'})
  tolti.add file
  modifiche.add Modifica(file: file, prima: prima, dopo: imp, tolto: true)

proc creaEntita(nome, scopo: string): string =
  if not nomeValido(nome): return tx(kNomeNonValidoMin, nome)
  if nomeDispositivoWindows(nome): return tx(kNomeDispositivo, nome)     # su ogni sistema, come `bcdd new`: la CSC deve poter passare a Windows
  if not scopoValido(scopo): return tx(kScopoUnaFrase)
  if not nomeLibero(nome): return tx(kNomeGiaUsatoCartella, nome)
  salva(nome & ".csc", "nuovo", nuovaEntita(nome, scopo))

proc assicuraCsc(nome: string): string =
  if not nomeValido(nome): return tx(kNomeNonValidoMin, nome)
  if nomeDispositivoWindows(nome) and not esisteCsc(nome): return tx(kNomeDispositivo, nome)
  if esisteCsc(nome): return ""
  if fileSuDisco(nome): return tx(kCscEsisteNonContiene, nome)
  creaCsc(nome)

type Composizione = proc(raw: string, j: JsonNode, errore: var string): string

proc preparaFile(file: string, comp: Composizione, imp, nuovo: var string): string =
  ## Legge il file, lo ricontrolla (deve essere ancora quello) e compone il testo nuovo, senza scriverlo: `imp` è l'impronta di quello che si è letto.
  ## «Nuova versione» su più file prepara tutti i file prima di scriverne uno.
  var raw: string
  try: raw = readFile(percorso(file))
  except IOError: return tx(kNonRiescoLeggere, file)
  imp = "sha256:" & toLowerAscii($secureHash(Sha_256, raw))
  if fileSaltato(file): return tx(kFileSaltato, file)
  # l'impronta attesa è quella che la persona aveva davanti (prima della rilettura dell'azione); per un file già scritto da questa
  # stessa azione è quella scritta (`Modifica.dopo`). Se il disco è diverso non si scrive: la pagina si ridisegna col file com'è adesso (CF3)
  var atteso = vistaFile.getOrDefault(file, imp)
  for i in countdown(modifiche.high, 0):
    if modifiche[i].file == file and not modifiche[i].tolto and modifiche[i].dopo.len > 0:       # un file creato da `bcdd new` non ha impronta scritta: nessun confronto
      atteso = modifiche[i].dopo
      break
  if imp != atteso:
    fileCambiatoFuori = true
    return tx(kFileCambiatoLetto, file)
  let (j, m) = leggiFile(file)
  if j == nil: return m
  if j["impronta"].getStr != imp: return tx(kFileCambiatoLeggevo, file)
  var errore = ""
  nuovo = comp(raw, j, errore)
  if errore.len > 0: return errore

proc modificaFile(file: string, comp: Composizione): string =
  ## Legge il file, lo ricontrolla (deve essere ancora quello), compone il testo nuovo e lo salva con la sua impronta.
  var imp, nuovo: string
  result = preparaFile(file, comp, imp, nuovo)
  if result.len > 0: return
  result = salva(file, imp, nuovo)

proc modificaEntita(entita: string, comp: Composizione): string =
  let file = fileDiEntita(entita)
  if file.len == 0: return tx(kNonTrovoEntitaCartella, entita)
  modificaFile(file, comp)

proc fileDiCsc(nome: string): string =
  for (f, j) in caricati:
    if bloccoDi(j, "CSC", nome) != nil: return f

proc modificaScheda(tipo, nome: string, comp: Composizione): string =
  ## L'entità o la CSC `nome` della scheda: il suo file, in un'unica scrittura.
  let file = if tipo == "entita": fileDiEntita(nome) else: fileDiCsc(nome)
  if file.len == 0: return tx(kNonTrovoCartella, nome)
  modificaFile(file, comp)

proc rimettiScritti(): string                 # definita più sotto (005:3:9)

type VoceNv = object
  tipoB, nome, versione, file: string
  ids: seq[string]

proc ripetiTesto(r: JsonNode): string =
  ## La frase «Ora si può ripetere: …» per l'azione bloccata che la pagina ricorda: chiave e argomenti, tutti già controllati dalla forma.
  if r.kind != JArray or r.len < 2: return ""
  let k = r[0].getStr
  proc ar(i: int): string = (if i < r.len: r[i].getStr else: "")
  let frase = case k
    of "togli_entita": tx(kRipTogliEntita, ar(1))
    of "togli_csc": tx(kRipTogliCsc, ar(1))
    of "sposta": tx(kRipSposta, ar(1), ar(2))
    of "porta_fuori": tx(kRipPortaFuori, ar(1), ar(2))
    of "ordine": tx(kRipOrdine, ar(1))
    of "rinomina": tx(kRipRinomina, ar(1), ar(2))
    else: ""
  if frase.len == 0: "" else: tx(kRipetiAzione, frase)

proc nuovaVersioneVoci(a: JsonNode): string =
  ## «Nuova versione» di uno o più blocchi, anche di file diversi, come una sola azione. Prima si compongono tutti i
  ## file (impronta e testo nuovo, niente scritto); poi una `bcdd save --expect` per file, nell'ordine delle voci. Se una save non riesce, `rimettiScritti`
  ## (con `nvInCorso`) rimette i file già scritti con `save --undo`. La forma di prima, un blocco solo (`tipo`, `nome`, `versione`, `righe`), è una voce.
  var voci: seq[VoceNv]
  var frase = a["frase"].getStr.strip
  proc voce(tipo, nome, versione: string, righe: JsonNode): VoceNv =
    result = VoceNv(tipoB: (if tipo == "entita": "ENTITY" else: "CSC"), nome: nome, versione: versione,
      file: (if tipo == "entita": fileDiEntita(nome) else: fileDiCsc(nome)))
    for x in righe: result.ids.add x.getStr
  if a.hasKey("voci"):
    for x in a["voci"]: voci.add voce(x["tipo"].getStr, x["nome"].getStr, x["versione"].getStr.strip, x["righe"])
  else:
    voci.add voce(a["tipo"].getStr, a["nome"].getStr, a["versione"].getStr, a["righe"])
  if voci.len == 0: return tx(kAzioneSconosciuta)
  for v in voci:
    if v.file.len == 0: return tx(kNonTrovoCartella, v.nome)
  result = validaCommento(frase)
  if result.len > 0: return
  var ordineFile: seq[string]
  for v in voci:
    if v.file notin ordineFile: ordineFile.add v.file
  var piani: seq[(string, string, string)]            # file, impronta letta, testo nuovo
  for f in ordineFile:
    var mie: seq[VoceNv]
    for v in voci:
      if v.file == f: mie.add v
    # i blocchi di uno stesso file dal fondo: una riga inserita sotto non sposta quelle dei blocchi sopra, quindi i numeri di riga del `check` letto restano validi
    let comp = proc(raw: string, j: JsonNode, errore: var string): string =
      var ordinate = mie
      ordinate.sort(proc (x, y: VoceNv): int =
        let bx = bloccoDi(j, x.tipoB, x.nome)
        let by = bloccoDi(j, y.tipoB, y.nome)
        cmp(if by == nil: 0 else: by["da"].getInt, if bx == nil: 0 else: bx["da"].getInt))
      var testo = raw
      for v in ordinate:
        testo = nuovaVersione(testo, j, v.tipoB, v.nome, v.versione, frase, v.ids, errore)
        if errore.len > 0:
          if voci.len > 1: errore = v.nome & ": " & errore         # NM6: il messaggio nomina il blocco
          return
      testo
    var imp, nuovo = ""
    result = preparaFile(f, comp, imp, nuovo)
    if result.len > 0: return
    piani.add (f, imp, nuovo)
  var n = 0
  for (f, imp, nuovo) in piani:
    inc n
    when defined(bcddEditorProva):
      # solo la versione di prova: `ostacolo:N` cambia fuori il file della N-esima scrittura un attimo prima di salvarlo, così `bcdd save` la rifiuta (AC-710)
      let gancio = getEnv("BCDD_EDITOR_PROVA_NV")                  # nome solo nella versione di prova
      if gancio == "ostacolo:" & $n:
        try:
          let h = open(percorso(f), fmAppend)
          h.write "\n"
          h.close()
        except IOError: discard
    result = salva(f, imp, nuovo)
    if result.len > 0: return result & rimettiScritti()
  when defined(bcddEditorProva):
    # solo la versione di prova: `dopo:FILE` cambia fuori quel file appena finite le scritture, per provare «Torna indietro» con un file cambiato (AC-711)
    let gancioDopo = getEnv("BCDD_EDITOR_PROVA_NV")                  # nome solo nella versione di prova
    if gancioDopo.startsWith("dopo:"):
      try:
        let h = open(percorso(gancioDopo[5 .. ^1]), fmAppend)
        h.write "-- cambiato dopo\n"
        h.close()
      except IOError: discard
  if a.hasKey("ripeti"):
    let rp = ripetiTesto(a["ripeti"])
    if rp.len > 0: notaEsito = rp

proc entitaJ(nome: string): JsonNode =
  ## Il banco si costruisce una volta e si legge com'è: niente `$` e parseJson di mezzo.
  let m = buildBanco(titoloCartella, caricati)
  for e in m["entita"]:
    if e["nome"].getStr == nome: return e

proc parteDi(e: JsonNode, parte: string): JsonNode =
  if e == nil: return nil
  for p in e["parti"]:
    if p["parte"].getStr == parte: return p

proc parteDiRiga(e: JsonNode, parte, riga: string): JsonNode =
  ## La parte del modello con quel nome alla riga indicata (`riga` di sole cifre): le scelte di una variante ripetono i nomi,
  ## la riga no. nil se a quella riga non c'è una parte con quel nome.
  if e == nil or riga.len == 0 or not riga.allCharsInSet({'0' .. '9'}): return nil
  let n = parseInt(riga)
  for p in e["parti"]:
    if p["parte"].getStr == parte and p["riga"].getInt == n: return p

proc rileggi(): string =
  let (c, m) = scansiona()
  if m.len > 0: return m
  caricati = c

proc annullaUltima(): string =
  ## 005:3:3 Riscrive i file dell'ultima azione com'erano prima, ognuno con `bcdd save` e l'impronta di adesso. Se uno è cambiato
  ## da un altro programma dopo l'azione non si torna indietro. I file che l'azione ha creato restano: un `.csc` non si cancella.
  if ultima.len == 0: return tx(kNienteTornare)
  var daRiscrivere: seq[Modifica]
  var restano: seq[string]
  for m in ultima:
    if m.creato:
      restano.add m.file
      continue
    if m.tolto:
      if fileExists(percorso(m.file)): return tx(kFileTornatoAltro, m.file)
      daRiscrivere.add m
      continue
    var ora: string
    try: ora = readFile(percorso(m.file))
    except IOError: return tx(kFileNonSiLegge, m.file)
    if improntaDi(ora) != m.dopo: return tx(kFileModificatoAltro, m.file)
    daRiscrivere.add m
  if daRiscrivere.len == 0:
    return tx(kUltimaSoloCreato, restano.join(", "))
  for i in countdown(daRiscrivere.high, 0):
    let m = daRiscrivere[i]
    if m.tolto:
      # 005:3:3 il file tolto torna con `save --undo --expect nuovo`, che toglie FILE.prima
      let (_, e, c) = eseguiBcdd(@["save", m.file, "--undo", "--expect", "nuovo"])
      if c != 0: return e.strip(leading = false, chars = {'\n'})
      scritti.add m.file
    elif ultimaVersione:
      # 005:3:3 dopo «Nuova versione» la save normale rifiuterebbe di rimettere righe approvate: `save --undo` rimette il testo
      # esatto di prima (e toglie FILE.prima), solo se il file è ancora quello scritto dall'azione
      let (_, e, c) = eseguiBcdd(@["save", m.file, "--undo", "--expect", m.dopo])
      if c != 0: return e.strip(leading = false, chars = {'\n'})
      scritti.add m.file
    else:
      result = salva(m.file, m.dopo, m.prima)
      if result.len > 0: return
  if restano.len > 0: notaEsito = if restano.len == 1: tx(kRestaUnFile, restano[0]) else: tx(kRestanoFile, restano.join(", "))
  if ultimaDecisione.len > 0:
    # W11: «Torna indietro» riporta la CSC com'era e non toglie la riga dal registro; lo dice una volta
    notaEsito.add (if notaEsito.len > 0: "; " else: "") & tx(kRegTornaIndietro, ultimaDecisione)
    ultimaDecisione = ""
  if ultimaRisposta:
    # le domande a cui si è risposto non sono rimesse fra quelle tenute; un frammento in minuscolo come quello della decisione
    notaEsito.add (if notaEsito.len > 0: "; " else: "") & tx(kDomTornaIndietro)
    ultimaRisposta = false
  ultima = @[]
  descrUltima = ""

proc contiene(radice, cercata: string): bool =
  ## 005:3:8 `cercata` è `radice` o sta dentro di lei, anche alla lontana (per le parti dichiarate nei file letti).
  let m = buildBanco(titoloCartella, caricati)
  var visti: seq[string]
  var pila = @[radice]
  while pila.len > 0:
    let x = pila.pop
    if x == cercata: return true
    if x in visti: continue
    visti.add x
    for e in m["entita"]:
      if e["nome"].getStr == x:
        for p in e["parti"]: pila.add p["entita"].getStr

proc rimettiScritti(): string =
  ## 005:3:9 Un'azione a più scritture che si ferma a metà rimette da sola com'erano i file già scritti (come «Torna indietro»).
  ## Ritorna la frase da aggiungere all'errore; l'ultima azione riuscita di prima resta quella che era.
  ## vale per ogni azione con più scritture; i file creati restano (un `.csc` non si cancella) e la frase lo dice.
  if modifiche.len == 0: return ""
  var creati: seq[string]
  var altri = false
  for m in modifiche:
    if m.creato: creati.add m.file
    else: altri = true
  let resta = if creati.len == 0: "" elif creati.len == 1: tx(kRestaUnFile, creati[0]) else: tx(kRestanoFile, creati.join(", "))
  let precedente = (ultima, descrUltima, ultimaVersione)
  let precRisposta = ultimaRisposta
  ultimaRisposta = false                              # il frammento riguarda solo l'ultima azione riuscita, non questa a metà
  var r = ""
  if altri:
    ultima = modifiche
    ultimaVersione = nvInCorso                        # dopo «Nuova versione» la save normale rifiuterebbe di rimettere righe approvate: `save --undo`
    r = annullaUltima()
    (ultima, descrUltima, ultimaVersione) = precedente
    ultimaRisposta = precRisposta
    notaEsito = ""                                   # la nota di `annullaUltima` sui file che restano è già in `resta`: l'esito è un errore e porta solo questa frase
  modifiche = @[]
  scritti = @[]
  tolti = @[]
  ultimaRisposta = precRisposta
  var frase = if not altri: "" elif r.len == 0: tx(kRimessiScritti) else: tx(kNonRimessiScritti, r)
  if resta.len > 0:
    let r1 = resta.strip(leading = true, trailing = true)
    frase = (if frase.len > 0: frase.strip(leading = false, chars = {'.'}) & "; " & r1 & "." else: " " & capitalizeAscii(r1) & ".")
  frase

proc scriviPosto(c, posto, entita: string, molt = ""): string =
  modificaEntita(c, proc(raw: string, j: JsonNode, errore: var string): string =
    aggiungiParte(raw, j, c, posto, entita, errore, molt))

proc controlloMolt(molt: string): string =
  ## la molteplicità scritta dalla pagina, `m .. n` o "", riletta come E19 (la pagina la controlla già, qui si ricontrolla).
  if molt.len == 0: return ""
  let k = molt.find(" .. ")
  if k < 0: return validaMolteplicita(molt, molt)               # `n` è `n .. n`
  validaMolteplicita(molt[0 ..< k], molt[k + 4 .. ^1])

proc controlliInterno(eC: JsonNode, posto, entita, c: string): string =
  ## Le regole di «Metti dentro» e «Sposta in» per l'entità `entita` che va in `c` al posto `posto`.
  if not nomeValido(posto): return tx(kNomeNonValidoMin, posto)
  if posto in paroleRiservate: return tx(kParolaRiservataMin, posto)
  if eC == nil: return tx(kNonTrovoEntitaCartella, c)
  if entita == c: return tx(kNonDentroSeStessa, entita)
  if contiene(entita, c): return tx(kGiaDentroGiro, c, entita)
  if parteDi(eC, posto) != nil: return tx(kHaGiaPosto, c, posto)

proc scriviCompleta(a: JsonNode): string =
  ## 005:3:4 Il tempo 3 di Completa: bcdd compone e scrive CSC e dialogo; qui si ricordano i file toccati (per «Torna indietro di
  ## un'azione»: riscrive tutti e due com'erano; un dialogo che prima non c'era non si cancella, resta) e si ricava l'esito.
  let file = if a["tipo"].getStr == "entita": fileDiEntita(a["nome"].getStr) else: fileDiCsc(a["nome"].getStr)
  if file.len == 0: return tx(kNonTrovoCartella, a["nome"].getStr)
  let dlg = file & ".dialogo"
  var cscPrima, dlgPrima = ""
  let dlgEsisteva = fileExists(percorso(dlg))
  try:
    cscPrima = readFile(percorso(file))
    if dlgEsisteva: dlgPrima = readFile(percorso(dlg))
  except IOError: return tx(kNonRiescoLeggere, file)
  var acc = newJArray()
  for x in a["accettate"]: acc.add x
  var ingresso = %*{"accettate": acc}
  if a.hasKey("corrette") and a["corrette"].len > 0: ingresso["corrette"] = a["corrette"]       # le righe modificate dalla persona; i controlli li rifà `bcdd`
  let (o, e, c) = eseguiBcdd(@["refine", "--json", "--accept", file], $ingresso)
  # ciò che è cambiato davvero, anche se il comando è finito male a metà (il CSC scritto e il dialogo no)
  try:
    let cscDopo = readFile(percorso(file))
    if cscDopo != cscPrima:
      scritti.add file
      modifiche.add Modifica(file: file, prima: cscPrima, dopo: improntaDi(cscDopo))
    if fileExists(percorso(dlg)):
      let dlgDopo = readFile(percorso(dlg))
      if not dlgEsisteva or dlgDopo != dlgPrima:
        scritti.add dlg
        modifiche.add Modifica(file: dlg, prima: dlgPrima, dopo: improntaDi(dlgDopo), creato: not dlgEsisteva)
  except IOError: discard
  var j: JsonNode = nil
  try: j = parseJson(o)
  except CatchableError: discard
  if c == 0 and j != nil and j.kind == JObject and j.hasKey("scritto") and j["scritto"].kind == JObject:
    var parti: seq[string]
    for k in ["csc", "dialogo"]:
      if j["scritto"].hasKey(k) and j["scritto"][k].kind == JString:
        parti.add tx(if k == "csc": kRigheScritte else: kDialogoScritto, j["scritto"][k].getStr)
    notaEsito = if parti.len > 0: parti.join("; ") else: tx(kNienteDaScrivere)
    completaEsito = %*{"stato": "chiuso", "scritto": parti.len > 0}           # «scritto» dice alla pagina di portare la Scheda in alto (dove sono le righe da approvare)
    rispostaGiro = j.hasKey("tolte")                                         # giro di risposta a domande tenute per dopo
    return ""
  if c == 1 and j != nil and j.kind == JObject and j.hasKey("errore") and j["errore"].kind == JString and j["errore"].getStr == "domande_non_aggiornate":
    # : il .csc e il dialogo sono scritti e il giro è chiuso: niente «copia», niente «riprova»; il messaggio è questo, senza il prefisso di bcdd
    completaEsito = %*{"stato": "chiuso"}
    rispostaGiro = true
    # il testo è quello di bcdd (kDomNonAggiornate del suo catalogo, nella lingua del lancio), tolto il prefisso «bcdd refine: » (§8 «Dove sta ogni voce»)
    let msgD = e.strip(chars = {'\n', ' '})
    let kD = msgD.find(": ")
    return if kD > 0: msgD[kD + 2 .. ^1] else: msgD
  if c == 1 and j != nil and j.kind == JObject and j.hasKey("errore") and j["errore"].kind == JString and
      j["errore"].getStr in ["file_cambiato", "dialogo_non_scritto"]:
    completaEsito = %*{"stato": "copia", "uscita": j}
  elif c == 2 and j != nil and j.kind == JObject and j.hasKey("errore") and j["errore"].kind == JString and j["errore"].getStr == "corretta_rifiutata":
    completaEsito = %*{"stato": "corretta_rifiutata", "uscita": j}                  # niente scritto, giro aperto: la pagina riapre il modulo di quella riga
  else:
    completaEsito = %*{"stato": "riprova"}
  e.strip(leading = false, chars = {'\n'})

proc mostraSemplifica(tipo, nome: string) =
  ## `simplify --show` per rimostrare le proposte rimaste in `FILE.semplifica`; niente chiamata all'LLM. Non si tiene in memoria: il file può sparire con `file_cambiato`.
  var p = newJObject()
  p["quale"] = %"mostra"
  p["tipo"] = %tipo
  p["nome"] = %nome
  let file = if tipo == "entita": fileDiEntita(nome) else: fileDiCsc(nome)
  if file.len == 0:
    p["codice"] = %255
    p["errore"] = %tx(kNonTrovoCartella, nome)
    p["uscita"] = newJNull()
  else:
    let (o, e, c) = eseguiBcdd(argomentiSemplifica(file) & @["--show"])
    p["codice"] = %(if comandoInterrotto: 255 else: c)
    p["errore"] = %e.strip(leading = false, chars = {'\n'})
    let u = uscitaCoerenza(o)
    p["uscita"] = if u == nil: newJNull() else: u
  aggiornaGenCoerenza()
  p["gen"] = %coGen
  aggiornaSemplifica(p)

proc accettaSemplifica(a: JsonNode): string =
  ## : `simplify --accept` scrive un solo file con `bcddsafe` e `FILE.prima`: è un'azione per «Torna indietro» (`save --undo`, `ultimaVersione`).
  let file = if a["tipo"].getStr == "entita": fileDiEntita(a["nome"].getStr) else: fileDiCsc(a["nome"].getStr)
  if file.len == 0: return tx(kNonTrovoCartella, a["nome"].getStr)
  var prima = ""
  try: prima = readFile(percorso(file))
  except IOError: return tx(kNonRiescoLeggere, file)
  var acc = newJArray()
  for x in a["accettate"]: acc.add x
  let ingresso = %*{"accettate": acc, "versione": a["versione"].getStr, "frase": a["frase"].getStr}
  let (o, e, c) = eseguiBcdd(argomentiSemplifica(file) & @["--accept"], $ingresso)
  try:
    let dopo = readFile(percorso(file))
    if dopo != prima:
      scritti.add file
      modifiche.add Modifica(file: file, prima: prima, dopo: improntaDi(dopo))
  except IOError: discard
  var j: JsonNode = nil
  try: j = parseJson(o)
  except CatchableError: discard
  let chiave = a["tipo"].getStr & ":" & a["nome"].getStr
  if c == 0 and j != nil and j.kind == JObject and j.hasKey("scritto") and j["scritto"].kind == JBool:
    semplificaEsito = %*{"chiave": chiave, "stato": "scritto", "uscita": j}
    if j["scritto"].getBool:
      let nr = if j.hasKey("righe_da_approvare") and j["righe_da_approvare"].kind == JArray: j["righe_da_approvare"].len else: 0
      notaEsito = tx(kSemScritta, j{"versione_nuova"}.getStr(""), $nr)
    return ""
  if c == 1 and j != nil and j.kind == JObject and j{"errore"}.getStr("") == "file_cambiato":
    semplificaEsito = %*{"chiave": chiave, "stato": "cambiato"}
    return tx(kSemCambiato)
  semplificaEsito = %*{"chiave": chiave, "stato": "errore"}
  e.strip(leading = false, chars = {'\n'})

proc restaPerProfilo(file, tipo, nome: string): string =
  ## 005:3:15 A-12 dopo `ratify` restano righe da approvare perché il connettore importa un profilo ancora da approvare.
  let (j, m) = leggiFile(file)
  if j == nil or m.len > 0: return ""
  let b = bloccoDi(j, (if tipo == "entita": "ENTITY" else: "CSC"), nome)
  if b == nil: return ""
  var gialle = false
  for g in b["garanzie"]:
    if g["stato"].getStr != "contratto": gialle = true
  if not gialle: return ""
  for c in b["citazioni"]:
    if c["tipo"].getStr == "IMPORT" and c.hasKey("trovata") and c["trovata"].kind == JObject and "HYPOTHESIS" in c["trovata"]{"stato"}.getStr(""):
      return tx(kRestanoDaApprovareProfilo, c["nome"].getStr)

var registrataNota = ""                  # la nota dell'esito per la decisione registrata (e il rinvio scritto)

proc registraDecisione(a: JsonNode, file: string): string =
  ## : con `nuova` nell'azione, prima di `ratify` si scrive la riga nel registro (e, se serve, il rinvio).
  ## I controlli sul file della CSC (impronta, errori) sono già fatti da chi chiama (W10). "" se riuscito o se non c'è niente da registrare.
  if not a.hasKey("nuova"): return ""
  let nj = a["nuova"]
  var n = Nuova(id: nj["id"].getStr, data: nj["data"].getStr, chi: nj["chi"].getStr, cosa: nj["cosa"].getStr, perche: nj["perche"].getStr,
    stato: nj["stato"].getStr)
  if nj["rinvio"].getStr == "1":
    if rinvioScelto.len == 0 or rinvioPerFile != file: return tx(kRegRinvioNonScelto)
    n.rinvio = rinvioScelto
  var g = Ganci()
  when defined(bcddEditorProva):
    # solo la versione di prova: `riga:TESTO` scrive TESTO in fondo al registro dopo la rilettura (AC-503); `riga-no` fa fallire la riga (AC-530)
    let gancio = getEnv("BCDD_EDITOR_PROVA_REG")                  # nome solo nella versione di prova
    if gancio.startsWith("riga:"):
      let testoGancio = gancio[5 .. ^1].replace("\\n", "\n")
      g.dopoRilettura = proc (dove: string) =
        try:
          let f = open(dove, fmAppend)
          f.write testoGancio
          f.close()
        except IOError: discard
    elif gancio == "riga-no": g.falliscaRiga = true
  let e = registra(fileInTutti(), file, n, oggiTesto(), paroleRiservate, $lingua, nj["atteso"].getStr, g, principale = principaleAss)
  azzeraRif(); azzera(cacheNote)                                              # il registro (e il rinvio) si rileggono sempre: anche un rifiuto può aver lasciato il disco com'è cambiato
  if e.rinvioFatto:
    registrataNota = "; " & tx(kRegNotaRinvio, e.rinvioScritto, "WORK_REGISTER.md")
  if not e.ok: return e.errore
  registrata = n.id.strip
  registrataDove = e.mostra
  let (campi, _) = campiPuliti(n)
  discard ricordaChi(campi.chi)
  registrataNota = "; " & tx(kRegNotaRegistrata, registrata, registrataDove) & registrataNota
  azzeraRif(); azzera(cacheNote)
  if e.creato and altreSenzaRegistro(fileInTutti(), file, paroleRiservate, principale = principaleAss):
    registrataNota.add "; " & tx(kRegAltreCartelle, cartellaDelRegistro(fileInTutti(), file, principale = principaleAss))      # U7

proc conRegistrata(msg: string): string =
  ## W11: se `ratify` fallisce dopo la scrittura, la riga resta e il messaggio dice le due cose.
  if registrata.len > 0: tx(kRegRegistrataNonApprovata, registrata, registrataDove, msg) else: msg

proc decisioneAccettata(registri: JsonNode, chiave: string, n: int): bool =
  ## il numero è una riga di decisione del registro, in qualunque stato. RL-6 respinta dall'operatore: `Superato` resta accettata; per rifiutarla si cambia solo questa
  ## funzione (e la sua gemella `decisioneAccettata` della pagina).
  registri.hasKey(chiave) and registri[chiave]["righe"].hasKey($n)

proc controlloRegistroApprova(a: JsonNode, file, decisione: string): string =
  ## : il controllo che conta, al clic su Approva. Il registro del progetto si rilegge dal disco (non dalla cache di E4: G1, G2 con G5 e il
  ## rinvio) e si rifà A1: il numero deve essere una riga di decisione, in qualunque stato (A8), e il registro lo stesso file di quando la persona ha guardato (V10) e ancora
  ## utilizzabile (A5). Altrimenti `ratify` non parte e la CSC resta com'è. Con `nuova` («Registra e approva», W10) non cambia niente: la riga si scrive e poi si approva.
  if a.hasKey("nuova"): return ""
  if decisione.len < 3 or not decisione.startsWith("D-"): return ""            # la forma l'ha già controllata `decisioneOk`
  var n = 0
  try: n = parseInt(decisione[2 .. ^1])                                        # K3: ` ` = ` `
  except ValueError: return ""
  azzeraRif(); azzera(cacheNote)
  let (ext, registri) = analisiRiferimenti(fileInTutti(), paroleRiservate, principale = principaleAss)
  var dove = ""
  if ext.hasKey(file):
    let fx = ext[file]
    dove = fx["reg"].getStr
    let chiave = fx["chiaveReg"].getStr
    let usabile = not fx.hasKey("regErrore") and fx["scrive"]["stato"].getStr == "ok" and chiave.len > 0
    if usabile and decisioneAccettata(registri, chiave, n) and regVisto.getOrDefault(file, chiave) == chiave: return ""
  tx(kApNonPiuNelRegistro, decisione, if dove.len > 0: dove else: tx(kRegistroDelleDecisioni))

proc rigaApprovata(file, tipo, nome, id: string): bool =
  ## dopo un `ratify` interrotto, la riga `id` è approvata sul disco? Si rilegge il file e si guarda (la finestra dice quali righe sono approvate e quale no).
  let (j, m) = leggiFile(file)
  if j == nil or m.len > 0: return false
  let b = bloccoDi(j, (if tipo == "entita": "ENTITY" else: "CSC"), nome)
  if b == nil: return false
  for g in b["garanzie"]:
    if g["id"].getStr == id: return g["stato"].getStr == "contratto"
  for x in j["rapporto"]["ipotesi"]:
    if x["id"].getStr == id: return false
  true

proc approva(a: JsonNode, interoCsc: bool, improntaVista: string): string =
  ## 005:3:5 Approva: `bcdd ratify` una volta per riga scelta (nell'ordine dell'elenco), o una volta sola per il
  ## connettore intero. `ratify` non prende l'impronta: la controlla questa funzione, contro la lettura che la persona aveva davanti.
  ## Se un `ratify` a metà fallisce ci si ferma e si dice quali righe sono approvate e quale no; il file prima è uno solo, per
  ## «Torna indietro di un'azione».
  let tipo = a["tipo"].getStr
  let nome = a["nome"].getStr
  let decisione = a["decisione"].getStr
  let file = if tipo == "entita": fileDiEntita(nome) else: fileDiCsc(nome)
  if file.len == 0: return tx(kNonTrovoCartella, nome)
  var raw: string
  try: raw = readFile(percorso(file))
  except IOError: return tx(kNonRiescoLeggere, file)
  if improntaVista.len > 0 and improntaDi(raw) != improntaVista:
    return tx(kFileCambiatoLetto, file)
  let (j, m) = leggiFile(file)
  if j == nil: return m
  if j["impronta"].getStr != improntaDi(raw): return tx(kFileCambiatoLeggevo, file)
  if j["rapporto"]["errori"].len > 0 or j["rapporto"]["non_riconosciute"].len > 0:
    return tx(kPrimaErrori)
  let b = bloccoDi(j, (if tipo == "entita": "ENTITY" else: "CSC"), nome)
  if b == nil: return tx(kNonTrovoNelFile, nome)
  var base = @["ratify", file] & argomentiDir(cartelle, cartellaDi(file)) & @["--csc", nome]    # A-12: `--csc` sempre, il comando non dipende dagli altri blocchi del file
  var ids: seq[string]
  var quante = 0
  var resto = 0
  if interoCsc:
    let iv = intero(b)
    if iv.kind != JObject: return tx(kIntestGiaApprovata, nome)
    quante = iv["diventano"].len
    resto = iv["restano"].len
  else:
    for x in a["righe"]:
      if x.getStr notin ids: ids.add x.getStr
    for id in ids:
      var trovata = false
      for g in b["garanzie"]:
        if g["id"].getStr == id and g["stato"].getStr != "contratto": trovata = true
      for x in j["rapporto"]["ipotesi"]:       # un dettaglio di storia o di DEFINE da approvare (14.3.2)
        if x["id"].getStr == id and x["tipo"].getStr in ["DEFINE", "SCENARIO"]: trovata = true
      if not trovata: return tx(kRigaNonCEPiu, id, nome)
  let er0 = controlloRegistroApprova(a, file, decisione)
  if er0.len > 0: return er0
  let er = registraDecisione(a, file)
  if er.len > 0: return er
  proc registra() =
    ## ciò che è cambiato davvero, anche se un ratify a metà è fallito
    try:
      let dopo = readFile(percorso(file))
      if dopo != raw:
        scritti.add file
        modifiche.add Modifica(file: file, prima: raw, dopo: improntaDi(dopo))
    except IOError: discard
  if interoCsc:
    let (_, e, c) = eseguiBcdd(base & @[decisione])
    registra()
    if c != 0: return conRegistrata(e.strip(leading = false, chars = {'\n'}))
    notaEsito = (if quante == 1: tx(kUnaRigaApprovata) else: tx(kNRigheApprovate, quante)) & tx(kDecisioneFraParentesi, decisione) &
      (if resto == 1: tx(kUnaRigaResta) elif resto > 1: tx(kNRigheRestano, resto) else: "")
    let r0a = restaPerProfilo(file, tipo, nome)
    if r0a.len > 0: notaEsito.add "; " & r0a
    notaEsito.add registrataNota
    return
  var fatte: seq[string]
  for id in ids:
    let (_, e, c) = eseguiBcdd(base & @[id, decisione])
    if c != 0 and comandoInterrotto and rigaApprovata(file, tipo, nome, id):
      # TM8: il `ratify` interrotto aveva già scritto (`bcdd` rimanda l'interruzione fino a file sostituito): la riga è approvata, e conta come fatta
      fatte.add id
      if fatte.len == ids.len: break
      registra()
      return conRegistrata(tx(kApprovateNonApprovata, fatte.join(", "), ids[fatte.len], e.strip(leading = false, chars = {'\n'})))
    if c != 0:
      registra()
      let msg = e.strip(leading = false, chars = {'\n'})
      if fatte.len == 0: return conRegistrata(msg)
      return conRegistrata(tx(kApprovateNonApprovata, fatte.join(", "), id, msg))
    fatte.add id
  registra()
  notaEsito = (if fatte.len == 1: tx(kUnaRigaApprovata) else: tx(kNRigheApprovate, fatte.len)) & tx(kDecisioneFraParentesi, decisione)
  let r0b = restaPerProfilo(file, tipo, nome)
  if r0b.len > 0: notaEsito.add "; " & r0b
  notaEsito.add registrataNota

proc fileNoto(file: string): bool =
  ## Un nome di file che sta nella cartella, già letto: niente percorsi, niente nomi inventati.
  if file.len > 120 or not nomeFileAccettabile(file) or not file.endsWith(".csc"): return false      # né `\` né `:` né un nome di dispositivo di Windows
  for (f, _) in caricati:
    if f == file: return true

proc approvaBlocco(a: JsonNode, improntaVista: string): string =
  ## 005:3:16 A-12 `bcdd ratify FILE --csc NOME [--all] D-n` per le forme concrete (`--all`) e per il profilo (con le sue estensioni).
  let file = a["file"].getStr
  let arg = a["csc"].getStr
  let modo = a["modo"].getStr
  let decisione = a["decisione"].getStr
  if not fileNoto(file): return tx(kNonTrovoFileCartella, file)
  var raw: string
  try: raw = readFile(percorso(file))
  except IOError: return tx(kNonRiescoLeggere, file)
  if improntaVista.len > 0 and improntaDi(raw) != improntaVista:
    return tx(kFileCambiatoLetto, file)
  let (j, m) = leggiFile(file)
  if j == nil: return m
  if j["impronta"].getStr != improntaDi(raw): return tx(kFileCambiatoLeggevo, file)
  if j["rapporto"]["errori"].len > 0 or j["rapporto"]["non_riconosciute"].len > 0:
    return tx(kPrimaErrori)
  let er0 = controlloRegistroApprova(a, file, decisione)
  if er0.len > 0: return er0
  let er = registraDecisione(a, file)
  if er.len > 0: return er
  var args = @["ratify", file] & argomentiDir(cartelle, cartellaDi(file)) & @["--csc", arg]
  if modo == "forme": args.add "--all"
  args.add decisione
  let (_, e, c) = eseguiBcdd(args)
  try:
    let dopo = readFile(percorso(file))
    if dopo != raw:
      scritti.add file
      modifiche.add Modifica(file: file, prima: raw, dopo: improntaDi(dopo))
  except IOError: discard
  if c != 0: return conRegistrata(e.strip(leading = false, chars = {'\n'}))
  notaEsito = (if modo == "forme": tx(kFormeApprovate, decisione) else: tx(kProfiloApprovatoEst, decisione)) & registrataNota

proc scriviBlocco(a: JsonNode): string =
  ## 005:3:17 La casella e i moduli dei blocchi BINDING, VERIFICATION e PROFILE: righe `da`..`a` di FILE (come `sostituisciTesto`).
  let file = a["file"].getStr
  if not fileNoto(file): return tx(kNonTrovoFileCartella, file)
  let da = parseInt(a["da"].getStr)
  let fino = parseInt(a["a"].getStr)
  modificaFile(file, proc(raw: string, j: JsonNode, errore: var string): string =
    sostituisciTesto(raw, da, fino, a["prima"].getStr, a["testo"].getStr, errore))

proc nomeBlocco(nome: string): string =
  if not nomeValido(nome) or nome in paroleRiservate: return tx(kNomeNonValidoRiservataMin, nome)

proc creaBlocco(a: JsonNode): string =
  ## 005:3:18 A-9 «+ Forme concrete» e «+ Piano di prova»: lo scheletro in fondo al file del connettore, con una save.
  let cscN = a["csc"].getStr
  let cosa = a["cosa"].getStr
  let file = fileDiCsc(cscN)
  if file.len == 0: return tx(kNonTrovoConnettoreCartella, cscN)
  var versione = ""
  for (f, j) in caricati:
    if f == file:
      let b = bloccoDi(j, "CSC", cscN)
      if b != nil: versione = b["versione"].getStr
  if versione.len == 0: return tx(kNonTrovoVersione, cscN)
  var nome = ""
  if cosa == "forme":
    nome = a["nome"].getStr
    let e = nomeBlocco(nome)
    if e.len > 0: return e
    for (_, j) in caricati:
      for b in j["blocchi"]:
        if b["tipo"].getStr == "BINDING" and b["nome"].getStr == cscN and b.hasKey("nome_proprio") and b["nome_proprio"].getStr("") == nome:
          return tx(kFormeGiaNome, nome)
  modificaFile(file, proc(raw: string, j: JsonNode, errore: var string): string =
    var testo = raw
    if testo.len > 0 and testo[^1] != '\n': testo.add "\n"
    if cosa == "forme":
      testo.add "BINDING " & cscN & " VERSION " & versione & " AS " & nome & "\n  STATUS HYPOTHESIS\nEND\n"
    else:
      testo.add "VERIFICATION " & cscN & " VERSION " & versione & "\nEND\n"
    testo)

proc creaProfilo(a: JsonNode): string =
  ## 005:3:19 A-9 «+ Profilo»: un file nuovo `Nome.csc` con l'intestazione, lo scopo e `END` (`save --expect nuovo`).
  let nome = a["nome"].getStr
  let scopo = a["scopo"].getStr.strip
  let e = nomeBlocco(nome)
  if e.len > 0: return e
  if not scopoValido(scopo): return tx(kScopoUnaFrase)
  for (_, j) in caricati:
    for b in j["blocchi"]:
      if b["tipo"].getStr == "PROFILE" and b["nome"].getStr == nome: return tx(kProfiloEsiste, nome)
  if fileSuDisco(nome): return tx(kFileEsiste, nome)
  salva(nome & ".csc", "nuovo", "PROFILE " & nome & " VERSION 0.1\n  STATUS HYPOTHESIS\n  PURPOSE \"" & scopo & "\"\nEND\n")

proc togliProfilo(a: JsonNode): string =
  ## 005:3:20 A-9 Un profilo si toglie con il suo file, solo se nessun blocco della cartella lo importa e il file non ha altro.
  let nome = a["nome"].getStr
  var file = ""
  for (f, j) in caricati:
    for b in j["blocchi"]:
      if b["tipo"].getStr == "PROFILE" and b["nome"].getStr == nome: file = f
      for c in b["citazioni"]:
        if c["tipo"].getStr == "IMPORT" and c["nome"].getStr == nome: return tx(kProfiloImportato, nome, b["tipo"].getStr, b["nome"].getStr)
  if file.len == 0: return tx(kNonTrovoProfilo, nome)
  for (f, j) in caricati:
    if f == file:
      for b in j["blocchi"]:
        if b["tipo"].getStr != "PROFILE": return tx(kFileHaAltroProfilo, file)
        if b["stato"].getStr == "contratto": return tx(kProfiloApprovatoNo, nome)
      if j["rapporto"]["ipotesi"].len == 0 and j["blocchi"].len > 0 and j["blocchi"][0]["stato"].getStr == "contratto": return tx(kProfiloApprovatoBreve)
  togliFile(file)

proc aggiungiVarianteAzione(a: JsonNode): string =
  ## «Nuova variante»: i controlli prima di scrivere (e prima di creare le entità nuove), poi le eventuali entità nuove
  ## (`bcdd new`, come «+ Parte») e una sola `bcdd save` sul file dell'entità. Ogni passo che non riesce rimette quelli già fatti (RS1; le entità create restano, RS2).
  let ent = a["entita"].getStr
  let modo = a["modo"].getStr
  let gruppo = a["gruppo"].getStr
  let molt = a["molt"].getStr
  if not nomeValido(gruppo): return tx(kNomeNonValidoMin, gruppo)
  let errM = controlloMolt(molt)
  if errM.len > 0: return errM
  var scelte: seq[SceltaNuova]
  var nuove: seq[(string, string)]                       # le entità da creare: (nome, scopo)
  for x in a["scelte"]:
    let sc = SceltaNuova(scelta: x["scelta"].getStr, parte: x["parte"].getStr, tipo: x["tipo"].getStr, molt: molt)
    for n in [sc.scelta, sc.parte, sc.tipo]:
      if not nomeValido(n): return tx(kNomeNonValidoMin, n)
    if sc.tipo == ent: return tx(kNonParteDiSe, ent)
    let scopo = x["scopo"].getStr
    if scopo.len > 0:
      if sc.tipo notin nuove.mapIt(it[0]): nuove.add (sc.tipo, scopo)
    elif fileDiEntita(sc.tipo).len == 0: return tx(kNonCEEntitaCartella, sc.tipo)
    scelte.add sc
  let file = fileDiEntita(ent)
  if file.len == 0: return tx(kNonTrovoEntitaCartella, ent)
  # prova a secco sul testo di adesso: nessuna scrittura e nessuna entità creata se un controllo non passa
  var raw: string
  try: raw = readFile(percorso(file))
  except IOError: return tx(kNonRiescoLeggere, file)
  var jf: JsonNode = nil
  for (f, j) in caricati:
    if f == file: jf = j
  if jf == nil: return tx(kNonTrovoEntitaCartella, ent)
  var errore = ""
  discard aggiungiVariante(raw, jf, ent, modo, gruppo, scelte, errore)
  if errore.len > 0: return errore
  for (nome, scopo) in nuove:
    result = creaEntita(nome, scopo)
    if result.len > 0: return result & rimettiScritti()
    let r = rileggi()
    if r.len > 0: return r & rimettiScritti()
  result = modificaEntita(ent, proc(raw: string, j: JsonNode, errore: var string): string =
    aggiungiVariante(raw, j, ent, modo, gruppo, scelte, errore))
  if result.len > 0: result = result & rimettiScritti()        # RS1: le entità nuove restano (RS2)

proc eseguiAzione(a: JsonNode): string =
  ## 005:3:2 Ritorna il messaggio d'errore, o "" se l'azione è riuscita. Si ferma al primo passo che non riesce.
  let az = a["azione"].getStr
  # le impronte dei file come la persona li aveva davanti (il modello dell'ultimo disegno), prima della rilettura
  vistaFile = initTable[string, string]()
  for (f, j) in caricati: vistaFile[f] = j["impronta"].getStr
  var vista = ""                           # l'impronta del file di Approva come la persona lo aveva davanti (prima della rilettura)
  if az in ["approva_righe", "approva_intero"]:
    let f0 = if a["tipo"].getStr == "entita": fileDiEntita(a["nome"].getStr) else: fileDiCsc(a["nome"].getStr)
    for (f, j) in caricati:
      if f == f0: vista = j["impronta"].getStr
  elif az == "approva_blocco":
    for (f, j) in caricati:
      if f == a["file"].getStr: vista = j["impronta"].getStr
  when defined(bcddEditorProva):
    # solo la versione di prova: `PERCORSO|CONTENUTO` (con `\n` per i fine riga) scrive un file dopo che la persona ha letto e prima della rilettura:
    # un file che cambia fra la finestra e la scrittura (AC-506, AC-518) (AC-650): per ogni azione, non solo per Approva
    let prima = getEnv("BCDD_EDITOR_PROVA_PRIMA")                  # nome solo nella versione di prova
    let barra = prima.find('|')
    if barra > 0:
      try: writeFile(prima[0 ..< barra], prima[barra + 1 .. ^1].replace("\\n", "\n"))
      except IOError: discard
  let e0 = rileggi()
  if e0.len > 0: return e0
  case az
  of "nuova_entita":
    result = creaEntita(a["nome"].getStr, a["scopo"].getStr)
    if result.len == 0: daSelezionare = a["nome"].getStr
  of "pubblico":
    let ent = a["entita"].getStr
    let csc = a["csc"].getStr
    let lato = a["lato"].getStr
    result = assicuraCsc(csc)
    if result.len > 0: return result & rimettiScritti()
    result = modificaEntita(ent, proc(raw: string, j: JsonNode, errore: var string): string =
      aggiungiPubblico(raw, j, ent, csc, lato, errore))
    if result.len > 0: result = result & rimettiScritti()          # RS1: la CSC creata resta (RS2)
  of "parte":
    let ent = a["entita"].getStr
    let parte = a["parte"].getStr
    let tipo = a["tipo"].getStr
    let scopo = a["scopo"].getStr
    if not nomeValido(parte): return tx(kNomeNonValidoMin, parte)
    if not nomeValido(tipo): return tx(kNomeNonValidoMin, tipo)
    if tipo == ent: return tx(kNonParteDiSe, ent)
    if scopo.len > 0:
      result = creaEntita(tipo, scopo)
      if result.len > 0: return result & rimettiScritti()
      let r = rileggi()
      if r.len > 0: return r & rimettiScritti()
    elif fileDiEntita(tipo).len == 0: return tx(kNonCEEntitaCartella, tipo)
    let molt = if a.hasKey("molt"): a["molt"].getStr else: ""
    let errM = controlloMolt(molt)
    if errM.len > 0: return errM & rimettiScritti()
    result = modificaEntita(ent, proc(raw: string, j: JsonNode, errore: var string): string =
      aggiungiParte(raw, j, ent, parte, tipo, errore, molt))
    if result.len > 0: result = result & rimettiScritti()          # RS1: la nuova entità creata resta (RS2)
  of "sposta_parte":
    # scambia la riga della parte con quella vicina dello stesso gruppo; con righe approvate non si cambia l'ordine
    let ent = a["entita"].getStr
    let parte = a["parte"].getStr
    let e = entitaJ(ent)
    if parteDi(e, parte) == nil: return tx(kNonTrovoParteIn, parte, ent)
    if e["approvata"].getBool:
      offertaNb = %*{"voci": [{"tipo": "entita", "nome": ent}], "ripeti": ["ordine", ent]}
      return tx(kRigheApprovateOrdine, ent)
    let prima = a["verso"].getStr == "prima"
    let riga = parseInt(a["riga"].getStr)
    result = modificaEntita(ent, proc(raw: string, j: JsonNode, errore: var string): string =
      scambiaParti(raw, j, ent, parte, riga, prima, errore))
  of "molteplicita":
    # cambia o toglie le copie di una parte già scritta; una save, e le righe approvate le rifiuta `bcdd save`
    let ent = a["entita"].getStr
    let parte = a["parte"].getStr
    let molt = a["molt"].getStr
    if parteDiRiga(entitaJ(ent), parte, a["riga"].getStr) == nil: return tx(kNonTrovoParteIn, parte, ent)
    let errM = controlloMolt(molt)
    if errM.len > 0: return errM
    let riga = parseInt(a["riga"].getStr)
    result = modificaEntita(ent, proc(raw: string, j: JsonNode, errore: var string): string =
      cambiaMolteplicita(raw, j, ent, parte, molt, errore, riga))
  of "passa":
    let ent = a["entita"].getStr
    let csc = a["csc"].getStr
    let lato = a["lato"].getStr
    let e = entitaJ(ent)
    let p = parteDiRiga(e, a["parte"].getStr, a["riga"].getStr)
    if p == nil: return tx(kNonTrovoParteIn, a["parte"].getStr, ent)
    let tipo = p["entita"].getStr
    result = modificaEntita(tipo, proc(raw: string, j: JsonNode, errore: var string): string =
      aggiungiPubblico(raw, j, tipo, csc, lato, errore))
  of "connettore":
    let ent = a["entita"].getStr
    let csc = a["csc"].getStr
    let e = entitaJ(ent)
    let po = parteDiRiga(e, a["offre"].getStr, a["riga_offre"].getStr)
    let pu = parteDiRiga(e, a["usa"].getStr, a["riga_usa"].getStr)
    if po == nil or pu == nil: return tx(kDuePartiDi, ent)
    if po["riga"].getInt == pu["riga"].getInt: return tx(kOffreUsaDiverse)
    result = assicuraCsc(csc)
    if result.len > 0: return result & rimettiScritti()
    let tOff = po["entita"].getStr
    let tu = pu["entita"].getStr
    result = modificaEntita(tOff, proc(raw: string, j: JsonNode, errore: var string): string =
      aggiungiPubblico(raw, j, tOff, csc, "OFFERS", errore))
    if result.len > 0: return result & rimettiScritti()
    let r = rileggi()
    if r.len > 0: return r & rimettiScritti()
    result = modificaEntita(tu, proc(raw: string, j: JsonNode, errore: var string): string =
      aggiungiPubblico(raw, j, tu, csc, "USES", errore))
    if result.len > 0: result = result & rimettiScritti()          # RS1
  of "collega":
    # 005:3:6 due entità libere: la stessa CSC da lati opposti. Scrive la riga che manca a chi non l'ha
    # (una o due, `bcdd new` se la CSC non c'è), un `bcdd save` per file; la regola dei lati vale qui, non solo nella pagina.
    let ent = a["entita"].getStr
    let altra = a["altra"].getStr
    let csc = a["csc"].getStr
    let offre = a["offre"].getStr
    if altra == ent: return tx(kScegliDueEntita)
    if offre notin [ent, altra]: return tx(kOffreUnaDelleDue)
    let usa = if offre == ent: altra else: ent
    let eO = entitaJ(offre)
    let eU = entitaJ(usa)
    if eO == nil: return tx(kNonTrovoEntitaCartella, offre)
    if eU == nil: return tx(kNonTrovoEntitaCartella, usa)
    proc ha(e: JsonNode, lato: string): bool =
      for x in e[lato]:
        if x.getStr == csc: return true
    let oO = ha(eO, "offre")
    let uU = ha(eU, "usa")
    if oO and uU: return tx(kGiaCollegate, offre, usa, csc)
    if ha(eU, "offre"): return tx(kOffreGia, usa, csc)
    if ha(eO, "usa"): return tx(kUsaGia, offre, csc)
    result = assicuraCsc(csc)
    if result.len > 0: return result & rimettiScritti()
    if not oO:
      result = modificaEntita(offre, proc(raw: string, j: JsonNode, errore: var string): string =
        aggiungiPubblico(raw, j, offre, csc, "OFFERS", errore))
      if result.len > 0: return result & rimettiScritti()
    if not uU:
      if not oO:
        let r = rileggi()
        if r.len > 0: return r & rimettiScritti()
      result = modificaEntita(usa, proc(raw: string, j: JsonNode, errore: var string): string =
        aggiungiPubblico(raw, j, usa, csc, "USES", errore))
      if result.len > 0: result = result & rimettiScritti()        # RS1
  of "scollega_passaggio":
    let ent = a["entita"].getStr
    let p = parteDiRiga(entitaJ(ent), a["parte"].getStr, a["riga"].getStr)
    if p == nil: return tx(kNonTrovoParteIn, a["parte"].getStr, ent)
    let tipo = p["entita"].getStr
    let csc = a["csc"].getStr
    let lato = a["lato"].getStr
    result = modificaEntita(tipo, proc(raw: string, j: JsonNode, errore: var string): string =
      togliPubblico(raw, j, tipo, csc, lato, errore))
  of "scollega_accoppiamento":
    let ent = a["entita"].getStr
    let csc = a["csc"].getStr
    let e = entitaJ(ent)
    let po = parteDiRiga(e, a["offre"].getStr, a["riga_offre"].getStr)
    let pu = parteDiRiga(e, a["usa"].getStr, a["riga_usa"].getStr)
    if po == nil or pu == nil: return tx(kDuePartiDi, ent)
    let tOff = po["entita"].getStr
    let tu = pu["entita"].getStr
    result = modificaEntita(tOff, proc(raw: string, j: JsonNode, errore: var string): string =
      togliPubblico(raw, j, tOff, csc, "OFFERS", errore))
    if result.len > 0: return result & rimettiScritti()
    let r = rileggi()
    if r.len > 0: return r & rimettiScritti()
    result = modificaEntita(tu, proc(raw: string, j: JsonNode, errore: var string): string =
      togliPubblico(raw, j, tu, csc, "USES", errore))
    if result.len > 0: result = result & rimettiScritti()          # RS1
  of "togli_parte":
    # per riga, non per nome: toglie solo la riga della parte, anche dentro una variante
    let ent = a["entita"].getStr
    let parte = a["parte"].getStr
    let riga = parseInt(a["riga"].getStr)
    result = modificaEntita(ent, proc(raw: string, j: JsonNode, errore: var string): string =
      togliParteRiga(raw, j, ent, parte, riga, errore))
  of "variante":
    result = aggiungiVarianteAzione(a)
  of "porta_fuori":
    # 005:3:13 Portare fuori un posto è togliere la sua riga dall'entità che lo contiene (una save); poi si sceglie l'entità portata fuori
    let ent = a["entita"].getStr
    let parte = a["parte"].getStr
    let p = parteDi(entitaJ(ent), parte)
    if p == nil: return tx(kNonTrovoPostoIn, parte, ent)
    let portata = p["entita"].getStr
    result = modificaEntita(ent, proc(raw: string, j: JsonNode, errore: var string): string =
      togliParte(raw, j, ent, parte, errore))
    if result.len == 0 and entitaJ(portata) != nil: daSelezionare = portata
  of "togli_pubblico":
    let ent = a["entita"].getStr
    let csc = a["csc"].getStr
    let lato = a["lato"].getStr
    result = modificaEntita(ent, proc(raw: string, j: JsonNode, errore: var string): string =
      togliPubblico(raw, j, ent, csc, lato, errore))
  of "metti_dentro":
    # 005:3:10 Il posto nuovo di un'entità dentro un'altra: `COMPOSED OF` se manca e la riga `posto : Entità`, una save
    let ent = a["entita"].getStr
    let dentro = a["dentro"].getStr
    let posto = a["posto"].getStr
    if fileDiEntita(ent).len == 0: return tx(kNonTrovoEntitaCartella, ent)
    let errC = controlliInterno(entitaJ(dentro), posto, ent, dentro)
    if errC.len > 0: return errC
    result = scriviPosto(dentro, posto, ent)
    if result.len == 0:
      daSelezionare = dentro
      dentroDopo = true
  of "sposta":
    # 005:3:11 Il posto passa da un'entità a un'altra: prima si scrive nell'arrivo (non toglie niente), poi si toglie da dove stava;
    # se la seconda scrittura non riesce, la prima si rimette
    let da = a["da"].getStr
    let posto = a["posto"].getStr
    let verso = a["a"].getStr
    let nuovo = a["nuovo"].getStr
    let eDa = entitaJ(da)
    let p = parteDi(eDa, posto)
    if p == nil: return tx(kNonTrovoPostoIn, posto, da)
    let ent = p["entita"].getStr
    if verso == da: return tx(kPostoGiaIn, posto, da)
    if eDa["approvata"].getBool: return tx(kRigheApprovatePosto, da, posto)
    let errC = controlliInterno(entitaJ(verso), nuovo, ent, verso)
    if errC.len > 0: return errC
    # la molteplicità del posto, se c'è, va con lui
    result = scriviPosto(verso, nuovo, ent, (if p.hasKey("molteplicita"): p["molteplicita"].getStr else: ""))
    if result.len > 0: return
    result = rileggi()
    if result.len == 0:
      result = modificaEntita(da, proc(raw: string, j: JsonNode, errore: var string): string =
        togliParte(raw, j, da, posto, errore))
    if result.len > 0:
      result = result & rimettiScritti()
      return
    daSelezionare = verso
    dentroDopo = true
  of "togli_entita":
    # 005:3:12 Prima le righe dei posti (una save per entità che contiene), poi il file con `save --remove`; ogni passo che
    # non riesce rimette quelli già fatti. Niente si scrive se l'entità o una che la contiene ha righe approvate.
    let ent = a["entita"].getStr
    let file = fileDiEntita(ent)
    if file.len == 0: return tx(kNonTrovoEntitaCartella, ent)
    for (f, j) in caricati:
      if f == file and j["blocchi"].len > 1: return tx(kFileContieneAltro, file)
    let m = buildBanco(titoloCartella, caricati)
    var contenitori: seq[string]
    var posti: seq[seq[string]]
    var bloccanti: seq[JsonNode]
    for e in m["entita"]:
      var mie: seq[string]
      for p in e["parti"]:
        if p["entita"].getStr == ent:
          # BCDD/ Una parte dentro una VARIANT ha il nome che altre varianti ridichiarano: togliere «per nome» toglierebbe anche le altre. Non si scrive.
          if p.hasKey("variante") and p["variante"].kind == JObject and e["nome"].getStr != ent: return tx(kPostoInVariante, e["nome"].getStr, p["parte"].getStr, ent)
          mie.add p["parte"].getStr
      if e["nome"].getStr == ent:
        if e["approvata"].getBool: bloccanti.add e
        continue
      if mie.len > 0:
        if e["approvata"].getBool:
          bloccanti.add e
          continue
        contenitori.add e["nome"].getStr
        posti.add mie
    if bloccanti.len > 0:
      # tutti i bloccanti, non il primo: l'entità e ogni contenitore con righe approvate
      var nomiB: seq[string]
      var aMano: seq[string]
      for e in bloccanti:
        nomiB.add e["nome"].getStr
        if e["manuali"].len > 0: aMano.add e["nome"].getStr & " (" & e["manuali"].mapIt($it.getInt).join(", ") & ")"
      return tx(kTogliBloccataDa, ent, nomiB.join(", ")) & (if aMano.len > 0: " " & tx(kBloccantiAMano, aMano.join("; ")) else: "")
    for i, c in contenitori:
      let r0 = rileggi()
      if r0.len > 0: return r0 & rimettiScritti()
      let mie = posti[i]
      result = modificaEntita(c, proc(raw: string, j: JsonNode, errore: var string): string =
        togliParti(raw, j, c, mie, errore))
      if result.len > 0:
        result = result & rimettiScritti()
        return
    result = togliFile(file)
    if result.len > 0:
      result = result & rimettiScritti()
      return
    notaEsito = if contenitori.len > 0: tx(kPostiToltiConnettoriRestano) else: tx(kConnettoriRestano)
  of "scheda_scopo", "scheda_aggiungi", "scheda_cambia", "scheda_togli":
    let tipo = a["tipo"].getStr
    let nome = a["nome"].getStr
    let tipoB = if tipo == "entita": "ENTITY" else: "CSC"
    var d = Dich(genere: a{"genere"}.getStr(""), id: a{"nomeD"}.getStr(""), frase: a{"frase"}.getStr("").strip, come: a{"come"}.getStr(""),
      chi: a{"chi"}.getStr("").strip, verso: a{"verso"}.getStr(""), tipoDato: a{"tipoD"}.getStr(""), valore: a{"valore"}.getStr(""),
      unita: a{"unita"}.getStr(""))
    let riga = if a{"riga"}.getStr("").len > 0: parseInt(a["riga"].getStr) else: 0
    let vecchio = a{"vecchio"}.getStr("")
    if d.genere == "stato" and d.tipoDato == "String": d.valore = d.valore.strip(chars = {'\t', '\n', '\r'})
    result = modificaScheda(tipo, nome, proc(raw: string, j: JsonNode, errore: var string): string =
      case az
      of "scheda_scopo": cambiaScopo(raw, j, tipoB, nome, a["frase"].getStr, errore)
      of "scheda_aggiungi":
        var idScelto = ""
        let r = aggiungiDich(raw, j, tipoB, nome, d, errore, idScelto)
        if errore.len == 0 and idScelto.len > 0: idScritto = idScelto
        r
      of "scheda_cambia": cambiaDich(raw, j, tipoB, nome, riga, vecchio, d, errore)
      else: togliDich(raw, j, tipoB, nome, riga, d.genere, vecchio, errore))
  of "casella_scrivi":
    let tipo = a["tipo"].getStr
    let nome = a["nome"].getStr
    let da = parseInt(a["da"].getStr)
    let fino = parseInt(a["a"].getStr)
    let prima = a["prima"].getStr
    let testo = a["testo"].getStr
    result = modificaScheda(tipo, nome, proc(raw: string, j: JsonNode, errore: var string): string =
      sostituisciTesto(raw, da, fino, prima, testo, errore))
  of "blocco_scrivi": result = scriviBlocco(a)
  of "blocco_crea": result = creaBlocco(a)
  of "profilo_crea": result = creaProfilo(a)
  of "profilo_togli": result = togliProfilo(a)
  of "approva_blocco": result = approvaBlocco(a, vista)
  of "nuova_versione":
    result = nuovaVersioneVoci(a)
  of "annulla":
    result = annullaUltima()
  of "csc_nuova":
    # 005:3:14 Con `scopo` (la frase del motivo, modificata dall'operatore) il file nasce con `bcdd new` e subito dopo lo scopo
    # si scrive con una save: due file-azioni dentro la stessa azione per «Torna indietro» (che rimette lo scopo di `new`; il file resta).
    let nomeC = a["nome"].getStr
    let scopoC = a{"scopo"}.getStr("").strip
    let c0 = esisteCsc(nomeC)
    if scopoC.len > 0 and not scopoValido(scopoC): return tx(kScopoUnaFrase200)
    result = assicuraCsc(nomeC)
    if result.len == 0 and scopoC.len > 0 and not c0:
      let r = rileggi()
      if r.len > 0: return r
      result = modificaScheda("csc", nomeC, proc(raw: string, j: JsonNode, errore: var string): string =
        cambiaScopo(raw, j, "CSC", nomeC, scopoC, errore))
      if result.len > 0: result = tx(kCreatoScopoNo, nomeC, result)
  of "togli_csc":
    # 005:3:15 Un connettore che nessuna entità nomina si toglie con `save --remove`; niente si scrive se ha righe approvate
    let nomeC = a["nome"].getStr
    let file = fileDiCsc(nomeC)
    if file.len == 0: return tx(kNonTrovoConnettoreCartella, nomeC)
    for (f, j) in caricati:
      if f == file and j["blocchi"].len > 1: return tx(kFileContieneAltro, file)
    let m = buildBanco(titoloCartella, caricati)
    for c in m["csc"]:
      if c["nome"].getStr == nomeC:
        if c["approvata"].getBool: return tx(kRigheApprovateNonSiToglie, nomeC)
        var usi: seq[string]
        for x in c["offerta_da"]: usi.add x.getStr
        for x in c["usata_da"]: (if x.getStr notin usi: usi.add x.getStr)
        if usi.len > 0: return tx(kCscUsatoDa, nomeC, usi.join(", "))
    result = togliFile(file)
    if result.len == 0: notaEsito = tx(kNessunaEntitaLoUsava)
  of "completa_chiudi":
    let file = if a["tipo"].getStr == "entita": fileDiEntita(a["nome"].getStr) else: fileDiCsc(a["nome"].getStr)
    if file.len == 0: return tx(kNonTrovoCartella, a["nome"].getStr)
    let (_, e, c) = eseguiBcdd(@["refine", "--json", "--cancel", file])
    completaEsito = %*{"stato": "chiuso"}
    if c != 0: return e.strip(leading = false, chars = {'\n'})
    notaEsito = tx(kGiroChiuso)
  of "completa_scrivi":
    result = scriviCompleta(a)
  of "semplifica_accetta":
    result = accettaSemplifica(a)
  of "semplifica_chiudi":
    let file = if a["tipo"].getStr == "entita": fileDiEntita(a["nome"].getStr) else: fileDiCsc(a["nome"].getStr)
    if file.len == 0: return tx(kNonTrovoCartella, a["nome"].getStr)
    let (_, e, c) = eseguiBcdd(@["simplify", "--json", file, "--cancel"])          # `--cancel` non prende `--dir`
    semplificaEsito = %*{"chiave": a["tipo"].getStr & ":" & a["nome"].getStr, "stato": "chiusa"}
    if c != 0: return e.strip(leading = false, chars = {'\n'})
    coerenzaScritta()
  of "coerenza_decidi":
    # : `consistency --decide ID vale1|vale2|no|aperto` sul file della verifica che porta il contrasto (lo stesso id può stare in due file di
    # verifica diversi). Non è un'azione per «Torna indietro» (non cambia i `.csc`). L'uscita è l'esito di quel blocco; se non è il blocco mostrato si rilegge con `--show`.
    let f = a["file"].getStr
    var noto = false
    for (cf, _) in caricati:
      if cf == f: noto = true
    if not noto: return tx(kNonRiescoLeggere, f)
    let (o, e, c) = eseguiBcdd(argomentiCoerenza(f) & @["--csc", a["blocco"].getStr, "--decide", a["id"].getStr, a["esito"].getStr])
    if c != 0: return e.strip(leading = false, chars = {'\n'})
    var u = uscitaCoerenza(o)
    coerenzaScritta()
    if a["blocco"].getStr != a["nome"].getStr:
      let fm = if a["tipo"].getStr == "entita": fileDiEntita(a["nome"].getStr) else: fileDiCsc(a["nome"].getStr)
      u = nil
      if fm.len > 0:
        let (o2, _, c2) = eseguiBcdd(argomentiCoerenza(fm) & @["--csc", a["nome"].getStr, "--show"])
        if c2 == 0: u = uscitaCoerenza(o2)
    coerenzaEsito = %*{"chiave": a["tipo"].getStr & ":" & a["nome"].getStr, "uscita": (if u == nil: newJNull() else: u), "gen": coGen}
  of "domanda_scarta":
    # : `refine --json FILE --drop-kept ID`; non è un'azione per «Torna indietro» (non cambia il .csc); niente LLM
    let f = a["file"].getStr
    var noto = false
    for (cf, _) in caricati:
      if cf == f: noto = true
    if not noto: return tx(kNonRiescoLeggere, f)
    let (_, e, c) = eseguiBcdd(@["refine", "--json", f, "--drop-kept", a["id"].getStr])
    if c != 0: return e.strip(leading = false, chars = {'\n'})
  of "approva_righe":
    result = approva(a, false, vista)
  of "approva_intero":
    result = approva(a, true, vista)
  else:
    result = tx(kAzioneSconosciuta)

# 005:4:1 I segnali di GTK e di WebKit
proc rinfresca(esito: JsonNode) =
  let (c, m) = scansiona()
  if m.len > 0:
    # la lettura non è riuscita: si tiene il disegno di prima e si dice perché
    valuta("bcddAvviso(" & escapeJson(m) & ");", "", cbEsito)
    return
  caricati = c
  let t = modelloTesto()
  if t != ultimoTesto or esito != nil: disegna(t, if esito == nil: esitoJson(true, "") else: esito)
  else:
    traccia("controllato")
    valuta("bcddControllato(" & escapeJson(now().format("HH:mm:ss")) & ");", "", cbEsito)

proc titoloDa(prima: string): string =
  ## Il nome dell'insieme: la prima cartella, e «+N» per le altre.
  if cartelle.len > 1: prima & " +" & $(cartelle.len - 1) else: prima

proc impostaRinvio(file, scelto: string) =
  ## V13-V15: si ricorda il file del registro scelto per `file` (mai un percorso dalla pagina), se va bene per un rinvio (V14), il percorso che si
  ## scriverebbe (V15) e i numeri usati (P2); la pagina lo vede nel modello. Vale per la scelta fatta con la finestra e, dalla 0.9 (V19-V22), per il candidato.
  let dirCsc = absolutePath(cartelle[cartellaDi(file)])
  let dirProg = cartellaProgetto(principaleAss, dirCsc)         # U3a: il rinvio si scrive nella cartella del progetto
  rinvioPerFile = file
  rinvioScelto = scelto
  rinvioErrore = controllaRinvioScelto(scelto, dirProg)
  rinvioMostra = ""
  rinvioUsati = @[]
  rinvioLibero = 0
  if rinvioErrore.len == 0:
    var vero = scelto
    try: vero = expandFilename(scelto)
    except OSError: discard
    let (ok, perc, _) = percorsoRinvioScritto(dirProg, vero, sistemaCorrente())
    if ok: rinvioMostra = perc else: rinvioErrore = "percorso"
    if rinvioErrore.len == 0:
      # P2 sul registro scelto: le sue righe e i `RATIFIED BY` dei file che lo usano o lo userebbero col rinvio (stessa cartella del progetto, U6)
      let (trovato, usati) = usatiPerRinvio(fileInTutti(), file, scelto, paroleRiservate, principale = principaleAss)
      if not trovato: rinvioErrore = "percorso"
      for x in usati: rinvioUsati.add x
      rinvioUsati.sort()
      rinvioLibero = primoLibero(usati)

proc scegliRinvio(file: string) =
  ## (-V15): «Il registro è in un'altra cartella…» e «Cambia…». Annullata: non cambia niente.
  if not fileNoto(file): return
  let dirCsc = absolutePath(cartelle[cartellaDi(file)])
  let dirProg = cartellaProgetto(principaleAss, dirCsc)         # U3a: la finestra di scelta parte dalla cartella del progetto
  let sc = scegliFile(tx(kRinvioScegliTitolo), tx(kScegliAnnulla), tx(kScegliApri), dirProg, tx(kRinvioFiltro))
  if not sc.ok:
    rinfresca(esitoJson(false, tx(kEsciDisplay)))
    return
  if sc.cartelle.len == 0: return
  impostaRinvio(file, percorsoPulito(sc.cartelle[0]))
  rinfresca(nil)

proc impostaCandidato(file: string) =
  ## V19-V21: la finestra «Nuova decisione» si apre con «Il registro è in un'altra cartella…» già scelto sul registro candidato di un'altra cartella
  ## aperta. Il candidato si ricalcola qui, dal disco e dai file letti: la pagina manda solo il nome del file `.csc`. Senza candidato non cambia niente.
  if not fileNoto(file): return
  azzeraRif(); azzera(cacheNote)
  let c = candidatoPerFile(fileInTutti(), file, paroleRiservate, principale = principaleAss)
  if c.len == 0: return
  impostaRinvio(file, c)
  rinfresca(nil)

var
  chiaveMemoria* = ""        # la cartella principale con cui si è aperta la finestra: sotto questa si ricorda l'insieme (vuota: la prima dell'elenco)
  avvisoAvvio* = ""          # il messaggio del primo disegno (le sottocartelle aggiunte da sole)

proc ricordaInsieme() =
  ## Ogni cambio dell'insieme: l'ultimo aperto (per la finestra di scelta) e quello della cartella principale.
  discard ricordaCartelle(cartelle)
  discard ricordaMemoriaCartelle(if chiaveMemoria.len > 0: chiaveMemoria else: cartelle[0], cartelle)

proc testoSottoAggiunte*(n: int): string =
  if n == 0: tx(kSottoNessuna) elif n == 1: tx(kSottoUna) else: tx(kSottoAggiunte, $n)

proc gestisciCartelle(j: JsonNode) =
  ## Le tre azioni sull'insieme delle cartelle (nessuna scrive un `.csc`): scegliere la cartella dei file nuovi, aggiungerne (con la finestra
  ## di scelta), toglierne. Ogni cambio dell'insieme è ricordato; dopo, tutto si rilegge.
  let az = j["azione"].getStr
  var esito: JsonNode = nil
  azzeraRif(); azzera(cacheNote)                                  # E4: i file `.md` e il registro si rileggono quando cambia l'insieme delle cartelle
  let i = parseInt(j["indice"].getStr)
  case az
  of "cartella_scegli":
    if i < cartelle.len: cartellaSel = i
  of "cartella_togli":
    if cartelle.len <= 1: esito = esitoJson(false, tx(kCartellaUltima))
    elif i < cartelle.len:
      let nome = cartelle[i]
      cartelle.delete(i)
      if i < cartellaSel: dec cartellaSel
      cartellaSel = min(cartellaSel, cartelle.len - 1)
      ricordaInsieme()
      titoloCartella = titoloDa(cartelle[0])
      esito = esitoJson(true, tx(kCartellaTolta, nome))
  of "cartella_sotto":
    # Si rifà la ricerca sotto la cartella principale e si aggiungono, in fondo, quelle che nell'elenco non ci sono
    var nuove: seq[string]
    let presenti = cartelle.mapIt(chiaveCartella(it))
    for d in trovaSottocartelle(cartelle[0]):
      if chiaveCartella(d) notin presenti: nuove.add d
    if nuove.len > 0:
      cartelle.add nuove
      ricordaInsieme()
    esito = esitoJson(true, testoSottoAggiunte(nuove.len))
  else:
    let sc = scegliCartelle(tx(kScegliCartella), tx(kScegliAnnulla), tx(kScegliApri), cartelle[cartellaSel], aggiungi = true)
    if not sc.ok:
      esito = esitoJson(false, tx(kEsciDisplay))
    else:
      var errori, aggiunte: seq[string]
      for r in sc.rifiutate: errori.add tx(kCartellaSenzaPercorso, r)
      for c in sc.cartelle:
        let a = percorsoPulito(c)
        if a in cartelle or a in aggiunte: errori.add tx(kCartellaGiaNellElenco, a)
        elif not dirExists(a): errori.add tx(kCartellaNonSiTrova, a)
        else: aggiunte.add a
      if aggiunte.len > 0:
        cartellaSel = cartelle.len
        cartelle.add aggiunte
        ricordaInsieme()
        titoloCartella = titoloDa(cartelle[0])
        esito = esitoJson(true, (if aggiunte.len == 1: tx(kCartellaAggiunta, aggiunte[0]) else: tx(kCartelleAggiunte, aggiunte.join(", "))) &
          (if errori.len > 0: "; " & errori.join(" ") else: ""))
      elif errori.len > 0: esito = esitoJson(false, errori.join(" "))
      else: return                                   # annullata: niente cambia
  rinfresca(esito)


# 005:4:4 «Copia per una nuova progettazione…». La pagina manda i campi del modulo (`copia_prova`: anteprima senza scrivere;
# `copia`: la scrittura); tutto si decide qui, dal disco. Nessun `.csc` si scrive se non con `bcdd save --expect nuovo` (CP13); l'originale non cambia (CP18),
# salvo la riga della decisione in fondo al registro (CP15). «Apri la copia» e «Resta qui» agiscono sul risultato che il programma ha ricordato, mai su percorsi
# mandati dalla pagina.
type RisCopia = object
  errore: string                         # il primo rifiuto (nella lingua dell'editor), "" se si può copiare
  nFile, nCartelle, nRighe: int
  esclusi: seq[string]                   # CP5: i file che `bcdd` non legge, non copiati
  registro: string                       # il registro come lo vede la persona, "" se la copia non ne ha (CP14)
  decisione: string                      # D-c, "" senza registro
  piano: PianoCopia
  fileP: string                          # il file `.csc` che dice qual è il registro (della cartella principale)
  nuova: Nuova                           # la riga di decisione di CP15
  dirR: string

var
  copiaApri: seq[string]                 # il risultato dell'ultima copia riuscita: le cartelle da aprire con «Apri la copia» (la prima è la destinazione)
  copiaNota = ""                         # e il suo messaggio

proc etichettaCopia(i: int, n: string): string =
  if cartelle.len > 1: extractFilename(cartelle[i]) & "/" & n else: n

proc costruisciCopia(doveCopia, nome, frase, chi: string, scrivi: bool): RisCopia =
  ## O-2 (scelta (a)): solo i `.csc` e le loro note, nel ciclo qui sotto; O-3 (scelta (a)): i `VERSION` restano, `testoCopia` non li tocca.
  ## CP3-CP15: i file da copiare e le righe che tornano da approvare (sempre, per l'anteprima), poi i controlli (il primo rifiuto in `errore`) e, con `scrivi`
  ## e senza rifiuti, il piano completo (testi, note, rinvii e riga di decisione). Non scrive niente.
  let iP = indicePrincipale()
  let oggi = oggiTesto()
  var letti: seq[(int, string, string, JsonNode)]
  for (i, n) in tuttiCsc:
    let fuori = (dove.getOrDefault(n, -1) != i)
    var raw = ""
    try: raw = readFile(cartelle[i] / n)
    except IOError:
      result.errore = tx(kNonRiescoLeggere, n)
      return
    let imp = improntaDi(raw)
    var j: JsonNode = nil
    if not fuori:
      if fileSaltato(n):
        result.esclusi.add etichettaCopia(i, n)
        continue
      if scrivi and vistaFile.getOrDefault(n, imp) != imp:
        fileCambiatoFuori = true
        result.errore = tx(kFileCambiatoLetto, n)
        return
      let (jj, m) = leggiFile(n)
      if jj == nil:
        if comandoInterrotto:
          result.errore = m
          return
        result.esclusi.add etichettaCopia(i, n)
        continue
      if jj["impronta"].getStr != imp:
        result.errore = tx(kFileCambiatoLeggevo, n)
        return
      j = jj
    else:
      # un nome che sta in più cartelle: la lettura dell'editor tiene il primo, ma la copia porta anche gli altri (CP5), controllati nella loro cartella
      let (o, _, c) = eseguiBcdd(argomentiCheck(n, cartelle, i), "", cartelle[i])
      if comandoInterrotto:
        result.errore = tx(kNonRiescoLeggere, n)
        return
      let l = if c in [0, 1]: leggiUscita(programma, n, o, c) else: Lettura()
      if not l.ok:
        result.esclusi.add etichettaCopia(i, n)
        continue
      j = l.json
    letti.add (i, n, raw, j)
    result.nRighe += testoCopia(raw, j, "", "", oggi, "x", lingua).righe
  result.nFile = letti.len
  var conFile = initHashSet[int]()
  for (i, _, _, _) in letti: conFile.incl i
  result.nCartelle = conFile.len
  if letti.len == 0:
    result.errore = tx(kCopiaNienteFile)
    return
  # O-1 (scelta (a)): un registro solo, quello d'origine, con un rinvio nella copia e una riga di decisione. Per un'altra scelta si cambia questo pezzo
  # (il registro, `registroDiFile`) e i rinvii in fondo a questa procedura. CP14: il registro d'origine, dal file della cartella principale (altrimenti da un file qualsiasi)
  let fin = fileInTutti()
  result.fileP = ""
  for (f, _) in caricati:
    if dove.getOrDefault(f, -1) == iP:
      result.fileP = f
      break
  if result.fileP.len == 0 and caricati.len > 0: result.fileP = caricati[0][0]
  var reg = RegistroCopia(stato: "senza")
  if result.fileP.len > 0: reg = registroDiFile(fin, result.fileP, paroleRiservate, principale = principaleAss)
  let (rel, eStr) = strutturaCopia(cartelle, iP)
  var err = eStr
  var dest, lav = ""
  if err.len == 0:
    let (d, l, e) = validaDestinazione(doveCopia, nome, cartelle, iP)
    err = e
    dest = d
    lav = l
  if err.len == 0: err = fraseCopiaValida(frase)
  if err.len == 0 and reg.stato == "rifiuto": err = reg.errore
  if reg.stato == "ok":
    result.registro = reg.mostra
    result.decisione = "D-" & $reg.libero
    result.dirR = parentDir(reg.dove)
  if err.len == 0 and reg.stato == "ok":
    let relP = relativePath(veroPercorso(cartelle[iP]), result.dirR).replace('\\', '/')
    let relD = relativePath(dest, result.dirR).replace('\\', '/')
    let (_, e) = campiPuliti(Nuova(id: result.decisione, data: oggi, chi: chi, cosa: tx(kRegCopia, if relP.len == 0: "." else: relP, if relD.len == 0: "." else: relD),
      perche: frase.strip, stato: "chiuso"))
    err = e
    if err.len == 0:
      result.nuova = Nuova(id: result.decisione, data: oggi, chi: chi, cosa: tx(kRegCopia, if relP.len == 0: "." else: relP, if relD.len == 0: "." else: relD),
        perche: frase.strip, stato: "chiuso")
  result.errore = err
  if err.len > 0 or not scrivi: return
  # il piano completo
  result.piano = PianoCopia(destinazione: dest, lavoro: lav, rel: rel)
  for (i, n, raw, j) in letti:
    let origine = relativePath(veroPercorso(cartelle[i]) / n, if rel[i].len > 0: dest / rel[i] else: dest).replace('\\', '/')
    let (testo, righe) = testoCopia(raw, j, origine, result.decisione, oggi, frase, lingua)
    var fc = FileCopia(cartella: i, nome: n, testo: testo, righe: righe)
    let fn = cartelle[i] / nomeFileNote(n)
    if fileExists(fn):
      try:
        fc.note = readFile(fn)
        fc.haNote = true
      except IOError: discard
    let fd = cartelle[i] / nomeFileDomande(n)                   # : anche il file delle domande tenute, byte per byte
    if fileExists(fd):
      try:
        fc.domande = readFile(fd)
        fc.haDomande = true
      except IOError: discard
    result.piano.file.add fc
  if reg.stato == "ok": result.piano.rinvii.add ("", veroPercorso(reg.dove))
  for k in 0 ..< cartelle.len:
    if k == iP: continue
    var fk = ""
    for (f, _) in caricati:
      if dove.getOrDefault(f, -1) == k:
        fk = f
        break
    if fk.len == 0: continue
    let rk = registroDiFile(fin, fk, paroleRiservate, principale = principaleAss)
    if rk.stato == "ok" and (reg.stato != "ok" or rk.chiave != reg.chiave): result.piano.rinvii.add (rel[k], veroPercorso(rk.dove))
  azzeraRif()

proc aggiornaCopia(payload: JsonNode) =
  ## La risposta alla pagina (`bcddCopia`): come per la rinomina, il disegno successivo (e, nella versione di prova, il clic successivo) aspetta questo.
  inc numDisegno
  traccia("disegno " & $numDisegno & " copia")
  traccia("risposta copia " & $payload)
  let chiamata = "bcddCopia(" & escapeJson($payload) & ");"
  when defined(bcddEditorProva):
    valuta(chiamata, "document.body.textContent + bcddProvaStato()", cbDisegno, numDisegno)
  else:
    valuta(chiamata, "", cbDisegno, numDisegno)

proc campiCopia(j: JsonNode): JsonNode =
  %*{"dove": j["dove"].getStr, "nome": j["nome"].getStr, "frase": j["frase"].getStr, "chi": j["chi"].getStr}

proc gestisciCopia(j: JsonNode) =
  let az = j["azione"].getStr
  case az
  of "copia_scegli":
    let sc = scegliCartelle(tx(kCopiaScegliTitolo), tx(kScegliAnnulla), tx(kScegliApri), j["dove"].getStr)
    if not sc.ok:
      rinfresca(esitoJson(false, tx(kEsciDisplay)))
      return
    let scelta = if sc.cartelle.len > 0: percorsoPulito(sc.cartelle[0]) else: ""
    aggiornaCopia(%*{"fase": "dove", "dove": scelta})
  of "copia_prova":
    let r = costruisciCopia(j["dove"].getStr, j["nome"].getStr, j["frase"].getStr, j["chi"].getStr, false)
    var p = campiCopia(j)
    p["fase"] = %"prova"
    p["errore"] = %r.errore
    p["nFile"] = %r.nFile
    p["nCartelle"] = %r.nCartelle
    p["nRighe"] = %r.nRighe
    p["registro"] = %r.registro
    p["decisione"] = %r.decisione
    p["esclusi"] = %r.esclusi
    aggiornaCopia(p)
  of "copia":
    var p = campiCopia(j)
    p["fase"] = %"errore"
    let gb = giornaleBlocca()
    if gb.len > 0:
      p["testo"] = %gb
      aggiornaCopia(p)
      return
    vistaFile = initTable[string, string]()                       # CF1: i file come la persona li aveva davanti
    for (f, jj) in caricati: vistaFile[f] = jj["impronta"].getStr
    var r = costruisciCopia(j["dove"].getStr, j["nome"].getStr, j["frase"].getStr, j["chi"].getStr, true)
    if r.errore.len > 0:
      p["testo"] = %r.errore
      fileCambiatoFuori = false                      # la rilettura la fa il ritorno del fuoco (la firma delle cartelle è cambiata); qui basta dirlo nel modulo
      aggiornaCopia(p)
      return
    # CP15: prima la riga della decisione (il registro d'origine riceve solo questa riga, in fondo), poi i file
    var decisioneScritta = false
    if r.decisione.len > 0:
      let e = registra(fileInTutti(), r.fileP, r.nuova, oggiTesto(), paroleRiservate, $lingua, "", principale = principaleAss)
      azzeraRif(); azzera(cacheNote)
      if not e.ok:
        p["testo"] = %e.errore
        aggiornaCopia(p)
        return
      decisioneScritta = true
      discard ricordaChi(r.nuova.chi.strip)
    var ostacolo = 0
    when defined(bcddEditorProva):
      let gancio = getEnv("BCDD_EDITOR_PROVA_COPIA")                  # nome solo nella versione di prova: `ostacolo:N` fa rifiutare la N-esima `save` (AC-700)
      if gancio.startsWith("ostacolo:"):
        try: ostacolo = parseInt(gancio[9 .. ^1])
        except ValueError: discard
    let salvaCb = proc (dir, file, testo: string): string =
      let (_, e, c) = eseguiBcdd(@["save", file, "--expect", "nuovo"], testo, dir)
      if c != 0: e.strip(leading = false, chars = {'\n'}) else: ""
    let motivo = scriviCopia(r.piano, $lingua, salvaCb, ostacolo)
    try: setCurrentDir(cartelle[cartellaSel])
    except OSError: discard
    if motivo.len > 0:
      p["testo"] = %(tx(kCopiaNonRiuscita, motivo, r.piano.destinazione) & (if decisioneScritta: " " & tx(kCopiaDecisioneResta, r.decisione) else: ""))
      aggiornaCopia(p)
      return
    var righe = 0
    for f in r.piano.file: righe += f.righe
    copiaNota = if decisioneScritta: tx(kCopiaFatta, r.piano.destinazione, r.piano.file.len, righe, r.decisione)
      else: tx(kCopiaFattaSenzaRegistro, r.piano.destinazione, r.piano.file.len, righe)
    if r.esclusi.len > 0: copiaNota.add " " & tx(kCopiaNonCopiati, r.esclusi.join(", "))
    copiaApri = @[]
    for k in 0 ..< cartelle.len:
      copiaApri.add (if r.piano.rel[k].len > 0: r.piano.destinazione / r.piano.rel[k] else: r.piano.destinazione)
    p["fase"] = %"fatto"
    p["testo"] = %copiaNota
    aggiornaCopia(p)
  of "copia_apri":
    if copiaApri.len == 0: return
    azzeraRif(); azzera(cacheNote)
    cartelle = copiaApri
    chiaveMemoria = copiaApri[indicePrincipale()]
    principaleAss = percorsoPulito(chiaveMemoria)
    cartellaSel = 0
    ricordaInsieme()
    titoloCartella = titoloDa(cartelle[0])
    rinvioScelto = ""; rinvioPerFile = ""; rinvioErrore = ""; rinvioMostra = ""; rinvioUsati = @[]; rinvioLibero = 0
    ultima = @[]                          # «Torna indietro» non agisce mai sui file della copia con un'azione fatta sull'originale
    descrUltima = ""
    let nota = copiaNota
    copiaApri = @[]
    rinfresca(esitoJson(true, nota))
  else:                                  # copia_resta
    azzeraRif(); azzera(cacheNote)
    let nota = copiaNota
    copiaApri = @[]
    rinfresca(esitoJson(true, nota))

# 005:4:5 La rinomina. Nessuna regola è calcolata qui: l'anteprima e la scrittura sono `bcdd rename`
# (`--dry-run --json`, poi `--expect IMPRONTA`, con le `--dir` come per `check` e `ratify`); la pagina riceve l'oggetto `bcdd-rename` versione 1 com'è.
# Solo la scrittura riuscita rilegge tutto (come Ricarica) e svuota «Torna indietro» (E3): la rinomina tocca più file e i `.prima` non le corrispondono.
proc aggiornaRinomina(payload: JsonNode) =
  inc numDisegno
  traccia("disegno " & $numDisegno & " rinomina")
  let chiamata = "bcddRinomina(" & escapeJson($payload) & ");"
  when defined(bcddEditorProva):
    valuta(chiamata, "document.body.textContent + bcddProvaStato()", cbDisegno, numDisegno)
  else:
    valuta(chiamata, "", cbDisegno, numDisegno)

proc pluraleRin(n: int, uno, molti: Chiave): string = (if n == 1: tx(uno) else: tx(molti, n))

proc esitoScrittoRin(r: JsonNode, kind, vecchio, nuovo: string, parti = ""): string =
  ## «Rinominato Luce in Lampadina: 6 righe in 4 file, 1 file rinominato; 1 testo resta con il nome vecchio.» e come tornare indietro (E3).
  var righe, file, rinominati, restano = 0
  for f in r["file"]:
    if f["modifiche"].len > 0 or f["nome_nuovo"].kind == JString: inc file
    righe += f["modifiche"].len
    if f["nome_nuovo"].kind == JString: inc rinominati
  for t in r["testi"]:
    if not t["scelto"].getBool: inc restano
  tx(kRinomEsito, vecchio, nuovo, pluraleRin(righe, kRinomRiga1, kRinomRighe), pluraleRin(file, kRinomFile1, kRinomFile),
    (if rinominati == 0: "" else: pluraleRin(rinominati, kRinomFileRin1, kRinomFileRin)),
    (if restano == 0: "" else: pluraleRin(restano, kRinomTestiResta1, kRinomTestiResta)),
    (if parti.len == 0: "" else: " " & parti) & tx(kRinomTornare, nuovo, vecchio))

# 005:4:6 Le parti che hanno il nome dell'entità. La corrispondenza (P1-P4) è un'euristica sui nomi, qui; ogni
# anteprima e ogni scrittura sono `bcdd rename … part` com'è (P7, P12). L'ultima anteprima di parti resta qui: la conferma non si fida di ciò che manda la pagina.
type CandParte = object
  entita, file, parte, nuova: string      # l'entità B, il suo file, il nome della parte e il nome nuovo (`min(NUOVO)`)
  ok: bool                                # l'anteprima è `anteprima`: la parte si può scegliere
  messaggio: string                       # se non ok: il messaggio di bcdd senza prefisso
  riga: int
  coppie: seq[string]                     # (cartella, file, riga, colonna) delle `modifiche` dell'anteprima (P13)
var anteParti: seq[CandParte]
var anteEntita: tuple[vecchio, nuovo: string]

proc minIniziale(x: string): string =
  ## P1: il primo carattere in minuscolo (conversione semplice di Unicode), il resto identico.
  if x.len == 0: return x
  let r = x.runeAt(0)
  $toLower(r) & x[r.size .. ^1]

proc coppieDi(r: JsonNode, rinFile: Table[string, string], propria: string): seq[string] =
  ## Le posizioni delle `modifiche` di un'anteprima di parte; un file che la rinomina dell'entità ha chiamato in un altro modo conta col nome vecchio (P13).
  for f in r["file"]:
    var nome = f["nome"].getStr
    for k, v in rinFile:
      if v == nome: nome = k
    var cart = f["cartella"].getStr
    if cart == ".": cart = propria
    for m in f["modifiche"]:
      result.add cart & "\0" & nome & "\0" & $m["riga"].getInt & "\0" & $m["colonna"].getInt
  result.sort()

proc eseguiParte(c: CandParte, scrivi: bool, impronta: string): (JsonNode, string, int) =
  ## `bcdd rename FILE_B --csc B [--dir …] [--dry-run | --expect P --text none] --json part p nuova`; la risposta com'è, o nil.
  let file = fileDiEntita(c.entita)
  if file.len == 0: return (nil, tx(kNonTrovoCartella, c.entita), 2)
  var args = @["rename", file, "--csc", c.entita]
  args.add argomentiDir(cartelle, cartellaDi(file))
  if scrivi: args.add @["--expect", impronta, "--text", "none"]
  else: args.add "--dry-run"
  args.add @["--json", "part", c.parte, c.nuova]
  let (o, e, k) = eseguiBcdd(args)
  var r: JsonNode = nil
  try:
    let x = parseJson(o)
    if x.kind == JObject and x{"forma"}.getStr == "bcdd-rename" and x{"versione"}.getInt == 1 and x{"esito"}.kind == JString: r = x
  except CatchableError: discard
  (r, e.strip(leading = false, chars = {'\n'}), k)

proc messaggioParte(r: JsonNode, e: string, k: int): string =
  if r != nil and r.hasKey("messaggio") and r["messaggio"].kind == JString: return r["messaggio"].getStr.replace("bcdd rename: ", "")
  if e.len > 0: return e.replace("bcdd rename: ", "")
  tx(kRinomRisposta, $k)

proc anteprimaParti(vecchio, nuovo: string): JsonNode =
  ## P2-P9: le candidate dal banco della finestra (P5), nell'ordine di P6, ognuna con la sua anteprima (P7). Un array JSON per la pagina.
  anteParti = @[]
  anteEntita = (vecchio, nuovo)
  result = newJArray()
  let mv = minIniziale(vecchio)
  if mv == vecchio or minIniziale(nuovo) == mv: return                       # P2
  let mn = minIniziale(nuovo)
  var cand: seq[(int, string, int, CandParte)]
  let banco = buildBanco(titoloCartella, caricati)
  for e in banco["entita"]:
    var righe: seq[int]
    var tutte = true
    for p in e["parti"]:
      if p["parte"].getStr != mv: continue
      righe.add p["riga"].getInt
      if p["entita"].getStr != vecchio: tutte = false                         # P3, P4: ogni riga di quel nome ha il tipo VECCHIO
    if righe.len == 0 or not tutte: continue
    let f = e["file"].getStr
    cand.add (cartellaDi(f), f, righe.min, CandParte(entita: e["nome"].getStr, file: f, parte: mv, nuova: mn))
  cand.sort(proc (a, b: (int, string, int, CandParte)): int = cmp((a[0], a[1], a[2]), (b[0], b[1], b[2])))
  for (_, _, _, c0) in cand:
    var c = c0
    let (r, e, k) = eseguiParte(c, false, "")
    if r != nil and r["esito"].getStr == "anteprima" and k == 0:
      c.ok = true
      c.coppie = coppieDi(r, initTable[string, string](), cartelle[cartellaDi(c.file)])
      for f in r["file"]:
        if f["modifiche"].len > 0: (if c.riga == 0: c.riga = f["modifiche"][0]["riga"].getInt)
    else:
      c.messaggio = messaggioParte(r, e, k)
    anteParti.add c
    result.add %*{"entita": c.entita, "parte": c.parte, "nuova": c.nuova, "cartella": cartelle[cartellaDi(c.file)], "file": c.file,
      "riga": c.riga, "ok": c.ok, "errore": c.messaggio}

proc eseguiRinomina(j: JsonNode, scrivi: bool) =
  let kind = j["kind"].getStr
  let vecchio = j["vecchio"].getStr
  let nuovo = j["nuovo"].getStr
  let blocco = j["blocco"].getStr
  let dove = j["dove"].getStr
  var p = %*{"kind": kind, "vecchio": vecchio, "nuovo": nuovo, "blocco": blocco, "dove": dove, "fase": (if scrivi: "scrittura" else: "anteprima"),
    "codice": 0, "errore": "", "r": newJNull()}
  if scrivi:
    let gb = giornaleBlocca()
    if gb.len > 0:
      p["codice"] = %1
      p["errore"] = %gb
      aggiornaRinomina(p)
      return
  var file, csc = ""
  case kind
  of "csc": file = fileDiCsc(vecchio)
  of "entity": file = fileDiEntita(vecchio)
  of "part":
    file = fileDiEntita(blocco)
    csc = blocco
  else:
    file = if dove == "csc": fileDiCsc(blocco) else: fileDiEntita(blocco)
    csc = blocco
  if file.len == 0:
    p["codice"] = %2
    p["errore"] = %tx(kNonTrovoCartella, if blocco.len > 0: blocco else: vecchio)
    aggiornaRinomina(p)
    return
  var args = @["rename", file]
  if csc.len > 0: args.add @["--csc", csc]
  args.add argomentiDir(cartelle, cartellaDi(file))
  if scrivi:
    args.add @["--expect", j["impronta"].getStr]
    if j["testi"].len == 0: args.add @["--text", "none"]
    else:
      for t in j["testi"]: args.add @["--text-at", t.getStr]
  else: args.add "--dry-run"
  args.add @["--json", kind, vecchio, nuovo]
  let (o, e, c) = eseguiBcdd(args)
  var r: JsonNode = nil
  try:
    let x = parseJson(o)
    if x.kind == JObject and x{"forma"}.getStr == "bcdd-rename" and x{"versione"}.getInt == 1 and x{"esito"}.kind == JString: r = x
  except CatchableError: discard
  p["codice"] = %c
  p["errore"] = %e.strip(leading = false, chars = {'\n'})
  if r == nil:
    if c in [0, 1]: p["errore"] = %tx(kRinomRisposta, (if e.strip.len > 0: e.strip else: o.strip))
  else:
    # bcdd scrive `.` per la cartella del file e il percorso dato per le altre: alla pagina si dà sempre il percorso intero (poi mostra l'ultimo pezzo)
    let propria = cartelle[cartellaDi(file)]
    for k in ["file", "compagni", "testi", "bloccanti"]:
      if r.hasKey(k) and r[k].kind == JArray:
        for x in r[k]:
          if x.kind == JObject and x.hasKey("cartella") and x["cartella"].kind == JString and x["cartella"].getStr == ".": x["cartella"] = %propria
    p["r"] = r
  if not scrivi:
    anteParti = @[]
    if kind == "entity" and r != nil and r["esito"].getStr == "anteprima" and c == 0:
      p["parti"] = anteprimaParti(vecchio, nuovo)                  # solo con un'anteprima dell'entità riuscita
  if scrivi and r != nil and r["esito"].getStr == "scritto" and c == 0:
    ultima = @[]
    descrUltima = ""
    ultimaVersione = false
    azzeraRif(); azzera(cacheNote)
    memo.voci.clear()
    memo.digest = ""
    # P12: le parti scelte, nell'ordine di P6, dalle candidate dell'ultima anteprima (la pagina dice quali; non si fida di nient'altro)
    var scelte: seq[CandParte]
    if kind == "entity" and j.hasKey("parti") and anteEntita == (vecchio, nuovo):
      let nomi = j["parti"].mapIt(it.getStr)
      scelte = anteParti.filterIt(it.ok and it.entita in nomi)
    var fatte: seq[string]
    var fermo = ""
    var rinFile = initTable[string, string]()
    for f in r["file"]:
      if f["nome_nuovo"].kind == JString: rinFile[f["nome"].getStr] = f["nome_nuovo"].getStr
    for k, cp in scelte:
      let gb = giornaleBlocca()
      var motivo = gb
      if motivo.len == 0:
        discard rileggi()                                         # lo stato appena scritto (P13)
        var cc = cp
        cc.file = fileDiEntita(cp.entita)
        let (r2, e2, k2) = eseguiParte(cc, false, "")
        if r2 == nil or r2["esito"].getStr != "anteprima" or k2 != 0: motivo = messaggioParte(r2, e2, k2)
        elif coppieDi(r2, rinFile, cartelle[cartellaDi(cc.file)]) != cp.coppie: motivo = tx(kRinomAnteprimaCambiata)
        else:
          let (r3, e3, k3) = eseguiParte(cc, true, r2["impronta"].getStr)
          if r3 == nil or r3["esito"].getStr != "scritto" or k3 != 0: motivo = messaggioParte(r3, e3, k3)
      if motivo.len > 0:
        fermo = tx(kRinomFilaInterrotta, vecchio, nuovo, fatte.len, scelte.len, cp.parte, cp.entita, motivo)
        break
      fatte.add cp.parte & " → " & cp.nuova & " (" & cp.entita & ")"
    if fermo.len > 0:
      # P15: l'entità e le parti già scritte restano scritte; il riquadro dice che cosa è successo e offre «Ricarica», senza Ricarica automatica
      p["codice"] = %1
      p["r"] = %*{"esito": "rifiutato", "motivo": "scrittura", "messaggio": fermo}
      aggiornaRinomina(p)
      return
    let es = esitoJson(true, esitoScrittoRin(r, kind, vecchio, nuovo, (if fatte.len == 0: "" else: tx(kRinomParti, fatte.join(", ")))))
    es["rinomina"] = %*{"kind": kind, "vecchio": vecchio, "nuovo": nuovo, "blocco": blocco, "dove": dove}
    rinfresca(es)
    return
  aggiornaRinomina(p)

proc ripristinaRinomina(indice: int) =
  ## `bcdd rename --recover CARTELLA` (R4), poi Ricarica: l'esito di bcdd (anche «estraneo», con i percorsi delle copie) è il messaggio di stato.
  if indice >= cartelle.len: return
  let (o, e, c) = eseguiBcdd(@["rename", "--recover", cartelle[indice], "--json"])
  var msg = ""
  try:
    let x = parseJson(o)
    if x.kind == JObject and x{"forma"}.getStr == "bcdd-rename" and x{"messaggio"}.kind == JString: msg = x["messaggio"].getStr
  except CatchableError: discard
  if msg.len == 0: msg = e.strip(leading = false, chars = {'\n'})
  if msg.len == 0 and c == 0: msg = tx(kRipristinoFatto)
  azzeraRif(); azzera(cacheNote)
  memo.voci.clear()
  memo.digest = ""
  rinfresca(esitoJson(c == 0, msg))

proc alCambioFuoco(attiva: bool) {.nimcall.} =
  if attesaBcdd:
    traccia("fuoco_ignorato_attesa")          # TM9: lo stesso vale per il controllo al ritorno del fuoco, che rilancerebbe `bcdd`
    return
  if attiva:
    traccia("attiva")
    if not uscitaSegnata or not paginaPronta: return
    uscitaSegnata = false
    let n0 = numDisegno
    if firmaCartella() == ultimaFirma:
      # niente è cambiato fuori: non si lancia bcdd e non si tocca la pagina
      traccia("controllato")
    else: rinfresca(nil)
    when defined(bcddEditorProva):
      if attesaAttiva:
        attesaAttiva = false
        if numDisegno == n0: prossimoClic()
  else:
    traccia("non_attiva")
    uscitaSegnata = true

var
  giaLetto = false                       # i file sono già stati letti prima della finestra (entità sulla riga di comando): niente schermata a passi
  ritardoAvvio = 0                       # solo la versione di prova: i millisecondi di attesa dopo ogni passo del caricamento (BCDD_EDITOR_PROVA_RALLENTA)

proc finisciAvvio() =
  ## Il caricamento è finito: il primo disegno (la schermata di avvio sparisce con lui, nessun tempo minimo).
  caricati = scanLetti
  disegna(modelloTesto(), esitoJson(true, avvisoAvvio))

proc passoAvvio() {.nimcall.} =
  ## Un file alla volta: si legge, si dice alla pagina «N di M», e si restituisce il controllo al ciclo degli eventi (`prossimoPasso`): la barra
  ## avanza per passi veri, la pagina si ridisegna fra un passo e l'altro (con un ciclo fermo un indicatore animato si congelerebbe, LESSON-TECH-053).
  let m = passoScansione()
  if m.len > 0:
    segnalaErrore m & "\n"
    quit(2)
  let n = scanPos
  let tot = scanDaLeggere.len
  traccia("avvio " & $n & "/" & $tot)
  valuta("bcddAvvio(" & $n & "," & $tot & ");", "", cbEsito)
  when defined(bcddEditorProva):
    if ritardoAvvio > 0 and n < tot:
      let t0 = epochTime()
      while epochTime() - t0 < ritardoAvvio / 1000: discard         # attesa attiva: nella versione di prova, per poter misurare la barra a metà (niente `sleep`)
  if n < tot: prossimoPasso(passoAvvio)
  else: finisciAvvio()

proc allaCaricata() {.nimcall.} =
  if not paginaPronta:
    paginaPronta = true
    if remoto: valuta("document.body.classList.add('remoto');", "", cbEsito)
    when defined(bcddEditorProva):
      let r = getEnv("BCDD_EDITOR_PROVA_RALLENTA")
      if r.len > 0:
        try: ritardoAvvio = parseInt(r)
        except ValueError: discard
    if giaLetto:
      disegna(modelloTesto(), esitoJson(true, avvisoAvvio))
      return
    traccia("avvio " & $scanPos & "/" & $scanDaLeggere.len)
    valuta("bcddAvvio(" & $scanPos & "," & $scanDaLeggere.len & ");", "", cbEsito)
    prossimoPasso(passoAvvio)

proc campiEsatti(j: JsonNode, chiavi: openArray[string]): bool =
  if j.len != chiavi.len: return false
  for k in chiavi:
    if not (j.hasKey(k) and j[k].kind == JString): return false
  true

const campiScheda = ["azione", "tipo", "nome", "genere", "riga", "vecchio", "frase", "come", "chi", "nomeD", "verso", "tipoD", "valore", "unita"]

proc campiBase(j: JsonNode, extra: string): bool =
  ## azione, tipo, nome (stringhe) più un solo campo `extra` di altro tipo.
  if j.len != 4 or not j.hasKey(extra): return false
  for k in ["azione", "tipo", "nome"]:
    if not (j.hasKey(k) and j[k].kind == JString): return false
  true

proc decisioneOk(s: string): bool =
  ## 005:4:2 Il numero di una decisione come lo scrive la persona: `D-` e cifre. Che esista nel registro non lo controlla l'editor.
  s.len in 3 .. 8 and s.startsWith("D-") and s[2 .. ^1].allCharsInSet({'0'..'9'})

proc idRigaOk(s: string): bool =
  ## 005:4:3 L'id di una promessa o di un presupposto: lettera, poi lettere, cifre, `_` e `-`.
  if s.len == 0 or s.len > 64 or not (s[0] in {'A'..'Z', 'a'..'z'}): return false
  s.allCharsInSet({'A'..'Z', 'a'..'z', '0'..'9', '_', '-'})

proc cifre(s: string): bool = s.len in 1 .. 6 and s.allCharsInSet({'0'..'9'})

proc schedaBase(j: JsonNode): bool =
  ## Le scritture della scheda: di una entità o di una CSC, con un nome che l'editor accetta.
  j["tipo"].getStr in ["entita", "csc"] and nomeValido(j["nome"].getStr)

proc campiDichOk(j: JsonNode): bool =
  ## I campi del modulo hanno una misura ragionevole (il merito lo controlla `validaDich`, nel compositore).
  for k in ["frase", "chi"]:
    if j[k].getStr.len > 16000: return false       # byte; il limite in caratteri (1000, 500, o la lunghezza di partenza) lo applica `validaDich`
  if j["valore"].getStr.len > maxFrase: return false
  for k in ["nomeD", "come", "verso", "tipoD", "unita"]:
    if j[k].getStr.len > 64: return false
  true

proc nomeRin(s: string): bool =
  ## Un nome della rinomina com'arriva dalla pagina: lettera, poi lettere, cifre, `_` e `-`, al massimo 64 caratteri. Se è un nome valido per
  ## il linguaggio lo decide bcdd (N1-N7): qui basta che non possa essere un'opzione né contenere altro.
  s.len in 1 .. 64 and s[0] in {'A'..'Z', 'a'..'z'} and s.allCharsInSet({'A'..'Z', 'a'..'z', '0'..'9', '_', '-'})

proc rinomValido(j: JsonNode, scrivi: bool): bool =
  ## 005:4:4 `rinomina_anteprima`: tutte stringhe; `rinomina_scrivi` in più l'impronta dell'anteprima e l'elenco dei testi scelti (`tN`).
  var base = newJObject()
  for k, v in j:
    if k notin ["testi", "parti"]: base[k] = v
  if j.hasKey("parti"):                                # i nomi delle entità con la parte scelta, solo per una rinomina di entità in scrittura
    if not scrivi or j["kind"].getStr != "entity" or j["parti"].kind != JArray or j["parti"].len > 500: return false
    for x in j["parti"]:
      if x.kind != JString or not nomeRin(x.getStr): return false
  if scrivi:
    if not (j.hasKey("testi") and j["testi"].kind == JArray and j["testi"].len <= 500): return false
    for x in j["testi"]:
      if x.kind != JString or x.getStr.len notin 2 .. 7 or x.getStr[0] != 't' or not cifre(x.getStr[1 .. ^1]): return false
    if not campiEsatti(base, ["azione", "kind", "vecchio", "nuovo", "blocco", "dove", "impronta"]): return false
    let im = base["impronta"].getStr
    if not (im.len == 71 and im.startsWith("sha256:") and im[7 .. ^1].allCharsInSet({'0'..'9', 'a'..'f'})): return false
  elif not campiEsatti(base, ["azione", "kind", "vecchio", "nuovo", "blocco", "dove"]): return false
  let kind = j["kind"].getStr
  if kind notin ["csc", "entity", "part", "id"] or not nomeRin(j["vecchio"].getStr) or not nomeRin(j["nuovo"].getStr): return false
  case kind
  of "csc", "entity": result = j["blocco"].getStr == "" and j["dove"].getStr == ""
  of "part": result = nomeRin(j["blocco"].getStr) and j["dove"].getStr == "entita"
  else: result = nomeRin(j["blocco"].getStr) and j["dove"].getStr in ["csc", "entita"]

proc senzaNuova(j: JsonNode): JsonNode =
  ## Il messaggio senza il campo `nuova` (la decisione da registrare, un oggetto): il resto si controlla come prima.
  result = newJObject()
  for k, v in j:
    if k != "nuova": result[k] = v

proc senzaScelte(j: JsonNode): JsonNode =
  ## Il messaggio `variante` senza `scelte` (un elenco di oggetti): il resto si controlla come le altre azioni.
  result = newJObject()
  for k, v in j:
    if k != "scelte": result[k] = v

proc nuovaOk(j: JsonNode, decisione: string): bool =
  ## `nuova` è facoltativo; se c'è ha esattamente i campi della finestra «Nuova decisione», tutti stringhe, di misura ragionevole
  ## (il merito lo controlla edreg), e l'ID è lo stesso `decisione` dell'azione. `rinvio` vale `1` (usa il file scelto, che sta in Nim) o è vuoto.
  if not j.hasKey("nuova"): return true
  let n = j["nuova"]
  if n.kind != JObject or not campiEsatti(n, ["id", "data", "chi", "cosa", "perche", "stato", "rinvio", "atteso"]): return false
  n["id"].getStr == decisione and n["data"].getStr.len <= 10 and n["chi"].getStr.len <= 400 and n["cosa"].getStr.len <= 8000 and
    n["perche"].getStr.len <= 4000 and n["stato"].getStr in ["chiuso", "aperto", "incorso"] and n["rinvio"].getStr in ["", "1"] and
    n["atteso"].getStr.len <= 1024

const ripetiChiavi = ["togli_entita", "togli_csc", "sposta", "porta_fuori", "ordine", "rinomina"]    # le azioni che «Nuova versione» sblocca

proc idDomandaOk(s: string): bool =
  ## : `q` seguito da un intero, qui al più sei cifre.
  s.len in 2 .. 7 and s[0] == 'q' and s[1 .. ^1].allCharsInSet({'0' .. '9'}) and s[1] != '0'

proc messaggioValido(j: JsonNode): bool =
  ## Il ponte accetta solo le cinque azioni del banco, con i campi esatti, tutti stringhe e di forma ammessa.
  if j.kind != JObject or not (j.hasKey("azione") and j["azione"].kind == JString): return false
  proc nome(k: string): bool = nomeValido(j[k].getStr)
  case j["azione"].getStr
  of "cartella_scegli", "cartella_togli":
    result = campiEsatti(j, ["azione", "indice"]) and cifre(j["indice"].getStr)
  of "cartella_aggiungi", "cartella_sotto":
    result = campiEsatti(j, ["azione", "indice"]) and j["indice"].getStr == "0"
  of "ricarica":
    result = campiEsatti(j, ["azione"])
  of "copia", "copia_prova":
    # i quattro campi del modulo, tutti stringhe di misura ragionevole (il merito lo controlla il programma)
    result = campiEsatti(j, ["azione", "dove", "nome", "frase", "chi"]) and j["dove"].getStr.len <= 4096 and j["nome"].getStr.len <= 255 and
      j["frase"].getStr.len <= 2000 and j["chi"].getStr.len <= 400
  of "copia_scegli":
    result = campiEsatti(j, ["azione", "dove"]) and j["dove"].getStr.len <= 4096
  of "copia_apri", "copia_resta":
    result = campiEsatti(j, ["azione"])
  of "apri_rif":
    result = campiEsatti(j, ["azione", "file", "chiave"]) and j["file"].getStr.len in 1 .. 255 and j["chiave"].getStr.len in 1 .. 400
  of "apri_nota":
    result = campiEsatti(j, ["azione", "file", "nota", "prova"]) and j["file"].getStr.len in 1 .. 255 and cifre(j["nota"].getStr) and j["nota"].getStr.len <= 5 and
      cifre(j["prova"].getStr) and j["prova"].getStr.len <= 2
  of "nuova_entita":
    result = campiEsatti(j, ["azione", "nome", "scopo"]) and nome("nome") and j["scopo"].getStr.len <= 200
  of "pubblico":
    result = campiEsatti(j, ["azione", "entita", "csc", "lato"]) and nome("entita") and nome("csc") and j["lato"].getStr in ["OFFERS", "USES"]
  of "collega":
    result = campiEsatti(j, ["azione", "entita", "altra", "csc", "offre"]) and nome("entita") and nome("altra") and nome("csc") and nome("offre") and
      j["offre"].getStr in [j["entita"].getStr, j["altra"].getStr]
  of "parte":
    result = (campiEsatti(j, ["azione", "entita", "parte", "tipo", "scopo"]) or campiEsatti(j, ["azione", "entita", "parte", "tipo", "scopo", "molt"])) and
      nome("entita") and nome("parte") and nome("tipo") and j["scopo"].getStr.len <= 200
  of "sposta_parte":
    result = campiEsatti(j, ["azione", "entita", "parte", "verso", "riga"]) and nome("entita") and nome("parte") and j["verso"].getStr in ["prima", "dopo"] and
      j["riga"].getStr.len in 1 .. 6 and j["riga"].getStr.allCharsInSet({'0' .. '9'})
  of "molteplicita":
    result = campiEsatti(j, ["azione", "entita", "parte", "molt", "riga"]) and nome("entita") and nome("parte") and j["molt"].getStr.len <= 24 and cifre(j["riga"].getStr)
  of "passa":
    result = campiEsatti(j, ["azione", "entita", "csc", "lato", "parte", "riga"]) and nome("entita") and nome("csc") and nome("parte") and
      j["lato"].getStr in ["OFFERS", "USES"] and cifre(j["riga"].getStr)
  of "connettore":
    result = campiEsatti(j, ["azione", "entita", "csc", "offre", "usa", "riga_offre", "riga_usa"]) and nome("entita") and nome("csc") and nome("offre") and nome("usa") and
      cifre(j["riga_offre"].getStr) and cifre(j["riga_usa"].getStr)
  of "scollega_passaggio":
    result = campiEsatti(j, ["azione", "entita", "csc", "lato", "parte", "riga"]) and nome("entita") and nome("csc") and nome("parte") and
      j["lato"].getStr in ["OFFERS", "USES"] and cifre(j["riga"].getStr)
  of "scollega_accoppiamento":
    result = campiEsatti(j, ["azione", "entita", "csc", "offre", "usa", "riga_offre", "riga_usa"]) and nome("entita") and nome("csc") and nome("offre") and nome("usa") and
      cifre(j["riga_offre"].getStr) and cifre(j["riga_usa"].getStr)
  of "togli_parte":
    result = campiEsatti(j, ["azione", "entita", "parte", "riga"]) and nome("entita") and nome("parte") and cifre(j["riga"].getStr)
  of "variante":
    # `scelte` è un elenco di oggetti (una voce per `scelta`, due per `gruppo`); le altre chiavi sono stringhe
    result = j.len == 6 and j.hasKey("scelte") and j["scelte"].kind == JArray and campiEsatti(senzaScelte(j), ["azione", "entita", "modo", "gruppo", "molt"]) and
      nome("entita") and nome("gruppo") and j["modo"].getStr in ["gruppo", "scelta"] and j["molt"].getStr.len <= 24 and
      j["scelte"].len == (if j["modo"].getStr == "gruppo": 2 else: 1)
    if result:
      for x in j["scelte"]:
        if x.kind != JObject or not campiEsatti(x, ["scelta", "parte", "tipo", "scopo"]): return false
        for k in ["scelta", "parte", "tipo"]:
          if not nomeValido(x[k].getStr): return false
        if x["scopo"].getStr.len > 200: return false
  of "porta_fuori":
    result = campiEsatti(j, ["azione", "entita", "parte"]) and nome("entita") and nome("parte")
  of "metti_dentro":
    result = campiEsatti(j, ["azione", "entita", "dentro", "posto"]) and nome("entita") and nome("dentro") and nome("posto")
  of "sposta":
    result = campiEsatti(j, ["azione", "da", "posto", "a", "nuovo"]) and nome("da") and nome("posto") and nome("a") and nome("nuovo")
  of "togli_entita":
    result = campiEsatti(j, ["azione", "entita"]) and nome("entita")
  of "togli_pubblico":
    result = campiEsatti(j, ["azione", "entita", "csc", "lato"]) and nome("entita") and nome("csc") and j["lato"].getStr in ["OFFERS", "USES"]
  of "scheda_scopo":
    result = campiEsatti(j, ["azione", "tipo", "nome", "frase"]) and schedaBase(j) and j["frase"].getStr.len <= 200
  of "scheda_aggiungi", "scheda_cambia":
    result = campiEsatti(j, campiScheda) and schedaBase(j) and j["genere"].getStr in ["promessa", "ipotesi", "evento", "stato"] and
      campiDichOk(j) and (j["azione"].getStr == "scheda_aggiungi" or (cifre(j["riga"].getStr) and j["vecchio"].getStr.len in 1 .. 64))
  of "scheda_togli":
    result = campiEsatti(j, ["azione", "tipo", "nome", "genere", "riga", "vecchio"]) and schedaBase(j) and
      j["genere"].getStr in ["promessa", "ipotesi", "evento", "stato"] and cifre(j["riga"].getStr) and j["vecchio"].getStr.len in 1 .. 64
  of "casella_scrivi":
    result = campiEsatti(j, ["azione", "tipo", "nome", "da", "a", "prima", "testo"]) and schedaBase(j) and cifre(j["da"].getStr) and
      cifre(j["a"].getStr) and j["prima"].getStr.len <= maxTestoCasella and j["testo"].getStr.len <= maxTestoCasella
  of "blocco_scrivi":
    result = campiEsatti(j, ["azione", "file", "da", "a", "prima", "testo"]) and j["file"].getStr.len in 5 .. 120 and cifre(j["da"].getStr) and
      cifre(j["a"].getStr) and j["prima"].getStr.len <= maxTestoCasella and j["testo"].getStr.len <= maxTestoCasella
  of "blocco_crea":
    result = campiEsatti(j, ["azione", "cosa", "csc", "nome"]) and j["cosa"].getStr in ["forme", "piano"] and nome("csc") and j["nome"].getStr.len <= 64
  of "profilo_crea":
    result = campiEsatti(j, ["azione", "nome", "scopo"]) and nome("nome") and j["scopo"].getStr.len <= 200
  of "profilo_togli":
    result = campiEsatti(j, ["azione", "nome"]) and nome("nome")
  of "rinvio_scegli":
    result = campiEsatti(j, ["azione", "file"]) and j["file"].getStr.len in 5 .. 120
  of "rinvio_candidato":
    result = campiEsatti(j, ["azione", "file"]) and j["file"].getStr.len in 5 .. 120
  of "rinvio_azzera":
    result = campiEsatti(j, ["azione"])
  of "approva_blocco":
    result = campiEsatti(senzaNuova(j), ["azione", "file", "csc", "modo", "decisione"]) and j["file"].getStr.len in 5 .. 120 and nome("csc") and
      j["modo"].getStr in ["forme", "profilo"] and decisioneOk(j["decisione"].getStr) and nuovaOk(j, j["decisione"].getStr)
  of "nuova_versione":
    if j.hasKey("voci"):
      # `voci` è un elenco di oggetti (tipo, nome, file, versione e le righe da rimettere); `ripeti` (facoltativo) dice quale azione bloccata
      # si può ripetere: [chiave, argomento...], solo per il messaggio d'esito (NB5)
      var senzaVoci = newJObject()
      for k, v in j:
        if k notin ["voci", "ripeti"]: senzaVoci[k] = v
      result = j["voci"].kind == JArray and j["voci"].len in 1 .. 200 and campiEsatti(senzaVoci, ["azione", "frase"]) and j["frase"].getStr.len <= 800 and
        (j.len == 3 or (j.len == 4 and j.hasKey("ripeti")))
      if result and j.hasKey("ripeti"):
        let r = j["ripeti"]
        result = r.kind == JArray and r.len in 2 .. 4 and r[0].kind == JString and r[0].getStr in ripetiChiavi
        if result:
          for x in r: (if x.kind != JString or x.getStr.len > 200: return false)
      if result:
        var visti: seq[string]
        for x in j["voci"]:
          if x.kind != JObject or x.len != 5 or not x.hasKey("righe") or x["righe"].kind != JArray or x["righe"].len > 60: return false
          var senzaRighe = newJObject()
          for k, v in x:
            if k != "righe": senzaRighe[k] = v
          if not campiEsatti(senzaRighe, ["tipo", "nome", "file", "versione"]) or x["tipo"].getStr notin ["entita", "csc"] or not nomeValido(x["nome"].getStr) or
              x["file"].getStr.len > 255 or x["versione"].getStr.len > 24: return false
          let chiave = x["tipo"].getStr & ":" & x["nome"].getStr
          if chiave in visti: return false
          visti.add chiave
          for r in x["righe"]:
            if r.kind != JString or not idRigaOk(r.getStr): return false
    else:
      result = j.len == 6 and j.hasKey("righe") and j["righe"].kind == JArray and j["righe"].len <= 60
      if result:
        var senzaRighe = newJObject()
        for k, v in j:
          if k != "righe": senzaRighe[k] = v
        result = campiEsatti(senzaRighe, ["azione", "tipo", "nome", "versione", "frase"]) and schedaBase(j) and
          j["versione"].getStr.len <= 24 and j["frase"].getStr.len <= 800
      if result:
        for x in j["righe"]:
          if x.kind != JString or not idRigaOk(x.getStr): return false
  of "rinomina_anteprima":
    result = rinomValido(j, false)
  of "rinomina_scrivi":
    result = rinomValido(j, true)
  of "rinomina_ripristina":
    result = campiEsatti(j, ["azione", "indice"]) and cifre(j["indice"].getStr)
  of "tema":
    # `notte` o `giorno`, ogni altro valore è rifiutato come un messaggio malformato
    result = campiEsatti(j, ["azione", "tema"]) and j["tema"].kind == JString and j["tema"].getStr in ["notte", "giorno"]
  of "lingua":
    result = campiEsatti(j, ["azione", "lingua"]) and j["lingua"].kind == JString and j["lingua"].getStr in ["it", "en"]
  of "annulla":
    result = campiEsatti(j, ["azione"])
  of "csc_nuova":
    result = (campiEsatti(j, ["azione", "nome"]) or campiEsatti(j, ["azione", "nome", "scopo"])) and nome("nome") and
      (not j.hasKey("scopo") or (j["scopo"].kind == JString and j["scopo"].getStr.len <= 1000))
  of "togli_csc":
    result = campiEsatti(j, ["azione", "nome"]) and nome("nome")
  of "completa_avvia":
    # 005:2:8 con `modello` (veloce o accurato) solo al tempo 1; un altro valore non passa
    result = (campiEsatti(j, ["azione", "tipo", "nome"]) or (campiEsatti(j, ["azione", "tipo", "nome", "modello"]) and j["modello"].getStr in ["veloce", "accurato"])) and schedaBase(j)
  of "completa_riprendi", "completa_chiudi":
    result = campiEsatti(j, ["azione", "tipo", "nome"]) and schedaBase(j)
  of "completa_ferma":
    result = campiEsatti(j, ["azione"])
  of "coerenza_avvia":
    result = campiEsatti(j, ["azione", "tipo", "nome", "modello"]) and schedaBase(j) and j["modello"].getStr in ["veloce", "accurato"]
  of "coerenza_mostra", "semplifica_mostra", "semplifica_chiudi":
    result = campiEsatti(j, ["azione", "tipo", "nome"]) and schedaBase(j)
  of "semplifica_avvia":
    result = campiEsatti(j, ["azione", "tipo", "nome", "modello"]) and schedaBase(j) and j["modello"].getStr in ["veloce", "accurato"]
  of "semplifica_accetta":
    # i numeri delle proposte («p1»…) scelti dalla persona, il numero della versione e la frase (le regole di «Nuova versione» le rifà `bcdd`)
    var senzaAcc = newJObject()
    for k, v in j:
      if k != "accettate": senzaAcc[k] = v
    result = j.hasKey("accettate") and j["accettate"].kind == JArray and j["accettate"].len in 1 .. 6 and
      campiEsatti(senzaAcc, ["azione", "tipo", "nome", "versione", "frase"]) and schedaBase(j) and j["versione"].getStr.len in 1 .. 20 and j["frase"].getStr.len <= 800
    if result:
      for x in j["accettate"]:
        if x.kind != JString or x.getStr.len notin 2 .. 3 or x.getStr[0] != 'p' or not x.getStr[1 .. ^1].allCharsInSet({'0' .. '9'}): return false
  of "coerenza_decidi":
    # : `tipo` e `nome` sono il blocco mostrato; `file` e `blocco` quello della verifica che porta il contrasto (può essere un altro: «altri»)
    result = campiEsatti(j, ["azione", "tipo", "nome", "file", "blocco", "id", "esito"]) and schedaBase(j) and nomeValido(j["blocco"].getStr) and
      j["file"].getStr.len in 5 .. 120 and j["id"].getStr.len in 2 .. 12 and j["id"].getStr.allCharsInSet({'a' .. 'z', '0' .. '9'}) and
      j["esito"].getStr in ["vale1", "vale2", "no", "aperto"]
  of "approva_intero":
    result = campiEsatti(senzaNuova(j), ["azione", "tipo", "nome", "decisione"]) and j["tipo"].getStr == "csc" and schedaBase(j) and
      decisioneOk(j["decisione"].getStr) and nuovaOk(j, j["decisione"].getStr)
  of "approva_righe":
    let jn = senzaNuova(j)
    result = jn.len == 5 and jn.hasKey("righe") and jn["righe"].kind == JArray and jn["righe"].len in 1 .. 60
    if result:
      var senzaRighe = newJObject()
      for k, v in jn:
        if k != "righe": senzaRighe[k] = v
      result = campiEsatti(senzaRighe, ["azione", "tipo", "nome", "decisione"]) and schedaBase(j) and decisioneOk(j["decisione"].getStr) and
        nuovaOk(j, j["decisione"].getStr)
    if result:
      for x in j["righe"]:
        if x.kind != JString or not idRigaOk(x.getStr): return false
  of "completa_risposte":
    result = campiBase(j, "risposte") and j["risposte"].kind == JArray and j["risposte"].len <= 20 and schedaBase(j)
    if result:
      for r in j["risposte"]:
        if r.kind != JObject or r.len != 2 or not r.hasKey("n") or r["n"].kind != JInt or r["n"].getInt notin 1 .. 20: return false
        if r.hasKey("dopo"):                                               # `{"n": N, "dopo": true}`, la domanda si tiene per dopo
          if r["dopo"].kind != JBool or not r["dopo"].getBool: return false
        elif r.hasKey("scelta"):
          if r["scelta"].kind != JInt or r["scelta"].getInt notin 1 .. 20: return false
        elif r.hasKey("testo"):
          if r["testo"].kind != JString or r["testo"].getStr.len notin 1 .. 1200: return false
        else: return false
  of "completa_domande":
    # il giro di risposta (`--kept-answers`): `risposte` = voci {id, scelta} o {id, testo}; `modello` veloce o accurato
    result = j.len == 5 and j.hasKey("risposte") and j["risposte"].kind == JArray and j["risposte"].len in 1 .. 100
    if result:
      var senzaR = copy(j)
      senzaR.delete("risposte")
      result = campiEsatti(senzaR, ["azione", "tipo", "nome", "modello"]) and schedaBase(j) and j["modello"].getStr in ["veloce", "accurato"]
    if result:
      var visti: seq[string]
      for r in j["risposte"]:
        if r.kind != JObject or r.len != 2 or not r.hasKey("id") or r["id"].kind != JString or not idDomandaOk(r["id"].getStr) or r["id"].getStr in visti: return false
        visti.add r["id"].getStr
        if r.hasKey("scelta"):
          if r["scelta"].kind != JInt or r["scelta"].getInt notin 1 .. 20: return false
        elif r.hasKey("testo"):
          if r["testo"].kind != JString or r["testo"].getStr.len notin 1 .. 1200: return false
        else: return false
  of "domanda_scarta":
    result = campiEsatti(j, ["azione", "file", "id"]) and j["file"].getStr.len in 5 .. 120 and idDomandaOk(j["id"].getStr)
  of "completa_scrivi":
    let conCorrette = j.len == 5 and j.hasKey("corrette")                  # `corrette` è facoltativo
    var senzaC = j
    if conCorrette:
      senzaC = copy(j)
      senzaC.delete("corrette")
    result = campiBase(senzaC, "accettate") and j["accettate"].kind == JArray and j["accettate"].len <= 60 and schedaBase(j)
    if result:
      for x in j["accettate"]:
        if x.kind != JString: return false
        let t = x.getStr
        if t.len notin 2 .. 5 or t[0] notin {'p', 's', 'i'} or t[1] notin {'1' .. '9'} or not t[1 .. ^1].allCharsInSet({'0' .. '9'}): return false
      if conCorrette:
        if j["corrette"].kind != JArray or j["corrette"].len notin 1 .. 60: return false
        for x in j["corrette"]:
          if x.kind != JObject or x.len != 4: return false
          for k in ["n", "testo", "verifica", "verifica_testo"]:
            if not x.hasKey(k) or x[k].kind != JString: return false
          let t = x["n"].getStr
          if t.len notin 2 .. 5 or t[0] notin {'p', 's'} or t[1] notin {'1' .. '9'} or not t[1 .. ^1].allCharsInSet({'0' .. '9'}): return false
          if x["verifica"].getStr notin ["JUDGEMENT", "INSPECTION"] or x["testo"].getStr.len > 8000 or x["verifica_testo"].getStr.len > 8000: return false
  else: result = false

proc lato(j: JsonNode): string =
  ## La parola dell'interfaccia per il lato di un connettore pubblico: (offerto) o (usato).
  tx(if j["lato"].getStr == "OFFERS": kLatoOfferto else: kLatoUsato)

proc descrivi(j: JsonNode): string =
  ## Una frase breve per dire a quale azione si torna indietro (nella lingua corrente: il catalogo dell'editor).
  let s = proc (x: string): string = j[x].getStr
  case s("azione")
  of "nuova_entita": tx(kDNuovaEntita, s("nome"))
  of "pubblico": tx(kDPubblico, s("csc"), lato(j), s("entita"))
  of "parte": tx(kDParte, s("parte"), s("entita"))
  of "sposta_parte": tx(kDOrdineParti, s("entita"))
  of "molteplicita": tx(kDMolteplicita, s("parte"), s("entita"))
  of "passa": tx(kDPassa, s("csc"), lato(j), s("parte"))
  of "connettore": tx(kDConnettore, s("csc"), s("entita"))
  of "collega": tx(kDCollega, s("entita"), s("altra"), s("csc"))
  of "scollega_passaggio": tx(kDScollegaPassaggio, s("csc"), s("parte"))
  of "scollega_accoppiamento": tx(kDScollegaAccoppiamento, s("csc"), s("offre"), s("usa"))
  of "togli_parte": tx(kDTogliParte, s("parte"), s("entita"))
  of "variante": tx(kDVariante, s("gruppo"), s("entita"))
  of "porta_fuori": tx(kDPortaFuori, s("parte"), s("entita"))
  of "metti_dentro": tx(kDMettiDentro, s("entita"), s("dentro"), s("posto"))
  of "sposta": tx(kDSposta, s("posto"), s("da"), s("a"))
  of "togli_entita": tx(kDTogliEntita, s("entita"))
  of "togli_pubblico": tx(kDTogliPubblico, s("csc"), lato(j), s("entita"))
  of "csc_nuova": tx(kDCscNuova, s("nome"))
  of "togli_csc": tx(kDTogliCsc, s("nome"))
  of "completa_scrivi": tx(kDCompletaScrivi, s("nome"))
  of "approva_righe": tx(kDApprovaRighe, j["righe"].getElems.mapIt(it.getStr).join(", "), s("nome"))
  of "approva_intero": tx(kDApprovaIntero, s("nome"))
  of "casella_scrivi":
    let n1 = s("da")
    let n2 = s("a")
    let tolta = s("testo").strip.len == 0
    if n1 == n2: tx(if tolta: kDCasellaRigaTolta else: kDCasellaRigaCambiata, n1, s("nome"))
    else: tx(if tolta: kDCasellaRigheTolte else: kDCasellaRigheCambiate, n1, n2, s("nome"))
  of "nuova_versione":
    if j.hasKey("voci"):
      var fileV: seq[string]
      for x in j["voci"]:
        if x["file"].getStr notin fileV: fileV.add x["file"].getStr
      if j["voci"].len == 1: tx(kDNuovaVersione, j["voci"][0]["versione"].getStr, j["voci"][0]["nome"].getStr)
      else: tx(kDNuovaVersioneN, $fileV.len)
    else: tx(kDNuovaVersione, s("versione"), s("nome"))
  of "blocco_scrivi":
    let n1 = s("da")
    let n2 = s("a")
    let tolta = s("testo").strip.len == 0
    if n1 == n2: tx(if tolta: kDBloccoRigaTolta else: kDBloccoRigaCambiata, n1, s("file"))
    else: tx(if tolta: kDBloccoRigheTolte else: kDBloccoRigheCambiate, n1, n2, s("file"))
  of "blocco_crea": tx(if s("cosa") == "forme": kDBloccoCreaForme else: kDBloccoCreaPiano, s("csc"))
  of "profilo_crea": tx(kDProfiloCrea, s("nome"))
  of "profilo_togli": tx(kDProfiloTogli, s("nome"))
  of "approva_blocco": tx(if s("modo") == "forme": kDApprovaBloccoForme else: kDApprovaBloccoProfilo, s("csc"))
  of "scheda_scopo": tx(kDSchedaScopo, s("nome"))
  of "scheda_aggiungi", "scheda_cambia", "scheda_togli":
    let id = if s("azione") == "scheda_aggiungi": (if idScritto.len > 0: " " & idScritto else: "") else: " " & s("vecchio")
    case s("genere")
    of "promessa":
      case s("azione")
      of "scheda_aggiungi": tx(kDSchedaPromessaAggiungi, id, s("nome"))
      of "scheda_cambia": tx(kDSchedaPromessaCambia, id, s("nome"))
      else: tx(kDSchedaPromessaTogli, id, s("nome"))
    of "ipotesi":
      case s("azione")
      of "scheda_aggiungi": tx(kDSchedaIpotesiAggiungi, id, s("nome"))
      of "scheda_cambia": tx(kDSchedaIpotesiCambia, id, s("nome"))
      else: tx(kDSchedaIpotesiTogli, id, s("nome"))
    of "evento":
      case s("azione")
      of "scheda_aggiungi": tx(kDSchedaEventoAggiungi, id, s("nome"))
      of "scheda_cambia": tx(kDSchedaEventoCambia, id, s("nome"))
      else: tx(kDSchedaEventoTogli, id, s("nome"))
    else:
      case s("azione")
      of "scheda_aggiungi": tx(kDSchedaStatoAggiungi, id, s("nome"))
      of "scheda_cambia": tx(kDSchedaStatoCambia, id, s("nome"))
      else: tx(kDSchedaStatoTogli, id, s("nome"))
  of "semplifica_accetta": tx(kDSemplifica, s("versione"), s("nome"))
  else: s("azione")

proc mostraCoerenza(tipo, nome: string) =
  ## `consistency --show` per il blocco mostrato; il risultato si tiene finché la firma delle cartelle non cambia.
  let chiave = tipo & ":" & nome
  aggiornaGenCoerenza()
  var p = coCacheNim.getOrDefault(chiave)
  if p == nil:
    p = newJObject()
    p["quale"] = %"mostra"
    p["tipo"] = %tipo
    p["nome"] = %nome
    let file = if tipo == "entita": fileDiEntita(nome) else: fileDiCsc(nome)
    if file.len == 0:
      p["codice"] = %255
      p["errore"] = %tx(kNonTrovoCartella, nome)
      p["uscita"] = newJNull()
    else:
      let (o, e, c) = eseguiBcdd(argomentiCoerenza(file) & @["--csc", nome, "--show"])
      p["codice"] = %(if comandoInterrotto: 255 else: c)
      p["errore"] = %e.strip(leading = false, chars = {'\n'})
      let u = uscitaCoerenza(o)
      p["uscita"] = if u == nil: newJNull() else: u
      if not comandoInterrotto: coCacheNim[chiave] = p
  p["gen"] = %coGen
  aggiornaCoerenza(p)

proc alMessaggio(testo: string) {.nimcall.} =
  var j: JsonNode
  try: j = parseJson(testo)
  except CatchableError: return
  if not messaggioValido(j): return
  if attesaBcdd:
    # mentre un `bcdd` è in attesa (anche con la finestra di dialogo aperta, che fa girare un ciclo annidato) un messaggio della pagina non si
    # esegue: un'azione partita lì dentro lancerebbe un secondo `bcdd` mentre il primo è vivo
    traccia("messaggio_ignorato_attesa " & j["azione"].getStr)
    return
  traccia("azione " & j["azione"].getStr)
  let az = j["azione"].getStr
  if az == "completa_ferma":
    if asincronoInCorso():
      refFermato = true
      fermaAsincrono()
    return
  if az == "tema":
    # il tema si ricorda nel file `tema`; nessun ridisegno (la pagina l'ha già cambiato). Una scrittura non riuscita si dice solo nella traccia.
    if not ricordaTema(j["tema"].getStr): traccia("tema_non_scritto")
    return
  if asincronoInCorso(): return                 # mentre l'LLM lavora si può solo fermarlo
  if az == "rinomina_anteprima":
    eseguiRinomina(j, false)
    return
  if az == "rinomina_scrivi":
    eseguiRinomina(j, true)
    return
  if az in ["copia", "copia_prova", "copia_scegli", "copia_apri", "copia_resta"]:
    gestisciCopia(j)
    return
  if az == "rinomina_ripristina":
    ripristinaRinomina(parseInt(j["indice"].getStr))
    return
  if az in ["completa_avvia", "completa_risposte", "completa_domande"]:
    let gb0 = giornaleBlocca()                   # `refine` con un giornale presente non scrive e non chiama il modello; l'editor non lo lancia
    if gb0.len > 0:
      consegnaRefine(1, 255, "", gb0)
      return
  if az == "coerenza_mostra":
    mostraCoerenza(j["tipo"].getStr, j["nome"].getStr)
    return
  if az == "semplifica_mostra":
    mostraSemplifica(j["tipo"].getStr, j["nome"].getStr)
    return
  if az == "semplifica_avvia":
    let gbs = giornaleBlocca()                   # come Completa: con un giornale presente non si chiama l'LLM
    let fs = if j["tipo"].getStr == "entita": fileDiEntita(j["nome"].getStr) else: fileDiCsc(j["nome"].getStr)
    if gbs.len > 0 or fs.len == 0:
      var p = newJObject()
      p["quale"] = %"avvia"
      p["tipo"] = %j["tipo"].getStr
      p["nome"] = %j["nome"].getStr
      p["codice"] = %255
      p["errore"] = %(if gbs.len > 0: gbs else: tx(kNonTrovoCartella, j["nome"].getStr))
      p["fermato"] = %false
      p["uscita"] = newJNull()
      p["gen"] = %coGen
      aggiornaSemplifica(p)
    else: avviaSemplifica(j["tipo"].getStr, j["nome"].getStr, fs, j["modello"].getStr)
    return
  if az == "coerenza_avvia":
    let gbc = giornaleBlocca()                   # come Completa: con un giornale presente non si chiama l'LLM
    let fc = if j["tipo"].getStr == "entita": fileDiEntita(j["nome"].getStr) else: fileDiCsc(j["nome"].getStr)
    if gbc.len > 0 or fc.len == 0:
      var p = newJObject()
      p["quale"] = %"avvia"
      p["tipo"] = %j["tipo"].getStr
      p["nome"] = %j["nome"].getStr
      p["codice"] = %255
      p["errore"] = %(if gbc.len > 0: gbc else: tx(kNonTrovoCartella, j["nome"].getStr))
      p["fermato"] = %false
      p["uscita"] = newJNull()
      p["gen"] = %coGen
      aggiornaCoerenza(p)
    else: avviaCoerenza(j["tipo"].getStr, j["nome"].getStr, fc, j["modello"].getStr)
    return
  if az in ["completa_avvia", "completa_riprendi", "completa_risposte", "completa_domande"]:
    let file = if j["tipo"].getStr == "entita": fileDiEntita(j["nome"].getStr) else: fileDiCsc(j["nome"].getStr)
    if file.len == 0:
      refFermato = false
      consegnaRefine(1, 255, "", tx(kNonTrovoCartella, j["nome"].getStr))
    elif az == "completa_avvia":
      avviaRefine(1, @["refine", "--json", file, "--csc", j["nome"].getStr] & (if j.hasKey("modello"): @["--modello", j["modello"].getStr] else: @[]), "")
    elif az == "completa_riprendi":
      avviaRefine(0, @["refine", "--json", file, "--csc", j["nome"].getStr, "--show"], "")   # tempo 0: rimostra, nessuna chiamata all'LLM
    elif az == "completa_domande":
      # : un tempo 1 con le risposte alle domande tenute; il modello è quello scelto accanto a Completa
      avviaRefine(1, @["refine", "--json", file, "--csc", j["nome"].getStr, "--modello", j["modello"].getStr, "--kept-answers"], $(%*{"risposte": j["risposte"]}))
    else:
      avviaRefine(2, @["refine", "--json", "--answers", file], $(%*{"risposte": j["risposte"]}))
    return
  if az in ["cartella_scegli", "cartella_togli", "cartella_aggiungi", "cartella_sotto"]:
    gestisciCartelle(j)
    return
  if az == "rinvio_azzera":
    # la finestra «Nuova decisione» si apre: la scelta del file di una volta prima non vale più; niente da ridisegnare
    rinvioScelto = ""
    rinvioPerFile = ""
    rinvioErrore = ""
    rinvioMostra = ""
    rinvioUsati = @[]
    rinvioLibero = 0
    return
  if az == "rinvio_scegli":
    scegliRinvio(j["file"].getStr)
    return
  if az == "rinvio_candidato":
    impostaCandidato(j["file"].getStr)
    return
  if az == "apri_rif":
    # : «Apri il file» e «Apri nel browser». Si apre solo ciò che il modello ha risolto (un `.md` letto o un
    # indirizzo http(s) di una definizione): la pagina manda la chiave, mai un percorso. Niente `rinfresca`: non cambia niente.
    let bersaglio = apribili.getOrDefault(j["file"].getStr & "\0" & j["chiave"].getStr)
    if bersaglio.len == 0: traccia("apri_rif unknown")
    else:
      when defined(bcddEditorProva):
        traccia("apri_rif " & bersaglio)               # la versione di prova non lancia niente
      else:
        if not apriEsterno(bersaglio): traccia("apri_rif failed")
    return
  if az == "apri_nota":
    # «Apri il file» di una prova: si apre solo il percorso che il controllo ha risolto (PV1, PV2 superati); la pagina manda file, nota e prova, mai un percorso.
    let bersaglioNota = apribiliNote.getOrDefault(j["file"].getStr & "\0" & j["nota"].getStr & "\0" & j["prova"].getStr)
    if bersaglioNota.len == 0: traccia("apri_nota unknown")
    else:
      when defined(bcddEditorProva):
        traccia("apri_nota " & bersaglioNota)          # la versione di prova non lancia niente
      else:
        if not apriEsterno(bersaglioNota): traccia("apri_nota failed")
    return
  if az == "ricarica":
    azzeraRif(); azzera(cacheNote)
    # : comando manuale, sempre: si butta la memoria dei controlli, si rilegge tutto e si ridisegna (aggiorna `ultimaFirma`).
    # Nessun timer: parte solo dal clic. Con una modifica non salvata la scelta l'ha già fatta la pagina (garanzia e-9).
    memo.voci.clear()
    memo.digest = ""
    rinfresca(esitoJson(true, tx(kRicaricato)))
    return
  if az == "lingua":
    # : la scelta è subito applicata (bcdd rilanciato con la lingua nuova su tutti i file, pagina ridisegnata col dizionario
    # nuovo), ricordata nel file di configurazione; se non si riesce a scrivere vale per la finestra aperta e lo Stato lo dice.
    lingua = if j["lingua"].getStr == "it": lgIt else: lgEn
    let ricordata = ricordaLingua(lingua)
    rinfresca(esitoJson(true, tx(kLinguaCambiata, if lingua == lgIt: "Italiano" else: "English") & (if ricordata: "" else: "; " & tx(kLinguaRicordataNo))))
    return
  let gb = giornaleBlocca()                       # : con un giornale presente nessuna azione scrive
  if gb.len > 0:
    rinfresca(esitoJson(false, gb))
    return
  completaEsito = nil
  coerenzaEsito = nil
  semplificaEsito = nil
  offertaNb = nil
  fileCambiatoFuori = false
  scritti = @[]
  tolti = @[]
  dentroDopo = false
  modifiche = @[]
  notaEsito = ""
  idScritto = ""
  registrata = ""
  registrataDove = ""
  registrataNota = ""
  rifCasella = RifCasella()
  nvInCorso = az in ["nuova_versione", "semplifica_accetta"]
  rispostaGiro = false
  let errore = eseguiAzione(j)
  if j["azione"].getStr != "annulla" and modifiche.len > 0:
    # anche un'azione fermata a metà ha scritto dei file: l'annullamento li riguarda
    ultima = modifiche
    descrUltima = descrivi(j)
    ultimaVersione = az in ["nuova_versione", "semplifica_accetta"]
    ultimaDecisione = registrata
    ultimaRisposta = rispostaGiro
  let esito = if errore.len > 0: esitoJson(false, errore)
    else: esitoJson(true, (if scritti.len > 0: tx(kEsitoScrittiIFile, scritti.join(", ")) else: (if tolti.len > 0: "" else: tx(kEsitoFatto))) &
      (if tolti.len > 0: (if scritti.len > 0: "; " else: "") & (if tolti.len == 1: tx(kEsitoToltoIlFile, tolti[0]) else: tx(kEsitoToltiIFile, tolti.join(", "))) else: "") &
      (if notaEsito.len > 0: "; " & notaEsito else: ""))
  rinfresca(esito)

proc allaChiusa() {.nimcall.} =
  # una finestra chiusa mentre l'LLM lavora ferma anche bcdd; il giro resta aperto e alla prossima apertura si riprende o si chiude
  fermaAsincrono()

proc apriFinestra*(a: Argomenti) =
  ## 005:5:1 Il programma: prima scansione (senza finestra), poi GTK. Codici d'uscita: 2 per ogni caso che non apre.
  ## Le cartelle sono quelle di `a.dirs`, rese assolute prima di ogni cambio di cartella corrente.
  inApertura = true                       # dal primo `check` al primo disegno, «Interrompi» chiude l'editor
  for d in a.dirs: cartelle.add percorsoPulito(d)
  principaleAss = percorsoPulito(if chiaveMemoria.len > 0: chiaveMemoria else: a.dirs[0])      # U3a: assoluta ora, prima di ogni cambio di cartella corrente
  titoloCartella = titoloDa(a.dirs[0])
  programma = getAppDir() / nomeBcdd
  var eseguibile = fileExists(programma)
  when not defined(windows):
    if eseguibile:
      try: eseguibile = fpUserExec in getFilePermissions(programma)
      except OSError: eseguibile = false
  if not eseguibile: esci(tx(kEsciNonTrovoBcdd, getAppDir()) & "\n")
  for k, d in a.dirs:
    if not dirExists(cartelle[k]): esci(tx(kEsciCartellaNonTrovata, d) & "\n")
    try: setCurrentDir(cartelle[k])
    except OSError: esci(tx(kEsciCartellaNonLeggibile, d) & "\n")
  cartellaSel = 0
  traccia("apertura cartelle=" & $cartelle.len)
  # senza entità sulla riga di comando il primo file si legge qui, prima della finestra (un bcdd che non va, una cartella che non si legge si dicono senza
  # aprire il display, come prima); gli altri dopo, a finestra aperta, con la schermata di avvio (`passoAvvio`)
  iniziaScansione()
  block:
    let m = passoScansione()
    if m.len > 0: esci(m & "\n")
  if a.nome.len > 0:
    # con un'entità sulla riga di comando (uso da riga di comando, non dal banco) la lettura resta prima della finestra: un nome che non c'è si dice
    # senza aprire il display, come prima
    let (c, m) = scansiona()
    if m.len > 0: esci(m & "\n")
    caricati = c
    if fileDiEntita(a.nome).len == 0: esci(tx(kEsciNessunaEntita, a.nome, titoloCartella) & "\n")
    daSelezionare = a.nome
    giaLetto = true
  # il tema ricordato, già nella classe del corpo: il primo fotogramma, schermata di avvio compresa, non mostra l'altro tema
  let giorno = leggiTema() == "giorno"
  var sc = Scheda(titolo: "BCDD editor " & BcddVersione & ": " & titoloCartella, html: paginaHtmlBase.replace("/*LINGUA*/", $lingua).replace("/*VERSIONE*/", BcddVersione).replace("<body class=\"tema-notte\">", "<body class=\"" & (if giorno: "tema-giorno" else: "tema-notte") & "\">"), script: @[paginaJs], giorno: giorno)
  when defined(bcddEditorProva):
    sc.dimensioniProva = getEnv("BCDD_EDITOR_PROVA_DIM")
    sc.script.add provaJs
    if portaSonda.len > 0: sc.script.add sondaReteJs(portaSonda)
  var g: Gestori
  g.messaggio = alMessaggio
  g.attiva = alCambioFuoco
  g.caricata = allaCaricata
  g.chiusa = allaChiusa
  if apri(sc, g) == "display": esci(tx(kEsciDisplay) & "\n")
