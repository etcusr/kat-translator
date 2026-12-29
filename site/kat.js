'use strict';

// All paths are relative so the same files work under /kat-translator/ and offline.
const Kat = (() => {
  const page = document.body.dataset.page;
  const root = page === 'home' ? '' : '../';
  const labels = { en:'English', ru:'Русский', es:'Español', tr:'Türkçe' };
  const supported = lang => Object.hasOwn(labels, lang);
  const preference = new URLSearchParams(location.search).get('language');
  const browser = (navigator.languages || [navigator.language])
    .map(lang => lang.split('-')[0].toLowerCase()).find(supported);
  const lang = page === 'guide' ? document.documentElement.lang :
    supported(preference) ? preference : browser || 'en';
  document.documentElement.lang = lang;
  const strings = {
    en: ['Guide','Screenshots','Download Kat','Main menu','Language','Skip to content','Privacy','Support','Close','Previous','Next','Video guide','Enlarge','Back to Kat','Zoom out'],
    ru: ['Как пользоваться','Скриншоты','Скачать Kat','Главное меню','Язык','К содержанию','Конфиденциальность','Поддержка','Закрыть','Назад','Дальше','Видеогид','Увеличить','На главную','Уменьшить'],
    es: ['Cómo usar Kat','Capturas','Descargar Kat','Menú principal','Idioma','Ir al contenido','Privacidad','Ayuda','Cerrar','Anterior','Siguiente','Videoguía','Ampliar','Volver a Kat','Reducir'],
    tr: ['Nasıl kullanılır?','Ekran görüntüleri','Kat’ı indir','Ana menü','Dil','İçeriğe geç','Gizlilik','Destek','Kapat','Önceki','Sonraki','Video rehberi','Büyüt','Ana sayfa','Küçült']
  };
  const [guide, gallery, download, menu, language, skip, privacy, help, close, prev, next, video, zoom, back, shrink] = strings[lang];
  const url = {
    home: root + 'index.html?language=' + lang,
    guide: root + 'guide/' + (lang === 'en' ? 'index' : lang) + '.html',
    gallery: root + 'screenshots/index.html?language=' + lang,
    privacy: root + 'privacy/index.html?language=' + lang + (lang === 'ru' ? '#ru' : '#en'),
    repo: 'https://github.com/etcusr/kat-translator',
    film: root + 'assets/film/kat-' + lang + '.mp4'
  };
  url.download = (page === 'home' ? '' : url.home) + '#download';
  const art = {
    down:'<path d="M12 3v12m-5-5 5 5 5-5M4 16v4h16v-4"/>',
    arrow:'<path d="M4 12h16m-7-7 7 7-7 7"/>',
    external:'<path d="M5 19 19 5M6 5h13v13"/>',
    plus:'<path d="M12 4v16M4 12h16"/>',
    minus:'<path d="M4 12h16"/>',
    play:'<path stroke="none" fill="currentColor" d="M5 4Q5 2 7 3L21 11Q23 12 21 13L7 21Q5 22 5 20Z"/>',
    globe:'<circle cx="12" cy="12" r="9"/><ellipse cx="12" cy="12" rx="4" ry="9"/><path d="M3 12h18"/>',
    menu:'<path d="M3 8h18M3 16h18"/>',
    close:'<path d="m5 5 14 14m0-14L5 19"/>',
    expand:'<path d="M3 10V3h7m11 11v7h-7M3 3l7 7m4 4 7 7"/>',
    chevron:'<path d="m6 9 6 6 6-6"/>',
    phone:'<rect x="5.5" y="2" width="13" height="20" rx="3"/><path d="M10 19h4"/>',
    mac:'<path d="M4 17V5q0-1 1-1h14q1 0 1 1v12M2 17h20l-1 2H3z"/>',
    windows:'<path fill="currentColor" stroke="none" d="M2 2h9v9H2zm11 0h9v9h-9zM2 13h9v9H2zm11 0h9v9h-9z"/>',
    android:'<path d="M2 18a10 10 0 0 1 20 0ZM5 4l3 5m11-5-3 5M7 14h.1m9.8 0h.1"/>'
  };
  const icon = name => `<svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.85" stroke-linecap="round" stroke-linejoin="round">${art[name]}</svg>`;
  const link = (to, label) => `<a data-to="${to}" href="${url[to]}"${page === to ? ' aria-current="page"' : ''}>${label}</a>`;
  const brand = `<a class="brand" href="${url.home}" aria-label="Kat translator · ${back}"><img width="44" height="44" src="${root}assets/brand/kat-132.png" alt="">Kat <span>translator</span></a>`;
  const languages = Object.entries(labels).map(([code, name]) => {
    const target = new URL(location.href);
    if (page === 'guide') {
      target.pathname = target.pathname.replace(/[^/]*$/, (code === 'en' ? 'index' : code) + '.html');
      target.searchParams.delete('language');
    }
    else target.searchParams.set('language', code);
    return `<a data-language="${code}" href="${target.href}" lang="${code}" hreflang="${code}"${lang === code ? ' aria-current="true"' : ''}>${name}</a>`;
  }).join('');
  document.querySelector('.skip').textContent = skip;
  const header = document.querySelector('.site-head');
  header.innerHTML = `${brand}
    <nav id="nav" aria-label="${menu}">${link('guide',guide)}${link('gallery',gallery)}
      ${link('repo','GitHub '+icon('external'))}${page !== 'home' ? link('download',download) : ''}
    </nav>
    <details class="locale">
      <summary aria-label="${language} · ${labels[lang]}">${icon('globe')}${lang.toUpperCase()}${icon('chevron')}</summary>
      <div>${languages}</div>
    </details>
    <button class="burger" aria-controls="nav" aria-label="${menu}" aria-expanded="false">${icon('menu')}</button>`;
  const burger = header.querySelector('.burger');
  const picker = header.querySelector('.locale');
  function openMenu(on) {
    burger.setAttribute('aria-expanded', String(on));
    burger.innerHTML = icon(on ? 'close' : 'menu');
    header.classList.toggle('open', on);
  }
  burger.onclick = () => openMenu(!header.classList.contains('open'));
  picker.ontoggle = () => {
    if (!picker.open) return;
    openMenu(false);
    picker.querySelectorAll('a').forEach(a => {
      const target = new URL(a.href);
      target.hash = page === 'privacy' ? (a.dataset.language === 'ru' ? 'ru' : 'en') : location.hash;
      const active = document.querySelector('[data-platform][aria-pressed="true"]');
      if (active) target.searchParams.set('platform', active.dataset.platform);
      a.href = target;
    });
  };
  document.addEventListener('click', e => {
    if (!picker.contains(e.target)) picker.open = false;
    if (header.classList.contains('open') && !e.composedPath().includes(burger)) openMenu(false);
  });
  document.addEventListener('keydown', e => {
    if (e.key !== 'Escape') return;
    if (picker.open) { picker.open = false; picker.querySelector('summary').focus(); }
    else if (header.classList.contains('open')) { openMenu(false); burger.focus(); }
  });
  document.querySelector('.site-foot').innerHTML = `
    <div class="foot-top">${brand}<nav>${link('guide',guide)}${link('gallery',gallery)}
    ${link('privacy',privacy)}<a href="mailto:katlabs.dev@gmail.com">${help}</a>${link('repo','GitHub '+icon('external'))}</nav></div>`;
  document.querySelectorAll('[data-icon]').forEach(node => node.innerHTML = icon(node.dataset.icon));
  document.querySelectorAll('[data-to]').forEach(node => node.href = url[node.dataset.to] + (node.dataset.suffix || ''));
  const asset = id => root + 'assets/tour/' + id.replace('@',lang) + '.webp';
  const poster = url.film.replace('.mp4','.webp');
  const dialog = document.createElement('dialog');
  document.body.append(dialog);
  const exit = `<button class="round exit" aria-label="${close}" autofocus>${icon('close')}</button>`;
  function show(content, label, cls) {
    dialog.className = cls;
    dialog.setAttribute('aria-label',label);
    dialog.innerHTML = exit + content;
    dialog.querySelector('.exit').onclick = () => dialog.close();
    dialog.showModal();
  }
  dialog.onclick = e => { if (e.target === dialog) dialog.close(); };
  dialog.onclose = () => {
    if (dialog.open) return;
    const player = dialog.querySelector('video');
    if (player) {
      player.pause();
      player.removeAttribute('src');
      player.load();
    }
    dialog.replaceChildren();
    dialog.onkeydown = null;
  };
  function play(start = 0, clip = null) {
    const portrait = !clip && matchMedia('(orientation: portrait) and (max-width: 860px)').matches;
    const src = clip ? clip.src : portrait ? root + 'assets/film/portrait-' + lang + '.mp4' : url.film;
    const label = clip ? clip.title : video;
    show('<video id="kat-demo" controls playsinline preload="metadata"></video>', label,
      clip ? 'player demo-player' : portrait ? 'player portrait' : 'player');
    const movie = dialog.querySelector('video');
    movie.setAttribute('aria-label', label);
    if (clip) movie.style.setProperty('--ratio', clip.width / clip.height);
    else movie.poster = src.replace('.mp4', '.webp');
    movie.src = src;
    if (start) movie.currentTime = start;
    movie.play().catch(() => { /* Keep the native play button available. */ });
  }
  document.querySelectorAll('[data-play]').forEach(el => {
    el.href = url.film + (el.dataset.play ? '#t=' + el.dataset.play : '');
    el.onclick = e => {
      if (e.ctrlKey || e.metaKey || e.shiftKey || e.altKey) return;
      e.preventDefault();
      play(Number(el.dataset.play));
    };
  });
  function lightbox(items, index) {
    show(`<div class="viewport"><img alt=""></div>
      <div class="photo-tools"><button class="round prev" aria-label="${prev}">${icon('arrow')}</button>
      <span aria-live="polite"></span><button class="round next" aria-label="${next}">${icon('arrow')}</button>
      <button class="round zoom"></button></div>`,gallery,'viewer');
    const view = dialog.querySelector('.viewport');
    const img = view.firstElementChild;
    const size = dialog.querySelector('.zoom');
    function magnify(on) {
      view.classList.toggle('magnified',on);
      size.setAttribute('aria-label', on ? shrink : zoom);
      size.innerHTML = icon(on ? 'minus' : 'plus');
    }
    function step(by) {
      magnify(false);
      index = (index + by + items.length) % items.length;
      const item = items[index];
      img.alt = item.title;
      img.src = item.src || asset(item.id);
      dialog.querySelector('span').textContent = (index + 1) + ' / ' + items.length + ' · ' + item.title;
    }
    dialog.querySelector('.prev').onclick = () => step(-1);
    dialog.querySelector('.next').onclick = () => step(1);
    img.onclick = size.onclick = () => magnify(!view.classList.contains('magnified'));
    dialog.onkeydown = e => {
      if (e.key === 'ArrowLeft') step(-1);
      if (e.key === 'ArrowRight') step(1);
    };
    let swipe;
    view.ontouchstart = e => { swipe = e.touches.length === 1 ? e.touches[0] : null; };
    view.ontouchend = e => {
      if (!swipe || view.classList.contains('magnified')) return;
      const dx = swipe.clientX - e.changedTouches[0].clientX;
      if (Math.abs(dx) > 55 && Math.abs(dx) > Math.abs(swipe.clientY - e.changedTouches[0].clientY)) step(Math.sign(dx));
    };
    step(0);
  }
  return { root, lang, url, asset, icon, poster, play, lightbox, zoom, download, gallery, guide, video };
})();
