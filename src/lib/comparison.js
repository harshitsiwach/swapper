import { baseUnitsToDecimalString, decimalToBaseUnits } from './amount.js';
import { getAssetById } from './assets.js';
import { percent } from './market.js';
import { matchesQuote } from './orders.js';

function estimate(quote, selected) {
  const hops = quote.route.slice(0, -1);
  return {
    venues: hops.map(step => step.venue),
    via: hops.slice(0, -1).map(step => step.to),
    output: quote.estimated_amount_out,
    expires: Date.parse(quote.expires_at),
    selected,
  };
}

// A candidate can have the SAME id as the selected quote. Keep only display
// data, never the nested quote, preliminary rankings or gross hop outputs.
export function routeEstimates(quote, audit, now) {
  if (quote.quote_mode !== 'optimal') return [];
  const rows = [estimate(quote, true)];
  for (const group of [audit?.single_hop?.candidates, audit?.multi_hop?.routes]) {
    if (!Array.isArray(group)) continue;
    for (const item of group) {
      if (item?.status !== 'quoted' || item.best !== false || !item.quote) continue;
      const candidate = { format: quote.format, ...item.quote };
      if (matchesQuote(candidate, quote, now)) rows.push(estimate(candidate, false));
    }
  }
  return rows;
}

const places = amount => amount.split('.')[1]?.length ?? 0;

export function compareRoutes(quote, now) {
  if (!(Date.parse(quote.expires_at) > now)) return { rows: [] };
  const live = quote.estimates.filter(row => row.expires > now);
  const precision = live.reduce((max, row) => Math.max(max, places(row.output)), 0);
  const units = row => decimalToBaseUnits(row.output, precision);
  const paths = new Map();
  for (const row of live) {
    const key = JSON.stringify([row.venues, row.via]);
    const prior = paths.get(key);
    if (!prior || (!prior.selected && units(row) > units(prior))) paths.set(key, row);
  }
  const rows = [...paths.values()].sort((a, b) => units(a) > units(b) ? -1 : units(a) < units(b) ? 1 : 0);
  const gap = rows.length < 2 ? null : baseUnitsToDecimalString(units(rows[0]) - units(rows[1]), precision);
  return { rows, gap };
}

export function priceDifference(quote, rates, now) {
  if (!(Date.parse(quote.expires_at) > now) || !(rates?.checked <= now) || now - rates.checked >= 90000) return null;
  const from = rates.values[getAssetById(quote.from)?.ticker];
  const to = rates.values[getAssetById(quote.to)?.ticker];
  if (!from || !to) return null;
  const precision = Math.max(places(quote.amount_in), places(quote.estimated_amount_out));
  const sent = decimalToBaseUnits(quote.amount_in, precision) * from;
  const net = decimalToBaseUnits(quote.estimated_amount_out, precision) * to;
  return percent(net - sent, sent, true);
}
