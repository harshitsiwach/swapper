# Swapper

**Swap anything. Anywhere.** A colorful, maximal-brutalist, game-like
cross-chain exchange front-end built on the [Rift Router API](https://www.rift.trade/docs):
live quotes across 30+ venues, one-deposit execution, and a quest tracker
that follows your swap from deposit to delivery.

This is the `web` branch. The native apps are separate projects on `iphone`
(SwiftUI, Xcode) and `android` (Kotlin/Compose, Android Studio). All three
include Ask Swappy. Preferences, boards and practice history stay on each device.

## What it does

- **Live quotes** — check a fast estimate without connecting a wallet. Get
  an optimal quote to compare net routes and review the selected Rift quote.
  Comparison rows are informational, even when multiple rows share an ID.
- **Any-to-any assets** — EVM chains, Bitcoin, Hyperliquid, and Solana:
  native coins, stables, tokens, vault shares, and tokenized stocks.
  Search a curated registry or add any custom asset by contract/mint.
- **Deposits** — use Privy email sign-in for embedded EVM and Solana wallets,
  or choose a browser wallet or WalletConnect. Bitcoin (BIP-21 QR and payment link),
  Hyperliquid, custom assets and tokens without verified mappings use
  external wallets. You can attach a transaction for Rift to look up.
- **Activity** — track orders, recover a missing swap, check a transaction
  on a supported network or download a delivered swap receipt. The shareable
  image shows only the registered tokens and networks, not order details.
- **Shortcuts** — save token pairs, favorites and network-specific contacts
  locally. Review accepts address-only QR images, not payment requests.
- **Portfolio, Markets and Alerts** — edit a watchlist, check supported
  holdings and set price or fee targets. Alerts check about once a minute
  while the app is open, visible and online. They are not background push.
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
open site. Dictation requires on-device English speech recognition. It never
falls back to cloud recognition and only fills the editor after review.
**Show balances** on Swap opts in to public RPC reads of connected addresses.
Portfolio requires a separate **Check balances**. The price effect on today's
units is not P&L.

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

Use Node 22.12+ for web (tested with 22.21.1), or Node 24+ if using the
Capacitor CLI.

```sh
npm ci
npm run dev        # http://localhost:5173
```

Development and preview use the same API handlers as the Node server.
The service worker is built for production only. To test the PWA locally:

```sh
npm run build
npm start          # http://127.0.0.1:4173
```

`npm run preview` is also available for Vite preview, not for hosting.
The regular servers use live services. Use the fixture suites below to
exercise orders and wallet requests.

### Install and reopen

1. Open the production site over HTTPS. On the same machine, loopback HTTP
   works too. Plain LAN HTTP is not a secure context for service workers.
2. Choose **Install** on Swapper. Use Chrome or Edge's install option,
   Safari's **Share → Add to Home Screen** on iPhone/iPad (keep **Open as
   Web App** on), or **File → Add to Dock** in Safari on Mac.
3. Open the installed app online once. Browser and installed-app storage can
   be separate. Keep a private copy of order IDs. If an order is missing,
   use **Activity → Recover a swap** for tracking only; don't deposit again.
4. After the worker is ready, offline launch supports local practice, saved
   history and delivered receipt previews. Live prices, network checks,
   orders and deposits require a connection. Reconnecting does not send a
   pending order or wallet request.

Both `/#activity` and `/activity` work, as do `swap`, `wallets`, `swappy`, `brief`,
`practice`, `explain`, `portfolio`, `markets`, `boards`, `alerts`, `lab`,
`research`, `memory` and `help`. Updates wait for existing app windows and
tabs to close. Finish any wallet handoff first; don't force-reload mid-swap.

### Production hosting

- Build at the origin root (`/`). Run `npm start` behind HTTPS with the
  original public `Host` (including a nonstandard port, if used). `HOST` and
  `PORT` default to `127.0.0.1` and `4173`. Bind `HOST=0.0.0.0` only when
  needed inside a container behind the proxy. Restart the server per build.
- **Do not deploy `dist/` alone.** Run from the checkout, or ship `dist/`,
  `server.js`, `market-news.js`, `src/lib/{amount,headlines,routes}.js`,
  `package.json`, `package-lock.json` and runtime dependencies
  (`npm ci --omit=dev` in the runtime image).
- Route `/rift/*` and `/market-news/*` to the Node server before any page
  fallback. Keep them `no-store`; don't log request bodies, order paths
  or lookup queries, and don't retry POSTs. The relay constructs new
  upstream headers, not browser cookies or authorization. The news relay
  shares validated articles for up to 60 seconds per publisher and retries
  failed feeds independently.
- Serve the generated `/sw.js`, manifest and HTML with revalidation.
  Keep hashed `/assets/` immutable. Don't rewrite or minify the files
  after the build: the worker verifies their integrity. Publish each build
  together and retain old hashed assets for open tabs using lazy imports.
  The worker caches only the versioned shell, never API or wallet traffic.
- The client queue spaces requests per instance. Multiple users share the
  relay's upstream limit. Arrange Rift capacity and edge rate limits before
  public traffic; check RPC quotas, feed availability and licensing too.

### Privy sign-in

