# Swapper

Keep Swappy and the arcade artwork playful. The workspace should be quiet
enough to check an amount, a network and the next action at a glance.

## Paint

Use the semantic tokens in `src/index.css`, `Shared/SwapperStyle.swift`
and `Appearance.kt`. Light and dark are the same brand, not two products.

| Role | Light | Dark |
| --- | --- | --- |
| Paper | `#f8f6ef` | `#121517` |
| Card | `#fffefa` | `#1d2124` |
| Send well | `#f1f1eb` | `#30363a` |
| Receive well | `#e8f6ef` | `#1e3532` |
| Ink | `#191c1d` | `#f6f5ee` |
| Positive | `#006143` | `#79edbe` |
| Warning | `#8f4700` | `#ffcb82` |
| Danger | `#a32432` | `#ff99a5` |

- Reserve fixed gold `#ffd22f` with fixed ink `#191c1d` for the mark,
  primary actions and selections. Tinted panels use adaptive paint.
- Use a faint dot grid, a warm wash and mint bounce on paper. Reserve bold
  strokes and hard shadows for the main surface; avoid boxes inside boxes.
- Keep token artwork true to the asset. Keep QR codes black on white.

## Type and interaction

Bundle Manrope locally. Use Medium for copy, Bold for controls, ExtraBold
for headings and amounts. Use tabular digits for moving values and monospace
for identifiers. Archivo Black is the sign on the arcade machine, not UI text.
Use ink for focus, a minimum 44 point target, and labels as well as color.
Reserve space for quotes. Respect reduced motion.

## Voice

Explain what comes next in plain language. Distinguish estimates from
settlement and virtual balances from funds. Say what was checked, and when.
Never present practice results as a forecast or a tap as a wallet signature.
