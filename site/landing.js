'use strict';

const translations = {
  "en": {
    "title": "Offline",
    "accent": "translator",
    "description": "Translate speech, text and photos on your device. Download your languages before you leave.",
    "download": "Download Kat",
    "platform": "iPhone, iPad, Mac and Android",
    "withWindows": "iPhone, iPad, Mac, Android and Windows",
    "windowsBuild": "Windows build",
    "windowsNote": "This preview installer has no Windows code signature. Windows may show an unknown publisher warning or block installation.",
    "inside": "Kat in action",
    "gallery": "All screenshots",
    "mac": "Mac · Direct",
    "verify": "Release notes and SHA-256",
    "hint": "On first launch, choose two languages. Kat shows how much you need to download for offline use.",
    "faq": "Before you go",
    "questions": [
      [
        "What works without internet?",
        "Once the required files are on your device, you can translate speech, text and images in Offline mode. Download a voice for each language you want to hear."
      ],
      [
        "Do I need a ChatGPT account?",
        "Only for online translation. With your permission, Auto and Online can send text or an entire image to OpenAI. In Online mode, sending a speech transcript requires separate permission. Audio stays on the device."
      ],
      [
        "Do I need to download a large model?",
        "It depends on your languages. VoxNexus covers 31 languages and comes with the Android APK. The optional Index 9B model supports more languages on compatible devices. Check the download size in Quick setup."
      ],
      [
        "Which Mac version should I choose?",
        "The App Store version translates selected text through Services. Choose Direct if you want quick input with ⌥1 and screen capture with ⌥2. Direct requires Apple silicon and macOS 27 or later."
      ]
    ]
  },
  "ru": {
    "title": "Переводчик",
    "accent": "без интернета",
    "description": "Переводите речь, текст и фотографии прямо на устройстве. Скачайте нужные языки до поездки.",
    "download": "Скачать Kat",
    "platform": "iPhone, iPad, Mac и Android",
    "withWindows": "iPhone, iPad, Mac, Android и Windows",
    "windowsBuild": "Windows, сборка",
    "windowsNote": "Установщик тестовой версии пока без цифровой подписи Windows. Система может показать предупреждение о неизвестном издателе или заблокировать установку.",
    "inside": "Kat в действии",
    "gallery": "Все скриншоты",
    "mac": "Mac · С сайта",
    "verify": "Что нового и SHA-256",
    "hint": "При первом запуске выберите два языка. Kat покажет, сколько нужно скачать для работы без интернета.",
    "faq": "Перед поездкой",
    "questions": [
      [
        "Что работает без интернета?",
        "После загрузки нужных файлов выберите «Офлайн». Можно переводить речь, текст и надписи на снимках. Если хотите слушать перевод, заранее скачайте голос для нужного языка."
      ],
      [
        "Нужен ли аккаунт ChatGPT?",
        "Только для онлайн-перевода. В режимах «Авто» и «Онлайн» с вашего согласия текст или целое изображение могут отправляться в OpenAI. В режиме «Онлайн» для отправки расшифровки речи Kat отдельно спросит разрешение. Звук остаётся на устройстве."
      ],
      [
        "Придётся скачивать несколько гигабайт?",
        "Зависит от языков. VoxNexus поддерживает 31 язык и уже входит в APK для Android. Если нужны другие языки, на совместимых устройствах можно дополнительно скачать Index 9B. Точный размер загрузки виден в «Быстрой настройке»."
      ],
      [
        "Какую версию выбрать для Mac?",
        "В версии из App Store выделенный текст переводится через меню «Службы». Если хотите открывать быстрый ввод по ⌥1 и переводить область экрана по ⌥2, скачайте Kat с сайта. Для этой версии нужен Mac с чипом Apple и macOS 27 или новее."
      ]
    ]
  },
  "es": {
    "title": "Traductor",
    "accent": "sin conexión",
    "description": "Traduce voz, texto y fotos en tu dispositivo. Descarga los idiomas que necesites antes de viajar.",
    "download": "Descargar Kat",
    "platform": "iPhone, iPad, Mac y Android",
    "withWindows": "iPhone, iPad, Mac, Android y Windows",
    "windowsBuild": "Windows, compilación",
    "windowsNote": "El instalador de esta versión preliminar no tiene firma digital de Windows. El sistema puede avisar de un editor desconocido o bloquear la instalación.",
    "inside": "Kat en acción",
    "gallery": "Ver las capturas",
    "mac": "Mac · Descarga directa",
    "verify": "Novedades y SHA-256",
    "hint": "Elige dos idiomas al abrir Kat por primera vez. Verás cuánto necesitas descargar para traducir sin conexión.",
    "faq": "Antes de viajar",
    "questions": [
      [
        "¿Qué funciona sin conexión?",
        "Tras descargar los archivos, elige «Sin conexión» para traducir voz, texto e imágenes. Descarga una voz para cada idioma que quieras escuchar."
      ],
      [
        "¿Necesito una cuenta de ChatGPT?",
        "Solo para traducir en línea. Con tu permiso, los modos Auto y En línea pueden enviar texto o una imagen completa a OpenAI. En línea, Kat pide permiso por separado para enviar la transcripción. El audio se queda en tu dispositivo."
      ],
      [
        "¿Cuánto tengo que descargar?",
        "Depende de los idiomas. VoxNexus admite 31 idiomas y viene en el APK de Android. En dispositivos compatibles, el modelo opcional Index 9B admite más idiomas. Consulta el tamaño en la configuración rápida."
      ],
      [
        "¿Qué versión para Mac elijo?",
        "La versión del App Store traduce texto seleccionado desde Servicios. La descarga directa ofrece entrada rápida con ⌥1 y traducción de pantalla con ⌥2. Requiere un Mac con chip de Apple y macOS 27 o posterior."
      ]
    ]
  },
  "tr": {
    "title": "Çevrimdışı",
    "accent": "çevirmen",
    "description": "Konuşmaları, metinleri ve fotoğrafları cihazınızda çevirin. Yola çıkmadan önce gerekli dilleri indirin.",
    "download": "Kat’ı indir",
    "platform": "iPhone, iPad, Mac ve Android",
    "withWindows": "iPhone, iPad, Mac, Android ve Windows",
    "windowsBuild": "Windows derlemesi",
    "windowsNote": "Bu önizleme sürümünün yükleyicisinde Windows kod imzası yoktur. Windows bilinmeyen yayımcı uyarısı gösterebilir veya kurulumu engelleyebilir.",
    "inside": "Kat nasıl çalışır?",
    "gallery": "Tüm ekran görüntüleri",
    "mac": "Mac · Doğrudan indir",
    "verify": "Sürüm notları ve SHA-256",
    "hint": "İlk açılışta iki dil seçin. Kat, çevrimdışı kullanım için ne kadar veri indirmeniz gerektiğini gösterir.",
    "faq": "Yola çıkmadan önce",
    "questions": [
      [
        "İnternet olmadan neler yapabilirim?",
        "Dosyaları indirdikten sonra Çevrimdışı modunda konuşmaları, metinleri ve resimleri çevirebilirsiniz. Çeviriyi dinlemek istediğiniz diller için ses indirin."
      ],
      [
        "ChatGPT hesabı gerekli mi?",
        "Yalnızca çevrimiçi çeviri için. Otomatik ve Çevrimiçi modları izninizle metni veya görselin tamamını OpenAI’a gönderebilir. Çevrimiçi modda konuşma dökümünü göndermek için ayrıca izin gerekir. Ses cihazda kalır."
      ],
      [
        "Ne kadar veri indirmem gerekiyor?",
        "Seçtiğiniz dillere bağlı. Android APK’sına dahil olan VoxNexus 31 dili destekler. Uyumlu cihazlarda daha fazla dil için Index 9B’yi indirebilirsiniz. İndirme boyutunu Hızlı kurulum bölümünde görebilirsiniz."
      ],
      [
        "Hangi Mac sürümünü seçmeliyim?",
        "App Store sürümünde seçili metni Servisler menüsünden çevirebilirsiniz. ⌥1 ile hızlı giriş ve ⌥2 ile ekran çevirisi için siteden indirin. Bu sürüm Apple çipli bir Mac ve macOS 27 veya üstünü gerektirir."
      ]
    ]
  }
};

