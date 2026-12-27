import React, { useState } from 'react';
import { baseUnitsToDecimalString } from '../../lib/amount.js';
import { money, percent } from '../../lib/market.js';
import { completeLesson, lessons } from '../../lib/swappy.js';
import { Choices } from './Controls.jsx';

export function Practice({ request = {}, memory, onFinish }) {
  const [ordered] = useState(() => request.move || request.size || !memory?.value ? lessons :
    lessons.slice().sort(([a], [b]) => Number(memory.value.learned.includes(a)) - Number(memory.value.learned.includes(b))));
  const [size, setSize] = useState(request.size || '100');
  const [move, setMove] = useState(request.move || '0');
  const [step, setStep] = useState(0);
  const [answer, setAnswer] = useState(null);
  const [id, question, options, correct, reason] = ordered[step];
  const invested = BigInt(size) - 1n;
  return <div className="sw-block">
    <span className="sticker sticker-yellow">OFFLINE PRACTICE</span>
    <h2>What if SOL moves?</h2>
    <p>This example swaps USDC on Base for SOL on Solana at $50 per SOL. The route costs $1, plus $0.50 in gas.</p>
    <div className="sw-row">
      <Choices label="Sample USDC" items={{ 25: '25 USDC', 100: '100 USDC', 500: '500 USDC' }} value={size} change={setSize} />
      <Choices label="Price move" items={{ '-10': '-10%', 0: 'Flat', 10: '+10%' }} value={move} change={setMove} />
    </div>
    <div className="sw-stats">
      <span>SOL received<b>{baseUnitsToDecimalString(invested * 2n, 2)}</b></span>
      <span>Profit / loss<b>{money(invested * BigInt(move) - 150n)}</b></span>
      <span>Break-even move<b>{percent(150n, invested * 100n, true)}</b></span>
    </div>
    <h3>{step + 1}/3 &middot; {question}</h3>
    <div className="sw-actions">{options.map((option, i) => <button key={option} aria-pressed={i === answer}
      onClick={() => {
        setAnswer(i);
        if (i === correct && memory?.value) memory.save(completeLesson(memory.value, id));
      }}>{option}</button>)}</div>
    {answer !== null && <p role="status" className="sw-callout">{answer === correct ? 'Correct!' : 'Not quite.'} {reason}</p>}
    {answer === correct && <button className="sw-primary" onClick={() => {
      if (step < ordered.length - 1) { setStep(step + 1); setAnswer(null); } else onFinish();
    }}>{step === ordered.length - 1 ? 'Finish practice' : 'Next check'}</button>}
    <small>Example only. No wallet, quote, order or funds.</small>
  </div>;
}
