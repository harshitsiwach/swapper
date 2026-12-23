import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  isValidAmountString, decimalToBaseUnits, baseUnitsToDecimalString,
  formatAmountDisplay, compareDecimalStrings, sanitizeAmountInput, quoteAmount,
} from './amount.js';

test('valid amount strings', () => {
  assert.equal(isValidAmountString('0.5'), true);
  assert.equal(isValidAmountString('1'), true);
  assert.equal(isValidAmountString('.25'), true);
  assert.equal(isValidAmountString('0'), false);
  assert.equal(isValidAmountString('0.000'), false);
  assert.equal(isValidAmountString(''), false);
  assert.equal(isValidAmountString('abc'), false);
  assert.equal(isValidAmountString('-1'), false);
  assert.equal(isValidAmountString('1e3'), false);
});

test('decimalToBaseUnits exact conversion', () => {
  assert.equal(decimalToBaseUnits('1.5', 6), 1500000n);
  assert.equal(decimalToBaseUnits('0.01', 8), 1000000n);
  assert.equal(decimalToBaseUnits('2', 9), 2000000000n);
  assert.equal(decimalToBaseUnits('.5', 18), 500000000000000000n);
});

test('decimalToBaseUnits rejects excess precision instead of truncating', () => {
  assert.throws(() => decimalToBaseUnits('0.1234567', 6), /more than 6 decimal places/);
});

test('equivalent quote inputs share an amount, but invalid or over-precise text stays invalid', () => {
  for (const text of ['.5', '00.500', '0.500000']) assert.equal(quoteAmount(text, 6), '0.5');
  assert.equal(quoteAmount('123456789012345678.000000000000000001', 18), '123456789012345678.000000000000000001');
  assert.throws(() => decimalToBaseUnits(quoteAmount('0.5000000', 6), 6));
  for (const text of ['0', '1,0', '1e1', '-1']) assert.equal(isValidAmountString(quoteAmount(text, 6)), false);
});

test('baseUnits round-trip', () => {
  for (const [s, d] of [['1.5', 6], ['0.000001', 6], ['123.456', 18], ['9', 9]]) {
    assert.equal(baseUnitsToDecimalString(decimalToBaseUnits(s, d), d), s);
  }
  assert.equal(baseUnitsToDecimalString(0n, 18), '0');
  assert.equal(baseUnitsToDecimalString(1500000n, 6), '1.5');
});

test('display formatting groups and caps', () => {
  assert.equal(formatAmountDisplay('1234567.5'), '1,234,567.5');
  assert.equal(formatAmountDisplay('1.5000000001', 6).endsWith('…'), true);
  assert.equal(formatAmountDisplay('0.5000'), '0.5');
  assert.equal(formatAmountDisplay(null), '—');
});

test('decimal comparison', () => {
  assert.equal(compareDecimalStrings('1.0', '1'), 0);
  assert.equal(compareDecimalStrings('0.5', '0.50'), 0);
  assert.equal(compareDecimalStrings('2', '10'), -1);
  assert.equal(compareDecimalStrings('0.001', '0.0009'), 1);
});

test('sanitize input keeps digits and one dot', () => {
  assert.equal(sanitizeAmountInput('1,234.5.6'), '1234.56');
  assert.equal(sanitizeAmountInput('$12a3'), '123');
});
