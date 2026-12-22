// Mobile menu and FAQ accordion.
const root = document.documentElement;
const menuBtn = document.getElementById('menuBtn');

const downloadLinks = [...document.querySelectorAll(
  '.btn-mac, .foot-btn, .gnav-icons a[aria-label="Download Glide"], .gnav-list a'
)].filter(link =>
  link.matches('.btn-mac, .foot-btn, .gnav-icons a[aria-label="Download Glide"]') ||
  link.textContent.trim() === 'Download for Mac'
);
if (downloadLinks.length) {
  fetch('https://api.github.com/repos/heyglide/glide/releases/latest', {
    headers: { Accept: 'application/vnd.github+json' }
  })
    .then(response => {
      if (!response.ok) throw new Error(`GitHub returned ${response.status}`);
      return response.json();
    })
    .then(release => {
      const dmg = release.assets.find(asset => asset.name.endsWith('.dmg'));
      if (!dmg) throw new Error('The latest release has no DMG asset');
      downloadLinks.forEach(link => { link.href = dmg.browser_download_url; });
    })
    .catch(error => {
      console.error('Could not resolve the latest Glide DMG', error);
      downloadLinks.forEach(link => { link.href = 'https://github.com/heyglide/glide/releases/latest'; });
    });
}

function setMenu(open) {
  root.classList.toggle('menu-open', open);
  menuBtn.setAttribute('aria-expanded', open);
  menuBtn.setAttribute('aria-label', open ? 'Close' : 'Menu');
}
menuBtn.addEventListener('click', () => setMenu(!root.classList.contains('menu-open')));
document.getElementById('gnavList').addEventListener('click', e => { if (e.target.closest('a')) setMenu(false); });
document.addEventListener('keydown', e => { if (e.key === 'Escape' && root.classList.contains('menu-open')) { setMenu(false); menuBtn.focus(); } });

// Nav flyouts (apple.com): hover or focus a top item and its panel drops under the bar; the page behind blurs.
const gnav = document.getElementById('gnav');
const flyBg = gnav.querySelector('.gnav-flybg');
const wide = matchMedia('(min-width: 834px) and (hover: hover)');
let flyCur = null, flyOpenT = 0, flyCloseT = 0, flyHold = false;
gnav.querySelectorAll('.fly-col').forEach(col => col.querySelectorAll('li').forEach((li, i) => li.style.setProperty('--i', i)));
function flyOpen(li) {
  clearTimeout(flyCloseT);
  if (flyCur === li) return;
  flyCur?.classList.remove('open');
  flyCur = li;
  li.classList.add('open');
  gnav.classList.add('fly-open');
  flyBg.style.height = li.querySelector('.fly').offsetHeight + 'px';
}
function flyClose() {
  clearTimeout(flyOpenT);
  if (!flyCur) return;
  flyCur.classList.remove('open');
  flyCur = null;
  gnav.classList.remove('fly-open');
  flyBg.style.height = '0';
}
gnav.querySelectorAll('.gnav-list > li, .gnav-logo, .gnav-icons > a').forEach(el => el.addEventListener('mouseenter', () => {
  if (!wide.matches) return;
  clearTimeout(flyOpenT); clearTimeout(flyCloseT);
  if (!el.classList.contains('has-fly')) { flyCloseT = setTimeout(flyClose, 120); return; }
  // First open waits a beat so passing the mouse over the bar doesn't flash panels; switching is instant.
  flyOpenT = setTimeout(() => flyOpen(el), flyCur ? 0 : 160);
}));
gnav.addEventListener('mouseleave', () => { clearTimeout(flyOpenT); flyCloseT = setTimeout(flyClose, 160); });
gnav.querySelector('.gnav-scrim').addEventListener('mouseenter', () => { flyCloseT = setTimeout(flyClose, 60); });
gnav.addEventListener('focusin', e => {
  if (!wide.matches || flyHold) { flyHold = false; return; }
  const li = e.target.closest('.gnav-list > li');
  li?.classList.contains('has-fly') ? flyOpen(li) : flyClose();
});
gnav.addEventListener('focusout', e => { if (!gnav.contains(e.relatedTarget)) flyClose(); });
document.addEventListener('keydown', e => {
  if (e.key === 'Escape' && flyCur) { const top = flyCur.firstElementChild; flyClose(); flyHold = true; top.focus(); }
});
gnav.addEventListener('click', e => { if (e.target.closest('.fly a')) flyClose(); });

// The bar goes dark while it sits over a black section (How it sees, Languages, the footer).
const darkZones = document.querySelectorAll('.sees, .langs, .footer');
let darkTick = false;
function navTone() {
  darkTick = false;
  const y = gnav.offsetHeight / 2;
  gnav.classList.toggle('dark', [...darkZones].some(z => { const r = z.getBoundingClientRect(); return r.top <= y && r.bottom >= y; }));
}
addEventListener('scroll', () => { if (!darkTick) { darkTick = true; requestAnimationFrame(navTone); } }, { passive: true });
navTone();

