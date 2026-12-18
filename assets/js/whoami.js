// git whoami: evidenzia e "ridigita" il terminale, fa salire i contatori.
// Senza JS (o con il movimento ridotto) il testo e i numeri sono già al loro posto.
(function () {
  const motionOk = !matchMedia('(prefers-reduced-motion: reduce)').matches;

  // --- terminale ---
  const pre = document.querySelector('pre[data-retype]');
  if (pre) {
    const segments = tokenize(pre.textContent);
    if (!motionOk) {
      render(segments, Infinity);
    } else {
      let shown = 0;
      const total = segments.reduce((n, s) => n + s.text.length, 0);
      // ~3 s in tutto, qualunque sia la lunghezza del testo
      const perTick = Math.max(1, Math.ceil(total / 180));
      render(segments, 0);
      const tick = () => {
        shown = Math.min(total, shown + perTick);
        render(segments, shown);
        if (shown < total) setTimeout(tick, charAt(segments, shown - 1) === '\n' ? 60 : 16);
      };
      setTimeout(tick, 350);
    }
  }

  // segmenti {cls, text}: prompt, commenti, chiavi JSON, stringhe
  function tokenize(text) {
    const out = [];
    text.split(/(\n)/).forEach((line) => {
      if (line === '\n') { out.push({ cls: '', text: '\n' }); return; }
      if (/^\$/.test(line)) { out.push({ cls: 't-p', text: line }); return; }
      if (/^\s*#/.test(line)) { out.push({ cls: 't-c', text: line }); return; }
      const re = /("(?:[^"\\]|\\.)*")(\s*:)?/g;
      let last = 0;
      let m;
      while ((m = re.exec(line))) {
        if (m.index > last) out.push({ cls: '', text: line.slice(last, m.index) });
        out.push({ cls: m[2] ? 't-k' : 't-s', text: m[1] });
        if (m[2]) out.push({ cls: '', text: m[2] });
        last = re.lastIndex;
      }
      if (last < line.length) out.push({ cls: '', text: line.slice(last) });
    });
    return out;
  }

  function charAt(segments, i) {
    for (const s of segments) { if (i < s.text.length) return s.text[i]; i -= s.text.length; }
    return '';
  }

  function render(segments, limit) {
    let left = limit;
    const frag = document.createDocumentFragment();
    for (const s of segments) {
      if (left <= 0) break;
      const t = s.text.slice(0, left);
      left -= t.length;
      if (s.cls) {
        const span = document.createElement('span');
        span.className = s.cls;
        span.textContent = t;
        frag.appendChild(span);
      } else {
        frag.appendChild(document.createTextNode(t));
      }
    }
    const cursor = document.createElement('span');
    cursor.className = 'term-cursor';
    frag.appendChild(cursor);
    pre.replaceChildren(frag);
  }

  // --- contatori ---
  if (!motionOk) return;
  const counters = document.querySelectorAll('[data-count]');
  const io = new IntersectionObserver((entries) => {
    entries.forEach((e) => {
      if (!e.isIntersecting) return;
      io.unobserve(e.target);
      const to = +e.target.dataset.count;
      const start = performance.now();
      const step = (now) => {
        const k = Math.min(1, (now - start) / 900);
        e.target.textContent = Math.round(to * (1 - Math.pow(1 - k, 3)));
        if (k < 1) requestAnimationFrame(step);
      };
      requestAnimationFrame(step);
    });
  });
  counters.forEach((c) => io.observe(c));
})();
