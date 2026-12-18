// Indice del post: costruito dagli h2/h3 del corpo, evidenzia la sezione che stai leggendo.
(function () {
  const wrap = document.querySelector('.toc-wrap');
  const nav = wrap && wrap.querySelector('nav.toc');
  const headings = [...document.querySelectorAll('.post-body h2[id], .post-body h3[id]')];
  if (!nav || headings.length < 2) return;

  const list = document.createElement('ol');
  const links = new Map();
  headings.forEach((h) => {
    const li = document.createElement('li');
    li.className = 'toc-' + h.tagName.toLowerCase();
    const a = document.createElement('a');
    a.href = '#' + h.id;
    a.textContent = h.textContent;
    li.appendChild(a);
    list.appendChild(li);
    links.set(h, a);
  });
  nav.appendChild(list);
  wrap.hidden = false;

  // su schermi larghi è una colonna sempre aperta, su mobile un <details> chiuso
  const wide = matchMedia('(min-width: 1100px)');
  const sync = () => { wrap.querySelector('details').open = wide.matches; };
  sync();
  wide.addEventListener('change', sync);

  const io = new IntersectionObserver((entries) => {
    entries.forEach((e) => {
      if (!e.isIntersecting) return;
      links.forEach((a) => a.classList.remove('active'));
      links.get(e.target).classList.add('active');
    });
  }, { rootMargin: '-15% 0px -75% 0px' });
  headings.forEach((h) => io.observe(h));
})();
