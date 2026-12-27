// Run before first paint, including offline launches. The CSP disallows inline scripts.
(() => {
  // Appearance on the public site is not evidence of a previous app visit.
  const key = 'swapper.appearance';
  const system = matchMedia('(prefers-color-scheme: dark)');
  const listeners = new Set();
  let state;

  function apply(value) {
    const mode = value === 'light' || value === 'dark' ? value : 'system';
    const theme = mode === 'system' ? (system.matches ? 'dark' : 'light') : mode;
    if (state?.theme === theme && state.mode === mode) return;
    state = { mode, theme };
    const root = document.documentElement;
    root.dataset.theme = theme;
    root.style.colorScheme = theme;
    document.querySelector('meta[name="theme-color"]').content = theme === 'dark' ? '#121517' : '#f8f6ef';
    for (const notify of listeners) notify();
  }

  function restore() {
    try { apply(localStorage.getItem(key)); }
    catch { apply('system'); }
  }

  restore();
  system.addEventListener('change', () => apply(state.mode));
  window.addEventListener('storage', event => {
    if (event.key === key || event.key === null) restore();
  });
  window.swapperAppearance = {
    getSnapshot: () => state,
    subscribe(notify) {
      listeners.add(notify);
      return () => listeners.delete(notify);
    },
    select(mode) {
      apply(mode);
      try { localStorage.setItem(key, state.mode); }
      catch { /* The choice still applies in this tab when storage is blocked. */ }
    },
  };
})();
