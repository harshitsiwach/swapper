# Swapper

**Swap anything. Anywhere.** A colorful, maximal-brutalist, game-like
cross-chain exchange front-end built on the [Rift Router API](https://www.rift.trade/docs):
live quotes across 30+ venues, one-deposit execution, and a quest tracker
that follows your swap from deposit to delivery.

This is the `web` branch. The native apps are separate projects on `iphone`
(SwiftUI, Xcode) and `android` (Kotlin/Compose, Android Studio). All three
include Ask Swappy. Preferences, boards and practice history stay on each device.

On Swap, **Swappy AI** opens the assistant. The person icon opens **Profile**:
Wallets, Activity, Market feed, Invite friends, Gas tracker, Awards, Settings,
Help & support and Replay intro.
**Predictions** replaces Activity in the main navigation. On phones, the
floating dock has a separate round **Meme Radar** button and Alerts is in
Profile. On desktop, use the labeled navigation bar.

Use **Profile > Settings > Theme** to switch between **System** (default),
**Light** and **Dark**. The website and app share the choice in the same
browser storage; an installed PWA may have separate storage. The offline
shell includes the pre-paint theme script and local Manrope font. Changing
appearance does not dismiss a draft or mark onboarding as complete.
Swap keeps the active order and recovery link visible. Open **Profile > Activity**
for history and **Profile > Awards** for XP and achievements.

## Trading mode

**Profile > Settings > Trading mode** starts in **Paper**. **Live** needs a
separate confirmation. The choice persists in this browser profile, not in
a wallet, invitation or strategy. An installed PWA and the native apps may
have separate storage, sessions, trading modes and histories. Switching to
Paper abandons unfinished reviews, not orders already sent or open positions.

| Screen | Paper | Live |
| --- | --- | --- |
| Swap | Estimates and tracking only. No order or payment. | Review an optimal quote, create an order and approve a deposit separately. |
| Perps | Simulate on Mainnet prices. Testnet prices are read-only. | Starts on Testnet. Mainnet also needs the [release gate](#perps-release-gate). |
| Meme Radar | Quote-based spot practice. Meme perps are separate. | Check the exact Solana mint, then review and sign on Jupiter. |
| Predictions | Local picks, exits and results. | If available, open the exact market and confirm on Polymarket. |

External links pass neither a wallet nor an order amount. Opening one
is not a fill. Autopilot and practice tools cannot trade real funds.
Touch browsers that support vibration give feedback on selection and
confirmation. Reduced motion disables browser vibration.

## What it does

- **Live quotes** — check a fast estimate without connecting a wallet. Swap
  and Review show the venue steps, assets, networks and delivery inline.
  **Fees & amounts** breaks down the estimate; wallet fees are separate.
  Get an optimal quote to compare net routes and review the selected Rift
  quote. Comparison rows are informational, even when they share an ID.
- **Any-to-any assets** — EVM chains, Bitcoin, Hyperliquid, and Solana:
  native coins, stables, tokens, vault shares, and tokenized stocks.
  Search a curated registry or add any custom asset by contract/mint.
- **Deposits** — use Privy email sign-in for embedded EVM and Solana wallets,
  or choose a browser wallet or WalletConnect. Bitcoin (BIP-21 QR and payment link),
  Hyperliquid, custom assets and tokens without verified mappings use
  external wallets. You can attach a transaction for Rift to look up.
- **Profile > Activity** — track orders, recover a missing swap, check a transaction
  on a supported network or download a delivered swap receipt. New local
  orders retain the originally quoted route, not proof of execution. Older
  and recovered orders may lack venue data. The shareable image shows only
  the registered tokens and networks, not order details.
- **Shortcuts** — save token pairs, favorites and network-specific contacts
  locally. Review accepts address-only QR images, not payment requests.
- **[Portfolio](#portfolio)** — see balances, allocation rings, holdings,
  separate P&L cards and Swappy tips. Set price or fee targets in **Alerts**.
  Checks run about once a minute while visible and online, not by push.
- **[Invite friends](#shared-invitations)** — share a code across web,
  iPhone and Android. Only accepted invitations count.
- **Market feed** (`/feed`) — read attributed CoinDesk and Decrypt headlines
  or inspect public Hyperliquid fills for BTC, ETH, SOL and HYPE. The trade
  list samples the last minute every 15 seconds while open. It discards
  counterparty addresses. These are not identified Swapper users, position
  changes or recommendations.
- **[Perps and Swappy Autopilot](#hyperliquid-perps-and-swappy-autopilot)** —
  practise long and short trades or run a paper strategy on Hyperliquid
  prices without signing in. Real-money trading is locked by default.
- **[Predictions](#predictions)** — explore Polymarket odds and practise
  buying and selling outcome shares. Real orders happen on Polymarket only.
- **Quest tracking** — orders move through `awaiting_deposit → funded →
  executing → delivered` on an animated level map, with local history,
  XP/levels, and achievement stickers. Everything game-related lives in
  your browser's localStorage — no accounts.
- **Icons everywhere** — token, network, wallet, and venue icons from
  [`@web3icons/react`](https://www.npmjs.com/package/@web3icons/react)
  plus a local sheet of perpetual market icons.

## Portfolio

`/portfolio` shows the selected mode and balance above holdings, not a
watchlist. Rings show allocation, not a performance score.

- **Paper** shows manual Perps equity: free virtual cash plus isolated
  position equity. Realised P&L since reset includes fees and observed
  funding. Unrealised P&L needs fresh marks. Radar and prediction entries
  are listed separately at cost, not added to equity. Strategy Lab and
  Autopilot have independent budgets.
- **Live** shows supported holdings by token, network, amount and estimated
  USD value. Connect the relevant EVM network or Solana, choose **Show
  balances** in Profile if hidden, then **Check balances**. RPC providers
  receive the connected addresses. Coinbase supplies reference rates.
  Missing data prevents a total. Snapshots expire after 90 seconds and
  clear when the page is hidden or accounts change.
- **Check Perps P&L** is a separate read of the Privy Ethereum address on
  Hyperliquid mainnet. The cards show net realised P&L over 24 hours and
  open unrealised P&L. Incomplete history stays unknown. Neither account
  equity nor P&L is added to the wallet total. Deposits are not profit.

## Shared invitations

Open **Profile > Invite friends** (`/invite`). Get a code or share
`/invite?ref=ABC23456` with your own eight-character code. The link only
prefills the form. **Open on iPhone** and **Open on Android** pass just the
code to the installed app. The recipient must choose **Accept invite**.
The inviter uses **Refresh count**. There is no payment, XP or reward.

Each installation can accept one inviter. Repeating that acceptance is
safe, including after a timeout or restart. The service rejects a different
inviter, self-referrals and cycles. Counts represent installations, not
verified people. Clearing storage or reinstalling can lose access to a code
and does not remove the server record.

The client generates a random installation ID on the first request, not
on link open. It sends the ID and optional code to `POST /invites` without
cookies. SQLite (libSQL on Vercel) stores the ID's SHA-256 hash, public code and accepted
inviter code. It does not store wallets, emails or IP addresses. See
[production hosting](#production-hosting) before sharing outside localhost.

## No-deposit beta

`npm run beta` opens a separate local build at <http://127.0.0.1:4180/>.
Walk through six research and simulation tasks with no account, signing,
trading app, Rift relay or feedback upload. The [host guide](tools/beta/README.md)
includes offline alternatives and the privacy boundaries. `npm run test:beta`
uses browser fixtures, not real accounts. This is not a public deployment.

## Ask Swappy

Choose **Swappy AI** in the header or visit `/#swappy`. No account or model download is needed.
The workspace pauses automatic Rift quotes and order polling. **Back to
swap** resumes them; it does not cancel an order or stop an on-chain payment.

| Try | What happens |
| --- | --- |
| `What can you do?` | Browse 19 editable commands and four guides. **Use** only fills the editor. Check the text and ask again. |
| `Meme Radar` or `Exit preview` | Inspect Solana pools and saved mints. Opening Radar does not request a round trip. |
| `Show me how liquidity can disappear` | Try a local suggestion for **Launch replay**. Guess what happened, then compare the recorded low with Swappy's estimate. |
| `Build a weekly board for BTC and SOL with news and sentiment` | Preview the layout. Edit markets, metrics and sections before saving up to eight boards. |
| `Which had the biggest dip?` | Compare the current selection. Incomplete prices prevent a ranking. |
| `Show my daily brief` | See 24-hour price changes, drawdowns, news and a short lesson. |
| `What if SOL drops 10%?` | Practice with offline prices, a $1 route cost and $0.50 of wallet gas. |
| `Copy a strategy` | Compare Steady buys, Follow the trend and Dip and rebound using the same prices and virtual budget. |
| `SWAPPY1:SOL:1W:100:DIP:5` | Preview a plan from web, iPhone or Android. Edit the rules, then choose **Copy strategy** to save. |
| `Agent dashboard` | Compare each saved copy with buying once since the copy date. Inspect fees, drawdown and decisions. |
| `Open perps` or `Swappy Autopilot` | Open Perps or preview a paper-only rule. Neither command enables Live or signs. |
| `Backtest SMA on SOL this month` | Compare a configurable moving average with buying once. Switch to Backtest to compare four scheduled purchases. |
| `Paper buy $100 of SOL` | Open a simulation. Only **Record paper trade** changes the virtual ledger. |
| `Research SOL this week` | Choose a comparison market. Download the displayed snapshot with citations, check times, missing sources and limits. |
| `Swap 100 USDC on Base to SOL` then `Make it 25` | Review the exact amount and networks. Only **Use draft & get live quote** copies them to Swap and requests a quote. |

**Meme Radar** (`/meme-radar`) opens from the main navigation or Markets.
Discovery is read-only. Paper spot trades stay on this device; discovered
tokens never enter the swap picker, an order or a deposit. Search
by exact ticker, `name:Test Bean` or a full, case-sensitive Solana mint.
Tickers and names can repeat. Check the mint, not just the name.

- **Trending** opens first. Each row pairs the ticker and market cap (MC)
  with the USD price and signed one-hour change. Artwork comes only from
  Jupiter's `static.datapi.jup.ag/token-icons/` or falls back to initials.
  Open a row for the full mint, pool details and checks. Missing market
  values are unknown, not zero.
- Switch to **New pools** for recent launches. **30d+ pools** and **Graduated**
  filter Jupiter's top 100 traded over 24 hours, not all Solana launches.
  Pool age starts with the first reported pool, not token creation.
  Graduation requires a reported date in the last seven days and a pool
  address. Missing evidence does not establish bonding-curve status.
  **Pump.fun only** filters by launchpad; it is not a safety rating.
- **Saved** stores up to 12 unique mint IDs in this browser. Jupiter Tokens
  V2 receives searches, mint refreshes and the IDs when loading Saved.
  Explorer links share the selected mint or pool address with Solana
  Explorer. Do not paste a wallet address into the mint field.
- **Swappy Shield** compares Jupiter's mint and freeze claims with a
  finalized Solana mint read on demand. `/mint-check/<mint>` fetches that
  account and its block time only. Evidence includes supply, program,
  decimals, extension warnings, slot and source time. Unknown, disabled and
  conflicting controls are distinct. Both sources must be under five
  minutes old. A flagged mint, detected non-transferable extension,
  disagreement over controls or program/decimals mismatch blocks the
  preview. No safety score is inferred.
- Open a fresh token to see a Jupiter price chart for its mint. **Paper spot**
  has no leverage. **Meme perps** (`/meme-perps`) opens a separate paper-only
  list of Hyperliquid contracts, not a contract inferred from the token's name.
- In **Live**, **Check on Solana** must return current, unblocked evidence
  before Buy or Sell can open a reviewed Jupiter link for that mint and
  USDC. Check the mint, price, fees and slippage again on Jupiter.
- In **Paper**, **Buy** opens a wheel for 10, 25 or 100 virtual USDC. **Check round trip**
  sends public mints and amounts to Jupiter, not a wallet account. It quotes
  USDC into the token and the exact output units back to USDC. No transaction
  is requested, signed or submitted. Token data must be dated and under five
  minutes old. The preview expires within 30 seconds of starting the check.
- **Slide to buy** saves the exact token units, mint, program, decimals,
  symbol, virtual USDC cost and entry time, not a live quote. **Paper**
  holds up to 12 separate positions, one per mint. Open **Paper** or the
  held token's **Sell** ticket. **Check paper exit** rechecks the mint with
  Jupiter and Shield, then requests only a return quote for the original
  quantity. **Slide to sell** closes the virtual position at that estimate.
  It expires after 30 seconds or when the evidence expires, whichever comes
  first. Saved mints and paper positions can be removed offline without a sale;
  resetting an unreadable list requires confirmation and leaves the other
  list intact.
- A missing or invalid leg means **unknown**, not zero. The two independent
  quotes do not simulate the first trade's effect on the second, execution
  slippage, gas or account rent. They cannot prove that a sale will work.
  Jupiter responses are not training data. The separate [observation tool](tools/observe-launches.md)
  samples finalized Solana data, never user watchlists or Jupiter responses.

**Launch replay** (`/launch-replay`) runs offline after setup. Ten historical
Pump.fun examples ask whether recorded SOL reserves fell by half in the
15 minutes after the first minute. A 50% probability cutoff flagged every
test case, including every false alarm. Do not use it for trading or alerts.
The [on-device classifier](src/lib/intelligence.js) can suggest a reviewed
command, not run it or supply swap fields. All three apps use the same
compact v1 model and [source and license notices](public/swappy_notices.txt).
Recognized requests to risk essential money, guarantee returns, predict
prices or delegate trades show Swappy's limits without suggesting a tool.

**Memory** starts off. Enabling it stores selected markets, briefing style
and completed checks in this browser, never prompts or balances. Turning it
off erases that record, not separately saved boards, paper trades or the
optional 9 AM local reminder. Browser reminders require permission and an
open site. Dictation requires on-device English speech recognition. It never
falls back to cloud recognition and only fills the editor after review.
**Show balances** on Swap opts in to public RPC reads of connected addresses.
Portfolio requires a separate **Check balances**. The price effect on today's
units is not P&L.

**Strategy Market** (`/strategies` or `/#strategies`) is a paper-only library,
not a live leaderboard. **Review plan** compares each rule with buying once.
The worst dip measures the largest percentage loss from a peak, even if the
plan later recovered. **My copies** stores up to 12 plans in this browser.
**Share code** exports only the market, window, budget and rule. Paste it
into **Use a code** or Ask Swappy on any client. Prices and results
aren't shared. You can manage copies offline; a replay needs price history.
Copying never starts a bot, creates a subscription or affects the paper ledger.

**Agent dashboard** (`/agents`) tracks each copy with its own virtual budget.
Only Coinbase prices dated from the save onward count. **Track from today**
starts an undated copy; changing a rule starts a new record for that copy.
Offline, the dashboard shows saved checks. A fresh spot price can open a
record. Subsequent spot checks value holdings without triggering trades.
The chart needs two decision samples, at least 30 minutes (1W), two hours
(1M) or one day (1Y) apart. Gaps can skip signals and scheduled buys.

**Risk & decisions** separates realised and open P&L. Results include idle
cash and $0.50 per simulated fill. Only profitable closed trades count as
wins. Swappy Autopilot has a separate balance and journal. Viewing its
last check does not start or resume the run.

Each replay starts fresh with $10,000 of virtual cash. Returns apply to
the selected budget, not the full balance. The dip rule spends half of
available cash after a 3%, 5% or 10% drop, then sells on recovery to the
previous high. Both dip and trend signals fill at the next sampled price.
Strategy Lab's separate paper portfolio also starts at $10,000. Each simulated purchase or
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

## Predictions

Open `/predictions` or `/#predictions`. Swap status checks pause here.
Use **Profile > Activity** to resume tracking or recover a swap.

1. **Trending** ranks markets by 24-hour volume. **Live now** includes
   in-play games and active crypto rounds. Filter by topic or search the
   current feed locally. This is a selection, not the full exchange.
2. Try **5 min** for rolling Up/Down markets such as BTC, ETH and SOL.
   The app uses the contract's actual start and end, not its listing date.
   **1 min** is offered only for a matching one-minute contract. A chart
   with one-minute samples does not qualify.
3. **Round** supplements minute history with fresh bid/ask midpoints
   collected while viewing the outcome. Gaps are not interpolated. A
   midpoint is not an executable price. **Swappy AI** shows the spread,
   best-bid exit size and fee-adjusted break-even or hold-versus-sell
   threshold. **Test your probability** uses your assumption, not a forecast.
4. In **Paper**, check the resolution rules, spin the share wheel and tap
   **Review paper prediction**. Review the price, estimated taker fee,
   stake and possible payout. A wrong pick returns $0.
5. **Slide to buy** or use **Confirm without sliding** and confirm again.
   Paper buys use the best ask; **My picks > Paper exit** sells the whole
   position at the best bid. Both review and confirmation require a fresh
   two-sided book and enough size at that price. Terms or price changes
   require a new review. A review lasts at most 15 seconds from the book timestamp
   and never rolls into the next round. Switching away cancels it.
6. **Check result** requires a closed market with exactly one confirmed
   winner matching the saved outcome tokens. Odds near 100% are not a
   result. Up to 24 open and 24 completed picks stay in this browser's
   storage, separate from swaps, wallets, Perps and Autopilot.

In **Live**, **Open on Polymarket** checks the market
and [IP-based availability](https://docs.polymarket.com/api-reference/geoblock)
directly from the device. A failed or blocked check prevents the handoff.
**Continue to Polymarket** opens just the market URL, not an order. No
wallet, stake or outcome is passed. The venue checks account eligibility;
choose and confirm any real trade there at its current terms. Swapper does
not sign, fund, execute or settle real predictions.

[Polymarket's public APIs](https://docs.polymarket.com/getting-started/api)
work without a key for these reads. [Kalshi](https://kalshi.com/builders)
requests a data licence for display to others and ISV review for third-party
trading. Keyless access is not unlimited usage or distribution permission.
Check [rate limits](https://docs.polymarket.com/api-reference/rate-limits),
market-data and artwork rights, regional rules and store policies before release.

## Hyperliquid Perps and Swappy Autopilot

Open `/perps` and choose **Testnet** or **Mainnet**. This changes the
network, not the app's [trading mode](#trading-mode). In Paper, open
`/autopilot` for **Swappy Autopilot**.
These use public Hyperliquid USDC perpetual markets, not Rift swaps, spot
transfers or the Coinbase Strategy Lab ledger. Swap tracking pauses while
the desk is open. Return to Swap to resume it.

**Try a paper trade**

1. Search **All** or filter by Crypto, Stocks, FX, Memes, Pre-IPO, Indices
   or Commodities. The ticket keeps the exact contract name, including
   `xyz:TSLA` or `kPEPE`. These are perpetuals, not shares or spot tokens.
2. Open a contract. Switch between candles and a line, change the range
   (1H to 1Y) or inspect a point by dragging or using the arrow keys.
   The chart close is not the current mark or a guaranteed fill.
3. Choose **Long** or **Short**, enter virtual margin and open the leverage
   wheel. Drag or use the arrow keys to select any whole step from 1x to
   the contract maximum. Check the estimated liquidation price before saving.
   This range is for manual paper trades only.
4. Review the direction, size, fees, funding and remaining time. **Slide to
   buy** opens a long or closes a short. **Slide to sell** opens a short or
   closes a long. **Confirm without sliding** offers a second, explicit
   confirmation. A partial or interrupted drag does not fill the order.

The review expires 15 seconds after the older market or book reading, not
15 seconds after opening the sheet. Switching windows, hiding the page or
going offline discards an unfinished review. Review again for a fresh price.
The PWA caches bundled icons, not prices. Unknown contracts show initials.
Artwork never determines asset IDs or trading access.

| Trading mode and network | Web/PWA, Android and iPhone |
| --- | --- |
| Paper + Mainnet | No login. Start with $10,000 virtual cash. Review a long, short or close with isolated margin. |
| Paper + Testnet | Inspect testnet prices without signing. |
| Paper + Autopilot | Backtest or run one long strategy with its own budget, stops and decision journal. |
| Live + Testnet | Separate Hyperliquid network and test funds. Requires Privy and a funded testnet account, not paper cash. |
| Live + Mainnet | Real funds. Locked locally on every platform. No automatic promotion from Paper or Testnet. |

**Try a plan:** choose **Write a plan or paste a code**, enter
`Watch SOL with $500. Buy a 5% dip. Stop if I lose $50.` or
`SWAPPY1:SOL:1W:100:DIP:5`, then **Fill in settings**. A code imports only
the market, window, budget and rule. It resets leverage to 1x, the loss
threshold to 10% and take profit to Off. Extra instructions are rejected.
Check the replay and settings, then **Review paper run** and **Start paper
Autopilot**. A preview or replay never starts a run.

- Manual fills need a newer book with enough depth for the whole size
  within the reviewed 0.50% price limit. Simulated taker fees are 0.045%
  per fill. Funding and isolated liquidation use observed prices only.
- Autopilot watches about every 10 seconds in the foreground. A dip or
  trend signal waits for a later price. Leaving, losing fresh data or
  restarting pauses observation, not the clock or an open position.
  Resume explicitly; missed signals are not replayed. Stops can overshoot.
- Backtests use consecutive closed candles, 0.05% adverse fills and the
  paper fee. They omit historical funding, book depth and intrabar moves.
  Offline launch restores the screens and local records, not tradable prices.

### Wallet actions and recovery

Use the [Privy web client](#privy-sign-in) and a secure top-level tab or
installed PWA with Web Locks. **Check testnet account** discloses the
embedded Ethereum address to the selected network. Use an already-funded
individual Standard account. There is no deposit, withdrawal, smart-wallet
bridge or delegated trading agent. Each HyperCore action needs a separate
review, consent and signature. `Agent` is Hyperliquid's EIP-712 message
type, not an agent approval. Changing isolated leverage never includes an order.

New entries require no positions or open orders. BTC, ETH and SOL are
supported, up to 3x isolated and $250 notional including a price buffer.
The $100 entry check counts the previous 24 hours of realized losses,
fees and funding paid plus the new margin and fee reserve. This is **not**
a guaranteed loss limit. Orders are immediate-or-cancel and can fill
partially. Closes are reduce-only. No automatic exit protects a real position.

**Uncertain submission?** Do not resend or clear storage. Use **Check
original action** on the same device, network and account. Before sending,
Swapper saves the ID and matching terms locally, never a signature or
signed payload. A lost or conflicting reply blocks another review until
the original order matches a known final status, or the requested leverage
is verified. Unknown IDs are not rejections. Check positions directly on
Hyperliquid, including after a partial fill or if the desk is locked.
Local records do not coordinate other devices or separate browser profiles.

## Run it

Use Node 22.13+ with `node:sqlite` for invitations, tests and the observer
(tested with 22.21.1), or Node 24+ if using the Capacitor CLI.

```sh
npm ci
npm run dev        # http://localhost:5173
```

Development and preview use the same swap, news, mint and invitation
handlers as Node, but cannot release mainnet Perps.
The service worker is built for production only. To test the PWA locally:

```sh
npm run build
npm start          # http://127.0.0.1:4173
```

`npm run preview` is also available for Vite preview, not for hosting.
The regular servers use live services. Use the fixture suites below to
exercise orders and wallet requests.

### Local dashboard preview

```sh
VITE_RIFT_API_URL=/rift npm run build
npm run preview:local
```

Open [Portfolio](http://127.0.0.1:4174/portfolio),
[Invite friends](http://127.0.0.1:4174/invite) or
[Market feed](http://127.0.0.1:4174/feed). Restart the preview after each
build: the server indexes hashed assets at startup. Close old tabs to let
a waiting service worker activate.

This loopback server limits the built-in Rift relay to quotes and health,
locks mainnet Perps and uses the local invite database. It does **not**
disable wallets, external websites or Testnet. Stay in Paper. For a
wallet-free walkthrough use the separate [practice tour](#no-deposit-beta).

For a shared simulator test, run `PORT=4176 npm run preview:local` and
open `http://127.0.0.1:4176/invite` in a fresh browser profile. Build the
iOS simulator and Android debug apps with `SWAPPER_INVITE_HOST=localhost`.
On the test emulator use `adb reverse tcp:4176 tcp:4176`. Accept the web
code once on each installation, then refresh the web count: it should rise
by two. Loopback links are not public invites and won't reach other phones.

### Website and app entry

- Share **`/home`** for the launch website, including campaign links. It
  stays public even for a returning user. The arcade cabinet and **Watch
  demo** open the same four-scene walkthrough. All previews use fixed
  examples, not quotes, orders, market feeds or a wallet connection.
- A first browser visit to `/` shows the website. **Launch app** opens
  `/app`. Installed apps, existing Swapper data, recovery warnings,
  app deep links and wallet returns bypass the website.
- A first app launch introduces Swappy and offers a three-step practice
  swap using fixed ETH/USDC examples. Skip or finish once per browser or
  installed app. Use **Profile > Replay intro** without losing
  a draft, or open `/welcome` directly.
- Pause motion in the website header or use the system's reduced-motion
  preference. The demo supports manual steps, left/right arrows and Escape.

### Install and reopen

1. Open the production site over HTTPS. On the same machine, loopback HTTP
   works too. Plain LAN HTTP is not a secure context for service workers.
2. Choose **Install** on Swapper. Use Chrome or Edge's install option,
   Safari's **Share → Add to Home Screen** on iPhone/iPad (keep **Open as
   Web App** on), or **File → Add to Dock** in Safari on Mac.
3. Open the installed app online once. Browser and installed-app storage can
   be separate. Keep a private copy of order IDs. If an order is missing,
   use **Profile > Activity > Recover a swap** for tracking only; don't deposit again.
4. After the worker is ready, offline launch supports local practice, saved
   history and delivered receipt previews. Live prices, network checks,
   orders and deposits require a connection. Reconnecting does not send a
   pending order or wallet request.

Both `/#activity` and `/activity` work, as do `swap`, `wallets`, `swappy`, `brief`,
`practice`, `explain`, `portfolio`, `markets`, `boards`, `alerts`, `gas`, `lab`,
`strategies`, `agents`, `launch-replay`, `meme-radar`, `meme-perps`, `perps`,
`predictions`, `autopilot`, `research`, `memory`, `feed`, `invite` and `help`.
Updates wait for existing app windows and
tabs to close. Finish any wallet handoff first; don't force-reload mid-swap.

### Production hosting

#### Vercel

1. Deploy the **web repository root**, not `dist/`. Use the Vite preset,
   Node 24 and `npm run build`. Include `vercel.json` and `api/swapper.js`.
   Keep the static rewrites and headers in sync with `src/lib/routes.js`.
   `npm test` checks both. Only the app pages load the shell. The Node function handles `/rift/*`,
   `/market-news/*`, `/mint-check/*`, `/invites` and `/perps-release`.
   Missing assets and unknown paths should still return 404.
2. For shared referrals, connect a dedicated private **libSQL** database
   through [Turso Cloud](https://vercel.com/marketplace/tursocloud). Make
   `TURSO_DATABASE_URL` and `TURSO_AUTH_TOKEN` available to the production
   function only. Use a separate test database or leave both unset for
   previews. Never use `VITE_` for these values. The first valid request
   creates the table and index. A missing or unavailable database returns
   `503` on invite requests. Local codes are not copied to the hosted DB.
   Do not set `SWAPPER_INVITE_DB` to `/tmp`: function instances do not share it.
3. Keep `VITE_RIFT_API_URL` at `/rift` and `SWAPPER_PERPS_LIVE_ORIGIN`
   unset. Allow `https://swapper-pied.vercel.app` in Privy or Reown if
   using those services. Social images use `VERCEL_PROJECT_PRODUCTION_URL`
   unless `SWAPPER_PUBLIC_ORIGIN` overrides it. Neither unlocks trading.
4. After redeployment, open `/app`, `/swap`, `/portfolio`, `/predictions`,
   `/feed` and `/invite` in a fresh browser without a previous service worker.
   Check `/rift/health` for `ok` and `/perps-release` for `{"origin":null}`.
   Test generating and accepting a code once across two installations on
   the test database before enabling native referrals. For this production
   domain, build iPhone and Android with `SWAPPER_INVITE_HOST=swapper-pied.vercel.app`
   (no scheme or path), not `SWAPPER_PERPS_LIVE_HOST`.

The function limits invite requests per edge-provided client address per
instance. Set edge limits before public traffic. Review the provider's log
retention for referral URLs and order lookups. Never log request bodies.

#### Self-hosted Node

- For link previews, set `SWAPPER_PUBLIC_ORIGIN` in the build environment
  to the public HTTPS origin (no trailing slash). This makes the social
  image URL absolute before the worker hashes the HTML. Without it, local
  builds use `/swapper-share.jpg`. This is not the Perps release setting.
- Build at the origin root (`/`). Run `npm start` behind HTTPS with the
  original public `Host` (including a nonstandard port, if used). `HOST` and
  `PORT` default to `127.0.0.1` and `4173`. Bind `HOST=0.0.0.0` only when
  needed inside a container behind the proxy. Restart the server per build.
- **Do not deploy `dist/` alone.** Run from the checkout, or ship `dist/`,
  `server.js`, `market-news.js`, `mint-check.js`, `invites.js`, `request-body.js`,
  `src/lib/{amount,assets,headlines,invites,market,radar,routes,shield}.js`,
  `package.json`, `package-lock.json` and runtime dependencies
  (`npm ci --omit=dev` in the runtime image).
- Route `/rift/*`, `/market-news/*`, `/mint-check/*`, `/invites` and
  `/perps-release` to Node before page fallback. Keep them `no-store`;
  don't log request bodies, order paths, invitation codes or lookup
  queries, and don't retry POSTs. The relay constructs new
  upstream headers, not browser cookies or authorization. The news relay
  shares validated articles for up to 60 seconds per publisher and retries
  failed feeds independently.
- For shared invites, run one Node service with `SWAPPER_INVITE_DB` set
  to an absolute path on private, persistent local storage, outside the
  web root. The default `.swappy.local/invites.sqlite` is for development.
  Keep the directory writable for SQLite journals. Separate replicas with
  ephemeral files cannot share counts. Protect backups and define retention
  and deletion procedures. A blocked commit rolls back; retry the same
  code from the same installation after a `503`.
- Use the same owned HTTPS host for web and `SWAPPER_INVITE_HOST` in the
  native builds (bare hostname only). Leave it unset for builds without
  native referrals. Allow same-origin JSON POSTs and native clients without
  an `Origin` header. Keep request bodies under the 512-byte limit. The
  in-memory limiter allows 60 requests per minute per socket peer, so a
  reverse proxy can share that quota. Plan edge limits and capacity.
- Serve the generated `/sw.js`, manifest and HTML with revalidation.
  Keep hashed `/assets/` immutable. Don't rewrite or minify the files
  after the build: the worker verifies their integrity. Publish each build
  together and retain old hashed assets for open tabs using lazy imports.
  The worker caches only the versioned shell, never API or wallet traffic.
- If the host sets a restrictive CSP, Predictions needs HTTPS `connect-src`
  access to `gamma-api.polymarket.com` (listings), `clob.polymarket.com`
  (books, time and resolution), `data-api.polymarket.com` (odds history)
  and `polymarket.com` (region check). Allow `polymarket-upload.s3.us-east-2.amazonaws.com`
  for HTTPS `img-src`. Never proxy or cache the user's region check.
- Keep the feed and chart sources available too. For example, allow HTTPS
  `connect-src` for `api.hyperliquid.xyz`, `api.jup.ag` and
  `datapi.jup.ag/v2/charts/`, and `img-src` for
  `https://static.datapi.jup.ag/token-icons/`. The practice tour has a
  narrower policy and cannot replace the main app server.
- The client queue spaces requests per instance. Multiple users share the
  relay's upstream limit. Arrange Rift capacity and edge rate limits before
  public traffic; check RPC quotas, feed availability and licensing too.

### Perps release gate

Leave `SWAPPER_PERPS_LIVE_ORIGIN` unset in development. The Node server's
`GET /perps-release` must bypass caches and the SPA fallback. Expect
`Cache-Control: no-store` and `{"origin":null}` locally. Only an explicitly
released server process can return the exact allowed HTTPS origin matching
the public Host. The web client must match that origin. Queries, local
preferences, invite links, strategy codes and the cached PWA shell cannot
release mainnet trading. This endpoint is independent of invite hosting.

Native clients additionally require `SWAPPER_PERPS_LIVE_HOST` at build
time (bare hostname, no scheme, port or path). It is empty by default.
Both check the same HTTPS endpoint. A shared host releases every matching
build, so use distinct hosts for independent rollouts. Withdrawing release
permission blocks new submissions, not actions already sent or positions
already open. This switch is not an account eligibility service.

### Privy sign-in

1. Select the intended app in Privy. Check its name and public **App ID** in
   [App settings > Basics](https://dashboard.privy.io/apps?page=settings&tab=basics).
   Under [User management > Authentication](https://dashboard.privy.io/apps?page=login-methods),
   enable **Email**. Swapper requests Ethereum and Solana wallets in the SDK
   after login; do not create wallets manually in the dashboard.
2. Open [App settings > Basics > Domains and clients](https://dashboard.privy.io/apps?setting=domains&page=settings).
   Under **Configure by client**, match the client ID, not its display name.
   Select **Edit > Web** and add the site's exact HTTPS origin under **Allowed
   origins**, without a path. The PWA uses the same origin. For development
   only, add `http://localhost:5173` (Vite) and `http://localhost:4173` (preview)
   separately. Click **Save Changes**. [Origins are set per client](https://docs.privy.io/recipes/react/cookies#configuring-cookies-per-client);
   opening the email form alone does not verify that the origin is allowed.
3. Set `VITE_PRIVY_APP_ID` and, if using a web client, its `VITE_PRIVY_CLIENT_ID`
   in the ignored `.env.local` or CI build environment. Restart Vite or rebuild.
   Never put a Privy app secret in any client or build.
4. Native apps use the same App ID, **not** the web client. One **Mobile**
   client can serve both. Save `com.swapper.ios` and `com.swapper.android` as
   separate **Allowed app identifiers**. An empty list blocks native requests.
   For redirect flows, **Allowed app URL schemes** are `swapper-ios` and
   `swapper-android`. Use the mobile client ID as `PRIVY_CLIENT_ID` on each phone.

Quotes need no login. On first use, **Wallets > Continue with Privy** loads
the SDK. Signing in opens or creates the two primary wallets; it does not
import balances from another wallet or place an order. A returning session
can reconnect without a prompt. **Sign out of Privy** disconnects both
wallets, not local order history. Browser and PWA sessions can be separate.

### Physical devices

Installing the PWA does not install a wallet. If Privy is connected, sign
out before using an external wallet.

- **WalletConnect** opens the EVM picker for a phone app or QR code. Set
  `VITE_WALLETCONNECT_PROJECT_ID` before building and allow the exact HTTPS
  origin in Reown. Close the picker or use **Stop waiting** to cancel.
  Only the selected read session can restore. Older pairings without a
  saved session topic need one new connection.
- **Browser wallet** and **Solana browser wallet** check extensions or the
  wallet's own browser only when selected. Choose a provider if several
  are available. No provider? The chooser stays open.
- On mobile HTTPS sites, **Phantom**, **Solflare** and **Backpack** open
  `/wallets` inside the chosen app. Tap **Solana browser wallet** there.
  MetaMask's browser is also available if no EVM extension is found.
  These links omit query parameters, fragments and order details. They
  aren't offered for local development URLs or while an order is active:
  each browser has its own history and payment locks.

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
- `SWAPPER_INVITE_DB` — Node process only. See [production hosting](#production-hosting).
- `SWAPPER_PERPS_LIVE_ORIGIN` — Node process only. Leave unset locally.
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
npm run test:radar
npm run test:beta
npm run test:perps
npm run test:predictions
npm run test:pwa
npm run test:privy
```

The browser suites run in Chromium and WebKit. Build with the default
`/rift` base. Wallets, RPCs, orders and
feeds are fixtures. `test:swappy` covers research exports, local saves,
keyboard use, optimal review and interrupted handoffs. `test:radar` covers
the SQLite journal, two-leg quote precision, Shield disagreements, exact
paper rechecks, interrupted buys and sales, watchlist conflicts, offline removal and
wallet isolation. `test:pwa` exercises
the production server and real service worker, including the public website,
motion controls, offline demo and app handoff in `tools/site-smoke.mjs`,
QR import, contacts, multiple tabs, receipts and the workspace checks in
`tools/workspace-smoke.mjs`. It checks offline copies, stale edits, the
dashboard, two-tab invitation acceptance, Market feed, mobile wallet links, extension selection,
cancellation, timeout and reconnect with fixtures. Chromium also checks installability and update
waiting. Standalone display detection is simulated, not an OS installation.
`test:perps` exercises market filters, charts, leverage limits, gestures,
review expiry, order-book freshness, paper fills, strategy previews, missed
signals, reconnects, stale tabs and wallet isolation. `test:predictions`
checks filters, round rollover, interrupted slides, changed prices and fees,
one-sided books, paper exits, results, region checks and wallet isolation.
`test:privy` uses an isolated
in-memory build with fake SDK hooks to check login, both accounts, network
switching, restore, deposit approval, sign-out, release revocation and refusal
of reviewed Testnet and Mainnet actions. It sends no email or real order.

**Perps verification (2026-12-30 UTC):** Chromium and WebKit loaded public
Hyperliquid categories, markets, candles and depth and Jupiter token charts.
The local sheet maps 312 exact symbols, including 134 `xyz:` contracts.
Signing, dispatch and recovery used fixtures, not a funded exchange account.

| Platform | Checked locally | Still needed |
| --- | --- | --- |
| Web/PWA | Chromium and WebKit, offline routes, paper and mock Privy flows | Installed PWA, production origin and real Privy session on hardware |
| Android | Unit tests, lint, debug and unsigned release APKs; paper runs and offline strategy recovery on Android 15 emulator | Signed distribution build and physical phone checks |
| iPhone | Simulator market and Radar walkthroughs, review expiry, exact paper exit; signed Release 1.0 (11) installed and launched on iPhone 15 Pro | Haptic feel, physical wallet handoff, Privy login and testnet recovery |

### Before a public release

1. On the deployed HTTPS origin verify `/rift/health` returns `ok`, the
   default pair gets fast and optimal quotes, and API responses aren't HTML
   or cached. Stop at quotes. Verify publisher cards and partial-feed errors.
   Check that Shield returns a dated finalized mint or an explicit error,
   not a cached reading, wallet request or HTML fallback.
2. Install on physical iPhone and Android devices. Check cold online/offline
   launch, app shortcuts, browser vs. app storage, updates, notification
   support and whether local dictation is available.
3. Check wallet pairing, network and account changes, refusal, timeout,
   backgrounding, return and restart on those devices with test fixtures.
   Browser tests are not proof of real wallet signing or settlement.
   No live order or deposit is part of these checks.
4. Verify invitation counts across devices and a server restart. Check
   privacy disclosures, app identity, associated domains and Android Digital
   Asset Links for the release hosts. Test haptics on physical hardware.
5. Keep mainnet Perps locked until account, signing and recovery flows pass
   on testnet with explicit approval and test funds only, and
   release and eligibility reviews are complete. Verify the gate fails
   closed if absent, offline, revoked or on another origin. Never use real
   funds or grant agent permissions in development.

### Updating Perps artwork

`src/components/perps/perp_symbols.txt` maps each exact Hyperliquid name
to a 96 px square in `perp-coins.webp`, row by row, 14 across. Add a
verified mark and its symbol to the same vacant cell, never in exchange
or volume order. Keep both files in sync with Android's `perp_coins` and
`perp_symbols` resources and iPhone's `PerpCoins` and `PerpSymbols` datasets.
Check the picker, selected contract and review before releasing a new sheet.

Artwork: [Hyperliquid](https://app.hyperliquid.xyz/), [CoinGecko](https://www.coingecko.com/)
and Web3Icons ([MIT licence](src/components/perps/Web3Icons-LICENSE.txt)).
Marks belong to their respective owners.

## Layout

- `src/components/site/` — public website, SVG arcade and sample product tour
- `src/components/swappy/` — workspace, boards, briefing, research and simulations
- `src/components/perps/` and `src/lib/perps/` — markets, paper desk, Autopilot and separate wallet reviews
- `src/components/Predictions.jsx` and `src/lib/predictions.js` — Polymarket discovery, reviews, local picks and external links
- `invites.js` and `src/lib/invites.js` — shared invitation store and browser client
- `src/lib/marketFeed.js` and `market-news.js` — public fills and publisher headlines
- `src/lib/{swappy,market,brief,lab,research}.js` — local commands, public observations and calculations
- `src/lib/radar.js` — keyless Jupiter reads, validated mints and quote-only round trips
- `src/lib/radarPaper.js` — local paper entries and exact-quantity return estimates
- `mint-check.js` and `src/lib/shield.js` — finalized mint evidence and source comparison
- `tools/observe-launches.mjs` — separate, bounded Solana research sampler
- `src/lib/rift.js` — Rift API client (queued, rate-limit friendly)
- `src/lib/assets.js` — asset registry + deposit-mode rules
- `src/lib/chains.js` — EVM chain definitions, explorers
- `src/lib/wallets/` — Privy and external EVM and Solana deposits
- `src/lib/game.js` — XP, levels, achievements
- `src/components/` — picker, quote card, review modal, deposit panel,
  quest tracker, history, icon wrapper
- `llms.txt` / `openAPI.txt` — upstream Rift documentation snapshots
  (`openAPI.txt` is JSON despite the extension)
