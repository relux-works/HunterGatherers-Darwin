import { messages } from './messages.js';

const supported = ['en', 'ru'];
let language = 'en';
const plurals = new Map(supported.map((code) => [code, new Intl.PluralRules(code)]));

export function preferredLanguage(languages = []) {
  for (const tag of languages) {
    const base = String(tag).toLowerCase().split('-')[0];
    if (supported.includes(base)) return base;
  }
  return 'en';
}

export function setLanguage(value, browserLanguages = []) {
  language = supported.includes(value) ? value : preferredLanguage(browserLanguages);
  return language;
}
export function currentLanguage() {
  return language;
}
export function t(key) {
  const pair = messages[key];
  if (!pair) throw new Error('Missing translation: ' + key);
  return pair[language === 'ru' ? 1 : 0];
}

export function localizePage(root = document) {
  root.documentElement.lang = language;
  for (const el of root.querySelectorAll('[data-i18n]')) el.textContent = t(el.dataset.i18n);
  for (const attr of ['aria-label', 'title', 'content']) {
    const marker = 'data-i18n-' + attr;
    for (const el of root.querySelectorAll('[' + marker + ']')) {
      el.setAttribute(attr, t(el.getAttribute(marker)));
    }
  }
}

export function countLabel(value, group) {
  const forms =
    group === 'tiles'
      ? { en: ['tile', 'tiles', 'tiles'], ru: ['тайл', 'тайла', 'тайлов'] }
      : { en: ['clan', 'clans', 'clans'], ru: ['клан', 'клана', 'кланов'] };
  const quantity = plurals.get(language).select(value);
  return value + ' ' + forms[language][quantity === 'one' ? 0 : quantity === 'few' ? 1 : 2];
}
