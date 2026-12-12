# Swapper — agent notes

Cross-chain swap front-end ("Swapper") built on the Rift Router API.
Users get live quotes, create orders, send deposits, and track delivery
in a colorful maximal-brutalist, game-like UI. React + Vite SPA.

## Commands

```sh
npm install                 # deps (use --ignore-scripts if a transitive postinstall fails)
npm run dev                 # dev server http://localhost:5173 (proxies /rift -> api.rift.trade)
npm run build               # production build to dist/
npm run preview             # preview dist/ at http://127.0.0.1:4173 (proxy included)
npm test                    # node:test unit tests for src/lib pure functions
node --test src/lib/amount.test.js   # single test file
npm run cap:sync               # build web + sync into ios/ (Capacitor)
npm run cap:open               # open the iOS project in Xcode (Mac only)
```

iPhone testing: `npm run dev -- --host` serves the PWA on the LAN
(`http://<LAN-IP>:5173`, Add to Home Screen on iOS). Mobile EVM wallets go
through WalletConnect (`VITE_WALLETCONNECT_PROJECT_ID`, see
`src/lib/wallets/evm.js`) — mobile browsers have no injected wallet.
Native iOS project is `ios/` (Capacitor, `com.swapper.app`); a signed
build needs macOS + Xcode, the web/PWA build does not.

No lint/typecheck is configured. There is no git repo in this directory yet.

## Sources of truth (read these before touching API code)

- `openAPI.txt` — despite the extension it is JSON (OpenAPI 3.1): endpoints,
  schemas, status codes, deprecated fields. Live copy:
  https://www.rift.trade/docs/openapi.json. Trust it over prose for fields.
