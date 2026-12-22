/* app.js - Kinship's Magelight page.

   THE CONTRACT WITH THE DLL (SKSE_Source/src/Ui.cpp). One string each way.

   NATIVE -> PAGE  (defined here; the DLL calls it through InteropCall)

     window.snkinReceive(json)
       {"type":"name", "index":3, "word":"son", "mother":"Edippa",
        "groups":[{"race":"Nord", "parent":true, "names":["Sigurd", ...]}, ...]}
         Ask for a newborn's name. index is the roster index, echoed back.
         groups is every name in Kinship's names file not already in the
         family, by race, the parents' races first ("parent":true). The box
         suggests all of the parents' names and lets the player browse the rest.

     {"type":"snapshot", ...}
         The Kinship window's data; main.js documents it and draws it.

     Any message may carry "theme":"hearth" (or ember, dusk, frost, grove,
     vellum): the colour scheme picked in the window's settings. theme.css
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

  var browsing = false;

  function matching(names, test) {
    return names.filter(function (n) { return test(n.toLowerCase()); });
  }

  // One race: its name as a heading, then its names as buttons.
  function addGroup(box, cls, wrap, group, names) {
    var head = document.createElement('div');
    head.className = 'eyebrow name-race';
    head.textContent = group.race;
    box.appendChild(head);
    var row = document.createElement('div');
    row.className = wrap;
    names.forEach(function (n) { row.appendChild(nameButton(cls, n)); });
    box.appendChild(row);
  }

  function nameButton(cls, n) {
    var b = document.createElement('button');
    b.type = 'button';
    b.className = cls;
    b.textContent = n;
    b.title = n;
    b.addEventListener('click', pick.bind(null, n));
    return b;
  }

  function renderSuggestions(filter) {
    var groups = (asking && asking.groups) || [];
    var typed = (filter || '').trim();
    var f = typed.toLowerCase();

    // Every name of the parents' races; while typing, every name of any race
    // that starts that way. The whole list has them too, so it replaces these.
    var box = $('name-suggest');
    box.textContent = '';
    var shown = 0;
    if (!browsing) {
      groups.forEach(function (g) {
        if (!f && !g.parent) { return; }
        var names = matching(g.names, function (n) { return n.indexOf(f) === 0; });
        if (!names.length) { return; }
        addGroup(box, 'chip', 'chips', g, names);
        shown += names.length;
      });
    }
    box.scrollTop = 0;
    $('name-suggest-wrap').hidden = shown === 0;

    // The whole list, race by race: everything containing what was typed.
    var list = $('name-all');
    list.textContent = '';
    var total = 0;
    var matches = 0;
    groups.forEach(function (g) {
      total += g.names.length;
      var names = matching(g.names, function (n) { return n.indexOf(f) >= 0; });
      matches += names.length;
      if (browsing && names.length) { addGroup(list, 'name-opt', 'name-grid', g, names); }
    });
    if (browsing && matches === 0) {
      var none = document.createElement('div');
      none.className = 'name-none';
      none.textContent = 'No name in the list contains "' + typed + '". You can still use it.';
      list.appendChild(none);
    }
    list.scrollTop = 0;
    $('name-all-wrap').hidden = total === 0;
    $('name-all-toggle').textContent = browsing
      ? 'Back to suggestions'
      : (f ? 'Browse ' + matches + ' matching name' + (matches === 1 ? '' : 's') : 'Browse all ' + total + ' names');
  }

  function setBrowsing(on) {
    browsing = on;
    $('name-all').hidden = !on;
    $('name-all-toggle').setAttribute('aria-expanded', on ? 'true' : 'false');
    renderSuggestions($('name-input').value);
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
    setBrowsing(false);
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
  $('name-all-toggle').addEventListener('click', function () { setBrowsing(!browsing); });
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

  // --- the size ------------------------------------------------------------
  //
  // The page is designed at 1080 lines. Its root font size follows the screen's
  // height (a 2160-line screen gets twice the size) times the player's Size
  // setting, 70 to 160 per cent; theme.css sizes everything in rem.

  var userScale = 1;

  function applyScale(s) {
    if (typeof s === 'number' && isFinite(s)) {
      userScale = Math.min(1.6, Math.max(0.7, s));
    }
    var screen = Math.min(3, Math.max(0.75, (window.innerHeight || 1080) / 1080));
    document.documentElement.style.fontSize = (16 * screen * userScale).toFixed(2) + 'px';
  }
  window.snkinScale = function () { return userScale; };
  window.snkinApplyScale = applyScale;
  window.addEventListener('resize', function () { applyScale(); });
  applyScale();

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
    if (msg && typeof msg.scale === 'number') {
      applyScale(msg.scale);
    }
    if (msg && msg.type === 'snapshot' && window.snkinMain) {
      window.snkinMain.receive(msg);
    }
    if (msg && (msg.type === 'faces' || msg.type === 'portrait') && window.snkinMain) {
      window.snkinMain.pictures(msg);
    }
    if (msg && msg.type === 'name') {
      openName(msg);
    }
  };
}());
