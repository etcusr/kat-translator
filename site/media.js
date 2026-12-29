'use strict';

// The home page and the full gallery share the same ordered set of captures.
const KatMedia = (() => {
  const { lang, root, icon } = Kat;
  const local = (en, ru, es, tr) => ({ en, ru, es, tr })[lang];
  const ui = lang === 'ru' ? 'ru' : 'en';
  const fallback = ui === lang ? '' : ' · EN';
  const names = { iphone:'iPhone', ipad:'iPad', 'iphone-duo':'iPhone Duo', android:'Android', mac:'Mac', windows:'Windows' };
  const labels = {
    voice: local('Voice translation','Голосовой перевод','Traducción de voz','Sesli çeviri'),
    text: local('Text translation','Перевод текста','Traducción de texto','Metin çevirisi'),
    screen: local('Text from a screenshot','Текст со снимка экрана','Texto de una captura','Ekran görüntüsündeki metin'),
    open: local('Voice on the inner screen','Голос на внутреннем экране','Voz en la pantalla interior','İç ekranda sesli çeviri'),
    start: local('Language pair','Выбор языков','Par de idiomas','Dil çifti'),
    settings: local('Settings','Настройки','Ajustes','Ayarlar'),
    result: local('Original and translation','Оригинал и перевод','Original y traducción','Özgün metin ve çeviri'),
    chat: local('Review a reply','Проверка ответа в чате','Revisar la respuesta','Yanıtı kontrol etme'),
    keys: local('Reply ready to send','Ответ в поле сообщения','Respuesta lista para enviar','Gönderime hazır yanıt'),
    image: local('Translated sign','Перевод вывески','Cartel traducido','Tabela çevirisi'),
    camera: local('Photo translation','Перевод на фото','Traducción de fotos','Fotoğraf çevirisi'),
    dictation: local('Dictation in Quick Input','Диктовка в быстром окне','Dictado en Entrada rápida','Hızlı girişte dikte'),
    quick: local('Quick Input','Быстрый ввод','Entrada rápida','Hızlı giriş'),
    expanded: local('Full-screen translation','Перевод на весь экран','Traducción a pantalla completa','Tam ekran çeviri'),
    window: local('Text in the main window','Текст в главном окне','Texto en la ventana principal','Ana pencerede metin')
  };
  const descriptions = {
    iphone: local('Ask a question. Check what Kat heard and read the translation.',
      'Задайте вопрос вслух. Проверьте, как Kat распознал речь, и прочитайте перевод.',
      'Haz una pregunta en voz alta. Revisa la transcripción y lee la traducción.',
      'Sesli bir soru sorun. Metni kontrol edin ve çeviriyi okuyun.'),
    ipad: local('Paste a message and tap Translate. Both versions stay on screen.',
      'Вставьте сообщение и нажмите «Перевести». Оригинал останется над переводом.',
      'Pega un mensaje y pulsa Traducir. El original se queda encima de la traducción.',
      'Mesajı yapıştırıp Çevir’e dokunun. Özgün metin çevirinin üstünde kalır.'),
    'iphone-duo': local('Open the phone to read the translation and transcript together on the inner screen.',
      'Разверните телефон. На внутреннем экране видны и перевод, и расшифровка вопроса.',
      'Abre el teléfono para ver la traducción y la transcripción en la pantalla interior.',
      'Telefonu açarak çeviriyi ve konuşma metnini iç ekranda birlikte görün.'),
    android: local('Dictate or type a reply with the Kat keyboard. Review the translation before inserting it into your chat.',
      'Продиктуйте или наберите ответ на клавиатуре Kat. Проверьте перевод и вставьте его в чат.',
      'Dicta o escribe con el teclado de Kat. Revisa la traducción antes de insertarla en el chat.',
      'Kat klavyesinde yanıtı söyleyin veya yazın. Sohbete eklemeden önce çeviriyi kontrol edin.'),
    mac: local('In Kat Direct, press ⌥1 for selected text or Quick Input. Use ⌥2 to translate a screen area.',
      'В Kat Direct нажмите ⌥1 для перевода выделенного текста или диктовки. Нажмите ⌥2 и выделите область экрана для перевода.',
      'En Kat Direct, usa ⌥1 para traducir la selección o dictar. Pulsa ⌥2 para traducir una zona de la pantalla.',
      'Kat Direct’te seçili metni çevirmek veya dikte etmek için ⌥1, ekranın bir bölümünü çevirmek için ⌥2 tuşlarına basın.'),
    windows: local('Select text in a supported app and press Alt+1. Copy the translation from Quick Input.',
      'В совместимом приложении выделите фразу и нажмите Alt+1. Скопируйте перевод из быстрого окна.',
      'Selecciona texto en una aplicación compatible y pulsa Alt+1. Copia la traducción desde Entrada rápida.',
      'Desteklenen bir uygulamada metni seçip Alt+1’e basın. Çeviriyi Hızlı giriş’ten kopyalayın.')
  };

  function captures(device) {
    function photo(key, src, width, height, suffix = '') {
      return { key, src, width, height, title: labels[key] + suffix };
    }
    const tour = (key, w, h) => photo(key, Kat.asset(device + '-@-' + key), w, h);
    const shot = (key, file, w, h) => photo(key, root + 'assets/readme/' + ui + '-' + file + '.png?v=voice1', w, h, fallback);
    switch (device) {
      case 'iphone':
        return [tour('voice',922,2005), tour('text',922,2005),
          photo('screen', Kat.asset('iphone-screen') + '?v=2',922,2005, lang === 'en' ? '' : ' · EN'),
          tour('start',922,2005), tour('settings',922,2005)];
      case 'ipad':
        return ['text','voice','start','settings'].map(key => tour(key,1472,2136));
      case 'iphone-duo':
        return [tour('open',1300,915), tour('start',1140,1659), tour('settings',1140,1659)];
      case 'android':
        return [shot('chat','chat',1080,2400), shot('keys','keys',1080,2400),
          shot('camera','after',1080,2400), shot('result','text',1080,2400),
          photo('expanded', Kat.asset('android-@-expanded'),922,2049, lang === 'en' ? ' · RU' : ''),
          tour('settings',922,2049)];
      case 'mac':
        return [shot('image','mac-image',2872,1798), shot('dictation','mac',1080,780),
          tour('text',1920,1191), tour('voice',1920,1191), tour('quick',1160,480)];
      case 'windows':
        return [shot('quick','quick',1080,860), shot('window','windows',2080,1614)];
    }
  }

  const dictate = local('Dictate a chat reply','Диктовка в чате','Dictar en el chat','Sohbette dikte');
  function clip(title, path, seconds, width, height) {
    return { title, src: root + 'assets/' + path, seconds, width, height };
  }
  const clips = {
    iphone: [clip(labels.voice, 'demos/kat-iphone-' + lang + '.mp4', 8, 960,1840)],
    'iphone-duo': [clip(labels.open, 'demos/kat-iphone-duo-' + lang + '.mp4', 8, 1440,1080)],
    ipad: [clip(labels.text, 'demos/kat-ipad-' + lang + '.mp4', 8, 1200,1600)],
    android: [
      clip(dictate + fallback, 'readme/kat-android-dictation-' + ui + '.mp4', 9, 1080,1728),
      clip(local('Translate a draft','Перевод черновика','Traducir un borrador','Taslak çevirisi') + fallback,
        'readme/kat-keyboard' + (ui === 'ru' ? '-ru' : '') + '.mp4', 8, 1080,2400)
    ],
    mac: [
      clip(local('Shortcuts and dictation','Шорткаты и диктовка','Atajos y dictado','Kestirmeler ve dikte') + fallback,
        'readme/kat-mac-' + ui + '.mp4?v=2', 18, 1920,1080),
      clip(dictate + fallback, 'readme/kat-mac-chat-' + ui + '.mp4', 11, 1920,1080)
    ],
    windows: [clip(local('Selection · Alt+1','Выделение и Alt+1','Selección · Alt+1','Seçim · Alt+1') + fallback,
      'demos/kat-windows-' + ui + '.mp4', 8, 1280,1080)]
  };

  // One player per page. Release the old source on close or device change.
  const slot = document.getElementById('inline-player');
  let active;
  function dismiss(restore = false) {
    if (!active) return;
    const { player, control } = active;
    player.pause();
    player.removeAttribute('src');
    player.load();
    control.removeAttribute('aria-current');
    slot.hidden = true;
    slot.replaceChildren();
    active = null;
    if (restore) control.focus({ preventScroll: true });
  }
  function play(movie) {
    if (active?.movie !== movie) {
      dismiss();
      const control = document.querySelector('.clip[data-src="' + movie.src + '"]');
      const player = document.createElement('video');
      player.controls = true;
      player.playsInline = true;
      player.setAttribute('aria-label', movie.title);
      player.width = movie.width;
      player.height = movie.height;
      player.src = movie.src;

      const title = document.createElement('strong');
      title.textContent = movie.title;
      const close = document.createElement('button');
      close.className = 'round';
      close.setAttribute('aria-label', Kat.close);
      close.innerHTML = icon('close');
      close.onclick = () => dismiss(true);
      const bar = document.createElement('div');
      bar.append(title, close);
      slot.style.setProperty('--ratio', movie.width / movie.height);
      slot.replaceChildren(bar, player);
      slot.hidden = false;
      control.setAttribute('aria-current','true');
      active = { movie, player, control };
    }
    const { player } = active;
    if (player.ended) player.currentTime = 0;
    player.play().catch(() => { /* The built-in controls still work. */ });
    player.focus({ preventScroll: true });
    const bounds = slot.getBoundingClientRect();
    if (bounds.top < 0 || bounds.bottom > innerHeight) slot.scrollIntoView({ block: 'center' });
  }
  slot.onkeydown = event => {
    if (event.key === 'Escape' && !document.fullscreenElement) dismiss(true);
  };

  function watch(movie, title = movie.title, className = 'clip') {
    const button = document.createElement('button');
    button.className = className;
    button.dataset.src = movie.src;
    button.setAttribute('aria-controls',slot.id);
    button.innerHTML = '<span class="play">' + icon('play') + '</span><span>' + title + '</span>' +
      '<time datetime="PT' + movie.seconds + 'S">0:' + String(movie.seconds).padStart(2,'0') + '</time>';
    button.onclick = () => play(movie);
    return button;
  }

  function screenshot(items, index, lazy = false) {
    const item = items[index];
    const button = document.createElement('button');
    button.className = 'shot';
    button.setAttribute('aria-label', Kat.zoom + ' · ' + item.title);
    button.setAttribute('aria-haspopup','dialog');
    button.innerHTML = '<span class="still"><img width="' + item.width + '" height="' + item.height +
      '" alt="' + item.title + '" loading="' + (lazy ? 'lazy' : 'eager') + '" src="' + item.src + '"></span>' +
      '<span class="shot-label">' + item.title + icon('expand') + '</span>';
    button.onclick = () => Kat.lightbox(items, index);
    return button;
  }

  function preferred() {
    const ua = navigator.userAgent;
    if (/Android/.test(ua)) return 'android';
    if (/Windows/.test(ua)) return 'windows';
    if (/iPad/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1)) return 'ipad';
    if (/Macintosh/.test(ua)) return 'mac';
    return 'iphone';
  }
  function mount(render) {
    const group = document.getElementById('platform');
    group.setAttribute('aria-label',local('Device','Устройство','Dispositivo','Cihaz'));
    const tabs = Object.entries(names).map(([key,name]) => {
      const button = document.createElement('button');
      button.dataset.platform = key;
      button.textContent = name;
      button.onclick = () => {
        if (button.getAttribute('aria-pressed') === 'true') return;
        const top = group.getBoundingClientRect().top;
        const url = new URL(location.href);
        url.searchParams.set('language', lang);
        url.searchParams.set('platform', key);
        url.hash = document.body.dataset.page === 'home' ? 'demo' : '';
        try { history.pushState(null, '', url); }
        catch { location.assign(url); return; }
        update();
        // Keep the switcher under the pointer when the hero changes aspect ratio.
        const delta = group.getBoundingClientRect().top - top;
        if (Math.abs(delta) > 1) window.scrollBy(0, delta);
      };
      return button;
    });
    group.replaceChildren(...tabs);
    function update() {
      dismiss();
      const requested = new URLSearchParams(location.search).get('platform');
      const key = requested === 'macos-preview' ? 'mac' : requested;
      const device = Object.hasOwn(names,key) ? key : preferred();
      tabs.forEach(tab => tab.setAttribute('aria-pressed',String(tab.dataset.platform === device)));
      const galleryUrl = Kat.url.gallery + '&platform=' + device;
      document.querySelectorAll('a[data-to="gallery"]').forEach(link => link.href = galleryUrl);
      document.getElementById('status').textContent = descriptions[device];
      document.querySelector('.clips').replaceChildren(...clips[device].map(movie => watch(movie)));
      render(device, names[device], captures(device), clips[device][0]);
    }
    window.addEventListener('popstate', update);
    update();
  }
  return { mount, screenshot, watch };
})();
