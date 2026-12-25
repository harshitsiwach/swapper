// localStorage-backed persistence helpers (browser only, guarded).

import { restoreOrders } from './orders.js';

// Unlike cosmetic progress, history must never silently fall back to [] or
// overwrite a newer snapshot from another tab.
export function openOrderHistory(storage) {
  try {
    storage ??= window.localStorage;
    const key = STORAGE_KEYS.orders;
    let previous = storage.getItem(key);
    const orders = restoreOrders(previous === null ? [] : JSON.parse(previous));
    function isCurrent() {
      try { return storage.getItem(key) === previous; }
      catch { return false; }
    }
    return {
      orders, isCurrent,
      save(next) {
        if (!isCurrent()) return false;
        try {
          const raw = JSON.stringify(next);
          if (raw !== previous) {
            storage.setItem(key, raw);
            if (storage.getItem(key) !== raw) return false;
            previous = raw;
          }
          return true;
        } catch { return false; }
      },
    };
  } catch { return null; }
}

export function readJSON(key, fallback) {
  try {
    const raw = window.localStorage.getItem(key);
    return raw ? JSON.parse(raw) : fallback;
  } catch {
    return fallback;
  }
}

export function writeJSON(key, value) {
  try {
    window.localStorage.setItem(key, JSON.stringify(value));
  } catch {
    // storage full/blocked — game progress is best-effort
  }
}

export const STORAGE_KEYS = {
  guide: 'swapper-guide-seen-v1',
  orders: 'swapper-orders-v1',
  game: 'swapper-game-v1',
  customAssets: 'swapper-custom-assets-v1',
  hideBalances: 'swapper-hide-balances-v1',
  evmConnection: 'swapper-evm-connection-v1',
  solanaConnection: 'swapper-solana-connection-v1',
  privyConnection: 'swapper-privy-connection-v1',
  pairs: 'swapper-pairs-v1',
  favorites: 'swapper-favorite-assets-v1',
  contacts: 'swapper-contacts-v1',
  watchlist: 'swapper-watchlist-v1',
  alerts: 'swapper-alerts-v1',
  alertNotifications: 'swapper-alert-notifications-v1',
  integrator: 'swapper-integrator-v1',
};
