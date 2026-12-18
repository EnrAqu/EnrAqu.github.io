// Pulsante "copia" sui blocchi di codice di rouge (ignora la colonna dei numeri di riga).
(function () {
  document.querySelectorAll('div.highlighter-rouge').forEach((block) => {
    // etichetta del linguaggio, mostrata dal CSS con attr(data-lang)
    const lang = [...block.classList].find((c) => c.startsWith('language-'));
    if (lang && lang !== 'language-plaintext' && lang !== 'language-text') block.dataset.lang = lang.slice(9);
    if (!navigator.clipboard) return;
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'code-copy';
    btn.textContent = 'copia';
    btn.addEventListener('click', async () => {
      const code = block.querySelector('.rouge-code pre') || block.querySelector('pre');
      try {
        await navigator.clipboard.writeText(code.innerText.replace(/\n$/, ''));
        btn.textContent = 'copiato ✓';
      } catch (e) {
        btn.textContent = 'errore';
      }
      setTimeout(() => { btn.textContent = 'copia'; }, 1500);
    });
    block.appendChild(btn);
  });
})();
