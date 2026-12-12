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
          ? 'Если браузер уже обновлён, откройте сайт с подключением к сети или переустановите полную сборку приложения.'
          : 'If your browser is already up to date, reopen this site online or reinstall the complete app.';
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
    !window.Element.prototype.replaceChildren
  ) {
    unavailable('features');
    return;
  }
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
