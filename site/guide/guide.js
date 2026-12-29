'use strict';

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
