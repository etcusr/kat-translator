'use strict';

const labels = {
  en: {
    settings: 'Settings', androidNote: 'Android 0.5.0 in the Android emulator. The example uses offline translation with VoxNexus.',
    inner: 'Inner display',
    skip: 'Skip to screenshots', language: 'Language', back: 'Back to Kat', privacy: 'Privacy',
    title: 'Inside Kat', preview: 'Preview', device: 'Device',
    intro: 'Choose a device. Open a screenshot to see it at full size.',
    voice: 'Voice translation', text: 'Text translation', online: 'Sign in with ChatGPT',
    setup: 'Quick setup', models: 'Translation models', languages: 'Language selection',
    note: 'Captured in the iOS simulator and the Mac app. The examples use prepared text. The ChatGPT screen shows the app before sign-in.'
  },
  ru: {
    settings: 'Настройки', androidNote: 'Android 0.5.0 в эмуляторе Android. В примере текст переведён локально с помощью VoxNexus.',
    inner: 'Внутренний экран',
    skip: 'К снимкам экрана', language: 'Язык', back: 'Назад к Kat', privacy: 'Конфиденциальность',
    title: 'Внутри Kat', preview: 'Предварительный показ', device: 'Устройство',
    intro: 'Выберите устройство. Нажмите на снимок, чтобы открыть его в полном размере.',
    voice: 'Перевод речи', text: 'Перевод текста', online: 'Вход через ChatGPT',
    setup: 'Быстрая настройка', models: 'Модели перевода', languages: 'Выбор языков',
    note: 'Снимки сделаны в симуляторе iOS и в приложении на Mac. Тексты для примеров подготовлены заранее. На экране ChatGPT показан шаг до входа в аккаунт.'
  },
  es: {
    settings: 'Ajustes', androidNote: 'Android 0.5.0 en el emulador de Android. El ejemplo muestra una traducción sin conexión con VoxNexus.',
    inner: 'Pantalla interior',
    skip: 'Ir a las capturas', language: 'Idioma', back: 'Volver a Kat', privacy: 'Privacidad',
    title: 'Dentro de Kat', preview: 'Vista previa', device: 'Dispositivo',
    intro: 'Elige un dispositivo. Abre una captura para verla a tamaño completo.',
    voice: 'Traducción de voz', text: 'Traducción de texto', online: 'Inicio de sesión con ChatGPT',
    setup: 'Configuración rápida', models: 'Modelos de traducción', languages: 'Selección de idiomas',
    note: 'Capturas del simulador de iOS y de la app para Mac. Los ejemplos usan textos preparados. La pantalla de ChatGPT muestra la app antes de iniciar sesión.'
  },
  tr: {
    settings: 'Ayarlar', androidNote: 'Android emülatöründe Android 0.5.0. Örnek metin VoxNexus ile çevrimdışı çevrildi.',
    inner: 'İç ekran',
    skip: 'Ekran görüntülerine geç', language: 'Dil', back: 'Kat’a dön', privacy: 'Gizlilik',
    title: 'Kat’a yakından bakın', preview: 'Ön izleme', device: 'Cihaz',
    intro: 'Bir cihaz seçin. Tam boyutta görmek için ekran görüntüsünü açın.',
    voice: 'Sesli çeviri', text: 'Metin çevirisi', online: 'ChatGPT ile giriş',
    setup: 'Hızlı kurulum', models: 'Çeviri modelleri', languages: 'Dil seçimi',
    note: 'Ekran görüntüleri iOS simülatöründen ve Mac uygulamasından alındı. Örnek metinler önceden hazırlandı. ChatGPT ekranı, oturum açmadan önceki görünümü gösterir.'
  }
};
const devices = {
  android: [1080, 2400],
  iphone: [1206, 2622], 'iphone-duo': [1398, 2034], ipad: [2064, 2752], mac: [2880, 1800]
};
const language = document.querySelector('#language');
const buttons = [...document.querySelectorAll('[data-platform]')];
const gallery = document.querySelector('#gallery');
const query = new URLSearchParams(location.search);
const requested = query.get('platform');
const selected = requested === 'macos-preview' ? 'mac' : requested;
let device = Object.hasOwn(devices, selected) ? selected : 'iphone';
language.value = Object.hasOwn(labels, query.get('language')) ? query.get('language') : 'en';

language.closest('label').hidden = false;
document.querySelector('#platform').hidden = false;
const template = document.querySelector('#shot');

function render() {
  const lang = language.value;
  const copy = { ...labels[lang] };
  const version = device === 'android' ? '0.5.0' : '1.3.1';
  document.querySelector('#version').textContent = version;
  if (device === 'android') copy.note = copy.androidNote;
  const screenNames = device === 'android' ? ['voice', 'text', 'settings', 'models'] : device === 'mac'
    ? ['text', 'voice', 'online', 'models', 'languages']
    : ['voice', 'text', 'online', 'setup', 'languages'];
  if (device === 'iphone-duo') screenNames.push('unfolded-voice', 'unfolded-text', 'unfolded-online');
  while (gallery.childElementCount > screenNames.length) gallery.lastElementChild.remove();
  while (gallery.childElementCount < screenNames.length) gallery.append(template.content.cloneNode(true));
  gallery.querySelector('img').loading = 'eager';
  const deviceName = buttons.find(button => button.dataset.platform === device).textContent;

  document.documentElement.lang = lang;
  document.title = copy.title + ' · ' + deviceName + ' · Kat translator ' + version;
  document.querySelectorAll('[data-label]').forEach(node => { node.textContent = copy[node.dataset.label]; });
  document.querySelectorAll('[data-home]').forEach(link => { link.href = '../?language=' + lang; });
  document.querySelector('[data-label="privacy"]').href = '../privacy/#' + (lang === 'ru' ? 'ru' : 'en');
  document.querySelector('#platform').setAttribute('aria-label', copy.device);
  buttons.forEach(button => button.setAttribute('aria-pressed', String(button.dataset.platform === device)));
  gallery.classList.toggle('mac', device === 'mac');
  gallery.classList.toggle('duo', device === 'iphone-duo');
  [...gallery.children].forEach((figure, index) => {
    const name = screenNames[index];
    const unfolded = name.startsWith('unfolded-');
    const [width, height] = unfolded ? [2853, 2007] : devices[device];
    const caption = unfolded ? copy[name.replace('unfolded-', '')] + ' · ' + copy.inner : copy[name];
    figure.classList.toggle('unfolded', unfolded);
    const url = `../assets/screenshots/${version}/${device}/${lang}/0${index + 1}-${name}.png`;
    const img = figure.querySelector('img');
    figure.id = name;
    figure.querySelector('a').href = url;
    figure.querySelector('figcaption').textContent = caption;
    img.width = width;
    img.height = height;
    img.alt = caption + ' · ' + deviceName;
    img.src = url;
  });
  document.querySelector('#status').textContent = deviceName + ' · ' + language.selectedOptions[0].textContent;
}

function change() {
  const url = new URL(location.href);
  url.searchParams.set('language', language.value);
  url.searchParams.set('platform', device);
  url.hash = '';
  history.replaceState(null, '', url);
  render();
}

buttons.forEach(button => button.addEventListener('click', () => {
  if (device === button.dataset.platform) return;
  device = button.dataset.platform;
  change();
}));
language.addEventListener('change', change);
render();
