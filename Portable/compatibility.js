// This entry deliberately uses ES5 syntax. Older Android WebViews must be able
// to explain how to update even when they cannot parse the game's ES modules.
(function () {
  var page = document.documentElement;
  var check = document.createElement('script');
  var dialog = document.createElement('dialog');
  var language = (navigator.language || 'en').toLowerCase().indexOf('ru') === 0 ? 'ru' : 'en';

  function unavailable(reason) {
    page.setAttribute('data-runtime', 'unavailable');
    page.setAttribute('lang', language);
    var labels = document.querySelectorAll('#runtime-message [data-language]');
    for (var i = 0; i < labels.length; i++) {
      labels[i].hidden = labels[i].getAttribute('data-language') !== language;
    }
    if (reason === 'load') {
      var hint = document.getElementById('runtime-load-retry');
      hint.textContent =
        language === 'ru'
          ? 'Откройте сайт с подключением к сети. На Android обновите приложение поверх установленной версии, чтобы сохранить местные партии.'
          : 'Reopen the site with a network connection. On Android, update the existing app to keep your local games.';
    }
  }
  if (
    !('noModule' in check) ||
    typeof dialog.showModal !== 'function' ||
    typeof window.fetch !== 'function' ||
    typeof window.ResizeObserver !== 'function' ||
    typeof window.AbortController !== 'function' ||
    typeof window.Path2D !== 'function' ||
    !window.PointerEvent ||
    !window.customElements ||
    !window.crypto ||
    !window.crypto.getRandomValues ||
    !window.Intl ||
    !window.Intl.PluralRules ||
    !Array.prototype.flatMap ||
    typeof window.Element.prototype.append !== 'function'
  ) {
    unavailable('features');
    return;
  }
  // Legacy Chromium accepts the gap property for grids while ignoring it on flex rows.
  var probe = document.createElement('div');
  probe.style.cssText = 'position:absolute;visibility:hidden;display:flex;flex-direction:column;row-gap:1px;';
  probe.appendChild(document.createElement('i'));
  probe.appendChild(document.createElement('i'));
  document.body.appendChild(probe);
  if (probe.scrollHeight !== 1) page.classList.add('no-flex-gap');
  probe.remove();
  page.setAttribute('data-runtime', 'loading');
  check.type = 'module';
  check.src = new URL('./app.js', document.currentScript.src).href;
  check.onerror = function () {
    unavailable('load');
  };
  window.addEventListener('error', function duringStartup() {
    if (page.getAttribute('data-runtime') === 'loading') unavailable('load');
  });
  document.head.appendChild(check);
})();
