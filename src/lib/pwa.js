import { useSyncExternalStore } from 'react';

const display = window.matchMedia('(display-mode: standalone)');
export const standalone = () => display.matches || navigator.standalone === true;
let state = { installed: standalone(), prompt: null, offlineReady: false, updating: false };
const listeners = new Set();

function update(change) {
  state = { ...state, ...change };
  for (const notify of listeners) notify();
}

function subscribe(notify) {
  listeners.add(notify);
  return () => listeners.delete(notify);
}

export function useInstall() {
  return useSyncExternalStore(subscribe, () => state);
}

export function enableInstall() {
  window.addEventListener('beforeinstallprompt', event => {
    event.preventDefault();
    update({ prompt: async () => {
      update({ prompt: null });
      await event.prompt();
      return (await event.userChoice).outcome === 'accepted';
    } });
  });
  window.addEventListener('appinstalled', () => update({ installed: true, prompt: null }));
  display.addEventListener('change', () => update({ installed: standalone() }));
  if (!import.meta.env.PROD || !window.isSecureContext || !('serviceWorker' in navigator) ||
      !/^https?:$/.test(location.protocol)) return;

  const controlled = () => !!navigator.serviceWorker.controller;
  update({ offlineReady: controlled() });
  navigator.serviceWorker.register('/sw.js', { updateViaCache: 'none' }).then(registration => {
    const report = () => update({ offlineReady: controlled(), updating: !!registration.waiting && !!registration.active });
    const watch = () => {
      registration.installing?.addEventListener('statechange', report);
      report();
    };
    watch();
    registration.addEventListener('updatefound', watch);
    navigator.serviceWorker.addEventListener('controllerchange', report);
    let lastCheck = Date.now();
    document.addEventListener('visibilitychange', () => {
      if (!document.hidden && navigator.onLine && Date.now() - lastCheck > 3600000) {
        lastCheck = Date.now();
        registration.update().catch(() => {});
      }
    });
  }).catch(() => update({ offlineReady: controlled() }));
}

function observeNetwork(notify) {
  const events = ['online', 'offline', 'pageshow'];
  for (const name of events) window.addEventListener(name, notify);
  return () => {
    for (const name of events) window.removeEventListener(name, notify);
  };
}

export const useOnline = () => useSyncExternalStore(observeNetwork, () => navigator.onLine !== false);
