// Allinea il tema di Giscus a quello del sito: al primo messaggio dell'iframe e a ogni cambio tema.
(function () {
  const send = () => {
    const frame = document.querySelector('iframe.giscus-frame');
    if (!frame) return;
    const theme = document.documentElement.getAttribute('data-theme') === 'light' ? 'light' : 'dark';
    frame.contentWindow.postMessage({ giscus: { setConfig: { theme } } }, 'https://giscus.app');
  };
  let synced = false;
  window.addEventListener('message', (e) => {
    if (e.origin !== 'https://giscus.app' || synced) return;
    synced = true;
    send();
  });
  document.addEventListener('themechange', send);
})();
