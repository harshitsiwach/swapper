export const workspaceLinks = new Map([
  ['#swappy', 'brief'], ['#practice', 'practice'], ['#explain', 'quote'], ['#portfolio', 'portfolio'],
  ['#boards', 'boards'], ['#strategies', 'strategies'], ['#lab', 'lab'], ['#research', 'research'], ['#alerts', 'alerts'],
  ['#agents', 'agents'], ['#memory', 'memory'], ['#help', 'help'],
]);
const aliases = new Map([['#markets', '#boards'], ['#brief', '#swappy']]);

// The server and the installed app must agree on which paths launch the SPA.
const mainPages = ['#swap', '#activity', '#wallets', '#perps', '#autopilot'];
const pages = ['#index.html', '#welcome', ...mainPages, ...workspaceLinks.keys(), ...aliases.keys()];
export const launchPaths = ['/', ...pages.flatMap(page => [`/${page.slice(1)}`, `/${page.slice(1)}/`])];

export function currentRoute() {
  const hash = window.location.hash || `#${window.location.pathname.slice(1).replace(/\/$/, '')}`;
  return aliases.get(hash) ?? (mainPages.includes(hash) || workspaceLinks.has(hash) ? hash : '#swap');
}
