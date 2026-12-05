(() => {
  const packagePath = /^\/npm\/disable-devtool(?:@[0-9]+\.[0-9]+\.[0-9]+(?:-[a-zA-Z0-9.-]+)?)?(?:\/disable-devtool(?:\.min)?\.js)?$/;

  chrome.runtime.onMessage.addListener((message, _sender, reply) => {
    if (message?.action !== 'inspect-devtools-script' || message.origin !== location.origin) return;

    const observed = new Set();
    for (const entry of performance.getEntriesByType('resource')) {
      if (entry.initiatorType !== 'script') continue;
      let url;
      try { url = new URL(entry.name); } catch { continue; }
      if (url.origin === 'https://cdn.jsdelivr.net' && packagePath.test(url.pathname)) {
        observed.add(url.origin + url.pathname);
        if (observed.size >= 10) break;
      }
    }
    reply([...observed]);
  });
})();