// Copy the Homebrew command; a small "Copied" tag confirms it, and screen readers hear it.
document.querySelectorAll('.brew-copy').forEach(b => b.addEventListener('click', async () => {
  try { await navigator.clipboard.writeText(b.dataset.copy); }
  catch { getSelection().selectAllChildren(b.previousElementSibling); return; } // no clipboard access: select it for ⌘C
  b.classList.add('copied');
  b.closest('.brew').querySelector('[role=status]').textContent = 'Copied';
  clearTimeout(b.t); b.t = setTimeout(() => b.classList.remove('copied'), 1600);
}));

document.querySelectorAll('.q').forEach(q => q.addEventListener('click', () => {
  const open = q.getAttribute('aria-expanded') !== 'true';
  q.setAttribute('aria-expanded', open);
  q.closest('li').classList.toggle('open', open);
}));

// ---------- Motion ----------
// Everything below only adds polish. Without JS the page is complete and still.

const still = matchMedia('(prefers-reduced-motion: reduce)');

// Reveal blocks once as they enter.
const io = new IntersectionObserver(entries => entries.forEach(e => {
  if (e.isIntersecting) { e.target.classList.add('in'); io.unobserve(e.target); }
}), { rootMargin: '0px 0px -12% 0px' });
document.querySelectorAll('[data-reveal]').forEach(el => io.observe(el));
// The footer wordmark sits at the very bottom, so it reveals as soon as any of it shows.
const mark = document.querySelector('.foot-mark');
new IntersectionObserver(([e], o) => { if (e.isIntersecting) { mark.classList.add('in'); o.disconnect(); } }).observe(mark);


