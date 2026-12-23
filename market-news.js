import { DOMParser, onWarningStopParsing } from '@xmldom/xmldom';
import { feedExpiry, parseHeadlines } from './src/lib/headlines.js';

// Only these two publishers need a same-origin relay. Never forward a browser's
// request headers, cookies, query string or an arbitrary URL to a publisher.
const publishers = new Map([
  ['/market-news/coindesk', { source: 'CoinDesk', url: 'https://www.coindesk.com/arc/outboundfeeds/rss/' }],
  ['/market-news/decrypt', { source: 'Decrypt', url: 'https://decrypt.co/feed' }],
]);
const feeds = new Map();

async function download({ source, url }, upstream) {
  const response = await upstream(url, {
    credentials: 'omit', redirect: 'error', signal: AbortSignal.timeout(9000), headers: { accept: 'application/rss+xml, application/xml' },
  });
  if (!response.ok || response.redirected) {
    await response.body?.cancel();
    throw new Error('Feed unavailable');
  }
  let size = 0;
  const chunks = [];
  for await (const chunk of response.body) {
    size += chunk.length;
    if (size > 256_000) throw new Error('Oversized feed');
    chunks.push(chunk);
  }
  const text = new TextDecoder('utf-8', { fatal: true }).decode(Buffer.concat(chunks));
  const parser = new DOMParser({ onError: onWarningStopParsing });
  const stories = parseHeadlines(source, text, Date.now(), parser);
  // Share only the fields the UI uses, not embedded markup or rejected links.
  const escape = value => value.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
  const items = stories.map(({ title, url, time, author }) =>
    `<item><title>${escape(title)}</title><link>${escape(url)}</link><pubDate>${new Date(time).toUTCString()}</pubDate>` +
    (author ? `<dc:creator>${escape(author)}</dc:creator>` : '') + '</item>');
  const xml = `<rss version="2.0" xmlns:dc="http://purl.org/dc/elements/1.1/"><channel>${items.join('')}</channel></rss>`;
  return { xml, validUntil: feedExpiry(stories) };
}

export async function marketNews(req, res, next, upstream = fetch) {
  if (!/^\/market-news(?:[/?]|$)/.test(req.url)) return next();
  const publisher = publishers.get(req.url);
  res.setHeader('Content-Type', 'text/plain; charset=utf-8');
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('Cache-Control', 'no-store');
  if (!publisher || req.method !== 'GET') return res.writeHead(publisher ? 405 : 404).end();
  let entry = feeds.get(publisher);
  const now = Date.now();
  if (!entry || now < entry.start || now >= entry.expires) {
    entry = { start: now, expires: now + 60_000, request: download(publisher, upstream) };
    feeds.set(publisher, entry);
  }
  try {
    const { xml, validUntil } = await entry.request;
    entry.expires = Math.min(entry.expires, validUntil);
    res.end(xml);
  } catch {
    if (feeds.get(publisher) === entry) feeds.delete(publisher);
    res.writeHead(503).end('Feed unavailable');
  }
}
