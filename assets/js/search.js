// Ricerca: dialog aperto con ⌘K / Ctrl+K / "/", indice caricato al primo uso.
(function () {
  const dlg = document.getElementById('search');
  if (!dlg) return;
  const input = dlg.querySelector('input');
  const list = dlg.querySelector('.search-results');
  let index = null;
  let loading = null;
  let active = 0;
  // testi dell'interfaccia: arrivano dalla pagina (data-msg-*), nella lingua della pagina
  const { msgLoading, msgEmpty, msgUnavailable } = dlg.dataset;

  const norm = (s) => (s || '').toString().normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();

  function load() {
    if (!loading) {
      loading = fetch(dlg.dataset.index)
        .then((r) => r.json())
        .then((data) => {
          index = data.map((p) => ({
            ...p,
            nTitle: norm(p.title),
            nTax: norm(p.categories.join(' ') + ' ' + p.tags.join(' ')),
            hay: norm([p.title, p.categories.join(' '), p.tags.join(' '), p.content].join(' ')),
          }));
          render();
        })
        .catch(() => {
          loading = null; // alla prossima apertura si riprova
          showMessage(msgUnavailable);
        });
    }
    return loading;
  }

  function showMessage(text) {
    const li = document.createElement('li');
    li.className = 'search-empty';
    li.textContent = text;
    list.replaceChildren(li);
  }

  function open() {
    if (dlg.open) return;
    dlg.showModal();
    input.select();
    load();
    render();
  }

  function render() {
    if (!index) { showMessage(msgLoading); return; }
    const q = norm(input.value.trim());
    const terms = q.split(/\s+/).filter(Boolean);
    // punteggio: titolo > categorie/tag > testo; a parità, il più recente (l'indice è già in ordine di data)
    const score = (p) => terms.reduce((n, t) => n + (p.nTitle.includes(t) ? 4 : p.nTax.includes(t) ? 2 : 1), 0);
    const hits = index
      .filter((p) => terms.every((t) => p.hay.includes(t)))
      .map((p, i) => ({ p, i, s: score(p) }))
      .sort((a, b) => b.s - a.s || a.i - b.i)
      .slice(0, 8)
      .map((h) => h.p);
    active = 0;
    list.replaceChildren();
    if (!hits.length) {
      showMessage(msgEmpty);
      return;
    }
    hits.forEach((p, i) => {
      const li = document.createElement('li');
      li.setAttribute('role', 'option');
      li.id = 'sr-' + i;
      const a = document.createElement('a');
      a.href = p.url;
      a.style.setProperty('--c', p.color);
      const icon = document.createElement('span');
      icon.className = 'sr-icon';
      icon.textContent = p.emoji;
      const title = document.createElement('span');
      title.className = 'sr-title';
      title.textContent = p.title;
      const meta = document.createElement('span');
      meta.className = 'sr-meta';
      meta.textContent = p.date + ' · ' + (p.categories[p.categories.length - 1] || '').toLowerCase();
      a.append(icon, title, meta);
      li.appendChild(a);
      list.appendChild(li);
    });
    highlight();
  }

  function highlight() {
    const items = list.querySelectorAll('[role=option]');
    items.forEach((li, i) => li.setAttribute('aria-selected', i === active ? 'true' : 'false'));
    if (items[active]) {
      input.setAttribute('aria-activedescendant', items[active].id);
      items[active].scrollIntoView({ block: 'nearest' });
    }
  }

  input.addEventListener('input', render);
  input.addEventListener('keydown', (e) => {
    const items = list.querySelectorAll('[role=option]');
    if (e.key === 'Escape') {
      // in un input[type=search] il primo Esc svuoterebbe solo il campo: chiudiamo subito
      e.preventDefault();
      dlg.close();
    } else if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      if (!items.length) return;
      active = (active + (e.key === 'ArrowDown' ? 1 : -1) + items.length) % items.length;
      highlight();
    } else if (e.key === 'Enter') {
      e.preventDefault();
      const a = items[active] && items[active].querySelector('a');
      if (a) location.href = a.href;
    }
  });

  // clic sullo sfondo: chiude
  dlg.addEventListener('click', (e) => { if (e.target === dlg) dlg.close(); });

  document.addEventListener('click', (e) => {
    if (e.target.closest('[data-search-open]')) open();
  });

  document.addEventListener('keydown', (e) => {
    const el = document.activeElement;
    const typing = el && (el.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName));
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'k') {
      e.preventDefault();
      dlg.open ? dlg.close() : open();
    } else if (e.key === '/' && !typing && !dlg.open) {
      e.preventDefault();
      open();
    }
  });
})();
