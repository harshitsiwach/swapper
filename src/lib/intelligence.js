import data from './swappy_model.json' with { type: 'json' };
import { baseUnitsToDecimalString } from './amount.js';
import { needsTradingLimits, vagueReply } from './tradingLimits.js';

// A prediction is just an index. Only these reviewed, parameter-free examples
// can fill the editor. No request, route, draft or callback comes from a model.
const commands = {
  agents: 'Agent dashboard', alerts: 'Price alerts', appearance: '', autopilot: 'Swappy Autopilot',
  boards: 'Swappy Boards', brief: 'Daily brief', copies: 'My copies', draft: '', gas: 'Gas tracker',
  lab: 'Strategy lab', launch: 'Launch replay', memory: 'Swappy Memory', paper: 'Paper trading',
  perps: 'Open perps', portfolio: 'My portfolio', practice: 'Practice', pulse: 'Markets',
  quote: 'Explain fees', research: 'Research', strategies: 'Browse strategies', tracking: '', wallet: '',
};
const labels = [...Object.keys(commands), 'other'].sort();
const bounded = (n, min, max) => Number.isSafeInteger(n) && n >= min && n <= max;

function reviewedTool(guide, id) {
  const entry = guide?.[id];
  if (!Object.hasOwn(commands, id) || commands[id] !== entry?.command ||
      typeof entry.title !== 'string' || typeof entry.detail !== 'string') return null;
  return { id, command: commands[id], title: entry.title, detail: entry.detail };
}

// Exact commands can ship independently of the frozen classifier's label set.
const radarTool = { id: 'radar', title: 'Meme Radar', command: 'Meme Radar',
  detail: 'Compare mint controls with Swappy Shield and preview a round trip in USDC. No wallet or trade.' };
export const toolDirectory = data.version === 1 ? Object.keys(commands)
  .map(id => reviewedTool(data.guide, id)).filter(Boolean).concat(radarTool)
  .sort((a, b) => a.title.localeCompare(b.title, 'en')) : [];

export function suggestionModel(bundle) {
  const { guide, router, blocked } = bundle ?? {};
  if (bundle?.version !== 1 || !Array.isArray(blocked) || !blocked.length ||
      !Array.isArray(router?.labels) || router.labels.length !== labels.length ||
      !labels.every((label, i) => router.labels[i] === label) ||
      !bounded(router.floor, 210, 360) || !bounded(router.margin, 90, 210) ||
      !router.weights || typeof router.weights !== 'object') return null;
  const weights = new Map(Object.entries(router.weights));
  if (!bounded(weights.size, 1, 4096)) return null;
  for (const [term, votes] of weights) {
    if (!/^[a-z]{1,20}( [a-z]{1,20})?$/.test(term) || !Array.isArray(votes) ||
        votes.length !== labels.length || !votes.every(v => bounded(v, -2048, 2048))) return null;
  }
  return text => {
    if (typeof text !== 'string' || text.length > 180 || /[^a-zA-Z .,?!'-]/.test(text) ||
        needsTradingLimits(text) || vagueReply(text)) return null;
    const words = text.toLowerCase().match(/[a-z]+/g) ?? [];
    if (!bounded(words.length, 2, 24) || words.some(w => w.length > 20 || blocked.includes(w))) return null;
    // A partial swap must keep its amount/network clarification, not a tool suggestion.
    if (words.some((word, i) => ['swap', 'convert', 'trade', 'exchange', 'bridge'].includes(word) &&
        (!i || (i === 1 && words[0] === 'please') || words.slice(i + 1).some(t => ['to', 'into', 'for'].includes(t))))) return null;
    const terms = new Set([...words, ...words.slice(1).map((word, i) => `${words[i]} ${word}`)]);
    const scores = labels.map(() => 0);
    for (const term of terms) weights.get(term)?.forEach((v, i) => { scores[i] += v; });
    const [first, second] = [...scores].sort((a, b) => b - a);
    if (first < router.floor || first - second < router.margin) return null;
    return reviewedTool(guide, labels[scores.indexOf(first)]);
  };
}

export const suggestTool = suggestionModel(data) ?? (() => null);

function sol(lamports) {
  if (lamports > 0n && lamports < 1000000n) return '<0.001 SOL';
  return `${baseUnitsToDecimalString((lamports + 500000n) / 1000000n, 3)} SOL`;
}

export function launchReading(row, coefficients) {
  if (!Array.isArray(coefficients) || coefficients.length !== 7 ||
      !coefficients.every(v => Number.isFinite(v) && Math.abs(v) <= 20) ||
      !bounded(row?.start, 1, 4102444800) || !bounded(row.buys, 1, 10000) || !bounded(row.sells, 0, 10000) ||
      !bounded(row.idle, 1, 60) || !bounded(row.largest, 0, 10000) ||
      ![row.reserve, row.peak, row.low].every(s => typeof s === 'string' && /^\d{1,12}$/.test(s))) return null;
  const reserve = BigInt(row.reserve), peak = BigInt(row.peak), low = BigInt(row.low);
  if (reserve < 100000000n || peak < reserve) return null;
  // Only bounded features use floating point. The outcome and amounts stay
  // in lamports. Never feed the subsequent low into the first-minute score.
  const x = [1, Math.log1p(Number(reserve / 1000000n)), Math.log1p(row.buys), Math.log1p(row.sells),
    Number((peak - reserve) * 10000n / peak) / 10000, row.largest / 10000, row.idle / 60];
  const z = x.reduce((sum, feature, i) => sum + coefficients[i] * feature, 0);
  const bar = value => ({ value: sol(value), width: Math.min(100, Number(value * 10000n / peak) / 100) });
  return {
    date: new Date(row.start * 1000).toISOString().slice(0, 19).replace('T', ' ') + ' UTC',
    buys: row.buys, sells: row.sells, idle: row.idle, largest: Math.round(row.largest / 100),
    peak: bar(peak), reserve: bar(reserve), low: bar(low), halved: 2n * low <= reserve,
    estimate: Math.round(100 / (1 + Math.exp(-z))),
  };
}

export const launches = data.version === 1 && Array.isArray(data.risk?.cases) ?
  data.risk.cases.map(row => launchReading(row, data.risk.coefficients)).filter(Boolean) : [];