1. In the [Privy dashboard](https://dashboard.privy.io), confirm the app name
   and email branding. Enable email codes and user-owned Ethereum and Solana
   wallets. Allow the exact HTTPS origin of the site, plus any development
   origins you use (including the port). The PWA uses the same web origin.
2. Set `VITE_PRIVY_APP_ID` in the ignored `.env.local` or CI build environment.
   If using a separate web [app client](https://docs.privy.io/basics/get-started/dashboard/app-clients),
   set `VITE_PRIVY_CLIENT_ID` as well. Restart Vite or rebuild. These IDs
   are public. Never put the Privy app secret in any client or build.
3. Use the same app but separate native clients on `iphone` and `android`.
   Register `com.swapper.ios` with scheme `swapper-ios` and
   `com.swapper.android` with `swapper-android` (or the actual release IDs).
   Each phone build needs its own public `PRIVY_CLIENT_ID` and `PRIVY_APP_ID`.

Quotes need no login. On first use, **Wallets > Continue with Privy** loads
the SDK. Signing in opens or creates the two primary wallets; it does not
import balances from another wallet or place an order. A returning session
can reconnect without a prompt. **Sign out of Privy** disconnects both
wallets, not local order history. Browser and PWA sessions can be separate.

### Physical devices

Privy works without an injected extension. For external mobile EVM wallets,
configure the public WalletConnect project ID before building and allow the
exact HTTPS origin in Reown. External Solana needs a compatible wallet browser
or guided payment. Installing the PWA does not install a wallet.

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

- `VITE_PRIVY_APP_ID` — enables Privy on web and PWA. Without it, only the
  existing external wallet choices are shown.
- `VITE_PRIVY_CLIENT_ID` — optional web client ID, not a mobile client ID.
- `VITE_RIFT_API_URL` — default `/rift`. Leave unset for the included relay.
  Override only for another trusted, browser-accessible proxy.
- `VITE_SOLANA_RPC_URL` — Solana RPC endpoint (default public mainnet-beta).
- `VITE_WALLETCONNECT_PROJECT_ID` — public Reown project ID for mobile EVM
  wallet pairing. Allow your web origins in the project dashboard.
- `RIFT_API_KEY` — optional **server process environment** only. No key
  is needed for the keyless tier (1 request/s). `npm start` does not load
  Vite env files. Never set `VITE_RIFT_API_KEY` or put secrets in the build.

## Safety model

- Swapper **never** asks for seed phrases or private keys. Your wallet signs.
- Creating an order moves no funds. Sending a deposit always requires an
  explicit confirmation screen naming the asset, amount, network, and address.
- A fresh optimal quote is required to create an order. After creation the
  order's deposit deadline applies, not the original quote expiry.
- **Send with Privy** authorizes a real deposit. Do not count on another
  prompt. Check the sending account, chain, amount, fees, token and full
  addresses. A session, account or network change invalidates the review.
  Swapper verifies the signed Solana message before broadcasting.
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
- **Check transaction** discloses the transaction ID to a public provider.
  A receipt is not proof that Rift matched the deposit or delivered the swap.
  Pending, missing and failed receipts never unlock another payment.
- Deposits are irreversible. Only the `from` asset on the `from` chain counts
  toward an order, and token deposits need a little gas coin.
- Quotes are indicative: Rift re-prices at execution and fills at the best
  available rate. There is no slippage setting.
- XP is cosmetic and stored locally.

## Tests

```sh
npm test
npm run build
npx playwright install --only-shell chromium webkit  # once per Playwright version
npm run test:swappy
npm run test:pwa
npm run test:privy
```

The browser suites run in Chromium and WebKit. Build with the default
`/rift` base. Wallets, RPCs, orders and
feeds are fixtures. `test:swappy` covers research exports, local saves,
keyboard use, optimal review and interrupted handoffs. `test:pwa` exercises
the production server and real service worker, including a new page offline,
QR import, contacts, multiple tabs, receipts and the workspace checks in
`tools/workspace-smoke.mjs`. Chromium also checks installability and update
waiting. Standalone display detection is simulated, not an OS installation.
`test:privy` uses an isolated in-memory build with fake SDK hooks to check
login cancellation, both accounts, network switching, restore, explicit
deposit approval, refusal and sign-out. It does not send an email or change `dist/`.

### Before a public release

1. On the deployed HTTPS origin verify `/rift/health` returns `ok`, the
   default pair gets fast and optimal quotes, and API responses aren't HTML
   or cached. Stop at quotes. Verify publisher cards and partial-feed errors.
2. Install on physical iPhone and Android devices. Check cold online/offline
   launch, app shortcuts, browser vs. app storage, updates, notification
   support and whether local dictation is available.
3. Check wallet pairing, network and account changes, refusal, timeout,
   backgrounding, return and restart on those devices with test fixtures.
   Browser tests are not proof of real wallet signing or settlement.
   No live order or deposit is part of these checks.

## Layout

- `src/components/swappy/` — workspace, boards, briefing, research and simulations
- `src/lib/{swappy,market,brief,lab,research}.js` — local commands, public observations and calculations
- `src/lib/rift.js` — Rift API client (queued, rate-limit friendly)
- `src/lib/assets.js` — asset registry + deposit-mode rules
- `src/lib/chains.js` — EVM chain definitions, explorers
- `src/lib/wallets/` — Privy and external EVM and Solana deposits
- `src/lib/game.js` — XP, levels, achievements
- `src/components/` — picker, quote card, review modal, deposit panel,
  quest tracker, history, icon wrapper
- `llms.txt` / `openAPI.txt` — upstream Rift documentation snapshots
  (`openAPI.txt` is JSON despite the extension)
