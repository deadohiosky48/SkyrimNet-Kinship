/* main.js - the Kinship window.

   It replaces the F1 panel (SKSE Menu Framework) and the hotkey menus. The
   hotkey opens it with whoever was under the crosshair.

   NATIVE -> PAGE, through app.js's window.snkinReceive:

     {"type":"snapshot", "open":true?, "version":"1.13.0", "loaded":true,
      "error":"", "writable":true, "now":412.5,
      "children":[{
        "i":3, "name":"Edda", "gender":"daughter",
        "mother":{"id":-31307758,"name":"Edippa","kind":1},   kind 1 birth, 2 adoptive
        "father":{"id":20,"name":"Haruk","kind":1},            id 0 = not recorded
        "born":405.2, "stage":3,          -1 = stages off or not computed yet
        "hasBody":true, "departed":false, "owned":true, "needsName":false,
        "takenIn":false, "manual":false, "source":1, "home":"Breezehome",
        "refId":-31307760, "candidates":[{"id":..,"name":".."}],
        "needsMother":false, "future":false,
        "gameMother":{"id":..,"name":".."}?, "gameFather":...?   the plugins'
      }],                                                       own answer
      "forgotten":[{"i":7,"name":"Runa","refId":..}],
      "people":[{"id":..,"name":"..","sex":1}],                 sex -1 unknown
      "target":null | {"id":..,"name":"..","isChild":true,"sex":1,
                       "kind":"child"|"forgotten"|"stranger"|"person",
                       "index":3?, "nameTaken":5?, "children":[3,4]?}}

     "open" marks the snapshot that opened the window: the page resets to the
     Children tab then. Without it, a snapshot only refreshes what is shown.

   PAGE -> NATIVE:

     window.snkinRefresh(json)  {} while open, about once a second: a fresh
                                snapshot comes back only if the store changed.
                                {"force":true} rereads regardless.
     window.snkinAction(json)   one button. "i" is a roster index.
       {"do":"edit","i":3,"name":"..","motherId":..,"fatherId":..,
        "motherKind":1,"fatherKind":1,"stage":3}   any subset; only changes act
       {"do":"resolve","i":3,"id":..}              a shortlisted mother
       {"do":"summon"|"sendHome"|"setHomeHere"|"giveBody"|"forget","i":3}
       {"do":"restore","i":7}
       {"do":"adopt","id":..,"stage":-1|2..5,"kind":2|1}
       {"do":"add","name":"..","childId":0,"motherId":..,"fatherId":..}
       {"do":"sendAllHome"|"forgetFuture"|"repair"|"resetAll"}
       {"do":"theme","theme":"ember"}
     window.snkinClose(json)    {} the window's own close button. Escape is
                                Magelight's, and the DLL hears it.

   FormIDs travel signed, as Papyrus keeps them: 0xFE21C812 is -31307758.

   Plain ES2017, no build step. Names come from the game, so everything that
   prints one goes through esc(). */
