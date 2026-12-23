import { useEffect, useState } from 'react';
import { alertList, checkAlerts, feedFor } from './alerts.js';
import { notify } from './brief.js';
import { getEvmChain, getPublicClient } from './chains.js';
import { rates, scale } from './market.js';
import { withTimeout } from './payment.js';
import { STORAGE_KEYS } from './store.js';
import { useFeed } from './useFeed.js';
import { useLocal } from './useLocal.js';

async function feeRate(chain) {
  if (chain === 'bitcoin') {
    const response = await fetch('https://mempool.space/api/v1/fees/recommended', {
      credentials: 'omit', cache: 'no-store', redirect: 'error', referrerPolicy: 'no-referrer',
    });
    const value = response.ok && (await response.json()).halfHourFee;
    if (Number.isSafeInteger(value) && value > 0) return BigInt(value) * scale;
  } else if (chain === 'solana') {
    const { priorityFee } = await import('./wallets/solana.js');
    return await priorityFee() * scale;
  } else {
    const client = getPublicClient(chain);
    if (client && await client.getChainId() === getEvmChain(chain).id) {
      const wei = await client.getGasPrice();
      if (wei > 0n) return wei * (scale / 1000000000n);
    }
  }
  throw new Error('Network rate unavailable.');
}

async function sample(feeds) {
  const checked = Date.now();
  const data = { checked };
  await Promise.all(feeds.map(async key => {
    try {
      // A manual refresh immediately after saving must not reuse a pre-save price.
      data[key] = key === 'prices' ? await rates(true) : { checked, value: await withTimeout(feeRate(key), 12000) };
    } catch { /* Missing observations never count as zero or stop another feed. */ }
  }));
  return data;
}

function boolean(value) {
  if (typeof value !== 'boolean') throw new Error('Check notification settings.');
  return value;
}

export function useAlerts(enabled) {
  const alerts = useLocal(STORAGE_KEYS.alerts, alertList, [], true);
  const notifications = useLocal(STORAGE_KEYS.alertNotifications, boolean, false, true);
  const [preview, setPreview] = useState(null);
  const rules = alerts.value || [];
  const feeds = new Set(rules.filter(r => !r.hit).map(feedFor));
  if (preview) feeds.add(preview);
  const sources = [...feeds].sort();
  const feed = useFeed(enabled && sources.join(','), () => sample(sources), 60000);
  useEffect(() => {
    if (!feed.data || !alerts.value || document.hidden || !navigator.onLine) return;
    const next = checkAlerts(rules, feed.data, Date.now());
    if (!next.some((rule, i) => rule !== rules[i]) || !alerts.save(next)) return;
    if (notifications.value) notify('Swapper alert', {
      body: 'A target was reached. Open Alerts to review it.', tag: STORAGE_KEYS.alerts,
    }, 'alerts');
  }, [feed.data, alerts.value]);
  return { alerts, notifications, feed, setPreview, hits: rules.filter(r => r.hit && !r.read).length };
}
