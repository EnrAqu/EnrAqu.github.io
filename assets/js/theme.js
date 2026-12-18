// Interruttore chiaro/scuro. Il tema iniziale lo applica theme-bootstrap.html nell'<head>.
(function () {
  const root = document.documentElement;
  const motionOk = () => !matchMedia('(prefers-reduced-motion: reduce)').matches;

  /**
   * @param {"dark"|"light"} theme
   * @param {Element} [originEl] se presente, il nuovo tema si rivela con un cerchio che parte da qui
   */
  window.setTheme = function (theme, originEl) {
    const apply = () => {
      root.setAttribute('data-theme', theme);
      try { localStorage.setItem('theme', theme); } catch (e) { /* storage non disponibile */ }
      document.dispatchEvent(new CustomEvent('themechange', { detail: { theme } }));
    };

    if (!document.startViewTransition || !originEl || !motionOk()) { apply(); return; }

    const r = originEl.getBoundingClientRect();
    const x = r.left + r.width / 2;
    const y = r.top + r.height / 2;
    const radius = Math.hypot(Math.max(x, innerWidth - x), Math.max(y, innerHeight - y));

    root.classList.add('theme-vt');
    const vt = document.startViewTransition(apply);
    vt.ready.then(() => {
      root.animate(
        { clipPath: [`circle(0px at ${x}px ${y}px)`, `circle(${radius}px at ${x}px ${y}px)`] },
        { duration: 600, easing: 'cubic-bezier(.16,1,.3,1)', pseudoElement: '::view-transition-new(root)' }
      );
    }).catch(() => {});
    vt.finished.finally(() => root.classList.remove('theme-vt'));
  };

  document.addEventListener('click', (e) => {
    const btn = e.target.closest('[data-theme-toggle]');
    if (!btn) return;
    setTheme(root.getAttribute('data-theme') === 'dark' ? 'light' : 'dark', btn);
  });
})();
