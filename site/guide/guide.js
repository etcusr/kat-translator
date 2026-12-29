'use strict';

const guideVideo = document.querySelector('.showreel');
if (matchMedia('(orientation: portrait) and (max-width: 860px)').matches) {
  const film = '../assets/film/portrait-' + Kat.lang;
  guideVideo.width = 810;
  guideVideo.height = 1440;
  guideVideo.poster = film + '.webp';
  guideVideo.src = film + '.mp4';
}

// Cover the poster with a real button so a tap anywhere starts the guide.
const frame = document.createElement('div');
frame.className = 'guide-film';
guideVideo.replaceWith(frame);
const start = document.createElement('button');
start.setAttribute('aria-label', Kat.video);
start.innerHTML = '<span class="play">' + Kat.icon('play') + '</span><time datetime="PT44S">0:44</time>';
frame.append(guideVideo, start);
guideVideo.controls = false;
start.onclick = () => {
  start.remove();
  guideVideo.controls = true;
  guideVideo.play().catch(() => { /* Keep native controls available. */ });
  guideVideo.focus({ preventScroll: true });
  const bounds = guideVideo.getBoundingClientRect();
  if (bounds.top < 0 || bounds.bottom > innerHeight) guideVideo.scrollIntoView({ block: 'center' });
};

const examples = Array.from(document.querySelectorAll('.illustration'));
const illustrations = examples.map(el => {
  const img = el.querySelector('img');
  return { src: img.getAttribute('src'), title: img.alt };
});
examples.forEach((button, i) => {
  button.setAttribute('aria-label', Kat.zoom + ' · ' + illustrations[i].title);
  button.onclick = () => Kat.lightbox(illustrations, i);
});

const links = [...document.querySelectorAll('.topics a')];
const topics = links.map(a => document.querySelector(a.hash));
function markSection() {
  const pos = window.innerHeight * .42;
  const atEnd = window.scrollY + window.innerHeight >= document.documentElement.scrollHeight - 1;
  const current = atEnd ? topics.length - 1 : topics.findLastIndex(section => section.getBoundingClientRect().top <= pos);
  links.forEach((link, index) => {
    if (index === current) link.setAttribute('aria-current', 'location');
    else link.removeAttribute('aria-current');
  });
}
window.addEventListener('scroll', markSection, {passive:true});
window.addEventListener('resize', markSection);
markSection();
