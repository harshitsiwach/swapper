const patterns = { tick: 22, press: 42, confirm: 58, success: [24, 40, 60], error: [56, 56, 56] };
let nextTick = 0;

export function haptic(kind = 'tick') {
  if (!navigator.vibrate || !navigator.maxTouchPoints || document.hidden ||
      window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  const now = performance.now();
  if (kind === 'tick' && now < nextTick) return;
  // A moving wheel must not cut off a result pattern.
  nextTick = now + (kind === 'tick' ? 60 : kind === 'press' ? 80 : 180);
  try { navigator.vibrate(patterns[kind]); } catch { /* Optional on touch browsers. */ }
}
