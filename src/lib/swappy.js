import { ASSETS, CHAIN_META, getAssetById } from './assets.js';
import { baseUnitsToDecimalString, decimalToBaseUnits, isValidAmountString } from './amount.js';
import { marketName, symbols } from './market.js';
import { readStrategy } from './strategies.js';
import { needsTradingLimits, vagueReply } from './tradingLimits.js';

export { marketName, markets, symbols } from './market.js';
export const sections = {
  sentiment: 'Bitcoin sentiment', trending: 'Trending searches', news: 'Market headlines',
  volume: 'Trading volume', tvl: 'Chain TVL',
};
export const lenses = { change: 'Change', range: 'Range', dip: 'Biggest dip' };
export const defaultBoard = {
  symbols: symbols.slice(0, 3), period: 'day', lens: 'change', sections: Object.keys(sections), intelFirst: false,
};
export const boardTitle = board => board.symbols.length > 3 ? `${board.symbols.length} markets` : board.symbols.join(' + ');
export const boardKey = 'swapper-boards-v1';
export const memoryKey = 'swapper-preferences-v1';
export const lessons = [
  ['costs', 'If SOL stays flat, do you break even?', ['Yes', 'No'], 1, 'The route costs $1 and wallet gas costs another $0.50.'],
  ['gas', 'What pays for gas on Base?', ['ETH', 'USDC'], 0, 'Keep ETH for the network fee, even if you swap USDC.'],
  ['network', 'Which network receives the SOL?', ['Base', 'Solana'], 1, 'Check the receiving network separately from the sending network.'],
];
export const uniqueList = (values, allowed) => Array.isArray(values) && values.length <= allowed.length &&
  new Set(values).size === values.length && values.every(v => allowed.includes(v));

export function preferences({ favorites, guided, learned }) {
  if (!uniqueList(favorites, symbols) || !favorites.length || typeof guided !== 'boolean' ||
      !uniqueList(learned, lessons.map(([id]) => id))) throw new Error('Choose supported markets and practice checks.');
  return { favorites, guided, learned };
}

export function completeLesson(memory, id) {
  if (!memory || memory.learned.includes(id)) return memory;
  return preferences({ ...memory, learned: [...memory.learned, id] });
}

function layout(board) {
  const { name, symbols: picks, period, lens, sections: parts, intelFirst } = board;
  if (typeof name !== 'string' || !/^[a-z\d][a-z\d +&-]{0,23}$/i.test(name) || name !== name.trim()) {
    throw new Error('Choose a name of 1-24 letters, numbers, spaces, +, & or -.');
  }
  if (!uniqueList(picks, symbols) || !picks.length || !['week', 'day'].includes(period) ||
      typeof lens !== 'string' || !Object.hasOwn(lenses, lens) || !uniqueList(parts, Object.keys(sections)) ||
      typeof intelFirst !== 'boolean' || (intelFirst && !parts.length)) throw new Error('Check the selected markets and sections.');
  return { name, symbols: picks, period, lens, sections: parts, intelFirst };
}

export function boardLibrary(items) {
  if (!Array.isArray(items) || items.length > 8) throw new Error('Save up to eight boards. Remove one to make room.');
  const boards = items.map(layout);
  if (new Set(boards.map(b => b.name.toLowerCase())).size !== boards.length) throw new Error('Choose a different board name.');
  return boards;
}

// Bind each network to its ticker. Never strip words from a network name
// or infer the payment side from the location of a number alone.
const payment = '(?<raw>[0-9.]+) (?<source>[a-z][a-z0-9.]*)(?: (?:on|from) (?<sourceChain>[a-z0-9]+))?';
const receipt = '(?<target>[a-z][a-z0-9.]*)(?: on (?<targetChain>[a-z0-9]+))?';
const command = new RegExp(`^(?:please )?(?:(?:swap|trade|convert|exchange|quote|turn|change) (?:my )?)?${payment} (?:to|into|for) ${receipt}(?: please)?$`);
const receiveQuestion = new RegExp(`^how much ${receipt}(?: (?:would|will|could|can) i (?:get|receive))? (?:for|using|with) ${payment}$`);

