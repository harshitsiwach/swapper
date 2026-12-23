import { decimalToBaseUnits } from './amount.js';
import { money, round, scale, summary } from './market.js';

export const reminderKey = 'swapper-brief-reminder-v1';

export function briefFocus(rows) {
  const recovery = rows.some(r => r.last.value >= r.first.value && r.dip[0] * 100n >= r.dip[1]);
  const swings = rows.some(r => r.range[0] * 20n >= r.range[1]);
  return { recovery, swings, fallback: recovery ? 'dip' : swings ? 'range' : 'change' };
}

// On browsers with a ready on-device model, let it choose one lesson, never
// financial values. Send only public pattern flags and never trigger a download.
export async function focusLesson(rows, signal) {
  const { recovery, swings, fallback } = briefFocus(rows);
  const local = { lens: fallback, engine: 'Local rules' };
  const model = globalThis.LanguageModel;
  if (!model?.availability || !model.create) return local;
  let session;
  try {
    if (await model.availability() !== 'available' || signal.aborted) return local;
    session = await model.create({ signal });
    const answer = await session.prompt(`Select a lesson about sampled markets. A dip recovered: ${recovery}. ` +
      `Large high-low spread: ${swings}. Reply only with dip, range or change.`, { signal });
    const lens = answer.trim().toLowerCase();
    return ['dip', 'range', 'change'].includes(lens) ? { lens, engine: 'On-device AI' } : local;
  } catch { return local; }
  finally { session?.destroy(); }
}

export function explanation(rows, count, lens) {
  if (rows.length !== count || !count) return 'Missing prices can change a ranking. Retry before comparing the markets.';
  const lesson = {
    dip: 'A rebound can hide how far a price fell from an earlier peak.',
    range: 'Range measures the gap between high and low, not how much you could have earned.',
    change: 'Change compares the first and last prices. It ignores costs and the path in between.',
  }[lens];
  return lens === 'range' ? `${summary(rows, count, lens)} ${lesson}` : lesson;
}

export function exposure(amount, row) {
  if (typeof amount !== 'string' || !/^\d{1,60}(?:\.\d{1,18})?$/.test(amount)) return null;
  const units = decimalToBaseUnits(amount, 18);
  const mark = point => round(point.value * units * 100n, scale * scale);
  const current = mark(row.last);
  const change = current - mark(row.first);
  return `${money(current)} / ${change > 0n ? '+' : ''}${money(change)}`;
}

export function nextMorning(date) {
  const next = new Date(date);
  next.setHours(9, 0, 0, 0);
  if (next <= date) next.setDate(next.getDate() + 1);
  return next.getTime();
}

export async function notify(title, options, hash) {
  if (globalThis.Notification?.permission !== 'granted') return;
  try {
    const registration = await navigator.serviceWorker?.getRegistration();
    if (registration?.active && registration.showNotification) {
      await registration.showNotification(title, { icon: '/icons/icon-192.png', ...options });
    } else {
      const note = new Notification(title, options);
      note.onclick = () => {
        window.focus();
        if (!document.querySelector('dialog[open], #deposit-panel, .topbar [aria-disabled=true]')) window.location.hash = hash;
      };
    }
  } catch { /* Notifications are optional; the app still displays the result. */ }
}

export function checkReminder() {
  try {
    const scheduled = Number(localStorage.getItem(reminderKey));
    const now = new Date();
    if (!scheduled || scheduled > +now) return;
    localStorage.setItem(reminderKey, String(nextMorning(now)));
    if (+now - scheduled > 3_600_000 || globalThis.Notification?.permission !== 'granted') return;
    notify('Swappy daily brief', { body: 'Open Swappy for your market update.', tag: reminderKey }, 'swappy');
  } catch { /* A denied notification or unavailable storage never blocks a quote. */ }
}
