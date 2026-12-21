// Switch di lingua: al cambio mostra per un attimo `$ export LANG=...` e, per chi ha il browser
// in inglese, offre "Read this in English" sulle pagine italiane con una traduzione.
// Senza JS (o con il movimento ridotto) lo switch è un normale link e non compare nulla.
(function () {
  const KEY = 'langSwitch';
  const motionOk = () => !matchMedia('(prefers-reduced-motion: reduce)').matches;

  // alla partenza: ricorda la lingua verso cui si passa (data-lang-export="en_US" / "it_IT")
  document.addEventListener('click', (e) => {
    const a = e.target.closest('[data-lang-switch]');
    if (!a || !a.dataset.langExport) return;
    try { sessionStorage.setItem(KEY, a.dataset.langExport); } catch (err) { /* storage non disponibile */ }
  });

  // all'arrivo: se c'è il segno del cambio, scrivi il comando e poi toglilo
  let locale = null;
  try {
    locale = sessionStorage.getItem(KEY);
    sessionStorage.removeItem(KEY);
  } catch (err) { /* storage non disponibile */ }
  if (locale && /^[a-z]{2}_[A-Z]{2}$/.test(locale) && motionOk()) {
    const cmd = 'export LANG=' + locale + '.UTF-8';
    const box = document.createElement('div');
    box.className = 'lang-typing';
    box.setAttribute('aria-hidden', 'true');
    const prompt = document.createElement('span');
    prompt.className = 't-p';
    prompt.textContent = '$ ';
    const text = document.createElement('span');
    text.className = 'lang-cmd';
    text.style.setProperty('--n', cmd.length);
    text.textContent = cmd;
    box.append(prompt, text);
    document.body.appendChild(box);
    setTimeout(() => box.remove(), 1100);
  }

  // avviso una tantum per chi legge in inglese; chiuso una volta, non torna più
  const notice = document.querySelector('[data-lang-notice]');
  if (notice) {
    let dismissed = false;
    try { dismissed = localStorage.getItem('langNotice') === 'dismissed'; } catch (err) { /* storage non disponibile */ }
    if (!dismissed && /^en\b/i.test(navigator.language || '')) notice.hidden = false;
    notice.querySelector('button').addEventListener('click', () => {
      notice.hidden = true;
      try { localStorage.setItem('langNotice', 'dismissed'); } catch (err) { /* storage non disponibile */ }
    });
  }
})();