// A draft is only three fields sourced from the registry and an exact user quantity.
// No provider, wallet, order or transaction data enters command interpretation.
export function parseDraft(input) {
  if (input.length > 180) throw new Error('Use one short request at a time.');
  const text = input.trim().toLowerCase().replace(/\?$/, '').replace(/\s+/g, ' ').replaceAll('bnb chain', 'bsc');
  const fields = (command.exec(text) || receiveQuestion.exec(text))?.groups;
  if (!fields) {
    throw new Error('Put the amount before the token you want to send. Try "Swap 1 SOL for BTC".');
  }
  const { raw, source, sourceChain, target, targetChain } = fields;
  if (!isValidAmountString(raw)) throw new Error('Use a positive decimal token amount, not dollars.');
  function resolve(symbol, network) {
    const matches = ASSETS.filter(({ ticker, chain }) => ticker.toLowerCase() === symbol && (!network || network === chain));
    if (!matches.length) throw new Error('Only registered tokens and networks. Do not include an address or payment instructions.');
    if (matches.length !== 1) throw new Error(`Which network for ${matches[0].ticker}? Add "on" and the network name.`);
    return matches[0];
  }
  const from = resolve(source, sourceChain), to = resolve(target, targetChain);
  if (from.id === to.id || from.decimals == null) throw new Error('Choose distinct markets and a sending asset with known precision.');
  return { from: from.id, to: to.id, amount: baseUnitsToDecimalString(decimalToBaseUnits(raw, from.decimals), from.decimals) };
}

const modules = {
  news: 'news', headlines: 'news', stories: 'news', mood: 'sentiment', sentiment: 'sentiment',
  fear: 'sentiment', greed: 'sentiment', trends: 'trending', trending: 'trending', searches: 'trending',
  volume: 'volume', volumes: 'volume', ecosystem: 'tvl', tvl: 'tvl',
};
const allowed = new Set(`a about add all an and are assets at been big biggest board boards brief build can chain chains change changes
  chart charts check coins compare comparison compared crypto current daily dashboard dashboards data day did display doing
  drawdown drop drops dip dips fell for from get give had has have high highest how i in include including index intel intelligence
  is it its last latest like live locked look low make market markets me month monthly most move moved movers my new now of on one
  only open or over past performance please price prices pullback range recent return returns risk risky see show
  stablecoins stats swappy that the their them these this to today tokens top total track tracking trading updates usd value versus
  view vs want was watch week weekly what which with worth would year yearly you 1d 24h 1w 7d 1m 30d 1y`.split(/\s+/));

const toolQuestions = new Set([
  'what can you do', 'what can swappy do', 'what can you do for me', 'what can i do here',
  'what can i ask', 'what can i ask swappy', 'what can i ask you', 'what can you help me with',
  'how can you help', 'how can you help me', 'what tools do you have', 'what are your capabilities',
  'how do i use swappy', 'show me your tools', 'swappy tools', 'explain your limits',
]);

