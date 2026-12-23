'use strict';

const labels = {
  en: {
    "mac-paragraphs": "Offline translation preserves paragraphs", "mac-image": "Recognize and translate an imported image", "macNote": "Mac 1.6.0: the first two captures show real offline VoxNexus translation in the current English interface. The five older localized reference screenshots come from 1.3.1.",
    "ios-paragraphs": "Offline translation preserves paragraphs", "ios-screen": "Translate a screenshot directly on the image", "ios-screen-text": "Copy translated screenshot text", "ios-screen-setup": "Set up screen translation", "ios-shortcuts": "Shortcuts for text, languages and speech", "ios-shortcuts-media": "Shortcuts for screenshots and audio", iosNote: "iPhone 1.6.0: new screenshots show real offline translation and the current English interface. Older localized reference screenshots come from 1.3.1.",
    settings: 'Settings', androidNote: 'Android 0.7.0 · real offline VoxNexus translation; the three new captures use the English interface and synthetic example text. The four localized reference screens are from Android 0.5.0.',
    'android-paragraphs': 'Offline translation preserves paragraphs', 'android-draft': 'Draft appears while translation is still running', 'android-complete': 'Completed translation with all three paragraphs',
    inner: 'Inner display',
    skip: 'Skip to screenshots', language: 'Language', back: 'Back to Kat', privacy: 'Privacy',
    title: 'Inside Kat', preview: 'Preview', device: 'Device',
    intro: 'Choose a device. Open a screenshot to see it at full size.',
    voice: 'Voice translation', text: 'Text translation', online: 'Sign in with ChatGPT',
    setup: 'Quick setup', models: 'Translation models', languages: 'Language selection',
    note: 'Captured in the iOS simulator and the Mac app. The examples use prepared text. The ChatGPT screen shows the app before sign-in.'
  },
  ru: {
    "mac-paragraphs": "Офлайн-перевод сохраняет абзацы", "mac-image": "Распознавание и перевод импортированного изображения", "macNote": "Mac 1.6.0: первые два снимка показывают реальный офлайн-перевод VoxNexus в актуальном английском интерфейсе. Пять старых локализованных справочных снимков относятся к 1.3.1.",
    "ios-paragraphs": "Офлайн-перевод сохраняет абзацы", "ios-screen": "Перевод снимка прямо на изображении", "ios-screen-text": "Копирование переведённого текста со снимка", "ios-screen-setup": "Настройка перевода экрана", "ios-shortcuts": "Команды для текста, языков и озвучивания", "ios-shortcuts-media": "Команды для снимков экрана и аудио", iosNote: "iPhone 1.6.0: новые снимки показывают реальный офлайн-перевод и актуальный английский интерфейс. Старые локализованные справочные снимки относятся к 1.3.1.",
    settings: 'Настройки', androidNote: 'Android 0.7.0: реальный офлайн-перевод VoxNexus; три новых снимка сделаны с английским интерфейсом и учебным текстом. Четыре локализованных справочных снимка относятся к Android 0.5.0.',
    'android-paragraphs': 'Офлайн-перевод сохраняет абзацы', 'android-draft': 'Черновик появляется ещё до завершения перевода', 'android-complete': 'Готовый перевод со всеми тремя абзацами',
    inner: 'Внутренний экран',
    skip: 'К снимкам экрана', language: 'Язык', back: 'Назад к Kat', privacy: 'Конфиденциальность',
    title: 'Внутри Kat', preview: 'Предварительный показ', device: 'Устройство',
    intro: 'Выберите устройство. Нажмите на снимок, чтобы открыть его в полном размере.',
    voice: 'Перевод речи', text: 'Перевод текста', online: 'Вход через ChatGPT',
    setup: 'Быстрая настройка', models: 'Модели перевода', languages: 'Выбор языков',
    note: 'Снимки сделаны в симуляторе iOS и в приложении на Mac. Тексты для примеров подготовлены заранее. На экране ChatGPT показан шаг до входа в аккаунт.'
  },
  es: {
    "mac-paragraphs": "Traducción sin conexión que conserva los párrafos", "mac-image": "Reconocimiento y traducción de una imagen importada", "macNote": "Mac 1.6.0: las dos primeras capturas muestran traducciones reales sin conexión con VoxNexus y la interfaz actual en inglés. Las cinco capturas de referencia localizadas anteriores son de la versión 1.3.1.",
    "ios-paragraphs": "Traducción sin conexión que conserva los párrafos", "ios-screen": "Traduce la captura directamente en la imagen", "ios-screen-text": "Copia el texto traducido de la captura", "ios-screen-setup": "Configura la traducción de pantalla", "ios-shortcuts": "Atajos para texto, idiomas y voz", "ios-shortcuts-media": "Atajos para capturas y audio", iosNote: "iPhone 1.6.0: las nuevas capturas muestran traducciones reales sin conexión y la interfaz actual en inglés. Las capturas de referencia localizadas anteriores son de la versión 1.3.1.",
    settings: 'Ajustes', androidNote: 'Android 0.7.0: traducción real sin conexión con VoxNexus; las tres nuevas capturas muestran la interfaz en inglés y un texto de ejemplo. Las cuatro capturas de referencia localizadas son de Android 0.5.0.',
    'android-paragraphs': 'Traducción sin conexión que conserva los párrafos', 'android-draft': 'El borrador aparece durante la traducción', 'android-complete': 'Traducción final con los tres párrafos',
    inner: 'Pantalla interior',
    skip: 'Ir a las capturas', language: 'Idioma', back: 'Volver a Kat', privacy: 'Privacidad',
    title: 'Dentro de Kat', preview: 'Vista previa', device: 'Dispositivo',
    intro: 'Elige un dispositivo. Abre una captura para verla a tamaño completo.',
    voice: 'Traducción de voz', text: 'Traducción de texto', online: 'Inicio de sesión con ChatGPT',
    setup: 'Configuración rápida', models: 'Modelos de traducción', languages: 'Selección de idiomas',
    note: 'Capturas del simulador de iOS y de la app para Mac. Los ejemplos usan textos preparados. La pantalla de ChatGPT muestra la app antes de iniciar sesión.'
  },
  tr: {
    "mac-paragraphs": "Paragrafları koruyan çevrimdışı çeviri", "mac-image": "İçe aktarılan görseli tanıma ve çevirme", "macNote": "Mac 1.6.0: ilk iki görüntü VoxNexus ile gerçek çevrimdışı çeviriyi ve güncel İngilizce arayüzü gösterir. Beş eski yerelleştirilmiş referans görüntüsü 1.3.1 sürümündendir.",
    "ios-paragraphs": "Paragrafları koruyan çevrimdışı çeviri", "ios-screen": "Ekran görüntüsünü doğrudan görsel üzerinde çevirin", "ios-screen-text": "Çevrilen ekran görüntüsü metnini kopyalayın", "ios-screen-setup": "Ekran çevirisini ayarlayın", "ios-shortcuts": "Metin, dil ve ses için kestirmeler", "ios-shortcuts-media": "Ekran görüntüleri ve ses için kestirmeler", iosNote: "iPhone 1.6.0: yeni görüntüler gerçek çevrimdışı çeviriyi ve güncel İngilizce arayüzü gösterir. Eski yerelleştirilmiş referans görüntüleri 1.3.1 sürümündendir.",
    settings: 'Ayarlar', androidNote: 'Android 0.7.0: VoxNexus ile gerçek çevrimdışı çeviri. Üç yeni ekran görüntüsünde İngilizce arayüz ve örnek metin kullanılıyor. Dört yerelleştirilmiş referans görüntüsü Android 0.5.0 sürümünden.',
    'android-paragraphs': 'Paragrafları koruyan çevrimdışı çeviri', 'android-draft': 'Çeviri sürerken taslak görüntülenir', 'android-complete': 'Üç paragrafın tamamını içeren bitmiş çeviri',
    inner: 'İç ekran',
    skip: 'Ekran görüntülerine geç', language: 'Dil', back: 'Kat’a dön', privacy: 'Gizlilik',
    title: 'Kat’a yakından bakın', preview: 'Ön izleme', device: 'Cihaz',
    intro: 'Bir cihaz seçin. Tam boyutta görmek için ekran görüntüsünü açın.',
    voice: 'Sesli çeviri', text: 'Metin çevirisi', online: 'ChatGPT ile giriş',
    setup: 'Hızlı kurulum', models: 'Çeviri modelleri', languages: 'Dil seçimi',
    note: 'Ekran görüntüleri iOS simülatöründen ve Mac uygulamasından alındı. Örnek metinler önceden hazırlandı. ChatGPT ekranı, oturum açmadan önceki görünümü gösterir.'
  }
};
// Current Android captures are deliberately English-only; keep older localized screens as reference.
const androidFeatures = {
  'android-paragraphs': '01-offline-paragraph-translation.png',
  'android-draft': '03-progressive-draft.png',
  'android-complete': '04-three-paragraph-result.png',
};
const iosFeatures = {
  "ios-paragraphs": "02-en-paragraphs-result-with-source.png",
  "ios-screen": "08-en-actual-screen-translation-overlay.png",
  "ios-screen-text": "09-en-actual-screen-translation-text.png",
  "ios-screen-setup": "04-en-screen-shortcut-setup.png",
  "ios-shortcuts": "06-en-shortcuts-text-speech.png",
  "ios-shortcuts-media": "07-en-shortcuts-screen-voice.png"
};
const macFeatures = {
  "mac-paragraphs": "01-mac-paragraphs.png",
  "mac-image": "02-mac-image-translation.png"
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
  const version = device === 'android' ? '0.7.0 / 0.5.0' : device === 'iphone' || device === 'mac' ? '1.6.0 / 1.3.1' : '1.3.1';
  document.querySelector('#version').textContent = version;
  if (device === 'android') copy.note = copy.androidNote;
  if (device === 'iphone') copy.note = copy.iosNote;
  if (device === 'mac') copy.note = copy.macNote;
  const screenNames = device === 'android' ? [...Object.keys(androidFeatures), 'voice', 'text', 'settings', 'models'] : device === 'mac'
    ? [...Object.keys(macFeatures), 'text', 'voice', 'online', 'models', 'languages']
    : ['voice', 'text', 'online', 'setup', 'languages'];
  if (device === 'iphone') screenNames.unshift(...Object.keys(iosFeatures));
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
    const feature = device === 'android' && Object.hasOwn(androidFeatures, name);
    const iosFeature = device === 'iphone' && Object.hasOwn(iosFeatures, name);
    const macFeature = device === 'mac' && Object.hasOwn(macFeatures, name);
    const [width, height] = feature ? [1080, 1920] : unfolded ? [2853, 2007] : devices[device];
    const caption = unfolded ? copy[name.replace('unfolded-', '')] + ' · ' + copy.inner : copy[name];
    figure.classList.toggle('unfolded', unfolded);
    const assetVersion = device === 'android' ? '0.5.0' : device === 'iphone' || device === 'mac' ? '1.3.1' : version;
    const assetIndex = device === 'android' ? index - Object.keys(androidFeatures).length + 1 : device === 'iphone' ? index - Object.keys(iosFeatures).length + 1 : device === 'mac' ? index - Object.keys(macFeatures).length + 1 : index + 1;
    const url = feature
      ? `../assets/screenshots/0.7.0/android/features/en/${androidFeatures[name]}`
      : iosFeature ? `../assets/screenshots/1.6.0/iphone/features/en/${iosFeatures[name]}`
      : macFeature ? `../assets/screenshots/1.6.0/mac/features/en/${macFeatures[name]}`
      : `../assets/screenshots/${assetVersion}/${device}/${lang}/0${assetIndex}-${name}.png`;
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
