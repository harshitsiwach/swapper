# Swapper

**Swap anything. Anywhere.** A colorful, maximal-brutalist, game-like
cross-chain exchange front-end built on the [Rift Router API](https://www.rift.trade/docs):
live quotes across 30+ venues, one-deposit execution, and a quest tracker
that follows your swap from deposit to delivery.

This is the `web` branch. The native apps are separate projects on `iphone`
(SwiftUI, Xcode) and `android` (Kotlin/Compose, Android Studio). All three
include Ask Swappy. Preferences, boards and practice history stay on each device.

## What it does

- **Live quotes** — type an amount, get a priced multi-hop route (venue legs,
  execution cost, 10-minute expiry countdown) in `fast` or `optimal` mode.
- **Any-to-any assets** — EVM chains, Bitcoin, Hyperliquid, and Solana:
  native coins, stables, tokens, vault shares, and tokenized stocks.
  Search a curated registry or add any custom asset by contract/mint.
- **In-app deposits** — EVM (injected wallet via viem) and Solana
  (Phantom/Solflare/Backpack) send deposits without leaving the app.
  Bitcoin and Hyperliquid use a guided flow (deposit address + QR/payment
  link, paste-your-tx attachment, automatic tracking).
- **Quest tracking** — orders move through `awaiting_deposit → funded →
  executing → delivered` on an animated level map, with local history,
  XP/levels, and achievement stickers. Everything game-related lives in
  your browser's localStorage — no accounts.
- **Icons everywhere** — token, network, wallet, and venue icons from
  [`@web3icons/react`](https://www.npmjs.com/package/@web3icons/react).

## Ask Swappy

Open **Ask Swappy** or visit `/#swappy`. No account or model is needed.
The workspace pauses automatic Rift quotes and order polling. **Back to
swap** resumes them; it does not cancel an order or stop an on-chain payment.

| Try | What happens |
| --- | --- |
| `Build a weekly board for BTC and SOL with news and sentiment` | Preview the layout. Edit markets, metrics and sections before saving up to eight boards. |
| `Which had the biggest dip?` | Compare the current selection. Incomplete prices prevent a ranking. |
| `Show my daily brief` | See 24-hour price changes, drawdowns, news and a short lesson. |
| `What if SOL drops 10%?` | Practice with offline prices, a $1 route cost and $0.50 of wallet gas. |
| `Backtest SMA on SOL this month` | Compare a configurable moving average with buying once. Switch to Backtest to compare four scheduled purchases. |
| `Paper buy $100 of SOL` | Open a simulation. Only **Record paper trade** changes the virtual ledger. |
| `Research SOL this week` | Choose a comparison market. Download the displayed snapshot with citations, check times, missing sources and limits. |
| `Swap 100 USDC on Base to SOL` then `Make it 25` | Review the exact amount and networks. Only **Use draft & get live quote** copies them to Swap and requests a quote. |

**Memory** starts off. Enabling it stores selected markets, briefing style
and completed checks in this browser, never prompts or balances. Turning it
off erases that record, not separately saved boards, paper trades or the
optional 9 AM local reminder. Browser reminders require permission and an
open site. **Check balances** is a separate read: it shares connected public
addresses with network RPCs. The price effect on today's units is not P&L.

Strategy Lab starts paper trading with $10,000. Each simulated purchase or
sale costs $0.50. Moving averages use earlier samples, not calendar days;
the next observation is the first possible fill. Open holdings are valued
without assuming a final sale. Missing prices leave gaps in the history;
today's prices never fill them. No simulation connects a wallet or calls Rift.

Coinbase supplies sampled USD prices. Alternative.me covers Bitcoin sentiment,
CoinGecko supplies search trends and volume, DefiLlama supplies chain TVL, and
CoinDesk and Decrypt supply headlines. These are public references, not
executable prices or predictions. Retry a missing publisher independently.
Check licensing, rate limits and production RPC capacity before distribution.

Commands and financial calculations run locally. If the browser already has
an on-device language model, it can select a briefing lesson from public
pattern flags, not produce numbers or initiate actions. The experimental
[DMind benchmark](tools/intent-evaluation.md) runs separately from the app.
For swaps, specify which asset to **send**. `Swap SOL for 0.01 BTC` is
ambiguous; `How much SOL would I get for 0.01 BTC?` specifies the input.

## Run it

Use Node 24+ for the full toolchain, including the Capacitor CLI.

```sh
npm install
npm run dev        # http://localhost:5173
```

The dev server proxies `/rift` to `https://api.rift.trade`, so no CORS or
API-key setup is needed locally. For a production build:

```sh
npm run build
npm run preview    # http://127.0.0.1:4173
```

`dist/` contains the browser app, not the Vite middleware. In production
route `/rift` to the trusted Rift service and mount `marketNews` from
`market-news.js` on the same origin **before** the SPA fallback. Include
`src/lib/headlines.js` and the `@xmldom/xmldom` dependency on that server. It handles
only `GET /market-news/coindesk` and `GET /market-news/decrypt`, without
query strings or forwarded browser headers. Only validated article fields
are shared for up to 60 seconds per publisher. Malformed feeds and feeds
without a usable article from the last 72 hours are retried on the next
request. Without this relay, the headlines cards report
missing data; the other providers and the swap flow work independently.

### iPhone

**Test on your phone today (PWA):** run `npm run dev -- --host` on this PC,
open `http://<your-PC-LAN-IP>:5173` in iPhone Safari on the same Wi-Fi, then
Share → **Add to Home Screen**. Quotes, tracking, XP/history, and guided
deposits work over LAN HTTP. For EVM wallet connect/deposits on iPhone,
create a free project at https://cloud.walletconnect.com and set
`VITE_WALLETCONNECT_PROJECT_ID` in `.env.local`, then restart the dev
server — Swapper will offer WalletConnect pairing (MetaMask/Rabby/etc.).
Solana deposits on mobile are guided (send from Phantom/Solflare, Swapper
tracks the order; attach the signature if you want it linked immediately).

**Optional Capacitor wrapper** (`com.swapper.app`): `ios/` is generated
locally and ignored by Git. This is not the native SwiftUI `iphone` branch.

```sh
npm run build && npx cap add ios  # once, only if ios/ doesn't exist
npm run cap:sync   # fresh web build + sync into ios/
npm run cap:open   # open Xcode (requires a Mac with Xcode)
```

The wrapper does not run Vite's proxies. Configure trusted HTTPS services
before testing it. A signed build requires macOS, Xcode and a signing team.
Test wallet return, account changes, rejection and timeouts on physical
devices. After an interrupted wallet request, check wallet activity and
the order before retrying; never pay twice.

### Environment variables (optional, see `.env.example`)

- `VITE_RIFT_API_URL` — Rift API base URL (default `/rift`, the Vite proxy).
  Set this to `https://api.rift.trade` only if your hosting adds its own proxy/CORS handling.
- `VITE_SOLANA_RPC_URL` — Solana RPC endpoint (default public mainnet-beta).
- `VITE_WALLETCONNECT_PROJECT_ID` — public Reown project ID for mobile EVM
  wallet pairing. Allow your web origins in the project dashboard.
- `VITE_RIFT_API_KEY` — **not recommended in the browser**: anything `VITE_*`
  is bundled publicly. Prefer keyless calls (1 req/s, handled by the client
  queue) or a server-side proxy.

## Safety model

- Swapper **never** asks for seed phrases or private keys. Your wallet signs.
- Creating an order moves no funds. Sending a deposit always requires an
  explicit confirmation screen naming the asset, amount, network, and address.
- A fresh optimal quote is required to create an order. After creation the
  order's deposit deadline applies, not the original quote expiry.
- WalletConnect starts read-only. **Allow deposit access** requests separate
  permission for the selected account and network on this order. Swapper
  accepts only a single-use grant for that account and chain, for up to two
  minutes. Review the simulated transfer and fees before approving the
  separate request in your wallet. The EVM gas estimate may exclude rollup
  data fees and wallet adjustments. Check the total in the wallet.
- **Use an external wallet** disables in-app payment for the order, even
  after a reload. Swapper saves a separate payment marker before handing
  off to a wallet. If history is unreadable or has conflicting IDs, it
  leaves the original data in place and blocks new orders and payments.
- **Recover a swap** restores tracking, not permission to pay. A transaction
  can fund more than one order. Check the pair, date and full recipient
  before selecting **Track this swap**. If a transfer
  request is declined or interrupted, check your wallet for transactions
  and pending approvals before using **Recheck unpaid order**. A fresh
  review is required. A pasted transaction is not a deposit until Rift
  confirms the match.
- Deposits are irreversible. Only the `from` asset on the `from` chain counts
  toward an order, and token deposits need a little gas coin.
- Quotes are indicative: Rift re-prices at execution and fills at the best
  available rate. There is no slippage setting.
- XP is cosmetic and stored locally.

## Tests

```sh
npm test
npm run build
npx playwright install chromium --only-shell  # once per Playwright version
npm run test:swappy
```

The browser check starts and closes its own loopback preview. Use the
default `/rift` base. Wallets, quotes, orders and public feeds are fixtures.
It checks offline recovery, exported citations, explicit local saves,
keyboard dismissal, cancellation and polling after returning to Swap.
Do not create live orders or send deposits as part of a smoke check.

## Layout

- `src/components/swappy/` — workspace, boards, briefing, research and simulations
- `src/lib/{swappy,market,brief,lab,research}.js` — local commands, public observations and calculations
- `src/lib/rift.js` — Rift API client (queued, rate-limit friendly)
- `src/lib/assets.js` — asset registry + deposit-mode rules
- `src/lib/chains.js` — EVM chain definitions, explorers
- `src/lib/wallets/` — EVM (viem) and Solana (injected provider) deposits
- `src/lib/game.js` — XP, levels, achievements
- `src/components/` — picker, quote card, review modal, deposit panel,
  quest tracker, history, icon wrapper
- `llms.txt` / `openAPI.txt` — upstream Rift documentation snapshots
  (`openAPI.txt` is JSON despite the extension)
