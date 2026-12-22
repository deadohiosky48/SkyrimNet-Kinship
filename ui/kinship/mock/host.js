/* mock/host.js - stands in for the game when the page is opened in a browser.
   Never shipped: tools/package.ps1 stages the page without mock/.

   A strip along the top opens the window or the naming box, switches the
   theme, and shows the last request the page sent. Actions change the mock
   data the way Papyrus would, so the page's refresh path is exercised too. */
(function () {
  'use strict';

  var now = 412.5;
  var people = [
    { id: 0x14, name: 'You', sex: 0 },
    { id: -31307758, name: 'Edippa', sex: 1 },
    { id: 0x1A694, name: 'Ysolda', sex: 1 },
    { id: 0x13BAE, name: 'Carlotta Valentia', sex: 1 },
    { id: 0x1A6A0, name: 'Camilla Valerius', sex: 1 },
    { id: 0x13BBF, name: 'Mikael', sex: 0 },
    { id: 0x1A67C, name: 'Haruk', sex: -1 }
  ];
  function P(id, kind) {
    var p = people.filter(function (x) { return x.id === id; })[0];
    return { id: id, name: p ? p.name : '', kind: kind || 1 };
  }
  var children = [
    { i: 0, name: 'Edda', gender: 'daughter', mother: P(-31307758), father: P(0x14), born: 405.2, stage: 3, hasBody: true, departed: false, owned: true, needsName: false, takenIn: false, manual: false, source: 1, home: 'Breezehome', refId: -31307700, candidates: [], needsMother: false, future: false },
    { i: 1, name: 'Torvar', gender: 'son', mother: P(0x1A694), father: P(0x14), born: 393.1, stage: 4, hasBody: true, departed: false, owned: true, needsName: false, takenIn: false, manual: false, source: 1, home: '', refId: -31307701, candidates: [], needsMother: false, future: false },
    { i: 2, name: '(unnamed 2)', gender: 'daughter', mother: P(-31307758), father: P(0x14), born: 411.4, stage: 0, hasBody: false, departed: false, owned: true, needsName: true, takenIn: false, manual: false, source: 1, home: '', refId: 0, candidates: [], needsMother: false, future: false },
    { i: 3, name: 'Lucia', gender: 'daughter', mother: P(0), father: P(0x14, 2), born: 300, stage: 3, hasBody: true, departed: false, owned: false, needsName: false, takenIn: true, manual: true, source: 3, home: 'Honeyside', refId: 0x199E3, candidates: [], needsMother: false, future: false, gameMother: null },
    { i: 4, name: 'Alvar', gender: 'son', mother: P(0x1A694), father: P(0x14), born: 330, stage: 5, hasBody: true, departed: false, owned: true, needsName: false, takenIn: false, manual: false, source: 1, home: 'Whiterun', refId: -31307702, candidates: [], needsMother: false, future: false },
    { i: 5, name: 'Runa', gender: 'daughter', mother: P(0), father: P(0x13BBF), born: 409, stage: 2, hasBody: false, departed: false, owned: false, needsName: false, takenIn: false, manual: false, source: 1, home: '', refId: 0, candidates: [{ id: 0x13BAE, name: 'Carlotta Valentia' }, { id: 0x1A6A0, name: 'Camilla Valerius' }], needsMother: true, future: false },
    { i: 6, name: 'Mila', gender: 'daughter', mother: P(0), father: P(0), born: 380, stage: 3, hasBody: true, departed: false, owned: false, needsName: false, takenIn: true, manual: true, source: 3, home: 'Whiterun', refId: 0x1A68E, candidates: [], needsMother: false, future: false, gameMother: { id: 0x13BAE, name: 'Carlotta Valentia' } }
  ];
  var forgotten = [{ i: 7, name: 'Sorli', refId: 0 }];
  var target = { id: 0x1A694, name: 'Ysolda', isChild: false, sex: 1, kind: 'person', children: [1, 4] };

  function snapshot(open) {
    return JSON.stringify({ type: 'snapshot', open: !!open, version: '1.13.0', loaded: true, error: '', writable: true,
      sort: sort, now: now, children: children, forgotten: forgotten, people: people, target: target,
      theme: document.documentElement.getAttribute('data-theme') || 'hearth' });
  }

  var sort = 'oldest';
  // A stand-in for a portrait: head and shoulders on a transparent ground.
  function drawing(w, h) {
    return 'data:image/svg+xml,' + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="' + w + '" height="' + h + '" viewBox="0 0 100 ' + (100 * h / w) + '">' +
      '<ellipse cx="50" cy="112" rx="46" ry="42" fill="#6b4a2f"/><circle cx="50" cy="44" r="25" fill="#d9a982"/><path d="M24 46a26 28 0 0 1 52 0q-8-16-26-16t-26 16z" fill="#7a3b1c"/></svg>');
  }
  var changed = false;
  function byIndex(i) { return children.filter(function (c) { return c.i === i; })[0]; }
  function person(id) { return people.filter(function (p) { return p.id === id; })[0]; }

  window.snkinRefresh = function () {
    if (changed) { changed = false; window.snkinReceive(snapshot(false)); }
  };
  window.snkinClose = function () { log('snkinClose'); };
  window.snkinAction = function (text) {
    log('snkinAction ' + text);
    var r = JSON.parse(text);
    var c = byIndex(r.i);
    // Papyrus answers a moment later, as it does in the game.
    setTimeout(function () {
      if (r.do === 'edit' && c) {
        if (r.name) { c.name = r.name; c.needsName = false; }
        if ('motherId' in r) { c.mother = P(r.motherId, r.motherKind); }
        if ('fatherId' in r) { c.father = P(r.fatherId, r.fatherKind); }
        if (r.motherKind) { c.mother.kind = r.motherKind; }
        if (r.fatherKind) { c.father.kind = r.fatherKind; }
        if (typeof r.stage === 'number') { c.stage = r.stage; }
      } else if (r.do === 'resolve' && c) {
        c.mother = P(r.id); c.candidates = []; c.needsMother = false;
      } else if (r.do === 'forget' && c) {
        children = children.filter(function (x) { return x !== c; });
        forgotten.push({ i: c.i, name: c.name, refId: c.refId });
      } else if (r.do === 'restore') {
        var f = forgotten.filter(function (x) { return x.i === r.i; })[0];
        forgotten = forgotten.filter(function (x) { return x !== f; });
        if (f) { children.push({ i: f.i, name: f.name, gender: 'son', mother: P(0), father: P(0), born: now, stage: 3, hasBody: true, departed: false, owned: false, needsName: false, takenIn: false, manual: true, source: 0, home: '', refId: 0, candidates: [], needsMother: false, future: false }); }
      } else if (r.do === 'giveBody' && c) {
        c.hasBody = true;
      } else if (r.do === 'theme') {
        // the DLL echoes the theme back
        window.snkinReceive(JSON.stringify({ type: 'theme', theme: r.theme }));
        return;
      } else if (r.do === 'scale') {
        return;
      } else if (r.do === 'faces') {
        // Odd ids have a portrait, as if SeverActions had photographed half.
        window.snkinReceive({ type: 'faces', items: r.ids.map(function (id) { return { id: id, src: id % 2 ? drawing(96, 96) : '' }; }) });
        return;
      } else if (r.do === 'portrait') {
        window.snkinReceive({ type: 'portrait', id: r.id, src: r.id % 2 ? drawing(384, 480) : '' });
        return;
      } else if (r.do === 'sort') {
        sort = r.sort;
        return;
      }
      changed = true;
    }, 400);
  };
  window.snkinNamed = function (text) { log('snkinNamed ' + text); };

  var strip = document.createElement('div');
  strip.style.cssText = 'position:fixed;top:0;left:0;right:0;padding:3px 8px;background:#7a1f1f;color:#fff;color-scheme:light;font:12px sans-serif;z-index:99;display:flex;gap:8px;align-items:center';
  strip.innerHTML = '<b>MOCK HOST</b><button id="m-win">Window</button><button id="m-name">Naming box</button>' +
    '<select id="m-target"><option value="person">sights: Ysolda</option><option value="child">sights: Edda</option><option value="stranger">sights: a stranger child</option><option value="none">sights: nobody</option></select>' +
    '<select id="m-theme"></select><span id="m-log" style="opacity:.85;overflow:hidden;white-space:nowrap;text-overflow:ellipsis"></span>';
  document.body.appendChild(strip);
  function log(t) { document.getElementById('m-log').textContent = t; console.log(t); }

  ['hearth', 'ember', 'dusk', 'frost', 'grove', 'vellum'].forEach(function (t) {
    var o = document.createElement('option'); o.textContent = t; document.getElementById('m-theme').appendChild(o);
  });
  document.getElementById('m-theme').addEventListener('change', function () {
    window.snkinReceive(JSON.stringify({ type: 'theme', theme: this.value }));
  });
  document.getElementById('m-target').addEventListener('change', function () {
    target = {
      person: { id: 0x1A694, name: 'Ysolda', isChild: false, sex: 1, kind: 'person', children: [1, 4] },
      child: { id: -31307700, name: 'Edda', isChild: true, sex: 1, kind: 'child', index: 0 },
      stranger: { id: 0x1A6B1, name: 'Sofie', isChild: true, sex: 1, kind: 'stranger' },
      none: null
    }[this.value];
    window.snkinReceive(snapshot(true));
  });
  document.getElementById('m-win').addEventListener('click', function () { window.snkinReceive(snapshot(true)); });
  document.getElementById('m-name').addEventListener('click', function () {
    window.snkinReceive(JSON.stringify({
      type: 'name', index: 2, word: 'son', mother: 'Jarl Elisif the Fair',
      groups: [
        {"race": "Nord", "parent": true, "names": ["Ulfr", "Sigurd", "Hjalmar", "Torvald", "Eirik", "Halvar", "Sten", "Gunnar", "Arn", "Vidar", "Leiknir", "Alrik", "Ketil", "Hroar", "Skjor", "Vignar", "Stigison", "Brennen", "Leif", "Kjell", "Ulf", "Ivar", "Erik", "Harald", "Bjorn", "Sven", "Ragnar", "Olaf", "Knut", "Finn", "Einar", "Rolf"]},
        {"race": "Redguard", "parent": true, "names": ["Jamal", "Nazir", "Sadri", "Tahir", "Yusuf", "Bashir", "Faisal", "Zaid", "Kematu", "Ashur", "Dahlim", "Ghelin", "Nasir", "Sayyid", "Tarek", "Zahid", "Cyrus", "Kasim", "Rashid", "Tariq", "Amir", "Farid", "Hakim", "Idris", "Jabari", "Khalil", "Malik", "Omar", "Samir", "Zayne"]},
        {"race": "Imperial", "parent": false, "names": ["Varro", "Silvius", "Rufus", "Sabinus", "Vitellus", "Amulius", "Antonius", "Caelius", "Fabius", "Gallus", "Numerius", "Otho", "Petronius", "Servius", "Tiberius", "Vibius", "Cassius", "Titus", "Marcus", "Lucius", "Decimus", "Gaius", "Aulus", "Manius", "Appius", "Proculus", "Quintus", "Valerius"]},
        {"race": "Breton", "parent": false, "names": ["Alain", "Cedric", "Denis", "Lucien", "Marcel", "Olivier", "Pascal", "Rene", "Thierry", "Yves", "Amaury", "Bastien", "Corentin", "Gaultier", "Perrin", "Thibault", "Francois", "Etienne", "Julien", "Philippe", "Gaston", "Henri", "Louis", "Mathieu", "Arnaud", "Bernard", "Claude", "Dominique", "Gerard", "Luc", "Pierre"]},
        {"race": "Dark Elf", "parent": false, "names": ["Dreval", "Faryon", "Indaren", "Llervu", "Menyn", "Ralen", "Telvan", "Uryn", "Varen", "Dralas", "Fedris", "Movis", "Athyn", "Galyn", "Nevos", "Serjo", "Alvor", "Belyn", "Dral", "Ethys", "Falos", "Garyn", "Hloris", "Ildas", "Llorys", "Malur", "Nelyn", "Rolvyn", "Sathis", "Telyn", "Uvren"]},
        {"race": "High Elf", "parent": false, "names": ["Aicantar", "Calindil", "Hilarion", "Illian", "Lorcalin", "Ondolemar", "Quaranir", "Sinderion", "Valindor", "Yanolir", "Aranande", "Curwe", "Nelacar", "Rundi", "Talmoril", "Varonil", "Aerion", "Calindor", "Eranar", "Faelor", "Halion", "Illynor", "Lathion", "Malion", "Nelyor", "Rylon", "Sanyon", "Telerion", "Valen", "Eron", "Ilen"]},
        {"race": "Wood Elf", "parent": false, "names": ["Beleval", "Gwilin", "Hanlon", "Iorel", "Legrand", "Malborn", "Niruin", "Orenil", "Ranaal", "Sorien", "Tanel", "Ulwe", "Anoriath", "Gindir", "Ravyn", "Arion", "Brom", "Caelen", "Dorin", "Elor", "Falin", "Glynn", "Hylor", "Ior", "Laeron", "Maelor", "Niron", "Oryn", "Rylen", "Sylon"]},
        {"race": "Orc", "parent": false, "names": ["Durak", "Ghorbash", "Gularzob", "Mauhulakh", "Nagrub", "Oglub", "Rogmesh", "Shagrol", "Urog", "Yamarz", "Bolar", "Grushnag", "Mogdurz", "Burguk", "Larak", "Moth", "Barg", "Dushbar", "Grak", "Lurog", "Mak", "Ogrul", "Rag", "Shug", "Ulag", "Vor", "Bor", "Durg", "Grok", "Mog", "Snagruk"]},
        {"race": "Argonian", "parent": false, "names": ["Beem-Ja", "Deetum-Ja", "Derkeethus", "Gulum-Ei", "Heem-La", "Jaree-Ra", "Madesi", "Neetrenaza", "Okan-Ra", "Teeba-Ei", "Veezara", "Hides-His-Heart", "Ocheeva", "Scales-Like-Stone", "Swims-At-Night", "Wades-In-Reeds", "Arn-Ei", "Beem-Ta", "Cee-Rus", "Dee-Mar", "Ekeen", "Gee-Na", "Haje-Ei", "Il-Ei", "Jar-Ei", "Keel-Rai", "Leel-Voj", "Mee-See", "Nee-Jel", "Okeel-Ma", "Ree-Jah"]},
        {"race": "Khajiit", "parent": false, "names": ["Ahkari", "Bakhar", "Dro'marash", "Inigo", "J'darr", "Kharjo", "M'aiq", "Ma'randru-jo", "Ra'kheran", "Ri'saad", "S'vandar", "Do'kir", "J'zargo", "Dro'shanji", "Ma'jhad", "Ra'zhinji", "J'zhar", "Kharr", "Ra'vir", "S'ba", "T'jirr", "V'dar", "Z'har", "Dro'shan", "K'rim", "M'kai", "R'jhad", "S'jir", "T'sav", "Z'dar"]}
      ]
    }));
  });

  window.snkinReceive(snapshot(true));
}());
