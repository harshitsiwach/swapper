// localStorage-backed persistence helpers (browser only, guarded).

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
  orders: 'swapper-orders-v1',
  game: 'swapper-game-v1',
  customAssets: 'swapper-custom-assets-v1',
  integrator: 'swapper-integrator-v1',
};