(function () {
  'use strict';

  var $ = function (id) { return document.getElementById(id); };

  var STAGES = ['Newborn', 'Infant', 'Toddler', 'Child', 'Adolescent', 'Adult'];
  var THEMES = [
    { id: 'hearth', label: 'Hearth', note: 'warm charcoal, brass' },
    { id: 'ember', label: 'Ember', note: 'smoked umber, copper' },
    { id: 'dusk', label: 'Dusk', note: 'plum night, rose' },
    { id: 'frost', label: 'Frost', note: 'cold slate, ice blue' },
    { id: 'grove', label: 'Grove', note: 'near-black, sage' },
    { id: 'vellum', label: 'Vellum', note: 'ivory page, oxblood (light)' }
  ];

  var snap = null;            // the latest snapshot
  var tab = 'children';
  var selected = -1;          // roster index shown in the detail pane
  var sort = 'oldest';        // the list's order; the DLL keeps the choice
  var draft = null;           // unsaved edits to the selected child
  var confirming = null;      // the action key awaiting its second click
  var adoptForm = { stage: -1, kind: 2, hex: '' };
  var addForm = { name: '', hex: '', motherId: 0, fatherId: 0 };
  var poll = null;

  // --- small helpers -------------------------------------------------------

  function esc(s) {
    return String(s == null ? '' : s).replace(/[&<>"']/g, function (ch) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch];
    });
  }

  function call(fn, obj) {
    if (typeof window[fn] === 'function') {
      window[fn](JSON.stringify(obj || {}));
    }
  }

  function act(obj, said) {
    call('snkinAction', obj);
    status(said || 'Sent');
    confirming = null;
  }

  var statusTimer = null;
  function status(text) {
    $('status').textContent = text ? text + ' \u2014 updating\u2026' : '';
    clearTimeout(statusTimer);
    statusTimer = setTimeout(function () { $('status').textContent = ''; }, 4000);
  }

  function hex(id) {
    return ('00000000' + ((id >>> 0).toString(16).toUpperCase())).slice(-8);
  }

  function parseHex(text) {
    var t = String(text || '').trim().replace(/^0x/i, '');
    if (!/^[0-9a-f]{1,8}$/i.test(t)) { return 0; }
    return parseInt(t, 16) | 0;   // signed, as Papyrus wants it
  }

  function child(i) {
    if (!snap) { return null; }
    for (var k = 0; k < snap.children.length; k++) {
      if (snap.children[k].i === i) { return snap.children[k]; }
    }
    return null;
  }

  function personName(id, fallback) {
    if (!id) { return fallback || ''; }
    for (var k = 0; k < snap.people.length; k++) {
      if (snap.people[k].id === id) { return snap.people[k].name; }
    }
    return fallback || ('FormID ' + hex(id));
  }

  function stageName(s) { return s >= 0 && s <= 5 ? STAGES[s] : ''; }

  function days(n) {
    var d = Math.max(0, Math.floor(n));
    return d === 1 ? '1 day' : d + ' days';
  }

  function parentsLine(c) {
    var m = c.mother.name, f = c.father.name;
    if (m && f) { return m + ' & ' + f; }
    return m || f || 'parents unknown';
  }

  function flags(c) {
    var out = [];
    if (c.needsName) { out.push('<span class="pill pill-accent">awaiting name</span>'); }
    if (c.needsMother) { out.push('<span class="pill pill-danger">mother uncertain</span>'); }
    if (c.future) { out.push('<span class="pill pill-danger">from a later save</span>'); }
    if (c.departed) { out.push('<span class="pill">departed</span>'); }
    return out.join(' ');
  }

  function matches(c, q) {
    if (!q) { return true; }
    return (c.name + ' ' + c.mother.name + ' ' + c.father.name).toLowerCase().indexOf(q) >= 0;
  }

  function query() { return $('search').value.trim().toLowerCase(); }

  // OLDEST AND NEWEST ARE BY RECORD, not by age (the author, 2026-12-22): the
  // order children were added to Kinship.
  var SORTS = [['oldest', 'Oldest first'], ['newest', 'Newest first'], ['name', 'Name, A to Z']];

  function byRecord(a, b) { return a.i - b.i; }

  function sorted(children) {
    return children.slice().sort(
      sort === 'name' ? function (a, b) { return String(a.name).localeCompare(String(b.name)) || byRecord(a, b); } :
      sort === 'newest' ? function (a, b) { return byRecord(b, a); } : byRecord);
  }

  function shownChildren() {
    var q = query();
    return sorted(snap.children.filter(function (c) { return matches(c, q); }));
  }

  // --- SeverActions' portraits ------------------------------------------------

  // By reference id: a face for the list, the whole portrait for the detail
  // pane. '' is an answer (no portrait), undefined is not asked yet. Both are
  // asked again each time the window opens, because SeverActions may have
  // photographed someone since. No answer at all leaves the initials.
  var faces = {}, portraits = {}, asked = {};

  function refOf(c) { return c.hasBody && c.refId && c.refId !== -1 ? c.refId : 0; }

  function askFaces() {
    var ids = snap.children.map(refOf).filter(function (id) { return id && !asked[id]; });
    if (!ids.length) { return; }
    ids.forEach(function (id) { asked[id] = true; });
    call('snkinAction', { do: 'faces', ids: ids });
  }

  function avatar(c) {
    var src = faces[refOf(c)];
    return '<span class="avatar h" data-ref="' + refOf(c) + '">' +
      (src ? '<img src="' + esc(src) + '" alt="">' : esc((c.name || '?').charAt(0))) + '</span>';
  }

  // Patches the picture in place: the pane is not drawn again, so a name being
  // typed keeps its cursor.
  function paintPortrait(id) {
    var box = $('detail-portrait');
    if (!box || !id || box.getAttribute('data-ref') !== String(id)) { return; }
    var src = portraits[id];
    box.hidden = !src;
    box.innerHTML = src ? '<img src="' + esc(src) + '" alt="">' : '';
  }

  function askPortrait(id) {
    if (!id || portraits[id] !== undefined) { return; }
    portraits[id] = '';
    call('snkinAction', { do: 'portrait', id: id });
  }

  function pictures(msg) {
    if (msg.type === 'portrait') {
      portraits[msg.id] = msg.src || '';
      paintPortrait(msg.id);
      return;
    }
    (msg.items || []).forEach(function (it) {
      faces[it.id] = it.src || '';
      var at = it.src && document.querySelector('#list .avatar[data-ref="' + it.id + '"]');
      if (at) { at.innerHTML = '<img src="' + esc(it.src) + '" alt="">'; }
    });
  }

  // --- the frame -----------------------------------------------------------

  function setTab(t) {
    tab = t;
    var tabs = document.querySelectorAll('#tabs .tab');
    for (var k = 0; k < tabs.length; k++) {
      tabs[k].classList.toggle('on', tabs[k].getAttribute('data-tab') === t);
    }
    $('pane-children').hidden = t !== 'children';
    $('pane-attention').hidden = t !== 'attention';
    $('pane-records').hidden = t !== 'records';
    confirming = null;
    closePopover();
    render();
  }

  function attentionCount() {
    if (!snap) { return 0; }
    var n = 0, future = false;
    snap.children.forEach(function (c) {
      if (c.needsMother || c.needsName) { n++; }
      if (c.future) { future = true; }
    });
    return n + (future ? 1 : 0);
  }

  function renderFrame() {
    var n = attentionCount();
    $('attention-count').hidden = n === 0;
    $('attention-count').textContent = n;
    $('version').textContent = snap && snap.version ? 'Kinship ' + snap.version : '';
    var notice = $('notice');
    if (snap && !snap.loaded) {
      notice.hidden = false;
      notice.textContent = 'No Kinship records yet for this playthrough. They start with the first birth, or when you take in a child.';
    } else if (snap && !snap.writable) {
      notice.hidden = false;
      notice.textContent = 'Kinship\'s scripts are not running, so this window can show the records but not change them.';
    } else {
      notice.hidden = true;
    }
  }

  // --- who was under the crosshair -----------------------------------------

  function renderTarget() {
    var box = $('target');
    var t = snap && snap.target;
    if (!t) { box.hidden = true; return; }
    var who = '<div class="target-who"><div class="eyebrow">In your sights</div><div><b class="h">' + esc(t.name) + '</b> ';
    var buttons = '';
    if (t.kind === 'child') {
      var c = child(t.index);
      who += '<span class="muted">\u00b7 ' + esc(c ? (c.gender || 'child') + ' of ' + parentsLine(c) : 'in the family') + '</span>';
      buttons = '<button type="button" class="btn" data-t="show">Show their record</button>';
    } else if (t.kind === 'forgotten') {
      who += '<span class="muted">\u00b7 a record you forgot</span>';
      buttons = '<button type="button" class="btn" data-t="restore">Restore their record</button>';
    } else if (t.kind === 'stranger') {
      who += '<span class="muted">\u00b7 not in your family</span>';
      buttons = '<button type="button" class="btn btn-primary" data-t="adopt">Take them in\u2026</button>';
    } else {
      var kids = (t.children || []).map(function (i) { var k = child(i); return k ? k.name : ''; }).filter(Boolean);
      who += '<span class="muted">\u00b7 ' + (kids.length ? 'parent of ' + esc(kids.join(', ')) : 'not recorded as a parent') + '</span>';
      buttons = '<button type="button" class="btn" data-t="parent">Make them a parent\u2026</button>';
    }
    box.innerHTML = who + '</div></div>' + buttons;
    box.hidden = false;
  }

  function onTarget(ev) {
    var b = ev.target.closest('[data-t]');
    if (!b || !snap || !snap.target) { return; }
    var t = snap.target, what = b.getAttribute('data-t');
    if (what === 'show') {
      selectChild(t.index);
      setTab('children');
    } else if (what === 'restore') {
      act({ do: 'restore', i: t.index }, 'Restoring ' + t.name);
    } else if (what === 'adopt') {
      setTab('records');
      var f = $('adopt-form');
      if (f) { f.scrollIntoView(); }
    } else if (what === 'parent') {
      openParentPopover(b, t);
    }
  }

  // --- children: the list --------------------------------------------------

  function selectChild(i) {
    if (i !== selected) {
      selected = i;
      draft = null;
      confirming = null;
    }
  }

  function renderList() {
    var q = query();
    var list = $('list');
    var shown = shownChildren();
    $('list-count').textContent = (q ? shown.length + ' of ' : '') + snap.children.length + (snap.children.length === 1 ? ' child' : ' children');
    $('sort-label').textContent = SORTS.filter(function (s) { return s[0] === sort; })[0][1];
    if (selected < 0 || !child(selected)) {
      selectChild(shown.length ? shown[0].i : -1);
    }
    if (!shown.length) {
      list.innerHTML = '<div class="empty">' + (snap.children.length ? 'Nobody matches \u201c' + esc(q) + '\u201d.' : 'No children recorded yet.') + '</div>';
      return;
    }
    list.innerHTML = shown.map(function (c) {
      var sub = [stageName(c.stage), parentsLine(c)].filter(Boolean).join(' \u00b7 ');
      return '<button type="button" class="row' + (c.i === selected ? ' on' : '') + '" data-i="' + c.i + '">' +
        avatar(c) +
        '<span class="row-text"><span class="row-name">' + esc(c.name) + '</span>' +
        '<span class="row-sub">' + esc(sub) + '</span></span>' + flags(c) + '</button>';
    }).join('');
  }

  // --- children: the detail pane --------------------------------------------

  function startDraft(c) {
    if (draft && draft.i === c.i) { return draft; }
    draft = {
      i: c.i, name: c.name,
      motherId: c.mother.id, fatherId: c.father.id,
      motherKind: c.mother.kind, fatherKind: c.father.kind,
      stage: c.stage
    };
    return draft;
  }

  // Touched: the player has changed something in it. An untouched draft is
  // only a copy of the record and gives way to every new snapshot.
  function dirty(c) {
    return draft && draft.i === c.i && draft.touched && (
      draft.name.trim() !== c.name || draft.motherId !== c.mother.id || draft.fatherId !== c.father.id ||
      draft.motherKind !== c.mother.kind || draft.fatherKind !== c.father.kind || draft.stage !== c.stage);
  }

  function seg(name, options, value) {
    return '<span class="seg">' + options.map(function (o) {
      return '<button type="button" class="seg-btn' + (o[0] === value ? ' on' : '') + '" data-seg="' + name + '" data-v="' + o[0] + '">' + esc(o[1]) + '</button>';
    }).join('') + '</span>';
  }

  function parentField(c, d, role) {
    var id = d[role + 'Id'], kind = d[role + 'Kind'];
    var current = id === c[role].id ? (c[role].name || personName(id)) : personName(id);
    var game = c[role === 'mother' ? 'gameMother' : 'gameFather'];
    var useGame = !id && game ? ' <button type="button" class="btn btn-sm" data-game="' + role + '" title="The game\'s own family records name them as this child\'s ' + role + '.">Use ' + esc(game.name) + '</button>' : '';
    return '<div class="k">' + (role === 'mother' ? 'Mother' : 'Father') + '</div><div class="parent-field">' +
      '<button type="button" class="picker-btn" data-pick="' + role + '">' + (id ? esc(current) : '<span class="faint">unknown</span>') + '<span class="caret">\u25be</span></button>' +
      seg(role + 'Kind', [[1, 'by birth'], [2, 'adoptive']], kind) + useGame + '</div>';
  }

  function confirmButton(key, label, really, cls, title) {
    if (confirming === key) {
      return '<span class="confirm"><button type="button" class="btn ' + (cls || '') + '" data-do="' + key + '" data-sure="1">' + esc(really) + '</button>' +
        '<button type="button" class="btn btn-quiet" data-cancel="1">No</button></span>';
    }
    return '<button type="button" class="btn ' + (cls || '') + '" data-do="' + key + '"' + (title ? ' title="' + esc(title) + '"' : '') + '>' + esc(label) + '</button>';
  }

  function renderDetail() {
    var box = $('detail');
    var c = child(selected);
    if (!c) {
      box.innerHTML = '<div class="empty">' + (snap.loaded ? 'Choose a child on the left.' : '') + '</div>';
      return;
    }
    var d = draft && draft.i === c.i ? draft : startDraft(c);
    var age = c.born > 0 && snap.now > 0 ? (c.manual ? 'recorded ' : 'born ') + days(snap.now - c.born) + ' ago' : '';
    var meta = [stageName(c.stage), age, c.hasBody ? (c.home ? 'lives at ' + c.home : '') : (c.departed ? 'departed' : 'no body in the world yet')].filter(Boolean).join(' \u00b7 ');
    var eyebrow = [c.gender || 'child', c.takenIn ? 'taken in' : (c.source ? 'born into the family' : '')].filter(Boolean).join(' \u00b7 ');
    var w = !snap.writable ? ' disabled' : '';

    var ref = refOf(c);
    var html = '<div class="detail-top"><div class="detail-main"><div class="eyebrow">' + esc(eyebrow) + ' <span class="faint">\u00b7 record ' + c.i + '</span></div>' +
      '<h2 class="detail-name">' + esc(c.name) + '</h2>' +
      '<div class="detail-meta">' + esc(meta) + ' ' + flags(c) + '</div>';

    if (c.needsName) {
      html += '<p class="hint">This birth is waiting to be named. The naming box opens when you are out of combat, menus and scenes, or type a name below and save.</p>';
    }
    if (c.hasBody && !c.home) {
      html += '<p class="hint warn">No home is recorded, so Send home has nowhere to send them. They inherit their mother\'s when she has one, or stand where they should live and use Set home here.</p>';
    }

    html += '<div class="section-title h">Record</div><div class="form-grid">' +
      '<div class="k">Name</div><div><input class="input" id="d-name" maxlength="40" spellcheck="false" value="' + esc(d.name) + '"' + w + '></div>' +
      parentField(c, d, 'mother') + parentField(c, d, 'father');
    if (c.stage >= 0) {
      html += '<div class="k">Stage</div><div>' + seg('stage', STAGES.map(function (s, k) { return [k, s]; }), d.stage) + '</div>';
    }
    html += '</div>';

    var isDirty = dirty(c);
    html += '<div class="actions">' +
      '<button type="button" class="btn btn-primary" data-do="save"' + (isDirty && snap.writable ? '' : ' disabled') + '>Save changes</button>' +
      (isDirty ? '<button type="button" class="btn btn-quiet" data-do="discard">Discard</button>' : '') + '</div>';

    // Beside the name and the form both, so a tall picture leaves no gap.
    html += '</div><div class="detail-portrait" id="detail-portrait" data-ref="' + ref + '" hidden></div></div>';

    if (snap.writable) {
      html += '<div class="section-title h">In the world</div><div class="actions">';
      if (c.hasBody) {
        html += '<button type="button" class="btn" data-do="summon" title="Bring this child to you. Moves the actor that already exists; never creates a second one.">Summon</button>' +
          '<button type="button" class="btn" data-do="sendHome" title="Move this child to their recorded home, or their mother\'s when they have none.">Send home</button>' +
          '<button type="button" class="btn" data-do="setHomeHere" title="Record where you are standing as their home and send them there. Stand inside the room they should live in.">Set home here</button>';
      } else if (!c.departed && (c.stage < 0 || c.stage >= 2)) {
        html += confirmButton('giveBody', 'Give a body', 'Really? Place them in the world', 'btn-primary',
          c.owned ? 'Kinship gives this child a body by itself at toddler; this is for not waiting.'
                  : 'Fertility Mode named this child and left them a record. This places them in the world.');
      } else {
        html += '<span class="muted">' + (c.departed ? 'This child has grown up and left.' : 'Newborns and infants have no body in the world.') + '</span>';
      }
      html += '<span class="spacer"></span>' + confirmButton('forget', 'Forget\u2026', 'Really? Forget ' + c.name, 'btn-danger',
        'Remove this record from the family. Reversible: forgotten records are under Records.') + '</div>';
    }
    box.innerHTML = html;
    askPortrait(ref);
    paintPortrait(ref);
  }

  function onDetail(ev) {
    var c = child(selected);
    if (!c) { return; }
    var d = startDraft(c);
    var b = ev.target.closest('button');
    if (!b || b.disabled) { return; }
    if (b.hasAttribute('data-seg')) {
      d[b.getAttribute('data-seg')] = parseInt(b.getAttribute('data-v'), 10);
      d.touched = true;
      renderDetail();
    } else if (b.hasAttribute('data-pick')) {
      var role = b.getAttribute('data-pick');
      openPersonPopover(b, role === 'mother' ? 1 : 0, d[role + 'Id'], function (id) {
        d[role + 'Id'] = id;
        d.touched = true;
        renderDetail();
      });
    } else if (b.hasAttribute('data-game')) {
      var r = b.getAttribute('data-game');
      var g = c[r === 'mother' ? 'gameMother' : 'gameFather'];
      d[r + 'Id'] = g.id;
      d[r + 'Kind'] = 1;
      d.touched = true;
      renderDetail();
    } else if (b.hasAttribute('data-cancel')) {
      confirming = null;
      renderDetail();
    } else if (b.hasAttribute('data-do')) {
      var what = b.getAttribute('data-do');
      if (what === 'save') {
        var name = d.name.replace(/\s+/g, ' ').trim();
        act({ do: 'edit', i: c.i, name: name || c.name, motherId: d.motherId, fatherId: d.fatherId,
              motherKind: d.motherKind, fatherKind: d.fatherKind, stage: d.stage }, 'Saving ' + c.name);
        draft = null;
        renderDetail();
      } else if (what === 'discard') {
        draft = null;
        renderDetail();
      } else if ((what === 'giveBody' || what === 'forget') && !b.hasAttribute('data-sure')) {
        confirming = what;
        renderDetail();
      } else {
        var said = { summon: 'Summoning ', sendHome: 'Sending home ', setHomeHere: 'Setting home for ',
                     giveBody: 'Placing ', forget: 'Forgetting ' }[what] || '';
        act({ do: what, i: c.i }, said + c.name);
        renderDetail();
      }
    }
  }

  // --- needs attention -----------------------------------------------------

  function renderAttention() {
    var pane = $('pane-attention');
    var future = snap.children.filter(function (c) { return c.future; });
    var unresolved = snap.children.filter(function (c) { return c.needsMother; });
    var unnamed = snap.children.filter(function (c) { return c.needsName; });
    var html = '';
    if (future.length) {
      html += '<section class="card card-danger"><h3 class="h">' + future.length + ' record' + (future.length === 1 ? ' is' : 's are') + ' dated after this save</h3>' +
        '<p>An earlier save was probably loaded. Nothing has been changed. If you are going back to a later save, keep them: they are the same children, not duplicates.</p>' +
        '<p class="muted">' + esc(future.map(function (c) { return c.name; }).join(', ')) + '</p><div class="actions">' +
        confirmButton('forgetFuture', 'Delete these records\u2026', 'Yes, delete them permanently', 'btn-danger') + '</div></section>';
    }
    if (unresolved.length) {
      html += '<section class="card"><h3 class="h">Who is the mother?</h3>' +
        '<p class="muted">Two mothers whose babies matured in the same moment cannot be told apart, so these births were recorded with a shortlist instead of a guess.</p>' +
        unresolved.map(function (c) {
          return '<div class="choice-row"><span class="choice-name h">' + esc(c.name) + '</span>' +
            c.candidates.map(function (p) {
              return '<button type="button" class="chip" data-resolve="' + c.i + '" data-id="' + p.id + '">' + esc(p.name || 'FormID ' + hex(p.id)) + '</button>';
            }).join('') + '</div>';
        }).join('') + '</section>';
    }
    if (unnamed.length) {
      html += '<section class="card"><h3 class="h">Waiting for a name</h3>' +
        '<p class="muted">The naming box opens on its own once you are out of combat, menus and scenes. Or name them now.</p>' +
        unnamed.map(function (c) {
          return '<div class="choice-row"><span class="choice-name">' + esc(c.mother.name ? c.mother.name + '\'s ' + (c.gender || 'child') : c.name) + '</span>' +
            '<button type="button" class="btn btn-sm" data-name-now="' + c.i + '">Name now</button></div>';
        }).join('') + '</section>';
    }
    if (!html) {
      html = '<div class="empty"><img class="empty-emblem" src="img/emblem.png" alt=""><p>Nothing needs your attention.</p></div>';
    }
    pane.innerHTML = '<div class="stack">' + html + '</div>';
  }

  function onAttention(ev) {
    var b = ev.target.closest('button');
    if (!b) { return; }
    if (b.hasAttribute('data-resolve')) {
      var c = child(parseInt(b.getAttribute('data-resolve'), 10));
      act({ do: 'resolve', i: c.i, id: parseInt(b.getAttribute('data-id'), 10) }, 'Recording ' + b.textContent + ' as ' + c.name + '\'s mother');
    } else if (b.hasAttribute('data-name-now')) {
      selectChild(parseInt(b.getAttribute('data-name-now'), 10));
      setTab('children');
      var input = $('d-name');
      if (input) { input.focus(); input.select(); }
    } else if (b.hasAttribute('data-cancel')) {
      confirming = null;
      renderAttention();
    } else if (b.getAttribute('data-do') === 'forgetFuture') {
      if (b.hasAttribute('data-sure')) { act({ do: 'forgetFuture' }, 'Deleting the later records'); }
      else { confirming = 'forgetFuture'; }
      renderAttention();
    }
  }

  // --- records -------------------------------------------------------------

  function renderRecords() {
    var pane = $('pane-records');
    var t = snap.target;
    var stranger = t && t.kind === 'stranger';
    var w = snap.writable ? '' : ' disabled';
    var html = '<div class="stack">';

    // Take in a child who already exists.
    html += '<section class="card" id="adopt-form"><h3 class="h">Take in a child who already exists</h3>' +
      '<p class="muted">One you adopted through Hearthfire or another mod, or a custom NPC who is your own child. Kinship keeps their record from now on and ages them through the life stages.</p>' +
      '<div class="form-grid">' +
      '<div class="k">You are their</div><div>' + seg('adoptKind', [[2, 'parent who took them in'], [1, 'birth parent']], adoptForm.kind) + '</div>' +
      '<div class="k">Starting stage</div><div>' + seg('adoptStage', [[-1, 'From their body'], [2, 'Toddler'], [3, 'Child'], [4, 'Adolescent'], [5, 'Adult']], adoptForm.stage) + '</div>' +
      '</div><div class="actions">';
    if (stranger) {
      var taken = typeof t.nameTaken === 'number';
      html += '<button type="button" class="btn btn-primary" data-rec="adopt-target"' + (taken ? ' disabled' : w) + '>Take in ' + esc(t.name) + '</button>' +
        (taken ? '<span class="muted">Another child on the roster already has this name; rename one of them first.</span>' : '<span class="muted">under your crosshair</span>');
    } else {
      html += '<span class="muted">Look at the child before opening this window, or give their FormID:</span>';
    }
    html += '<span class="spacer"></span><input class="input input-hex" id="adopt-hex" placeholder="FormID" spellcheck="false" value="' + esc(adoptForm.hex) + '">' +
      '<button type="button" class="btn" data-rec="adopt-hex"' + w + '>Take in by FormID</button></div></section>';

    // Add a record by hand.
    html += '<section class="card"><h3 class="h">Add a child by hand</h3>' +
      '<p class="muted">For a birth that was never captured. The FormID is optional: without it the parents know about the child, but the child\'s own dialogue does not until the name is matched to an actor.</p>' +
      '<div class="form-grid">' +
      '<div class="k">Name</div><div><input class="input" id="add-name" maxlength="40" spellcheck="false" value="' + esc(addForm.name) + '"></div>' +
      '<div class="k">FormID</div><div><input class="input input-hex" id="add-hex" placeholder="optional" spellcheck="false" value="' + esc(addForm.hex) + '"></div>' +
      '<div class="k">Mother</div><div><button type="button" class="picker-btn" data-add-pick="mother">' + (addForm.motherId ? esc(personName(addForm.motherId)) : '<span class="faint">unknown</span>') + '<span class="caret">\u25be</span></button></div>' +
      '<div class="k">Father</div><div><button type="button" class="picker-btn" data-add-pick="father">' + (addForm.fatherId ? esc(personName(addForm.fatherId)) : '<span class="faint">unknown</span>') + '<span class="caret">\u25be</span></button></div>' +
      '</div><div class="actions"><button type="button" class="btn btn-primary" data-rec="add"' + w + '>Create record</button></div></section>';

    // Forgotten records.
    if (snap.forgotten.length) {
      html += '<section class="card"><h3 class="h">Forgotten records</h3>' +
        '<p class="muted">Restoring one brings it back to the family. Set its parents again afterwards: forgetting took them away.</p>' +
        snap.forgotten.map(function (f) {
          return '<div class="choice-row"><span class="choice-name">' + esc(f.name) + ' <span class="faint">record ' + f.i + '</span></span>' +
            '<button type="button" class="btn btn-sm" data-restore="' + f.i + '"' + w + '>Restore</button></div>';
        }).join('') + '</section>';
    }

    // Maintenance.
    html += '<section class="card"><h3 class="h">Everyone at once</h3><div class="maint">' +
      '<div><b>Send all home</b><p class="muted">Moves every child with a body to their recorded home, or their mother\'s.</p></div>' +
      '<div>' + confirmButton('sendAllHome', 'Send all home', 'Really? Move everyone', '') + '</div>' +
      '<div><b>Repair records</b><p class="muted">After a load order change: folds people whose FormID moved back into one record.</p></div>' +
      '<div><button type="button" class="btn" data-rec="repair"' + w + '>Repair records</button></div>' +
      '<div><b>Start over</b><p class="muted">Erases every Kinship record for this playthrough. A copy is kept next to them, named .before-reset. Save your game afterwards so the reset is kept.</p></div>' +
      '<div>' + confirmButton('resetAll', 'Erase all records\u2026', 'Really? Erase every record', 'btn-danger') + '</div>' +
      '</div></section>';

    pane.innerHTML = html + '</div>';
  }

  function onRecords(ev) {
    var b = ev.target.closest('button');
    if (!b || b.disabled) { return; }
    if (b.hasAttribute('data-seg')) {
      var v = parseInt(b.getAttribute('data-v'), 10);
      if (b.getAttribute('data-seg') === 'adoptKind') { adoptForm.kind = v; } else { adoptForm.stage = v; }
      renderRecords();
    } else if (b.hasAttribute('data-add-pick')) {
      var role = b.getAttribute('data-add-pick');
      openPersonPopover(b, role === 'mother' ? 1 : 0, addForm[role + 'Id'], function (id) {
        addForm[role + 'Id'] = id;
        renderRecords();
      });
    } else if (b.hasAttribute('data-restore')) {
      act({ do: 'restore', i: parseInt(b.getAttribute('data-restore'), 10) }, 'Restoring');
    } else if (b.hasAttribute('data-cancel')) {
      confirming = null;
      renderRecords();
    } else if (b.hasAttribute('data-do')) {
      var what = b.getAttribute('data-do');
      if (!b.hasAttribute('data-sure')) { confirming = what; renderRecords(); return; }
      act({ do: what }, { sendAllHome: 'Sending everyone home', resetAll: 'Erasing every record' }[what]);
      renderRecords();
    } else {
      var rec = b.getAttribute('data-rec');
      if (rec === 'adopt-target') {
        act({ do: 'adopt', id: snap.target.id, stage: adoptForm.stage, kind: adoptForm.kind }, 'Taking in ' + snap.target.name);
      } else if (rec === 'adopt-hex') {
        var id = parseHex(adoptForm.hex);
        if (!id) { status('Type a FormID first'); return; }
        act({ do: 'adopt', id: id, stage: adoptForm.stage, kind: adoptForm.kind }, 'Taking in FormID ' + hex(id));
        adoptForm.hex = '';
      } else if (rec === 'add') {
        var name = addForm.name.replace(/\s+/g, ' ').trim();
        if (!name) { status('Give the child a name first'); return; }
        act({ do: 'add', name: name, childId: parseHex(addForm.hex), motherId: addForm.motherId, fatherId: addForm.fatherId }, 'Creating ' + name);
        addForm = { name: '', hex: '', motherId: 0, fatherId: 0 };
      } else if (rec === 'repair') {
        act({ do: 'repair' }, 'Repairing records');
      }
      renderRecords();
    }
  }

  function onRecordsInput(ev) {
    var id = ev.target.id;
    if (id === 'adopt-hex') { adoptForm.hex = ev.target.value; }
    if (id === 'add-name') { addForm.name = ev.target.value; }
    if (id === 'add-hex') { addForm.hex = ev.target.value; }
  }

  // --- popovers: choosing a person, and the crosshair person's child -------

  var popoverDone = null;

  function closePopover() {
    $('popover').hidden = true;
    $('popover').innerHTML = '';
    $('popover').onclick = null;
    popoverDone = null;
  }

  function placePopover(anchor) {
    var pop = $('popover');
    var r = anchor.getBoundingClientRect();
    pop.hidden = false;
    pop.classList.toggle('popover-sm', !!pop.querySelector('[data-sort]'));
    var h = pop.offsetHeight, wdt = pop.offsetWidth;
    var top = r.bottom + 4;
    if (top + h > window.innerHeight - 8) { top = Math.max(8, r.top - h - 4); }
    pop.style.top = top + 'px';
    pop.style.left = Math.max(8, Math.min(r.left, window.innerWidth - wdt - 8)) + 'px';
  }

  // Everyone who could be picked: Kinship's own roster of people, which only
  // ever grows. Unknown sex is always offered. A FormID reaches anyone else.
  function openPersonPopover(anchor, sex, current, done) {
    var pop = $('popover');
    popoverDone = done;
    pop.innerHTML = '<input class="input" id="pop-filter" placeholder="Filter, or type a FormID" spellcheck="false" autocomplete="off">' +
      '<div class="pop-list" id="pop-list"></div>';
    var fill = function () {
      var q = $('pop-filter').value.trim().toLowerCase();
      var rows = ['<button type="button" class="pop-opt' + (!current ? ' on' : '') + '" data-id="0"><span class="faint">unknown</span></button>'];
      var asHex = parseHex(q);
      if (q && asHex && /^(0x)?[0-9a-f]{6,8}$/i.test(q)) {
        rows.push('<button type="button" class="pop-opt" data-id="' + asHex + '">FormID ' + hex(asHex) + ' <span class="faint">' + esc(personName(asHex, '')) + '</span></button>');
      }
      snap.people.filter(function (p) {
        return (p.sex === -1 || p.sex === sex) && (!q || p.name.toLowerCase().indexOf(q) >= 0);
      }).sort(function (a, b) { return a.name.localeCompare(b.name); }).forEach(function (p) {
        rows.push('<button type="button" class="pop-opt' + (p.id === current ? ' on' : '') + '" data-id="' + p.id + '">' + esc(p.name) + '</button>');
      });
      $('pop-list').innerHTML = rows.join('');
    };
    fill();
    placePopover(anchor);
    $('pop-filter').addEventListener('input', fill);
    $('pop-filter').focus();
  }

  function toggleSortPopover() {
    var pop = $('popover');
    if (!pop.hidden && pop.querySelector('[data-sort]')) { closePopover(); return; }
    closePopover();
    pop.innerHTML = '<div class="pop-list">' + SORTS.map(function (s) {
      return '<button type="button" class="pop-opt' + (s[0] === sort ? ' on' : '') + '" data-sort="' + s[0] + '">' + s[1] + '</button>';
    }).join('') + '</div>';
    pop.onclick = function (ev) {
      var b = ev.target.closest('[data-sort]');
      if (!b) { return; }
      sort = b.getAttribute('data-sort');
      closePopover();
      call('snkinAction', { do: 'sort', sort: sort });
      renderList();
      renderDetail();
      $('list').scrollTop = 0;
    };
    placePopover($('sort-btn'));
  }

  function openParentPopover(anchor, person) {
    var pop = $('popover');
    var role = person.sex === 0 ? 'father' : 'mother';
    var kind = 1;
    var pick = -1;
    var draw = function () {
      pop.innerHTML = '<div class="pop-title h">' + esc(person.name) + ' is the ' + role + ' of\u2026</div>' +
        '<div class="pop-list">' + sorted(snap.children).map(function (c) {
          var cur = c[role].name ? ' <span class="faint">now ' + esc(c[role].name) + '</span>' : '';
          return '<button type="button" class="pop-opt' + (c.i === pick ? ' on' : '') + '" data-child="' + c.i + '">' + esc(c.name) + cur + '</button>';
        }).join('') + '</div>' +
        '<div class="pop-foot">' + seg('role', [['mother', 'Mother'], ['father', 'Father']], role) + seg('kind', [[1, 'by birth'], [2, 'adoptive']], kind) +
        '<button type="button" class="btn btn-primary btn-sm" data-ok="1"' + (pick < 0 ? ' disabled' : '') + '>Record it</button></div>';
    };
    popoverDone = function () {};
    pop.onclick = function (ev) {
      var b = ev.target.closest('button');
      if (!b || b.disabled) { return; }
      ev.stopPropagation();
      if (b.hasAttribute('data-child')) { pick = parseInt(b.getAttribute('data-child'), 10); }
      else if (b.getAttribute('data-seg') === 'role') { role = b.getAttribute('data-v'); }
      else if (b.getAttribute('data-seg') === 'kind') { kind = parseInt(b.getAttribute('data-v'), 10); }
      else if (b.hasAttribute('data-ok')) {
        var c = child(pick);
        var req = { do: 'edit', i: pick };
        req[role + 'Id'] = person.id;
        req[role + 'Kind'] = kind;
        act(req, 'Recording ' + person.name + ' as ' + c.name + '\'s ' + role);
        closePopover();
        pop.onclick = null;
        return;
      }
      draw();
    };
    draw();
    placePopover(anchor);
  }

  function onPopover(ev) {
    var b = ev.target.closest('.pop-opt[data-id]');
    if (!b || !popoverDone) { return; }
    var done = popoverDone;
    closePopover();
    done(parseInt(b.getAttribute('data-id'), 10));
  }

  // --- settings ------------------------------------------------------------

  function renderSwatches() {
    var now = document.documentElement.getAttribute('data-theme') || 'hearth';
    $('swatches').innerHTML = THEMES.map(function (t) {
      return '<button type="button" class="swatch' + (t.id === now ? ' on' : '') + '" data-theme-id="' + t.id + '">' +
        '<span class="swatch-strip" data-theme="' + t.id + '"><i class="sw-panel"></i><i class="sw-surface"></i><i class="sw-accent"></i><i class="sw-text"></i></span>' +
        '<span><span class="swatch-name">' + t.label + '</span><span class="swatch-note">' + t.note + '</span></span></button>';
    }).join('');
  }

  function toggleSettings(on) {
    var open = typeof on === 'boolean' ? on : $('settings').hidden;
    $('settings').hidden = !open;
    $('settings-btn').classList.toggle('on', open);
    $('settings-btn').setAttribute('aria-expanded', open ? 'true' : 'false');
    if (open) { renderSwatches(); showSize(Math.round(window.snkinScale() * 100)); }
  }

  // The Size slider. The label follows the drag; the page is rescaled when the
  // slider is let go, because rescaling under the pointer moves the slider too.
  function showSize(pct) {
    $('size-range').value = String(pct);
    $('size-value').textContent = pct + '%';
  }

  function setSize(pct) {
    showSize(pct);
    window.snkinApplyScale(pct / 100);
    call('snkinAction', { do: 'scale', scale: pct / 100 });
  }

  // --- drawing and the game ------------------------------------------------

  function render() {
    if (!snap) { return; }
    renderFrame();
    renderTarget();
    if (tab === 'children') { renderList(); renderDetail(); }
    if (tab === 'attention') { renderAttention(); }
    if (tab === 'records') { renderRecords(); }
  }

  function open() {
    $('main').hidden = false;
    clearInterval(poll);
    poll = setInterval(function () {
      if (!$('main').hidden) { call('snkinRefresh', {}); }
    }, 1000);
  }

  function close() {
    $('main').hidden = true;
    clearInterval(poll);
    closePopover();
    toggleSettings(false);
    call('snkinClose', {});
  }

  window.snkinMain = {
    pictures: pictures,
    receive: function (msg) {
      var opening = !!msg.open;
      snap = msg;
      snap.children = snap.children || [];
      snap.forgotten = snap.forgotten || [];
      snap.people = snap.people || [];
      if (opening) {
        if (SORTS.some(function (s) { return s[0] === msg.sort; })) { sort = msg.sort; }
        tab = 'children';
        draft = null;
        confirming = null;
        portraits = {};
        asked = {};
        $('search').value = '';
        // Open on the child under the crosshair, when it is one.
        if (snap.target && snap.target.kind === 'child') { selected = snap.target.index; }
        toggleSettings(false);
        closePopover();
        setTab('children');
        open();
      } else {
        // Keep unsaved edits; drop them once the record they were made
        // against has changed underneath (the save landed).
        if (draft && !draft.touched) { draft = null; }
        render();
      }
      askFaces();
      if (!$('settings').hidden) { renderSwatches(); }
    }
  };

  // --- wiring --------------------------------------------------------------

  $('tabs').addEventListener('click', function (ev) {
    var b = ev.target.closest('.tab');
    if (b) { setTab(b.getAttribute('data-tab')); }
  });
  $('search').addEventListener('input', function () {
    if (tab !== 'children') { setTab('children'); } else { renderList(); renderDetail(); }
  });
  $('settings-btn').addEventListener('click', function () { toggleSettings(); });
  $('swatches').addEventListener('click', function (ev) {
    var b = ev.target.closest('[data-theme-id]');
    if (!b) { return; }
    var id = b.getAttribute('data-theme-id');
    document.documentElement.setAttribute('data-theme', id);
    renderSwatches();
    call('snkinAction', { do: 'theme', theme: id });
  });
  $('size-range').addEventListener('input', function () { $('size-value').textContent = this.value + '%'; });
  $('size-range').addEventListener('change', function () { setSize(parseInt(this.value, 10)); });
  $('size-reset').addEventListener('click', function () { setSize(100); });
  $('close-btn').addEventListener('click', close);
  $('target').addEventListener('click', onTarget);
  $('sort-btn').addEventListener('click', toggleSortPopover);
  $('list').addEventListener('click', function (ev) {
    var b = ev.target.closest('.row');
    if (!b) { return; }
    selectChild(parseInt(b.getAttribute('data-i'), 10));
    renderList();
    renderDetail();
  });
  $('detail').addEventListener('click', onDetail);
  $('detail').addEventListener('input', function (ev) {
    if (ev.target.id !== 'd-name') { return; }
    var c = child(selected);
    if (!c) { return; }
    var d = startDraft(c);
    d.name = ev.target.value;
    d.touched = true;
    var save = document.querySelector('#detail [data-do="save"]');
    var nowDirty = dirty(c);
    if (save) { save.disabled = !nowDirty || !snap.writable; }
    if (nowDirty && !document.querySelector('#detail [data-do="discard"]')) {
      save.insertAdjacentHTML('afterend', '<button type="button" class="btn btn-quiet" data-do="discard">Discard</button>');
    }
  });
  $('pane-attention').addEventListener('click', onAttention);
  $('pane-records').addEventListener('click', onRecords);
  $('pane-records').addEventListener('input', onRecordsInput);
  $('popover').addEventListener('click', onPopover);

  // A click anywhere else closes a popover or the settings.
  document.addEventListener('mousedown', function (ev) {
    if (!$('popover').hidden && !ev.target.closest('#popover') && !ev.target.closest('[data-pick],[data-add-pick],[data-t],#sort-btn')) {
      closePopover();
    }
    if (!$('settings').hidden && !ev.target.closest('#settings') && !ev.target.closest('#settings-btn')) {
      toggleSettings(false);
    }
  });

  // Up and down move through the list when no field has the keyboard.
  document.addEventListener('keydown', function (ev) {
    if ($('main').hidden || tab !== 'children' || !snap) { return; }
    var tag = (document.activeElement && document.activeElement.tagName) || '';
    if (tag === 'INPUT' || tag === 'TEXTAREA') { return; }
    if (ev.key !== 'ArrowDown' && ev.key !== 'ArrowUp') { return; }
    var shown = shownChildren();
    var at = -1;
    for (var k = 0; k < shown.length; k++) { if (shown[k].i === selected) { at = k; } }
    var next = shown[Math.max(0, Math.min(shown.length - 1, at + (ev.key === 'ArrowDown' ? 1 : -1)))];
    if (next) {
      selectChild(next.i);
      renderList();
      renderDetail();
      var row = document.querySelector('#list .row.on');
      if (row) { row.scrollIntoView({ block: 'nearest' }); }
      ev.preventDefault();
    }
  });
}());
