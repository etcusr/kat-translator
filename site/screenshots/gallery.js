'use strict';

const grid = document.getElementById('gallery');
document.querySelector('h1').textContent = Kat.gallery;
document.querySelector('.gallery-head .link span').textContent = Kat.guide;

KatMedia.mount((device, name, items) => {
  document.title = Kat.gallery + ' · ' + name + ' · Kat translator';
  grid.dataset.device = device;
  grid.replaceChildren(...items.map((item, index) => {
    const shot = KatMedia.screenshot(items, index, index >= 3);
    shot.id = item.key;
    return shot;
  }));

  const key = location.hash.slice(1);
  const old = {
    languages:'start', online:'settings', setup:'settings', text:'result', voice:'result',
    type:'keys', shortcuts:'screen', 'ios-screen':'screen', 'mac-image':'image',
    'quick-entry':'dictation', 'unfolded-voice':'open'
  };
  const target = document.getElementById(key) || document.getElementById(old[key]);
  if (target) target.scrollIntoView();
});
