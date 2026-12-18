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

  // sezione attiva: l'ultimo titolo già passato sotto l'header (scroll-margin-top: 90px)
  const LINE = 100;
  let queued = false;
  function update() {
    queued = false;
    let current = null;
    headings.forEach((h) => { if (h.getBoundingClientRect().top <= LINE) current = h; });
    // in fondo alla pagina gli ultimi titoli non arrivano in cima: vale quello appena cliccato, o l'ultimo
    if (innerHeight + scrollY >= document.documentElement.scrollHeight - 2) {
      const target = headings.find((h) => h.id === decodeURIComponent(location.hash.slice(1)));
      const visible = target && target.getBoundingClientRect().top >= 0 && target.getBoundingClientRect().top < innerHeight;
      current = visible ? target : headings[headings.length - 1];
    }
    links.forEach((a, h) => a.classList.toggle('active', h === current));
  }
  const queue = () => { if (!queued) { queued = true; requestAnimationFrame(update); } };
  addEventListener('scroll', queue, { passive: true });
  addEventListener('resize', queue);
  addEventListener('hashchange', queue);
  update();
})();
