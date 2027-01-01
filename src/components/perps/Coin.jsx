import React from 'react';
import sheet from './perp-coins.webp';
import symbols from './perp_symbols.txt?raw';

// The sheet's coordinates belong to exact contract names, never exchange IDs or volume ranks.
const grid = symbols.trim().split(/\r?\n/).map(line => line.split(' '));
const columns = grid[0].length;
const marks = new Map(grid.flatMap((row, y) => row.map((symbol, x) => [symbol, {
  backgroundImage: `url(${sheet})`,
  backgroundSize: `${columns * 100}% ${grid.length * 100}%`,
  backgroundPosition: `${x * 100 / (columns - 1)}% ${y * 100 / (grid.length - 1)}%`,
}])));

export function Coin({ coin, size = 28 }) {
  const mark = marks.get(coin);
  return <span className="icon-badge pp-coin" aria-hidden="true" data-initials={coin.split(':').at(-1).slice(0, 2)}
    style={{ '--coin-size': `${size}px` }}>
    {mark && <span style={mark} />}
  </span>;
}
