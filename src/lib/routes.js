export const workspaceLinks = new Map([
  ['#swappy', 'brief'], ['#practice', 'practice'], ['#explain', 'quote'], ['#portfolio', 'portfolio'],
  ['#boards', 'boards'], ['#strategies', 'strategies'], ['#lab', 'lab'], ['#research', 'research'], ['#alerts', 'alerts'],
  ['#agents', 'agents'], ['#launch-replay', 'launch'], ['#meme-radar', 'radar'], ['#memory', 'memory'], ['#help', 'help'],
  ['#gas', 'gas'], ['#feed', 'feed'],
]);
const aliases = new Map([['#markets', '#boards'], ['#brief', '#swappy']]);

// The server and the installed app must agree on which paths launch the SPA.
const mainPages = ['#swap', '#activity', '#wallets', '#perps', '#meme-perps', '#autopilot', '#predictions', '#invite'];
export const isPerpsRoute = hash => hash === '#perps' || hash === '#meme-perps' || hash === '#autopilot';
const pages = ['#index.html', '#home', '#app', '#welcome', ...mainPages, ...workspaceLinks.keys(), ...aliases.keys()];
export const launchPaths = ['/', ...pages.flatMap(page => [`/${page.slice(1)}`, `/${page.slice(1)}/`])];

export const siteHeaders = {
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'no-referrer',
  'Content-Security-Policy': "frame-ancestors 'none'; base-uri 'none'; object-src 'none'; " +
    "script-src 'self' https://challenges.cloudflare.com; worker-src 'self' blob:; manifest-src 'self'; form-action 'self'",
};

// Neither the public site nor the tutorial should cover a returning user's
// wallet, outstanding order or storage recovery warning.
export function firstVisit() {
  const { pathname, search, hash } = window.location;
  if (hash || search) return false;
  if (/^\/welcome\/?$/.test(pathname)) return true;
  if (!['/', '/index.html', '/app', '/app/'].includes(pathname)) return false;
  try { return !Object.keys(window.localStorage).some(key => key.startsWith('swapper-')); }
  catch { return false; }
}

export function websiteVisit(installed) {
  const { pathname, hash, search, protocol } = window.location;
  if (!['http:', 'https:'].includes(protocol)) return false;
  // A shared campaign URL is always public, even with a saved login or
  // an unfamiliar fragment. Legacy /#... and wallet callbacks still work.
  if (/^\/home\/?$/.test(pathname)) return true;
  const section = ['#top', '#features', '#meet-swappy', '#faq'].includes(hash);
  return !installed && pathname === '/' && !search && (section || firstVisit());
}

export function currentRoute() {
  const hash = window.location.hash || `#${window.location.pathname.slice(1).replace(/\/$/, '')}`;
  return aliases.get(hash) ?? (mainPages.includes(hash) || workspaceLinks.has(hash) ? hash : '#swap');
}
