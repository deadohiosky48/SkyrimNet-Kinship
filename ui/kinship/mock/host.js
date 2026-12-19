/* mock/host.js - stands in for the game when the page is opened in a browser.
   Never shipped: tools/package.ps1 stages the page without mock/. */
(function () {
  'use strict';
  window.snkinNamed = function (text) {
    console.log('snkinNamed', text);
    var strip = document.getElementById('mock-strip');
    strip.textContent = 'MOCK HOST - answered: ' + text;
  };
  var strip = document.createElement('div');
  strip.id = 'mock-strip';
  strip.style.cssText = 'position:fixed;top:0;left:0;right:0;padding:4px 8px;background:#7a1f1f;color:#fff;font:12px sans-serif;z-index:9';
  strip.textContent = 'MOCK HOST';
  document.body.appendChild(strip);
  // Theme picker, as the game would send it in any message.
  var pick = document.createElement('select');
  pick.style.cssText = 'position:fixed;top:2px;right:8px;z-index:10;font:12px sans-serif';
  ['hearth', 'ember', 'dusk', 'frost', 'grove', 'vellum'].forEach(function (t) {
    var o = document.createElement('option'); o.textContent = t; pick.appendChild(o);
  });
  pick.addEventListener('change', function () { window.snkinReceive(JSON.stringify({ type: 'theme', theme: pick.value })); });
  document.body.appendChild(pick);
  window.snkinReceive(JSON.stringify({
    type: 'name', theme: 'hearth', index: 3, word: 'daughter', mother: 'Edippa',
    featured: 6,
    names: ['Ingrid','Sigrid','Astrid','Freydis','Helga','Thora','Svana','Jorunn','Gerdur','Brenna','Aela','Hulda','Idgrod','Lydia','Mjoll','Olfina','Ysolda','Camilla','Adrianne','Carlotta','Elisif','Faida','Gemma','Jenassa','Lisette','Muiri','Nilsine','Saffir','Taarie','Ahlam','Kharjo','Shahvee','Brelyna','Faendal','Niruin','Ghorza','Lob','Mauhulakh','Sissel','Ri\'saad']
  }));
}());
