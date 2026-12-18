// git clone: tilt 3D e luce sulle card, copia del comando, stelle lette da GitHub (solo se arrivano).
(function () {
  const motionOk = !matchMedia('(prefers-reduced-motion: reduce)').matches;
  const fine = matchMedia('(hover: hover) and (pointer: fine)').matches;

  if (motionOk && fine) {
    document.querySelectorAll('a.repo').forEach((card) => {
      card.addEventListener('mousemove', (e) => {
        const r = card.getBoundingClientRect();
        const x = (e.clientX - r.left) / r.width;
        const y = (e.clientY - r.top) / r.height;
        card.style.setProperty('--mx', x * 100 + '%');
        card.style.setProperty('--my', y * 100 + '%');
        card.style.transform = `rotateX(${(0.5 - y) * 8}deg) rotateY(${(x - 0.5) * 10}deg) translateZ(6px)`;
      });
      card.addEventListener('mouseleave', () => { card.style.transform = ''; });
      // prima della transizione verso il dettaglio, la card torna dritta
      card.addEventListener('click', () => { card.style.transform = ''; });
    });
  }

  document.querySelectorAll('button[data-copy]').forEach((btn) => {
    btn.addEventListener('click', async () => {
      try {
        await navigator.clipboard.writeText(btn.dataset.copy);
        btn.textContent = 'copiato ✓';
      } catch (e) {
        btn.textContent = 'errore';
      }
      setTimeout(() => { btn.textContent = 'copia'; }, 1500);
    });
  });

  // stelle: nessun numero finto, se la chiamata fallisce il segnaposto resta vuoto
  document.querySelectorAll('[data-gh-stars]').forEach((el) => {
    fetch('https://api.github.com/repos/EnrAqu/' + el.dataset.ghStars)
      .then((r) => (r.ok ? r.json() : null))
      .then((d) => { if (d && typeof d.stargazers_count === 'number') el.textContent = d.stargazers_count; })
      .catch(() => {});
  });
})();
