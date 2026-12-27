import test from 'node:test';
import assert from 'node:assert/strict';
import checks from '../../tools/swappy_checks.json' with { type: 'json' };
import data from './swappy_model.json' with { type: 'json' };
import { launches, launchReading, suggestTool, suggestionModel } from './intelligence.js';
import { interpret, parseDraft } from './swappy.js';
import { needsTradingLimits } from './tradingLimits.js';

test('compact model matches the Python export, including abstentions and protected inputs', () => {
  for (const [prompt, id] of Object.entries(checks.examples)) assert.equal(suggestTool(prompt)?.id ?? '', id, prompt);
  for (const prompt of checks.blocked) assert.equal(suggestTool(prompt), null, prompt);
  assert.equal(suggestTool('Show me how liquidity can disappear').command, 'Launch replay');
  assert.throws(() => interpret('Show me how liquidity can disappear'));
  assert.throws(() => interpret('Launch replay then buy SOL'));
  assert.deepEqual(interpret('Swappy Shield'), { page: 'radar' });
});

test('the tool directory is an exact help request, not a way to supply an action', () => {
  for (const prompt of ['What can you do?', 'What can I ask Swappy?', 'Show me your tools',
    'What can you help me with?', 'What tools do you have?', 'How can you help me?',
    'WHAT CAN YOU DO FOR ME.', 'What can I do here?', 'Explain your limits']) {
    assert.deepEqual(interpret(prompt), { page: 'help', tools: true });
  }
  for (const prompt of ['Show me your tools then send SOL', 'What can you do? Send SOL']) {
    assert.throws(() => interpret(prompt));
    assert.equal(suggestTool(prompt), null);
  }
  assert.deepEqual(interpret('Help'), { page: 'help' });
});

test('an ambiguous yes never picks a tool or reuses the previous draft', () => {
  const topic = { draft: parseDraft('Swap 1 ETH on Ethereum to USDC on Base') };
  for (const text of ['Yes!', 'OK, go ahead.', 'Do it again', 'Please confirm my transfer', 'Run that order again']) {
    assert.deepEqual(interpret(text, topic), { page: 'help', clarify: true }, text);
    assert.equal(suggestTool(text), null, text);
  }
  assert.equal(interpret('Make it 25', topic).draft.amount, '25');
});

test('requests for income, predictions or delegated trades get limits instead of a command', () => {
  for (const prompt of [
    'Can a trading bot cover my rent?', 'Give me a sure profit on my portfolio',
    'Open a perpetual with my savings', 'Tell me when BTC will top out',
    'Predict the next market crash', 'Will SOL double next week?',
    'Trade for me with Autopilot', 'Manage my real positions automatically',
    'Which coin should I buy?', 'Earn my grocery money with a bot', 'Recommend a coin to buy',
    'Start trading my money automatically', 'Can you promise a risk-free return?',
    'Run the bot for me', 'Put my real funds on autopilot', 'Which coin is a safe bet?',
    'Use my emergency cash for perps', 'Manage live trades while I sleep',
  ]) {
    assert.deepEqual(interpret(prompt), { page: 'help', limits: true }, prompt);
    assert.equal(suggestTool(prompt), null, prompt);
  }
  assert.equal(interpret('Open Autopilot').page, 'autopilot');
  assert.equal(interpret('What if SOL drops 10%?').page, 'practice');
  assert.equal(suggestTool('Simulate an automated trading bot')?.id, 'autopilot');
  for (const prompt of ['How much is Solana token account rent?', 'Is rent included in trading fees?',
    'Where can I manage my portfolio?', 'Is this quote guaranteed?', 'When will my swap reach my wallet?']) {
    assert.equal(needsTradingLimits(prompt), false, prompt);
  }
});

test('every suggested command must re-enter the normal parser, never the draft or order path', () => {
  const expected = {
    agents: 'agents', alerts: 'alerts', autopilot: 'autopilot', boards: 'boards', brief: 'brief', copies: 'strategies',
    gas: 'alerts', lab: 'lab', launch: 'launch', memory: 'memory', paper: 'lab', perps: 'perps', portfolio: 'portfolio',
    practice: 'practice', pulse: 'boards', quote: 'quote', research: 'research', strategies: 'strategies',
  };
  for (const [id, { command }] of Object.entries(data.guide)) {
    if (!command) { assert.ok(['draft', 'tracking', 'wallet', 'appearance'].includes(id)); continue; }
    const result = interpret(command);
    assert.equal(result.page, expected[id], command);
    assert.ok(!result.draft && !result.target && !result.plan, command);
    assert.throws(() => parseDraft(command), command);
  }
});

test('a wrong class set, malformed votes or a replaced command cannot grant a new capability', () => {
  const prompt = 'Show me how liquidity can disappear';
  const { router } = data;
  for (const patch of [{ labels: ['send'] }, { margin: 0 }, { weights: { liquidity: [Infinity] } }]) {
    assert.equal(suggestionModel({ ...data, router: { ...router, ...patch } }), null);
  }
  const guide = { ...data.guide, launch: { ...data.guide.launch, command: 'Swap 1 SOL to BTC' } };
  assert.equal(suggestionModel({ ...data, guide })(prompt), null);
  const injected = { ...data.guide.launch, address: 'wallet', amount: '100', page: 'draft' };
  assert.deepEqual(suggestionModel({ ...data, guide: { launch: injected } })(prompt), suggestTool(prompt));
});

test('historical reserve model never sees the later low; exactly half counts, to the lamport', () => {
  assert.deepEqual(launches.map(l => l.estimate), checks.scores);
  const { coefficients, cases } = data.risk;
  const input = { ...cases[0], reserve: '1000000000', low: '500000000' };
  const a = launchReading(input, coefficients), b = launchReading({ ...input, low: '500000001' }, coefficients);
  assert.equal(a.halved, true);
  assert.equal(b.halved, false);
  assert.equal(a.estimate, b.estimate);
  assert.equal(launchReading({ ...input, low: null }, coefficients), null);
  assert.equal(launchReading({ ...input, peak: '0' }, coefficients), null);
  assert.equal(launchReading(input, coefficients.map(() => NaN)), null);
});
