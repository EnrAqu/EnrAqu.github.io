// Disegna i blocchi ```mermaid con i colori del tema corrente, e li ridisegna quando il tema cambia.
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

  const render = () => {
    const dark = document.documentElement.getAttribute('data-theme') !== 'light';
    mermaid.initialize({ startOnLoad: false, theme: dark ? 'dark' : 'default', fontFamily: 'inherit' });
    blocks.forEach(({ div, source }) => {
      div.innerHTML = '';
      const pre = document.createElement('pre');
      pre.className = 'mermaid';
      pre.textContent = source;
      div.appendChild(pre);
    });
    mermaid.run({ nodes: blocks.map((b) => b.div.firstChild) });
  };

  render();
  document.addEventListener('themechange', render);
})();
