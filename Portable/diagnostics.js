import { replaceChildren } from './table-dom.js';

// Player names, invitations, session credentials, and seeds never enter this
// report. It is suitable for copying into a bug report.
let getSnapshot = () => ({});
export function configureDiagnostics(provider) {
  getSnapshot = provider;
}

const translations = {
  ru: {
    title: 'Сведения для диагностики',
    copy: 'Скопировать сведения',
    copied: 'Сведения скопированы.',
    manual: 'Выделите и скопируйте отчёт.',
    app: 'Приложение',
    native: 'Android',
    pwa: 'Веб',
    connection: 'Сеть устройства',
    online: 'Подключено',
    offline: 'Офлайн',
    match: 'Партия',
    none: 'Нет',
    local: 'Местная',
    network: 'Сетевая',
    rules: 'Набор правил',
    revision: 'Версия правил',
    deck: 'Колода',
    placed: 'Тайлов на поле',
    remaining: 'Обычных тайлов осталось',
    phase: 'Фаза',
    place: 'Размещение тайла',
    action: 'Действие клана',
    finished: 'Финальный счёт',
    moves: 'Принято действий',
    room: 'Связь с комнатой',
    confirmed: 'Подключено к серверу',
    cached: 'Последнее подтверждённое состояние',
    roomRevision: 'Ревизия комнаты',
    save: 'Местное сохранение',
    saved: 'Текущая партия записана',
    memory: 'Текущая партия только в памяти',
    unreadable: 'Запись недоступна для чтения'
  },
  en: {
    title: 'Diagnostics',
    copy: 'Copy diagnostics',
    copied: 'Diagnostics copied.',
    manual: 'Select and copy the report.',
    app: 'App',
    native: 'Android',
    pwa: 'Web',
    connection: 'Device network',
    online: 'Connected',
    offline: 'Offline',
    match: 'Match',
    none: 'None',
    local: 'Local',
    network: 'Online',
    rules: 'Ruleset',
    revision: 'Rules version',
    deck: 'Deck',
    placed: 'Tiles on board',
    remaining: 'Regular tiles remaining',
    phase: 'Phase',
    place: 'Tile placement',
    action: 'Clan action',
    finished: 'Final scoring',
    moves: 'Accepted actions',
    room: 'Room connection',
    confirmed: 'Connected to server',
    cached: 'Last confirmed state',
    roomRevision: 'Room revision',
    save: 'Local save',
    saved: 'Current match saved',
    memory: 'Current match in memory only',
    unreadable: 'Save could not be read'
  }
};

function savedStatus(local, stored, words) {
  if (!local) return stored ? words.unreadable : words.none;
  if (!stored) return words.memory;
  try {
    const record = JSON.parse(stored);
    const matches =
      record.mode === local.mode &&
      record.version === local.version &&
      record.seed === local.seed &&
      JSON.stringify(record.moves) === JSON.stringify(local.moves);
    return matches ? words.saved : words.memory;
  } catch {
    return words.unreadable;
  }
}

export function diagnosticRows(snapshot, language, isAndroid) {
  const words = translations[language] || translations.en;
  const { active, game, local, room, stored, browserOnline, deck } = snapshot;
  const networkMatch = active === 'online';
  const rows = [
    [words.app, isAndroid ? words.native : words.pwa],
    [words.connection, browserOnline ? words.online : words.offline],
    [words.match, networkMatch ? words.network : game ? words.local : words.none]
  ];
  if (game) {
    rows.push(
      [words.rules, game.mode === 'hg-classic' ? 'HG Classic' : 'Tundra Clans'],
      [words.revision, Number(game.version)],
      [words.deck, deck === 'ancient-trails' ? 'Ancient Trails · 95' : 'New Horizons · 97'],
      [words.placed, game.board.length],
      [words.remaining, Number(game.remaining)],
      [words.moves, game.moves.length],
      [words.phase, words[game.phase] || '—']
    );
  }
  if (room && networkMatch) {
    rows.push([words.room, room.connected ? words.confirmed : words.cached]);
    if (Number.isSafeInteger(room.revision)) rows.push([words.roomRevision, room.revision]);
  } else {
    rows.push([words.save, savedStatus(local, stored, words)]);
  }
  return rows;
}

if (typeof customElements !== 'undefined') {
  class Diagnostics extends HTMLElement {
    connectedCallback() {
      const language = document.documentElement.lang.startsWith('ru') ? 'ru' : 'en';
      const words = translations[language];
      const details = document.createElement('details');
      const summary = document.createElement('summary');
      summary.textContent = words.title;
      const list = document.createElement('dl');
      list.className = 'diagnostics-list';
      const copy = document.createElement('button');
      copy.type = 'button';
      copy.className = 'secondary';
      copy.textContent = words.copy;
      const note = document.createElement('p');
      note.className = 'field-help';
      note.setAttribute('role', 'status');
      const isAndroid = location.hostname === 'appassets.androidplatform.net';
      const refresh = () => {
        const rows = diagnosticRows(getSnapshot(), language, isAndroid);
        const fields = rows.flatMap(([label, value]) => {
          const term = document.createElement('dt');
          const definition = document.createElement('dd');
          term.textContent = label;
          definition.textContent = value;
          return [term, definition];
        });
        replaceChildren(list, ...fields);
        return rows.map(([label, value]) => label + ': ' + value).join('\n');
      };
      details.addEventListener('toggle', () => {
        if (details.open) refresh();
      });
      copy.addEventListener('click', async () => {
        const report = refresh();
        try {
          await navigator.clipboard.writeText(report);
          note.textContent = words.copied;
        } catch {
          note.textContent = words.manual;
          const field = document.createElement('textarea');
          field.className = 'report-text';
          field.readOnly = true;
          field.setAttribute('aria-label', words.title);
          field.value = report;
          note.append(field);
          field.focus();
          field.select();
        }
      });
      details.append(summary, list, copy, note);
      replaceChildren(this, details);
    }
  }
  customElements.define('tundra-diagnostics', Diagnostics);
}
