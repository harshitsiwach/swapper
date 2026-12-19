export const cleanLabel = (value, max) => typeof value === 'string' && value.length <= max &&
  !/[<>\p{Cc}\p{Cf}]/u.test(value) && value.trim();

export const headlineLifetime = 72 * 3600000;
export const feedExpiry = stories => Math.max(...stories.map(story => story.time)) + headlineLifetime;

export function articleURL(source, url) {
  if (typeof url !== 'string' || !['CoinDesk', 'Decrypt'].includes(source)) return false;
  const pattern = source === 'CoinDesk' ? /^https:\/\/www\.coindesk\.com\/[a-z0-9-]+\/\d{4}\/\d\d\/\d\d\/[\w-]+\/?$/ :
    /^https:\/\/decrypt\.co\/\d+\/[\w-]+\/?$/;
  return url.length <= 360 && pattern.test(url);
}

// The server and browser must agree on what can be cached as a usable feed.
export function parseHeadlines(source, xml, checked, parser = new DOMParser()) {
  if (/<!DOCTYPE|<!ENTITY|[\u0000-\u0008\u000b\u000c\u000e-\u001f\ufffe\uffff]/i.test(xml)) {
    throw new Error('Invalid feed');
  }
  const doc = parser.parseFromString(xml, 'application/xml');
  const root = doc.documentElement;
  if (root?.tagName !== 'rss' || doc.getElementsByTagName('parsererror').length) throw new Error('Invalid feed');
  const children = (node, name) => Array.from(node.children).filter(child => child.tagName === name);
  const channels = children(root, 'channel');
  if (channels.length !== 1) throw new Error('Invalid feed');
  const stories = children(channels[0], 'item').slice(0, 100).flatMap(item => {
    const field = key => {
      const fields = children(item, key);
      return fields.length === 1 && !fields[0].children.length ? fields[0].textContent.trim() : '';
    };
    const title = cleanLabel(field('title').replace(/\s+/g, ' '), 240);
    const url = field('link'), time = Date.parse(field('pubDate'));
    const author = cleanLabel(field('dc:creator'), 90);
    return title && articleURL(source, url) && time <= checked && checked - time < headlineLifetime ?
      [{ title, source, author, url, time, checked }] : [];
  });
  if (!stories.length) throw new Error('No usable headlines');
  return stories;
}
