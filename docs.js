// Documentation page: one article at a time, chosen by the URL hash, like Apple's DocC pages.
// Without JavaScript every article stays on the page, one after another.
const pages = [...document.querySelectorAll('.dc-page')];
const navLinks = [...document.querySelectorAll('.dc-nav a')];
const crumbs = document.getElementById('dcCrumbs');
const main = document.getElementById('main');
const nav = document.getElementById('dcNav');
const navBtn = document.getElementById('dcNavBtn');

document.body.classList.add('dc-routed');

function show(focus) {
  const id = decodeURIComponent(location.hash.slice(1));
  const target = id && document.getElementById(id);
  // A hash may point at a heading inside an article: show that article and scroll to the heading.
  const page = target?.closest('.dc-page') || pages[0];
  pages.forEach(p => { p.hidden = p !== page; });

  navLinks.forEach(a => a.removeAttribute('aria-current'));
  const current = navLinks.find(a => a.getAttribute('href') === '#' + page.id);
  current?.setAttribute('aria-current', 'page');
  current?.scrollIntoView({ block: 'nearest' });

  const title = page.dataset.title;
  crumbs.innerHTML = '<li><a href="#glide">Glide</a></li>' + (page === pages[0] ? '' : `<li aria-current="page">${title}</li>`);
  document.title = (page === pages[0] ? 'Documentation' : title) + ' – Glide';

  if (target && target !== page) target.scrollIntoView();
  else scrollTo(0, 0);
  if (focus) main.focus({ preventScroll: true });
  setNav(false);
}

function setNav(open) {
  document.body.classList.toggle('dc-nav-open', open);
  navBtn.setAttribute('aria-expanded', open);
  navBtn.setAttribute('aria-label', open ? 'Hide the navigator' : 'Show the navigator');
}

addEventListener('hashchange', () => show(true));
navBtn.addEventListener('click', () => setNav(!document.body.classList.contains('dc-nav-open')));
document.addEventListener('keydown', e => {
  if (e.key === 'Escape' && document.body.classList.contains('dc-nav-open')) { setNav(false); navBtn.focus(); }
});
show(false);

// Filter: keep the items whose name matches, and the groups that still have one.
const filter = document.getElementById('dcFilter');
const empty = document.querySelector('.dc-empty');
filter.addEventListener('input', () => {
  const q = filter.value.trim().toLowerCase();
  let any = false;
  document.querySelectorAll('.dc-group').forEach(g => {
    let shown = 0;
    g.querySelectorAll('li').forEach(li => {
      const hit = !q || li.textContent.toLowerCase().includes(q);
      li.hidden = !hit;
      shown += hit;
    });
    g.hidden = !shown;
    any ||= shown > 0;
  });
  empty.hidden = any;
});
