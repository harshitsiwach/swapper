// Exact decimal-string amount helpers.
// Money amounts are NEVER handled as JS floats in Swapper.

const AMOUNT_RE = /^(\d+(\.\d*)?|\.\d+)$/;

export function isValidAmountString(value) {
  if (typeof value !== 'string') return false;
  const v = value.trim();
  if (!AMOUNT_RE.test(v)) return false;
  return !isZeroDecimal(v);
}

export function isZeroDecimal(value) {
  return /^0*(\.0*)?$/.test(String(value).trim().replace(/^\./, '0.'));
}

// Keep the typed text in the field without fetching a second quote for "0.50".
// Do not normalise away excess precision, even if the extra digits are zeroes.
export function quoteAmount(text, decimals) {
  if (!isValidAmountString(text)) return text;
  const [whole, fraction = ''] = text.trim().split('.');
  if (decimals != null && fraction.length > decimals) return text;
  const digits = fraction.replace(/0+$/, '');
  return `${whole.replace(/^0+/, '') || '0'}${digits ? `.${digits}` : ''}`;
}

/**
 * Convert a human decimal string ("1.5") to base units (BigInt) at `decimals`.
 * Throws if the string has more precision than `decimals` allows — silently
 * truncating a deposit amount would be dangerous.
 */
export function decimalToBaseUnits(amount, decimals) {
  const v = String(amount).trim();
  if (!AMOUNT_RE.test(v)) throw new Error(`Invalid amount: "${amount}"`);
  const [intPartRaw, fracPartRaw = ''] = v.split('.');
  const intPart = intPartRaw === '' ? '0' : intPartRaw;
  if (fracPartRaw.length > decimals) {
    throw new Error(
      `Amount "${amount}" has more than ${decimals} decimal places for this token`,
    );
  }
  const frac = fracPartRaw.padEnd(decimals, '0');
  const digits = `${intPart}${frac}`.replace(/^0+(?=\d)/, '');
  return BigInt(digits || '0');
}

/** Convert base units (BigInt) back to a trimmed human decimal string. */
export function baseUnitsToDecimalString(value, decimals) {
  const negative = value < 0n;
  const digits = (negative ? -value : value).toString().padStart(decimals + 1, '0');
  const intPart = decimals === 0 ? digits : digits.slice(0, -decimals) || '0';
  const fracPart = decimals === 0 ? '' : digits.slice(-decimals).replace(/0+$/, '');
  const cleanInt = intPart.replace(/^0+(?=\d)/, '');
  return `${negative ? '-' : ''}${cleanInt}${fracPart ? `.${fracPart}` : ''}`;
}

/** Display formatting: thousands separators, capped fractional digits. */
export function formatAmountDisplay(amount, maxFrac = 6) {
  if (amount === null || amount === undefined || amount === '') return '—';
  const v = String(amount).trim();
  if (!AMOUNT_RE.test(v.replace(/^-/, ''))) return v;
  const negative = v.startsWith('-');
  const body = negative ? v.slice(1) : v;
  const [intRaw, fracRaw = ''] = body.split('.');
  const intPart = (intRaw || '0').replace(/^0+(?=\d)/, '');
  const grouped = intPart.replace(/\B(?=(\d{3})+(?!\d))/g, ',');
  let frac = fracRaw;
  let truncated = false;
  if (frac.length > maxFrac) {
    frac = frac.slice(0, maxFrac);
    truncated = /[1-9]/.test(fracRaw.slice(maxFrac));
  }
  frac = frac.replace(/0+$/, '');
  return `${negative ? '-' : ''}${grouped}${frac ? `.${frac}` : ''}${truncated ? '…' : ''}`;
}

/** Compare two decimal strings: -1, 0, 1. */
export function compareDecimalStrings(a, b) {
  const toScaled = (s) => {
    const v = String(s).trim();
    const [i, f = ''] = v.replace(/^-/, '').split('.');
    const scaled = BigInt(`${i || '0'}${f.padEnd(30, '0')}`.replace(/^0+(?=\d)/, '') || '0');
    return v.startsWith('-') ? -scaled : scaled;
  };
  const av = toScaled(a);
  const bv = toScaled(b);
  return av < bv ? -1 : av > bv ? 1 : 0;
}

export function sanitizeAmountInput(raw) {
  return String(raw).replace(/,/g, '').replace(/[^\d.]/g, '')
    .replace(/(\..*)\./g, '$1');
}