export function interpret(input, topic, favorites = defaultBoard.symbols) {
  const text = input.trim().toLowerCase().replace(/[?!]$/, '').replace(/\s+/g, ' ').replace("what's", 'what is');
  if (!text || text.length > 180) throw new Error('Use one short request at a time.');
  if (/^(?:(?:show (?:me )?|open )(?:the )?)?(?:market feed|public trades|crypto news|what (?:are )?(?:people|others) (?:are )?trading)$/.test(text)) return { page: 'feed' };
  if (needsTradingLimits(text)) return { page: 'help', limits: true };
  if (vagueReply(text)) return { page: 'help', clarify: true };
  if (toolQuestions.has(text.replace(/[.?! ]+$/, ''))) return { page: 'help', tools: true };
  if (/^(?:show (?:me )?|open )?(?:meme radar|swappy shield|meme ?coins|new solana tokens|exit preview)$/.test(text)) return { page: 'radar' };
  if (/^(?:open )?launch replay$/.test(text)) return { page: 'launch' };
  if (text === 'research') return { page: 'research' };
  if (/^(?:show |open )?(?:swappy )?autopilot$/.test(text)) return { page: 'autopilot' };
  if (/^(?:show |open )?(?:agent dashboard|my agents|strategy performance)$/.test(text)) return { page: 'agents' };
  if (/^(?:show |open )?(?:hyperliquid |paper )?(?:perps|perpetuals|perps market)$/.test(text)) return { page: 'perps' };
  if (text.startsWith('swappy1')) return { page: 'strategies', plan: readStrategy(input) };
  if (/^(?:show |open )?(?:my copies|my strategies|saved strategies)$/.test(text)) return { page: 'strategies', view: 'copies' };
  if (/^(?:(?:show (?:me )?|browse |open )?(?:strategies|strategy (?:library|market|marketplace))|copy (?:a strategy|strategy|strategies|trading))$/.test(text)) {
    return { page: 'strategies' };
  }
  if (/^(?:show |open |edit |forget )?(?:my |swappy )?(?:memory|preferences)$/.test(text)) return { page: 'memory' };
  if (/^(?:(?:show|give) (?:me )?|open )?(?:my |today's )?(?:daily |morning |market )?brief(?:ing)?$/.test(text)) return { page: 'brief' };
  if (/^(?:explain (?:this |my )?(?:quote|fees)|quote costs)$/.test(text)) return { page: 'quote' };
  if (/^(?:help|support|how do i swap|how does this work)$/.test(text)) return { page: 'help' };
  if (/^(?:(?:open|show) )?(?:my )?(?:price )?alerts$/.test(text)) return { page: 'alerts' };
  const priceAlert = text.match(/^(?:alert me|notify me)(?: when)?(?: ([a-z]+))?(?: (?:falls|drops|rises|goes))? (above|below) \$?((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?)(?: usd)?$/);
  if (priceAlert) {
    const symbol = priceAlert[1] && priceAlert[1] !== 'it' ? marketName(priceAlert[1]) : topic?.focus;
    if (!symbol) throw new Error('Name a supported market. Try "Alert me when ETH falls below $2,000".');
    return { page: 'alerts', symbol, direction: priceAlert[2], target: priceAlert[3].replaceAll(',', '') };
  }
  const gasAlert = text.match(/^(?:alert me when )?([a-z]+) gas (?:falls )?below (\d+(?:\.\d+)?) gwei$/);
  if (gasAlert && CHAIN_META[gasAlert[1]]?.type === 'evm') {
    return { page: 'alerts', chain: gasAlert[1], target: gasAlert[2] };
  }
  if (text === 'gas tracker' || text === 'gas alerts') return { page: 'alerts', chain: 'ethereum' };
  if (/^(?:(?:show |check )?my (?:portfolio|balances)|what moved in my (?:wallet|portfolio))$/.test(text)) {
    return { page: 'portfolio' };
  }
  if (/^(?:show |check )?my stablecoins$/.test(text)) return { page: 'portfolio', scope: 'stable' };
  if (/^(?:show |what is )?(?:my )?largest network$/.test(text)) return { page: 'portfolio', scope: 'networks' };
  const balance = text.match(/^(?:how much ([a-z]+) do i (?:own|have)|(?:show |check )?my ([a-z]+) balance)$/);
  if (balance) {
    const symbol = marketName(balance[1] || balance[2]);
    if (!symbol) throw new Error('Try a supported market, e.g. "How much SOL do I own?"');
    return { page: 'portfolio', symbol };
  }
  if (/\b(?:research|report)\b/.test(text)) {
    const normalized = text.replace(/\.$/, '').replace(/24[ -]hours?/, '24h').replace(/(7|30)[ -]days?/, '$1d');
    const match = normalized.match(/^(?:(?:show|give) (?:me )?|open |build |create )?(?:a )?(?:deep )?(?:research(?: report)?|report)(?: on| for| about)? ([a-z]+)(?: (?:this |over |last |for )?(day|24h|1d|week|7d|1w|month|30d|1m|year|1y))?$/);
    const symbol = match?.[1] === 'it' ? topic?.focus || (topic?.symbols?.length === 1 && topic.symbols[0]) :
      match && marketName(match[1]);
    if (!symbols.includes(symbol)) throw new Error('Research one market at a time. Try "Research SOL this week".');
    const period = { '24h': 'day', '1d': 'day', '7d': 'week', '1w': 'week', '30d': 'month', '1m': 'month', '1y': 'year' };
    return { page: 'research', symbol, period: period[match[2]] || match[2] || 'week' };
  }
  const practice = text.match(/^(?:practice|trade lab)(?: (25|100|500) usdc)?$/);
  if (practice) return { page: 'practice', size: practice[1] || '100' };
  const move = text.match(/^what if sol (drops|rises|falls|gains) 10%$/);
  if (move) return { page: 'practice', move: ['drops', 'falls'].includes(move[1]) ? '-10' : '10' };
  if (/^(?:strategy lab|open strategy lab|backtest|test |paper )/.test(text)) {
    const match = text.match(/^(?:open strategy lab|strategy lab|paper (?:buy|trade|trading|portfolio)|backtest|test)(?: (sma|moving average|dca|dip))?(?: on)?(?: \$?(100|500|1,?000)(?: of| in)?)?(?: ([a-z]+))?(?: (?:this |over |last |for )?(week|month|year))?$/);
    const paper = text.startsWith('paper');
    const focused = topic?.focus || (topic?.symbols?.length === 1 && topic.symbols[0]);
    const symbol = match?.[3] ? match[3] === 'it' ? focused : marketName(match[3]) : focused || favorites[0];
    if (!match || !symbol || (paper && (match[1] || match[4])) || (!match[3] && (match[2] || text.startsWith('paper buy')))) {
      throw new Error('Try "Backtest SMA on SOL this month" or "Paper buy $100 of BTC".');
    }
    const settings = { symbol, size: match[2]?.replace(',', '') || '500', period: match[4] || 'month' };
    if (match[1] === 'dip') return { page: 'strategies', plan: { ...settings, rule: { kind: 'dip', drop: 5 } } };
    return { page: 'lab', mode: paper ? 'paper' : match[1] && match[1] !== 'dca' ? 'trend' : 'compare', ...settings };
  }
  if (topic?.draft && /^(?:make it|change amount to) [.\d]+$/.test(text)) {
    const { from, to } = topic.draft;
    const describe = id => `${getAssetById(id).ticker} on ${getAssetById(id).chain}`;
    return { page: 'draft', draft: parseDraft(`Swap ${text.split(' ').at(-1)} ${describe(from)} to ${describe(to)}`) };
  }
  if (/^(?:please )?(?:(?:swap|trade|convert|exchange|turn|change|quote)\b|how much .* (?:for|using|with) |[.\d])/.test(text)) {
    return { page: 'draft', draft: parseDraft(text) };
  }
  if (/^(?:show (?:me )?|open )?(?:my |swappy )?boards$/.test(text)) return { page: 'boards' };
  const words = text.replace(/\.$/, '').replace('total value locked', 'tvl')
    .replace(/24[ -]?hours?/, '24h').replace(/24h (?:trading )?volume/, 'volume')
    .replace(/(7|30)[ -]days?/, '$1d').split(/[\s,+&:]+/);
  const has = (...keys) => keys.some(key => words.includes(key));
  const picks = [...new Set(words.map(marketName).filter(Boolean))];
  const parts = [...new Set(words.filter(w => Object.hasOwn(modules, w)).map(w => modules[w]))];
  const board = has('board', 'boards', 'dashboard', 'dashboards');
  const inherit = has('it', 'its', 'them', 'these') || text.includes('this a board') ||
    (!picks.length && has('which', 'their') && !!topic?.symbols?.length);
  const windows = [has('day', 'today', 'daily', '1d', '24h'), has('week', 'weekly', '1w', '7d'),
    has('month', 'monthly', '1m', '30d'), has('year', 'yearly', '1y')];
  const intel = has('intel', 'intelligence');
  const compare = inherit && picks.length === 1 && has('it') && has('compare', 'with', 'vs', 'versus');
  const focus = topic?.focus || (topic?.symbols?.length === 1 && topic.symbols[0]);
  if (words.some(w => !marketName(w) && !allowed.has(w) && !Object.hasOwn(modules, w)) ||
      (inherit && (!topic?.symbols?.length || (picks.length && !compare))) ||
      (compare && (!focus || picks.includes(focus))) || (picks.length && has('stablecoins')) ||
      windows.filter(Boolean).length > 1 || windows[2] || windows[3] ||
      !(board || parts.length || picks.length || inherit || intel || has('stablecoins', 'market', 'markets'))) {
    throw new Error('Try one market question about BTC, ETH, SOL, BNB, USDC or USDT, or use an example.');
  }
  const selection = compare ? [focus, ...picks] : picks.length ? picks : inherit ? (has('it', 'its') && focus ? [focus] : topic.symbols) :
    has('stablecoins') ? ['USDC', 'USDT'] : has('all') ? symbols : favorites;
  const period = ['day', 'week'][windows.indexOf(true)] || (inherit ? topic.period : 'day');
  if (!['day', 'week'].includes(period)) throw new Error('Choose a day or a week for a chart. Longer windows are available in Research.');
  const lens = has('dip', 'dips', 'drawdown', 'drop', 'drops', 'pullback', 'risk', 'risky') ? 'dip' :
    has('range', 'high', 'low') ? 'range' : 'change';
  return { page: 'boards', board: { symbols: selection, period, lens, intelFirst: !board && (intel || parts.length > 0),
    sections: parts.length ? parts : (board || intel) && !has('only') ? Object.keys(sections) : [] } };
}
