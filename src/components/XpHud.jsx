import React from 'react';
import { motion, useReducedMotion } from 'framer-motion';
import { levelForXp, evaluateAchievements } from '../lib/game.js';

export function XpHud({ xp = 0, stats, compact = false }) {
  const lvl = levelForXp(xp);
  const reduced = useReducedMotion();
  const unlockedCount = stats ? evaluateAchievements(stats).filter((a) => a.unlocked).length : 0;
  return (
    <div className={`xp-hud ${compact ? 'xp-hud-compact' : ''}`} title={`${lvl.xp} XP — ${lvl.intoLevel} XP into level ${lvl.level}`}>
      <div className="xp-level-badge" aria-label={`Level ${lvl.level}: ${lvl.name}`}>
        <span className="xp-level-num">{lvl.level}</span>
        <span className="xp-level-name">{lvl.name}</span>
      </div>
      <div className="xp-bar-wrap">
        <div className="xp-bar-toprow">
          <span className="xp-num">{lvl.xp} XP</span>
          {lvl.nextMin ? (
            <span className="xp-next">{lvl.nextMin - lvl.xp} to {lvl.nextName}</span>
          ) : (
            <span className="xp-next">MAX LEVEL</span>
          )}
          {stats ? <span className="xp-next">★ {unlockedCount}</span> : null}
        </div>
        <div className="xp-bar" role="progressbar" aria-label="Experience points" aria-valuenow={lvl.xp} aria-valuemin={0} aria-valuemax={lvl.nextMin ?? lvl.xp}>
          <motion.div
            className="xp-bar-fill"
            initial={false}
            animate={{ width: `${Math.round(lvl.progress * 100)}%` }}
            transition={reduced ? { duration: 0 } : { type: 'spring', stiffness: 90, damping: 20 }}
          />
        </div>
      </div>
    </div>
  );
}

export function Achievements({ stats }) {
  const list = evaluateAchievements(stats);
  return (
    <section className="achievements-panel" aria-label="Achievements">
      <div className="achievement-grid">
        {list.map((a) => (
          <motion.div
            key={a.id}
            className={`achievement ${a.unlocked ? 'unlocked' : 'locked'}`}
            initial={a.unlocked ? { scale: 0.8, rotate: -4 } : false}
            animate={{ scale: 1, rotate: a.unlocked ? -1 : 0 }}
            title={a.desc}
          >
            <span className="achievement-star" aria-hidden="true">{a.unlocked ? '★' : '☆'}</span>
            <span className="achievement-name">{a.name}</span>
            <span className="achievement-desc">{a.desc}</span>
          </motion.div>
        ))}
      </div>
    </section>
  );
}
