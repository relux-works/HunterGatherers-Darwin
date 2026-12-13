import { replaceChildren } from './table-dom.js';

// Downloads and install prompts belong to the browser. The Android package
// reads its signed, bundled copy on first launch, even without connectivity.
const bundled = location.hostname === 'appassets.androidplatform.net';
const workerURL = new URL('./sw.js', import.meta.url);
const changes = new EventTarget();
let status = bundled ? 'bundled' : 'preparing';
let installPrompt;
let installed = window.matchMedia('(display-mode: standalone)').matches || navigator.standalone;

const words = {
  ru: {
    title: 'Доступ без сети',
    bundled: 'Поля и обе колоды входят в приложение Android. Сеть нужна для игры с друзьями на других устройствах.',
    preparing: 'Браузер загружает игру и оформление тайлов. Оставьте страницу открытой до завершения.',
    ready: 'Офлайн-копия установлена. Вы можете открыть игру снова и продолжить местную партию без интернета.',
    unavailable: 'Этот браузер не смог установить офлайн-копию. Для повторной загрузки потребуется интернет.',
    installed: 'Игра установлена на устройстве.',
    install: 'Установить игру',
    manual: 'Если браузер поддерживает установку, откройте его меню и выберите добавление на главный экран.'
  },
  en: {
    title: 'Offline play',
    bundled: 'The Android app includes the board and both decks. Playing with friends on other devices requires a connection.',
    preparing: 'Your browser is downloading the game and tile artwork. Keep this page open until the download finishes.',
    ready: 'The offline copy is installed. You can reopen the game and continue a local match without internet.',
    unavailable: 'This browser could not install an offline copy. You will need a connection to load the game again.',
    installed: 'The game is installed on this device.',
    install: 'Install game',
    manual: 'If your browser supports installation, open its menu and choose the option to add this game to your home screen.'
  }
};

function notify() {
  changes.dispatchEvent(new Event('change'));
}

function setStatus(value) {
  if (status === value) return;
  status = value;
  notify();
}

function observeRegistration(registration) {
  if (!registration || typeof registration.addEventListener !== 'function') {
    setStatus('unavailable');
    return;
  }
  const active = () => registration.active?.scriptURL === workerURL.href;
  if (active()) setStatus('ready');
  function watch() {
    const worker = registration.installing || registration.waiting;
    if (!worker || worker.scriptURL !== workerURL.href) return;
    const update = () => {
      if (worker.state === 'activated') setStatus('ready');
      if (worker.state === 'redundant' && !active()) setStatus('unavailable');
    };
    worker.addEventListener('statechange', update);
    update();
  }
  registration.addEventListener('updatefound', watch);
  watch();
  navigator.serviceWorker.ready.then((ready) => {
    if (ready.active?.scriptURL === workerURL.href) setStatus('ready');
  });
}

if (!bundled) {
  if ('serviceWorker' in navigator) {
    navigator.serviceWorker.register(workerURL.href).then(observeRegistration, () => {
      setStatus('unavailable');
    });
  } else {
    setStatus('unavailable');
  }
  window.addEventListener('beforeinstallprompt', (event) => {
    event.preventDefault();
    installPrompt = event;
    notify();
  });
  window.addEventListener('appinstalled', () => {
    installed = true;
    installPrompt = undefined;
    notify();
  });
}

class OfflineStatus extends HTMLElement {
  constructor() {
    super();
    this.render = this.render.bind(this);
  }
  connectedCallback() {
    changes.addEventListener('change', this.render);
    this.render();
  }
  disconnectedCallback() {
    changes.removeEventListener('change', this.render);
  }
  render() {
    const copy = document.documentElement.lang.startsWith('ru') ? words.ru : words.en;
    const heading = document.createElement('h3');
    heading.className = 'panel-sub';
    heading.textContent = copy.title;
    const detail = document.createElement('p');
    detail.className = 'field-help';
    detail.setAttribute('role', 'status');
    detail.textContent = copy[status];
    replaceChildren(this, heading, detail);
    if (bundled || status !== 'ready') return;
    if (installPrompt && !installed) {
      const button = document.createElement('button');
      button.type = 'button';
      button.className = 'secondary';
      button.textContent = copy.install;
      button.addEventListener('click', async () => {
        const prompt = installPrompt;
        if (!prompt) return;
        installPrompt = undefined;
        button.disabled = true;
        try {
          await prompt.prompt();
          await prompt.userChoice;
        } catch {
          // A browser may withdraw the one-shot invitation after installation.
        } finally {
          notify();
        }
      });
      this.append(button);
    } else {
      const state = document.createElement('p');
      state.className = 'field-help';
      state.textContent = installed ? copy.installed : copy.manual;
      this.append(state);
    }
  }
}
customElements.define('tundra-offline', OfflineStatus);
