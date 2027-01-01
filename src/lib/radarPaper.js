import { cleanLabel } from './headlines.js';
import { exitLifetime, exitSizes, loadRadar, quoteReturn, radarMint, radarPins, staleToken, tokenPrograms,
  validRadarUnits } from './radar.js';
import { checkShield, staleShield } from './shield.js';

// A paper entry fixes a quantity, not a price. Never restore a live quote from storage.
function position({ mint, program, decimals, symbol, size, units, opened }) {
  if (!radarMint(mint) || !tokenPrograms.has(program) || !Number.isInteger(decimals) || decimals < 0 || decimals > 18 ||
      !symbol || cleanLabel(symbol, 18) !== symbol || !exitSizes.includes(size) || !validRadarUnits(units) ||
      !Number.isSafeInteger(opened) || opened <= 0 || opened > 8640000000000000) throw new Error('Invalid paper position.');
  return { mint, program, decimals, symbol, size, units, opened };
}

export function radarPositions(value) {
  if (!Array.isArray(value)) throw new Error('Invalid paper positions.');
  radarPins(value.map(entry => entry.mint));
  return value.map(position);
}

export function paperEntry(row, preview, now = Date.now()) {
  if (row.flagged || staleToken(row, now) || preview.mint !== row.mint || !Number.isSafeInteger(preview.checked) ||
      !Number.isSafeInteger(preview.expires) || now < preview.checked || now >= preview.expires ||
      preview.expires - preview.checked > exitLifetime) throw new Error('Check the round trip again before recording.');
  return position({ ...row, size: preview.size, units: preview.tokenUnits, opened: now });
}

export function canSell(entry, exit, now = Date.now()) {
  return exit?.mint === entry.mint && exit.size === entry.size && exit.tokenUnits === entry.units &&
    exit.program === entry.program && exit.decimals === entry.decimals && exit.opened === entry.opened &&
    Number.isSafeInteger(exit.checked) && Number.isSafeInteger(exit.expires) && exit.checked >= entry.opened &&
    exit.checked <= now && now < exit.expires && exit.expires - exit.checked <= exitLifetime;
}

export async function paperExit(entry, signal, { load = loadRadar, shield = checkShield, get, clock = Date.now } = {}) {
  const { mint, program, decimals, size, units, opened } = position(entry);
  signal.throwIfAborted();
  const start = clock();
  if (start < opened) throw new Error('Check your device clock before retrying.');
  const { rows } = await load('search', mint, signal);
  signal.throwIfAborted();
  const [row] = rows;
  if (rows.length !== 1 || row.mint !== mint || row.program !== program || row.decimals !== decimals ||
      row.flagged || staleToken(row, clock())) throw new Error('Mint data is missing, changed, stale or flagged. Exit unknown.');
  const reading = await shield(row, signal);
  signal.throwIfAborted();
  const now = clock();
  if (reading.blocked || reading.conflict || !Number.isSafeInteger(reading.at) || staleShield(reading, now) || staleToken(row, now) ||
      now < start || now - start >= exitLifetime) {
    throw new Error('Shield could not confirm the mint for this paper position. Exit unknown.');
  }
  const result = await quoteReturn(mint, size, units, signal, get, clock, start);
  const expires = Math.min(result.expires, row.updated + 300_000, reading.at + 300_000);
  if (result.checked >= expires || result.checked < now) throw new Error('Preview expired. Check again.');
  return { ...result, expires, program, decimals, opened };
}
