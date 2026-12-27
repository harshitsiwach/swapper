import React, { useSyncExternalStore } from 'react';

export function Wordmark() {
  return <>
    <svg className="swap-mark" width="36" height="36" viewBox="0 0 36 36" aria-hidden="true">
      <path d="M8 13h20l-5-5M28 23H8l5 5" stroke="currentColor" strokeWidth="3.6"
        fill="none" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
    Swapper
  </>;
}

export function useAppearance() {
  const { subscribe, getSnapshot } = window.swapperAppearance;
  return useSyncExternalStore(subscribe, getSnapshot);
}

export function Appearance() {
  const { mode } = useAppearance();
  return <label className="appearance" title={`Appearance: ${mode}`}>
    <svg width="21" height="21" viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor"
      strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      {mode === 'system' && <><circle cx="12" cy="12" r="9" /><path fill="currentColor" d="M12 3a9 9 0 0 0 0 18Z" /></>}
      {mode === 'dark' && <path d="M20.8 13.5A9 9 0 0 1 10.5 3.2a9 9 0 1 0 10.3 10.3Z" />}
      {mode === 'light' && <><circle cx="12" cy="12" r="4" /><path d="M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5m11 11L19 19M5 19l1.5-1.5m11-11L19 5" /></>}
    </svg>
    <select aria-label="Appearance" value={mode} onChange={event => window.swapperAppearance.select(event.target.value)}>
      <option value="system">System</option>
      <option value="light">Light</option>
      <option value="dark">Dark</option>
    </select>
  </label>;
}
