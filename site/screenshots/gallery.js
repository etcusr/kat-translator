'use strict';

const text = {
  ru: {
    device: 'Устройство', note: 'Снимки интерфейса с примерами перевода.', android: 'Перевод на устройстве в Kat 0.7.7.',
    voice: 'Голосовой перевод', start: 'Выбор языков', text: 'Перевод текста', settings: 'Настройки',
    type: 'Ввод сообщения', result: 'Перевод сообщения', expanded: 'Перевод на весь экран', setup: 'Быстрая настройка',
    open: 'Внутренний экран · Kat 1.3.1', quick: 'Готовый ответ', 'quick-entry': 'Быстрый ввод',
    screen: 'Перевод на снимке', shortcuts: 'Команды iOS', image: 'Перевод изображения'
  },
  en: {
    device: 'Device', note: 'Screenshots with sample translations.', android: 'On-device translation in Kat 0.7.7.',
    voice: 'Voice translation', start: 'Language pair', text: 'Text translation', settings: 'Settings',
    type: 'Entering a message', result: 'Translated message', expanded: 'Full-screen translation', setup: 'Quick setup',
    open: 'Inner display · Kat 1.3.1', quick: 'Translated reply', 'quick-entry': 'Quick input',
    screen: 'Translated screenshot', shortcuts: 'iOS Shortcuts', image: 'Image translation'
  },
  es: {
    device: 'Dispositivo', note: 'Capturas con ejemplos de traducción.', android: 'Traducción en el dispositivo con Kat 0.7.7.',
    voice: 'Traducción de voz', start: 'Par de idiomas', text: 'Traducción de texto', settings: 'Ajustes',
    type: 'Escribir un mensaje', result: 'Mensaje traducido', expanded: 'Traducción a pantalla completa', setup: 'Configuración rápida',
    open: 'Pantalla interior · Kat 1.3.1', quick: 'Respuesta traducida', 'quick-entry': 'Entrada rápida',
    screen: 'Captura traducida', shortcuts: 'Atajos de iOS', image: 'Traducción de imágenes'
  },
  tr: {
    device: 'Cihaz', note: 'Örnek çevirilerin ekran görüntüleri.', android: 'Kat 0.7.7 ile cihazda çeviri.',
    voice: 'Sesli çeviri', start: 'Dil seçimi', text: 'Metin çevirisi', settings: 'Ayarlar',
    type: 'Mesaj yazma', result: 'Çevrilmiş mesaj', expanded: 'Tam ekran çeviri', setup: 'Hızlı kurulum',
    open: 'İç ekran · Kat 1.3.1', quick: 'Çevrilmiş yanıt', 'quick-entry': 'Hızlı giriş',
    screen: 'Ekran görüntüsü çevirisi', shortcuts: 'iOS Kestirmeleri', image: 'Görsel çevirisi'
  }
}[Kat.lang];
const standard = ['voice','text','start','settings'];
const sets = {
  iphone: [...standard,'screen','shortcuts'],
  'iphone-duo': [...standard,'open'],
  ipad: standard,
  android: ['result','expanded','type','settings','setup'],
  mac: ['text','voice','quick-entry','quick','image']
};
const presets = {
  iphone:[922,2005], 'iphone-duo':[1140,1659], ipad:[1472,2136], android:[922,2049], mac:[1920,1191],
  open:[1300,915], quick:[1160,480], 'quick-entry':[1160,480], image:[1800,1125]
};
const english = ['image','screen','shortcuts'];
const tabs = Array.from(document.querySelectorAll('[data-platform]'));
const grid = document.getElementById('gallery');
document.querySelector('h1').textContent = Kat.gallery;
document.getElementById('platform').setAttribute('aria-label', text.device);
document.querySelector('.gallery-head .link span').textContent = Kat.guide;

function render(device) {
  const name = tabs.find(tab => tab.dataset.platform === device).textContent;
  tabs.forEach(tab => tab.setAttribute('aria-pressed', String(tab.dataset.platform === device)));
  document.title = Kat.gallery + ' · ' + name + ' · Kat translator';
  document.getElementById('status').textContent = name + ' · ' + (device === 'android' ? text.android : text.note);
  grid.dataset.device = device;
  const items = sets[device].map(key => ({
    key, id: device + (english.includes(key) ? '-' : '-@-') + key,
    title: text[key] + (english.includes(key) && Kat.lang !== 'en' ? ' · EN' : '')
  }));
  grid.replaceChildren(...items.map((item, index) => {
    const figure = document.createElement('figure');
    figure.id = item.key;
    const [w,h] = presets[item.key] || presets[device];
    figure.innerHTML = `<button aria-label="${Kat.zoom} · ${item.title}">
        <img width="${w}" height="${h}" src="${Kat.asset(item.id)}" alt="${item.title}" loading="${index < 3 ? 'eager' : 'lazy'}">
        <span class="round">${Kat.icon('expand')}</span>
      </button>
      <figcaption>${item.title}</figcaption>`;
    figure.firstElementChild.onclick = () => Kat.lightbox(items, index);
    return figure;
  }));
}

function fromLocation() {
  const requested = new URLSearchParams(location.search).get('platform');
  const device = requested === 'macos-preview' ? 'mac' : requested;
  render(Object.hasOwn(sets, device) ? device : 'iphone');
  const key = location.hash.slice(1);
  const old = { languages:'start', online:'settings', setup:'settings', text:'result', voice:'result', 'ios-screen':'screen', 'mac-image':'image', 'unfolded-voice':'open' };
  const target = document.getElementById(key) || document.getElementById(old[key]);
  if (target) target.scrollIntoView();
}
tabs.forEach(tab => tab.onclick = () => {
  if (tab.getAttribute('aria-pressed') === 'true') return;
  const url = new URL(location.href);
  url.searchParams.set('language', Kat.lang);
  url.searchParams.set('platform', tab.dataset.platform);
  url.hash = '';
  try { history.pushState(null, '', url); }
  catch { location.assign(url); return; }
  render(tab.dataset.platform);
});
window.addEventListener('popstate', fromLocation);
fromLocation();
