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
  window.snkinReceive(JSON.stringify({
    type: 'name', index: 3, word: 'daughter', mother: 'Edippa',
    suggestions: ['Astrid', 'Brenna', 'Freydis', 'Gerdur', 'Helga', 'Ingrid', 'Jorunn', 'Sigrid', 'Svana', 'Thora', 'Ysolda']
  }));
}());
