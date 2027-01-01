import { createContext } from 'react';
import { useLocal } from './useLocal.js';

export const LiveMode = createContext(false);
export const tradingModeKey = 'swapper-trading-mode-v1';

// A preference, never a capability. Check again when leaving a queue or
// returning from a wallet: a different tab may have switched back to Paper.
export function stillLive() {
  try { return localStorage.getItem(tradingModeKey) === '"live"'; } catch { return false; }
}

export function useTradingMode() {
  const preference = useLocal(tradingModeKey, mode => mode === 'live' ? 'live' : 'paper', 'paper', true);
  return { ...preference, live: preference.value === 'live' && stillLive() };
}