- `llms.txt` — Rift docs dump: quickstart flow, token list (not exhaustive),
  integrator fees, per-chain deposit examples (Node scripts — patterns only;
  Swapper is a browser app, users' wallets sign, keys never enter the app).

## Architecture

- `src/lib/rift.js` — Rift client. Base URL `VITE_RIFT_API_URL` or `/rift`
  (Vite proxy in `vite.config.js`). Keyless limit is 1 req/s: requests are
  queued/spaced there — don't bypass it with raw fetch elsewhere.
- `src/lib/assets.js` — asset registry (`<chain>.<asset>` ids). Only assets
  with a verified `address` (contract/mint) get in-app token deposits;
  `decimals: null` means "resolve on-chain before sending". Never guess a
  contract address or decimals — a wrong transfer loses funds irreversibly.
  `depositModeFor()` decides evm / solana / guided flows.
- `src/lib/chains.js` — Rift chain -> viem chain (`viem/chains` exports),
  public clients, explorer URLs.
- `src/lib/wallets/evm.js` — injected wallet via viem (connect, switch/add
  chain, native + ERC-20 `transfer` deposits, balances).
- `src/lib/wallets/solana.js` — injected Solana provider (Phantom/Solflare/
  Backpack via `window`), SOL + SPL deposits. SPL deposits go to the deposit
  wallet's ATA (created/found first) — never to the mint itself.
- `src/lib/addresses.js` — destination/refund validation per chain type.
  Solana: canonical Base58 wallet only; a known mint is rejected.
- `src/lib/amount.js` — exact decimal-string math. Money is never a JS float;
  `decimalToBaseUnits` throws on excess precision rather than truncating.
- `src/lib/game.js` + `src/lib/store.js` — XP/levels/achievements and order
  history in localStorage only (`swapper-*-v1` keys). XP is cosmetic.
- `src/components/Icon.jsx` — `@web3icons/react` wrapper: tree-shakable static
  branded icons for majors, dynamic `TokenIcon`/`NetworkIcon`/`ExchangeIcon`
  fallback (client-only, not tree-shakable), letter tiles last. Dynamic icons
  are wrapped in an error boundary — keep it that way.
- `src/App.jsx` — orchestration: debounced fast quotes, optimal re-quote,
  review -> order -> deposit -> central polling loop (9s, sequential).

## Rift flow (never re-derive this)

1. `POST /quote` {from, to, amount_in} -> quote `id` + `route[]` +
   `estimated_amount_out`; expires 10 min (410 -> re-quote).
   `quote_mode: fast` (~1.5s) while typing, `optimal` (~10s) before ordering.
2. `POST /order` {quote_id, to_address[, refund_address]} -> fresh
   per-order `deposit_address`; `deposit_deadline` is 7 days out.
   Same quote + same addresses = same order (idempotent); different
   addresses -> 409. `to_address` is on the TO chain, `refund_address` on
   the FROM chain.
3. Send deposit: only the `from` asset on the `from` chain counts; exact
   `amount_in` is not required (everything sent is used; too little ->
   `underfunded`). Token deposits also need gas coin in the paying wallet.
4. Poll `GET /order/{id}`; stop at delivered / refunded / expired / frozen
   (Swapper also stops on underfunded and surfaces it — needs support).
   `GET /order?deposit_tx=` empty list means "not seen yet", not an error.
   Solana `deposit_tx`/`payout_tx` are case-sensitive signatures, not hashes.

## Hard safety rules

- The browser app must never receive, store, or prompt for private keys,
  seed phrases, `PRIVATE_KEY`, or `BITCOIN_WIF` (those are for the docs'
  Node examples). Wallets sign via injected providers only.
- Never commit `.env` files. `VITE_RIFT_API_KEY`, if ever set, is exposed in
  the client bundle — treat it as public; prefer the proxy / no key.
- Deposits are irreversible: EVM/Solana sends require the explicit
  confirmation step in `DepositPanel`. Don't add one-click send paths.
- No slippage parameter exists in Rift — don't invent one. Quotes are
  indicative and re-priced at execution.
- Integrator fees are intentionally unused (no fee fields are sent).
- Tests must never send real deposits. Live smoke checks are quote-only
  (plus `/health`) unless the user explicitly confirms a tiny manual swap.

## API traps

- Assets: `<chain>.<asset>`, chain spelled out (`ethereum.eth`). Aliases lie:
  on Polygon/Plasma/BSC/Mantle/Gnosis `eth` = WETH; Fraxtal ether is `frxeth`;
  Hyperliquid `eth`/`btc` are UETH/UBTC. Case-insensitive except Solana mints.
- `raw` format keys on addresses (`evm:<chainId>.<address>`, `solana.<mint>`)
  with base-unit amounts; Swapper uses `formatted` (default) throughout.
- `venue_allowlist` + `venue_blocklist` together -> 400. Integrator fee
  fields are both-or-neither (400) — another reason not to half-set them.
- Deprecated-but-required response fields: use `amount_in` (not
  `from_amount`), route-step `amount_in/out` (not `step_amount_*` /
  `venue_amount_*`), and the route's `delivery` step (not top-level `delivery`).
- `amount_out` means delivered amount when `delivered`, refunded amount when
  `refunded` — interpret by `status`.
- Errors are `{"error": "..."}`. 401 bad key · 403 sanctions screening ·
  409 quote bound · 410 quote expired · 422 no route · 429 rate limited ·
  503 retry later (incl. "solana addresses cannot be checked now").
- Hyperliquid deposits are signed spot transfers (1 USDC fee per new deposit
  address); Bitcoin deposits show before confirmation and an RBF fee-bump
  replaces `deposit_tx` — re-attach by the new txid.
- Chain RPCs default to viem's; Solana RPC is `VITE_SOLANA_RPC_URL`
  (default `https://api.mainnet-beta.solana.com`) and may rate-limit.

## Verification

```sh
npm test && npm run build
# live quote smoke (no funds move):
node -e "fetch('http://127.0.0.1:4173/rift/quote',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({from:'ethereum.eth',to:'base.usdc',amount_in:'0.05',quote_mode:'fast'})}).then(async r=>console.log(r.status, JSON.stringify(await r.json()).slice(0,200)))"
```

Bundle note: `dist` index is large (viem + Solana + dynamic icon registry).
Lazy icon chunks load on demand; don't "fix" size by inlining all icons.