const copy = translations[Kat.lang];
document.title = 'Kat translator — ' + copy.title + ' ' + copy.accent;
document.querySelector('[name=description]').content = copy.description;
document.querySelectorAll('[data-word]').forEach(node => node.textContent = copy[node.dataset.word]);
if (document.querySelector('#windows')) document.querySelector('.platforms span').textContent = copy.withWindows;
document.querySelectorAll('.faq details').forEach((item,i) => {
  item.querySelector('summary span').textContent = copy.questions[i][0];
  item.querySelector('p').textContent = copy.questions[i][1];
});

// A decorative voice trace. The bars stay in place as speech-shaped
// pulses move along them, so even quiet passages keep a steady baseline.
function voiceWave(canvas) {
  const ctx = canvas.getContext('2d');
  if (!ctx || !window.ResizeObserver || !window.IntersectionObserver) return;
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  const player = document.getElementById('inline-player');
  const dialog = document.querySelector('dialog');
  let width, height, step, frame, last;
  let visible = false, time = 0;

  function paint() {
    ctx.clearRect(0, 0, width, height);
    const mid = height / 2;
    const rhythm = .92 + .08 * Math.cos(11 * time) + .05 * Math.sin(17 * time);
    ctx.beginPath();
    for (let x = step / 2; x < width; x += step) {
      const phase = x / step * .46 - time * 4.7;
      const phrase = .53 + .24 * Math.sin(phase * .52 + 1.3) + .17 * Math.cos(.79 * phase - .9);
      const pulse = .55 + .45 * Math.sin(phase * 1.31 + .65 * Math.cos(phase * .85));
      const detail = .83 + .11 * Math.sin(2.65 * phase + time) + .06 * Math.cos(5.8 * phase);
      const edge = Math.min(1, x / (step * 9), (width - x) / (step * 5));
      const taper = edge * edge * (3 - 2 * edge);
      const h = Math.max(.25, mid * rhythm * phrase * pulse * detail * taper);
      ctx.moveTo(x, mid - h);
      ctx.lineTo(x, mid + h);
    }
    ctx.lineWidth = step * .51;
    ctx.globalAlpha = .9;
    ctx.stroke();
    // A very light second stroke softens the edges without a blur filter.
    ctx.lineWidth = step * 1.6;
    ctx.globalAlpha = .034;
    ctx.stroke();
  }

  function tick(now) {
    frame = requestAnimationFrame(tick);
    if (last && now - last < 15) return;
    if (last) time += Math.min(50, now - last) / 1000;
    last = now;
    paint();
  }

  function update() {
    const active = visible && !document.hidden && !reduced.matches && player.hidden && !dialog.open;
    if (active && !frame) frame = requestAnimationFrame(tick);
    if (!active && frame) {
      cancelAnimationFrame(frame);
      frame = last = 0;
    }
  }

  function resize() {
    width = canvas.clientWidth;
    height = canvas.clientHeight;
    const scale = Math.min(2, devicePixelRatio);
    canvas.width = Math.round(width * scale);
    canvas.height = Math.round(height * scale);
    ctx.scale(scale, scale);
    step = Math.min(8, Math.max(4, width / 121));
    const signal = getComputedStyle(canvas).getPropertyValue('--signal');
    const ink = ctx.createLinearGradient(0, 0, 0, height);
    ink.addColorStop(0, '#67c884');
    ink.addColorStop(.46, signal);
    ink.addColorStop(.54, signal);
    ink.addColorStop(1, '#67c884');
    ctx.strokeStyle = ink;
    ctx.lineCap = 'round';
    paint();
  }

  new ResizeObserver(resize).observe(canvas);
  new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting;
    update();
  }).observe(canvas);
  const observer = new MutationObserver(update);
  observer.observe(player, { attributeFilter: ['hidden'] });
  observer.observe(dialog, { attributeFilter: ['open'] });
  reduced.addEventListener('change', update);
  document.addEventListener('visibilitychange', update);
}

KatMedia.mount((device, name, items, movie) => {
  const phones = device === 'android' || device === 'iphone';
  document.querySelector('.watch').replaceWith(KatMedia.watch(movie, name, 'watch'));
  const hero = document.querySelector('.screens');
  hero.dataset.device = device;
  const front = hero.querySelector('.front');
  const rear = hero.querySelector('.rear');
  const main = device === 'windows' ? items[1] : items[0];
  Object.assign(front, { src: main.src, width: main.width, height: main.height });
  if (phones) Object.assign(rear, { src: items[1].src, width: items[1].width, height: items[1].height });
  else rear.removeAttribute('src');

  const examples = document.querySelector('.examples');
  examples.dataset.device = device;
  // Keep the original and the translation readable at thumbnail size.
  const detail = device === 'iphone' ? 'text' : 'result';
  const indices = phones ? [0, items.findIndex(item => item.key === detail)] : [0];
  examples.replaceChildren(...indices.map(index => KatMedia.screenshot(items, index, true)));
});

voiceWave(document.querySelector('.sound'));
