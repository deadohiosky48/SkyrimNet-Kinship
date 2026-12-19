/* app.js - Kinship's Magelight page.

   THE CONTRACT WITH THE DLL (SKSE_Source/src/Ui.cpp). One string each way.

   NATIVE -> PAGE  (defined here; the DLL calls it through InteropCall)

     window.snkinReceive(json)
       {"type":"name", "index":3, "word":"son", "mother":"Edippa",
        "suggestions":["Sigrid", ...]}
         Ask for a newborn's name. index is the roster index, echoed back.

     Any message may carry "theme":"hearth" (or ember, dusk, frost, grove,
     vellum): the colour scheme from Kinship's kinTheme setting. theme.css
     keys off <html data-theme>. Unknown names fall back to hearth.

   PAGE -> NATIVE  (registered by the DLL; the page only calls them)

     window.snkinNamed(json)
       {"index":3, "name":"Sigrid"}   the player named the child
       {"index":3, "skip":true}       the player chose "Choose later": the
                                      child takes a placeholder name, which
                                      can be changed in Kinship's menu
     Escape is left to Magelight: it ends UI mode, and the DLL treats that as
     "not now" and asks again on the next sweep.

   Plain ES2017: Ultralight runs it, and there is no build step. */
(function () {
  'use strict';

  var $ = function (id) { return document.getElementById(id); };
  var asking = null;   // the "name" message on screen

  function send(fn, obj) {
    if (typeof window[fn] === 'function') {
      window[fn](JSON.stringify(obj));
    }
  }

  // --- the naming box ------------------------------------------------------

  function showError(text) {
    var el = $('name-error');
    el.textContent = text || '';
    el.hidden = !text;
  }

  function renderSuggestions(filter) {
    var list = (asking && asking.suggestions) || [];
    var wrap = $('name-suggest-wrap');
    var box = $('name-suggest');
    var f = (filter || '').trim().toLowerCase();
    box.textContent = '';
    var shown = 0;
    for (var i = 0; i < list.length && shown < 60; i++) {
      var n = list[i];
      if (f && n.toLowerCase().indexOf(f) !== 0) { continue; }
      var b = document.createElement('button');
      b.type = 'button';
      b.className = 'chip';
      b.textContent = n;
      b.addEventListener('click', pick.bind(null, n));
      box.appendChild(b);
      shown++;
    }
    wrap.hidden = list.length === 0;
  }

  function pick(name) {
    $('name-input').value = name;
    submit();
  }

  function openName(msg) {
    asking = msg;
    var word = msg.word || 'child';
    $('name-title').textContent = 'Name your ' + word;
    $('name-sub').textContent = msg.mother ? msg.mother + ' has given birth to a ' + word + '.' : '';
    $('name-input').value = '';
    showError('');
    renderSuggestions('');
    $('name-box').hidden = false;
    setTimeout(function () { $('name-input').focus(); }, 0);
  }

  function close() {
    asking = null;
    $('name-box').hidden = true;
  }

  function submit(ev) {
    if (ev) { ev.preventDefault(); }
    if (!asking) { return; }
    var name = $('name-input').value.replace(/\s+/g, ' ').trim();
    if (!name) {
      showError('Type a name, pick one below, or choose later.');
      return;
    }
    var index = asking.index;
    close();
    send('snkinNamed', { index: index, name: name });
  }

  function skip() {
    if (!asking) { return; }
    var index = asking.index;
    close();
    send('snkinNamed', { index: index, skip: true });
  }

  $('name-form').addEventListener('submit', submit);
  $('name-skip').addEventListener('click', skip);
  $('name-input').addEventListener('input', function () {
    showError('');
    renderSuggestions(this.value);
  });

  // --- the colour scheme ---------------------------------------------------

  var THEMES = ['hearth', 'ember', 'dusk', 'frost', 'grove', 'vellum'];

  function applyTheme(name) {
    var t = String(name || '').toLowerCase();
    if (THEMES.indexOf(t) < 0) { t = 'hearth'; }
    document.documentElement.setAttribute('data-theme', t);
  }

  // --- from the game -------------------------------------------------------

  window.snkinReceive = function (text) {
    var msg;
    try {
      msg = typeof text === 'string' ? JSON.parse(text) : text;
    } catch (e) {
      return;
    }
    if (msg && msg.theme) {
      applyTheme(msg.theme);
    }
    if (msg && msg.type === 'name') {
      openName(msg);
    }
  };
}());
