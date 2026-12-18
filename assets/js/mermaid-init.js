// Disegna i blocchi ```mermaid con i colori del tema corrente, e li ridisegna quando il tema cambia.
// Un tocco sul diagramma lo apre a tutto schermo, con zoom e scorrimento.
(function () {
  if (!window.mermaid) return;
  const blocks = [...document.querySelectorAll('pre > code.language-mermaid')].map((code) => {
    const div = document.createElement('div');
    div.className = 'mermaid-wrap';
    const source = code.textContent;
    code.parentElement.replaceWith(div);
    return { div, source };
  });
  if (!blocks.length) return;

  const button = (text, label, onClick) => {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.textContent = text;
    btn.setAttribute('aria-label', label);
    if (onClick) btn.addEventListener('click', onClick);
    return btn;
  };

  const zoom = createZoom();

  const render = () => {
    const dark = document.documentElement.getAttribute('data-theme') !== 'light';
    mermaid.initialize({ startOnLoad: false, theme: dark ? 'dark' : 'default', fontFamily: 'inherit' });
    blocks.forEach(({ div, source }) => {
      div.innerHTML = '';
      const pre = document.createElement('pre');
      pre.className = 'mermaid';
      pre.textContent = source;
      div.appendChild(pre);
      if (zoom) {
        const btn = button('⤢ zoom', 'Apri il diagramma a tutto schermo');
        btn.className = 'zoom-open';
        div.appendChild(btn);
      }
    });
    mermaid.run({ nodes: blocks.map((b) => b.div.firstChild) });
  };

  if (zoom) {
    blocks.forEach(({ div }) => {
      div.classList.add('zoomable');
      // il clic sul pulsante risale fin qui: basta un solo listener
      div.addEventListener('click', () => {
        const svg = div.querySelector('pre svg');
        if (svg) zoom(svg);
      });
    });
  }

  render();
  document.addEventListener('themechange', render);

  function createZoom() {
    if (!window.HTMLDialogElement) return null;
    const dlg = document.createElement('dialog');
    dlg.className = 'diagram-zoom';
    dlg.setAttribute('aria-label', 'Diagramma a tutto schermo');
    const bar = document.createElement('div');
    bar.className = 'diagram-zoom-bar';
    const title = document.createElement('span');
    title.textContent = '$ zoom';
    const level = document.createElement('output');
    const view = document.createElement('div');
    view.className = 'diagram-zoom-view';
    view.tabIndex = 0;

    let svg = null;
    let size = null;
    let scale = 1;
    let min = 1;

    const setScale = (next) => {
      // il punto al centro dello schermo resta al centro
      const cx = (view.scrollLeft + view.clientWidth / 2) / view.scrollWidth;
      const cy = (view.scrollTop + view.clientHeight / 2) / view.scrollHeight;
      scale = Math.min(4, Math.max(min, next));
      svg.style.width = `${size.width * scale}px`;
      svg.style.height = `${size.height * scale}px`;
      level.textContent = `${Math.round(scale * 100)}%`;
      view.scrollLeft = cx * view.scrollWidth - view.clientWidth / 2;
      view.scrollTop = cy * view.scrollHeight - view.clientHeight / 2;
    };

    bar.append(
      title,
      level,
      button('−', 'Riduci', () => setScale(scale / 1.25)),
      button('+', 'Ingrandisci', () => setScale(scale * 1.25)),
      button('✕', 'Chiudi', () => dlg.close()),
    );
    dlg.append(bar, view);
    dlg.addEventListener('close', () => view.replaceChildren());
    document.body.appendChild(dlg);

    return (source) => {
      // mermaid lega stili e frecce all'id dell'svg: la copia ne ha uno suo
      view.innerHTML = source.outerHTML.replaceAll(source.id, `${source.id}-zoom`);
      svg = view.firstElementChild;
      svg.style.maxWidth = 'none';
      // stesso font dell'originale: i riquadri sono misurati su quello
      view.style.fontFamily = getComputedStyle(source.parentElement).fontFamily;
      size = source.viewBox.baseVal;
      dlg.showModal();
      view.focus({ preventScroll: true });
      const fit = Math.min((view.clientWidth - 32) / size.width, (view.clientHeight - 32) / size.height);
      min = Math.min(1, fit);
      // si parte da una dimensione leggibile: se il diagramma non ci sta, si scorre
      setScale(Math.min(2, Math.max(0.8, fit)));
      view.scrollTo(0, 0);
    };
  }
})();