// Home page only.
if (document.getElementById('mbp')) {
// Hero MacBook: settle the entrance, then let scroll drive the zoom.
const mbp = document.getElementById('mbp');
mbp.addEventListener('animationend', () => mbp.classList.add('risen'), { once: true });

// Statement: split into words so they light up as you read down the page.
const words = document.querySelector('[data-words]');
// Text becomes one span per word; inline logos become one "word" each.
[...words.childNodes].forEach(n => {
  const frag = document.createDocumentFragment();
  if (n.nodeType === 3) n.textContent.split(/(\s+)/).forEach(t => {
    if (!t) return;
    if (/^\s+$/.test(t)) frag.append(t);
    else { const w = document.createElement('span'); w.className = 'w'; w.textContent = t; frag.append(w); }
  });
  else { const w = document.createElement('span'); w.className = 'w'; w.append(n.cloneNode(true)); frag.append(w); }
  n.replaceWith(frag);
});
const wordEls = [...words.querySelectorAll('.w')];

const sees = document.getElementById('sees'), seesStage = sees.querySelector('.sees-stage');
let ticking = false;
function onScroll() {
  ticking = false;
  const vh = innerHeight;
  // Zoom the MacBook from slightly close up to its resting size over the first screen of scroll.
  const top = mbp.offsetTop;
  const p = still.matches ? 1 : Math.min(1, scrollY / Math.max(1, top * .9));
  mbp.style.setProperty('--zoom', (1.14 - .14 * p).toFixed(4));
  // Light words between 85% and 35% of the viewport.
  const r = words.getBoundingClientRect();
  const q = still.matches ? 1 : Math.min(1, Math.max(0, (vh * .85 - r.top) / (r.height + vh * .5)));
  const lit = Math.round(q * wordEls.length);
  wordEls.forEach((w, i) => w.classList.toggle('lit', i < lit));
  // Take the window apart over the middle of the pinned stretch. Unpinned (reduced motion, short window) it stays apart.
  const s = sees.getBoundingClientRect(), run = s.height - vh;
  if (getComputedStyle(seesStage).position === 'sticky') {
    const t = Math.min(1, Math.max(0, (-s.top / run - .06) / .62));
    sees.style.setProperty('--p', (t * t * (3 - 2 * t)).toFixed(4));
  } else sees.style.removeProperty('--p');
}
addEventListener('scroll', () => { if (!ticking) { ticking = true; requestAnimationFrame(onScroll); } }, { passive: true });
addEventListener('resize', onScroll);

// Languages: cycle the hellos while the section is on screen. Names pick one directly.
const hellos = [...document.querySelectorAll('.hello')];
const names = [...document.querySelectorAll('.langs-list button')];
const seg = new Intl.Segmenter(undefined, { granularity: 'grapheme' });
hellos.forEach(h => {
  const w = h.querySelector('.hello-word');
  w.innerHTML = [...seg.segment(w.textContent)].map((g, i) => `<span class="ch" style="--i:${i}">${g.segment}</span>`).join('');
});
let cur = 0, timer = 0, visible = false;
function show(n) {
  if (n === cur) return;
  const prev = hellos[cur];
  prev.classList.replace('on', 'out');
  setTimeout(() => prev.classList.remove('out'), 700);
  names[cur].classList.remove('on'); names[cur].setAttribute('aria-pressed', 'false');
  cur = n;
  hellos[cur].classList.add('on'); names[cur].classList.add('on'); names[cur].setAttribute('aria-pressed', 'true');
}
function play() { clearInterval(timer); if (visible) timer = setInterval(() => show((cur + 1) % hellos.length), still.matches ? 3400 : 2600); }
names.forEach((b, i) => b.addEventListener('click', () => { show(i); play(); }));
new IntersectionObserver(([e]) => { visible = e.isIntersecting; play(); }).observe(document.querySelector('.hello-stage'));

// Hero recording: plays while on screen, unless paused by hand or motion is reduced.
const run = document.getElementById('run'), runBtn = document.getElementById('runBtn');
let wanted = !still.matches;
const runSync = () => { runBtn.classList.toggle('playing', !run.paused); runBtn.setAttribute('aria-label', run.paused ? 'Play the recording' : 'Pause the recording'); };
run.addEventListener('play', runSync); run.addEventListener('pause', runSync);
const start = v => v.play().catch(() => {}); // the browser may refuse (Low Power Mode); the poster and button stay
runBtn.addEventListener('click', () => { wanted = run.paused; wanted ? start(run) : run.pause(); });
new IntersectionObserver(([e]) => { e.isIntersecting && wanted ? start(run) : run.pause(); }, { threshold: .25 }).observe(run);

// Act: the same recording from the first click to the last, at half speed. A step jumps to its moment.
const act = document.getElementById('act-run'), steps = [...document.querySelectorAll('#steps button')];
const ACT_END = 5.75;
let from = +steps[0].dataset.at;
const markStep = t => steps.forEach((b, i) => {
  const on = t >= +b.dataset.at && (i === steps.length - 1 || t < +steps[i + 1].dataset.at);
  on ? b.setAttribute('aria-current', 'step') : b.removeAttribute('aria-current');
});
function actPlay(t) {
  from = t; markStep(t);
  if (!act.src) { act.src = run.getAttribute('src'); act.preload = 'auto'; }
  const go = () => { act.currentTime = from; act.playbackRate = .5; still.matches ? act.pause() : start(act); };
  act.readyState ? go() : act.addEventListener('loadedmetadata', go, { once: true });
}
act.addEventListener('timeupdate', () => {
  if (act.seeking || act.paused) return;
  markStep(act.currentTime);
  if (act.currentTime >= ACT_END) act.pause();
});
steps.forEach(b => b.addEventListener('click', () => actPlay(+b.dataset.at)));
new IntersectionObserver(([e], o) => { if (e.isIntersecting) { o.disconnect(); actPlay(from); } }, { threshold: .5 }).observe(act);

// Explain: turn the model by dragging or with the arrow keys. A flick keeps its speed and slows down.
const cube = document.getElementById('cube');
let rx = -24, ry = 35, vx = 0, last = null, spin = 0;
function turn() {
  rx = Math.max(-80, Math.min(10, rx));
  cube.style.setProperty('--rx', rx + 'deg'); cube.style.setProperty('--ry', ry + 'deg');
  cube.setAttribute('aria-valuenow', Math.round(((ry % 360) + 360) % 360) % 360);
}
cube.addEventListener('pointerdown', e => { cancelAnimationFrame(spin); cube.setPointerCapture(e.pointerId); last = { x: e.clientX, y: e.clientY, t: e.timeStamp }; vx = 0; });
cube.addEventListener('pointermove', e => {
  if (!last) return;
  const dx = e.clientX - last.x, dt = Math.max(1, e.timeStamp - last.t);
  ry += dx * .5; if (e.pointerType === 'mouse') rx -= (e.clientY - last.y) * .4;
  vx = .7 * (dx * .5 / dt) + .3 * vx;
  last = { x: e.clientX, y: e.clientY, t: e.timeStamp }; turn();
});
const drop = e => {
  if (!last) return;
  const idle = e.timeStamp - last.t > 80; last = null;
  if (idle || still.matches) return;
  let then = performance.now();
  spin = requestAnimationFrame(function glide(now) {
    const dt = now - then; then = now;
    ry += vx * dt; vx *= .996 ** dt; turn();
    if (Math.abs(vx) > .004) spin = requestAnimationFrame(glide);
  });
};
cube.addEventListener('pointerup', drop); cube.addEventListener('pointercancel', drop);
cube.addEventListener('keydown', e => {
  const d = { ArrowLeft: [0, -15], ArrowRight: [0, 15], ArrowUp: [-10, 0], ArrowDown: [10, 0] }[e.key];
  if (!d) return;
  e.preventDefault(); cancelAnimationFrame(spin); rx += d[0]; ry += d[1]; turn();
});

// Privacy: the prompt answers.
document.querySelectorAll('[data-ask]').forEach(b => b.addEventListener('click', () => { document.querySelector('.ask-state').textContent = b.dataset.ask; }));

onScroll();
}
