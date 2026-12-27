# Swapper for Android

This native Kotlin and Jetpack Compose app requires Android 9 (API 28) or later. Open
this directory, not the parent web project, in Android Studio. Use Gradle JDK
17, Android SDK Platform 35 and Build Tools 35.0.0. Select an emulator in
Device Manager and run the `app` configuration.

## Run from the terminal

Set `JAVA_HOME` to JDK 17 and `ANDROID_HOME` to your SDK, or configure the SDK
through Android Studio's local properties. With an existing AVD:

```sh
./gradlew testDebugUnitTest lintDebug assembleDebug assembleDebugAndroidTest assembleRelease
./run-emulator.sh Swapper
```

The helper starts the named emulator if necessary and targets only that AVD.
It recognises the project-local Swapper AVD on the development Mac. On a new
machine, create a virtual phone in Device Manager and supply its name instead.
The SDK, emulator data, local settings and debug APK are not tracked.
Run `OrderFlowTest` in Android Studio on a development emulator for the
Compose order and deposit tests. The tests inject a fake quote source,
in-memory order gateway, RPC responses and wallet outcomes. They never
call a live order or signing endpoint. Keep live smoke checks to quotes
and health only.

`BoardTest` and `MarketIntelTest` check commands, storage, pricing and feed
failures locally. Run `BoardFlowTest` on the emulator for the editor, news
retries, chart handoffs and research export availability. It uses fixtures
without a wallet or swap model. `PerpFlowTest` covers bundled artwork,
contract search through review, manual fills, separate Autopilot funds,
code previews and the Live lock using an in-memory feed.
`StrategyPerformanceTest` and `StrategyFlowTest` cover accounting, storage
conflicts, offline copies and the first price on reconnect.
`MemeRadarFlowTest` checks launch filters, ticker search, saved mints,
Shield disagreements, exact paper rechecks above JavaScript's safe integer
range and offline removal using fixtures without a wallet or order gateway.
With only the test emulator connected, `./gradlew connectedDebugAndroidTest`
runs the instrumentation suites.
`assembleRelease` outputs an unsigned APK, not a Play-ready signed build.

`IntentBenchmarkTest` uses the same 24 draft cases, 96 classifier examples,
35 protected inputs and ten replay scores as iPhone and web. The `web`
branch documents the compact model in `public/swappy_notices.txt` and
the separate DMind trial in `tools/intent-evaluation.md`. Neither the
teacher's transformer weights nor DMind ships in the app. The RTX Qwen
candidate lost ground on the original evaluation; the app still uses v1.

## Appearance

Tap the gear on Swap to choose System, Light or Dark. System follows Android.
The setting and bundled Manrope font work offline. Pairs and the bookmark
sit above the two amounts. Orders, recovery, gas and the tutorial stay
available below the quote. Changing the theme does not restart a quote.

## Home Screen widgets

Long-press an empty space, choose **Widgets > Swapper** and add either widget.
Both follow the launcher's system theme. Widget taps use immutable links to
a separate read-only task, not the wallet callback or a transaction screen.

- **Market prices** shows BTC, ETH and SOL in USD. Tap the yellow refresh
  control or tap a token to inspect its daily or weekly chart. All copies
  share one public Coinbase check scheduled every 15 minutes. Android can
  defer checks, so read the **As of** time. A failed check clears prices
  instead of displaying zero. Removing the last copy stops the worker.
- **Swap tracker** shows the most recent active pair and last saved status,
  or the latest saved order if none is active. Only add it if you want that
  visible on your Home Screen. No amounts, wallet details or IDs are sent
  to the launcher. Tap to see the route, then **Check status** for a fresh
  read on an active swap. There is no background order poll. Use **Orders**
  in Swapper for recovery, wallet confirmation and payment.

## First swap tutorial

On a fresh launch, **Try a practice swap** walks through an ETH to USDC
estimate, a receiving-network check and deposit safety. The examples are
fixed and offline. The first-run guide opens before the swap model requests
any quote. **Skip intro** or finish once, then use **Replay intro** below
Orders to revisit the guide without replacing your current swap.

The circular arrow replays Swappy's landing. With Android animations
disabled the scene stays still. Saved connections, existing or unreadable
orders, trading records and alerts bypass the guide. A wallet return also
closes an open replay. `GuideFlowTest` covers practice, restoring a step,
skipping and closing a replay.

## Wallet connections

### Privy (email code)

Select the same Privy app as web and iPhone. Verify the app name and enable
**Email** under [User management > Authentication](https://dashboard.privy.io/apps?page=login-methods).
In [App settings > Basics > Domains and clients](https://dashboard.privy.io/apps?setting=domains&page=settings),
find the mobile ID under **Configure by client** and choose **Edit > Mobile**.
Add `com.swapper.android` to **Allowed app identifiers** and click **Save Changes**.
An empty list blocks native requests. The same
[mobile client](https://docs.privy.io/basics/get-started/dashboard/app-clients)
can also allow `com.swapper.ios` as a separate entry. For redirect flows,
register `swapper-android` under **Allowed app URL schemes**.
Set **public** IDs in the ignored `android/local.properties` or the build
environment (which takes precedence), then rebuild:

```properties
PRIVY_APP_ID=your_public_app_id
PRIVY_CLIENT_ID=your_public_mobile_client_id
```

Never supply an app secret or a web client ID. Without both IDs the
app offers external wallets and quotes. The Privy SDK requires API 28+ and
WebView 76+ for WebView-backed wallet operations. Test on hardware before release.

**Continue with Privy** opens an existing session or shows the email form.
Only **Send email code** requests the first code. After verification the SDK
opens or creates the user's primary embedded EVM and Solana wallets. A silent
restore cannot create more wallets or send funds. Disconnect external wallets
before switching. **Sign out of Privy** disconnects both accounts, not your
order history. Bitcoin is still manual.

`PrivyWalletTest` uses a local client and simulated RPCs. `OrderFlowTest`
exercises incorrect and correct codes, sign-out, cancellation of a deposit
review and a single approved request on the emulator, without sending email
or a live transaction.

### External wallets

Set `WALLETCONNECT_PROJECT_ID` to your 32-character Reown project ID in
`android/local.properties` or the build environment, then rebuild. The
environment takes precedence. The ID is bundled with the app; it is not a
server secret. Allow `com.swapper.android` in your Reown project. Omitting the
ID disables Reown pairing without disabling Privy, Solana or quotes.

- **Connect** offers MetaMask, Rainbow and Coinbase Wallet. Both the app link
  and the `wc:` fallback target only the selected package. If neither opens,
  **View in Google Play** takes you to that wallet's listing. **Use
  WalletConnect** starts a fresh pairing for another compatible app or
  a QR code to scan on a second device. It never redirects a deposit request.
- **Connect Solana wallet** opens Android's Mobile Wallet Adapter (MWA).
  If there is no compatible app, install and set up Phantom or Solflare,
  return to Swapper and tap **Connect Solana wallet** again. **Stop waiting**
  or closing the sheet cancels a pending connection, not a payment. A fresh
  connection rediscovers wallets rather than reusing a failed app link.
- **Connect** requests only `eth_accounts`, `eth_chainId`, `accountsChanged`
  and `chainChanged` for Ethereum (1), Base (8453), Arbitrum One (42161)
  and BNB Chain (56). Only approved chain/address combinations are shown.
  Selecting an account is local to Swapper, not a wallet network switch.
- For a payable EVM order, open **Wallets**, select an account on the sending
  network and tap **Allow deposit access**. This second Reown proposal adds
  `eth_sendTransaction` for that network only. Swapper accepts only the
  selected account and limits access to that order for at most two minutes.
  Granting access doesn't request a transaction. Return to the order for a
  separate transfer preview and approval. Even if the wallet declines, the
  request consumes this permission and leaves the read connection intact.
- Approve in the wallet, then return to Swapper. The `swapper-android://wallet`
  callback only brings the app forward. It does not contain an approval.
  The SDK must report a session matching the current proposal. Close or cancel
  to stop waiting; late approvals cannot restore a cancelled request. Pairing
  expires after at most two minutes. Never share a pairing QR or URL.
- Swapper restores only read access and the selected account after a restart.
  Changing accounts, networks or orders, closing the review or choosing
  **Cancel deposit access** drops permission. **Disconnect EVM** removes the local selection and asks the
  wallet to disconnect. If offline, also revoke access in the wallet. Solana
  uses a separate in-memory Mobile Wallet Adapter connection.

On an Android 15 emulator, a local test-only WalletConnect peer verified the
read-only proposal, Ethereum-only permission refusal and approval, and one
synthetic transaction request, which it rejected. Solana Mobile's fake
wallet also rejected a test transfer. A separate restart check verified
that an interrupted request cannot be paid twice through the app. These
checks do not prove signing or settlement. On a physical phone test each
named wallet, cross-device QR capture, background return, account changes,
revocation, timeouts and offline recovery. The fake Solana wallet
reports the current GitHub identity as unverified. Use an owned HTTPS origin
and publish the Android App Links association before real-wallet testing.

## Orders and deposits

1. **Review best route** obtains an optimal Rift quote. Verify the amount,
   receiving network, full recipient and optional source-network refund
   address. Without a refund address, a refund goes to the original sender,
   which may be an exchange. **Review order** shows the expiry. Confirm the
   addresses and separate wallet fees, or choose **Edit** to go back.
2. Only **Create order** sends the reviewed quote ID and addresses to Rift.
   No payment occurs. The app checks the returned pair, amount, quote ID,
   addresses and deposit window, then stores the order on this device.
   Quotes are indicative: the route and final rate can change at execution.
3. Choose an approved source account. **Check deposit** refreshes the order
   and shares the public addresses and unsigned transfer with a chain RPC
   to check the network, balance, fees and simulation. **Hide balances**
   blocks wallet preflight. Public providers may rate-limit requests.
   Use a reliable production provider before real-wallet rollout.
4. Check the full transfer, token contract or mint, refund, estimated fees
   and network. **Send with Privy** can move funds immediately without a
   second prompt. For external wallets, **Continue to wallet** requests
   approval; compare the final amount and fees there. Each transfer requires
   explicit confirmation. Swappy cannot perform these steps.
5. **Orders** refreshes open swaps sequentially in the foreground. A wallet
   submission is not proof of payment or delivery. **Check transaction**
   sends the submitted hash or signature to a public RPC on demand. Only
   Rift reports funding, delivery or refund. Never pay twice.

Supported wallet requests:

- **EVM**: ETH on Ethereum, Base and Arbitrum; BNB on BNB Chain; USDC on
  Ethereum, Base and Arbitrum; USDT on Ethereum. Only native transfers and
  registered ERC-20 `transfer` calls are constructed, never allowances.
  The 60-second review uses `eth_call`, `eth_estimateGas` and `eth_gasPrice`.
  Rollup data fees and wallet fee adjustments can affect the final cost.
- **Solana**: SOL, USDC and USDT on mainnet via Privy or Mobile Wallet Adapter.
  A 35-second review simulates the unsigned message. SPL transfers use the
  sender's associated token account, idempotent recipient account creation
  and `TransferChecked` in one transaction. Balance in other accounts is
  not available for this transfer. Swapper checks the simulated payer debit
  against the SOL amount, message fee and any required account rent. Both
  SPL accounts must report the expected mint, owners and exact balance
  changes. Missing or inconsistent results block approval. The returned
  signature must verify against the reviewed message. Privy signs the exact
  message; Swapper rechecks the session, mainnet and order before broadcast.
- **Pay manually**: available for all registered sending assets, including
  Bitcoin. Verify in your external wallet; Swapper cannot check its balance,
  fee or network. Showing manual instructions after confirmation disables
  in-app payment for that order. Never send tokens to a contract or mint.

### Recovery

- A durable reservation precedes wallet handoff. Only a cancellation before
  dispatch permits an immediate fresh check. A declined transfer, ambiguous
  response, interruption or timeout keeps payment locked across restarts.
  Check wallet history and pending approvals before using **Recheck unpaid
  order**. A submitted transaction stays locked. No broadcast is automatically
  retried.
- Keep a private copy of the Rift order ID. **Recover a swap** accepts it,
  an EVM deposit hash, Bitcoin txid or case-sensitive Solana signature. Use
  the replacement txid after a Bitcoin fee bump. Empty results can mean the
  deposit hasn't been seen yet. One transaction may fund several orders.
  Check the pair, date and full recipient before choosing **Track this swap**.
  Only that match is saved. New matches are tracking-only, never payable.
- Order details and transaction IDs are stored in app-private preferences,
  excluded from backups. Reconnecting a wallet doesn't restore deleted data.
  Automatic polling stops at delivery, refund, expiry, freeze or underfunding.
  Never top up. For a frozen or underfunded order use **Rift support**;
  a manual lookup can retrieve a later resolution. Refunds are in the source
  asset and can be less than the deposit. Never share wallet secrets.

## Smarter swapping

- **Ask Swappy** opens a dedicated editor. Type a request like `Swap 100 USDC
  on Base to SOL on Solana` or tap a quick pick to fill it in. Tap **More**
  for another set of examples, or **On device** to check the active engine.
  **Prepare draft** opens a preview. Check both networks and the exact amount,
  then tap **Edit request** to make changes or **Get live quote** to continue.
  Only the pair and amount go to Rift, not the sentence. No order or payment
  tools are exposed. The app does not save or log prompts.
  Swappy pauses pending quotes and foreground order checks. Going back resumes
  tracking and any interrupted estimate. Accepting a draft requests only the
  new amount and pair. Pausing checks does not stop an active order.
- Ask `What can you do?` or tap **On device > Browse Swappy tools** for
  19 editable commands and four guides. The bundled classifier can suggest
  a tool when a request isn't recognized. **Use** only fills the editor.
  Check the command, then tap again. Gemini Nano is not required.
  Recognized requests for guaranteed income, price predictions, trades with
  essential money or delegated trading show limits instead of a suggestion.
- **Voice input** is optional. Tap the microphone, then **Start listening**
  on an Android 12+ device with local English recognition. Review the text,
  tap **Use transcript** (or **Replace request**) and correct any numbers,
  tickers or networks in the editor. Recording never submits a request.
  No cloud speech fallback is used. Typing works without microphone access.
- **My portfolio** and **View wallet balances** offer one-time balance
  checks. Try `How much ETH do I own?`, `Show my stablecoins` or `Largest
  network`. **Check balances** queries public RPC providers with addresses
  from approved accounts on the relevant networks. Includes ETH, BNB, SOL
  and registered USDC/USDT tokens, not arbitrary tokens or Bitcoin. Multiple
  approved accounts on the same chain are combined. USD estimates use public
  Coinbase rates. Missing data prevents a total or ranking. **Hide balances**
  in the wallet panel blocks checks. Balance sheets block screen capture.
- **Explain quote** and `Explain fees` read the current Rift estimate from
  the swap screen, not an unquoted draft. **Explain this quote** is also
  available during optimal review. Answers use app data, not model output.
- `Where is my swap?` explains the newest saved order. It uses the local
  status, not a model prediction, and never sends addresses to the model.
- Gemini Nano uses ML Kit's on-device structured output (experimental, KSP).
  A download is optional and user-initiated. Local commands work without
  a model, including `How much SOL would I get for 100 USDC on Base?`.
  State the amount to **send**. `Swap SOL for 0.01 BTC`, incomplete network
  names, ambiguous assets and unsupported precision are rejected before
  extraction. No dollar conversions or addresses in swap requests.
  The emulator is not evidence of on-device AI availability.
- **Review best route** compares successful, distinct live candidates for
  the same input. Estimates include route costs. The best-rate gap is versus
  the next estimate, not a guaranteed saving. Price impact compares output
  value to fresh Coinbase USD rates, excluding wallet gas. It is not isolated
  pool slippage. Rift can re-price at execution.
- In review, scan a recipient QR or paste an address for a local format check.
  This does not establish ownership, confirm a bare EVM address's network or
  create a payment. Address-only Bitcoin, Solana and Ethereum URIs work;
  payment parameters do not. **Saved pairs** can repeat the last six distinct
  reviewed inputs from this session with fresh quotes. They are not orders.
- **Gas** shows public, account-free rates for the six registered networks:
  EVM gas in gwei, Bitcoin sat/vB and Solana median recent priority fees in
  micro-lamports per compute unit. These are not total transaction fees.
  Local alerts fire once at or below the target. The foreground checks active
  targets about once per minute. WorkManager requests background checks every
  15 minutes when connected; Android can delay them. Enable notifications to
  see background banners. No server monitors these targets.

Test Nano availability, downloads, inference, QR capture and background alerts
on supported physical hardware before release.

## Swappy Boards

Open **Ask Swappy > Swappy Boards** or try:

- `Build a BTC, ETH and SOL board with news and sentiment.`
- `Weekly board: BTC and SOL with 24-hour volume.`
- `Show me market intelligence`, `What's trending?` or `ETH news`.
- `Make this a board` after a Market pulse comparison.

Requests open a preview, not a saved alert or trade. Tap **Edit & save** to
name it, select markets in display order, choose a 1D/1W price window and
metric, or turn individual sections on and off. Use **Show intel first** to
lead with those sections. Tap the board name to switch layouts or start a
new one. Up to eight layouts are stored on this device. The shortcut opens
the most recently saved layout. **Edit > Delete board** removes one layout.

Tap a price to inspect samples, ask an editable follow-up about that market
or start a one-week simulation. Rankings require all selected prices. A
local model can choose a chart metric for an open-ended question, not
markets, sources, links or trades. The app computes the comparison.

| Section | Source and scope |
| --- | --- |
| USD prices | Coinbase reference rates and sampled history for BTC, ETH, SOL, BNB, USDC and USDT. |
| Bitcoin sentiment | [Alternative.me](https://alternative.me/crypto/fear-and-greed-index/) daily Fear & Greed Index. Bitcoin only, not a forecast. |
| Trending searches | [CoinGecko](https://www.coingecko.com/en/api) global 24-hour search ranks. Not gainers or a list of supported swaps. |
| Trading volume | CoinGecko rolling 24-hour USD volume, independent of the chart period. |
| Chain TVL | [DefiLlama](https://defillama.com/chains) USD locked in DeFi on six networks, not wallet balances or returns. |
| Market headlines | CoinDesk and Decrypt RSS titles up to 72 hours old. **On this board** matches names or tickers in titles locally. Links open on the publisher's site. |

Only the name and layout are saved, not the request, news or price data.
Coinbase receives a symbol and period. Intel uses fixed public requests;
no wallet or order data is needed. Complete intel responses are reused in
memory for up to five minutes. Retry failed or partial cards independently.
These are keyless preview feeds. Check provider limits and licensing before
commercial distribution; never embed paid API secrets in the app.

## Meme Radar

Tap **Meme Radar** next to **Swap** or open **Ask Swappy > Markets**.
Search by ticker, `name:Test Bean` or full Solana mint. Tickers and names
repeat: verify the mint. Radar never adds a token to the swap picker.

Browse new pools and one-hour trends. **30d+ pools** uses the first reported
pool date, not token creation. **Graduated** requires a graduation date in
the past seven days and a reported pool address. Both filters use Jupiter's
top 100 traded over 24 hours. Missing dates do not prove a token is still
on a bonding curve. **Pump.fun only** filters by launchpad, not safety.

Radar saves up to 12 unique mint IDs in local preferences. Remove them
offline; an unreadable list requires an explicit reset. Jupiter Tokens V2
receives searches, mint refreshes and the IDs when loading **Saved**.
Opening Explorer shares the selected mint or pool address with Solana Explorer.

**Swappy Shield** opens Radar. On a fresh result, tap **Check on Solana**
to compare Jupiter with a finalized mint account and its slot time. The
public Solana node receives the mint and slot, not a wallet. Unknown is
not disabled; sources can disagree. Check the program, decimals, supply
and Token-2022 notices. Evidence expires after five minutes. This is not a
risk score or a guarantee of transferability.

Select a fresh token and tap **Check round trip** to send the public mints
and amounts to Jupiter, without a wallet. The return quote uses the exact
token units quoted for 10, 25 or 100 USDC. The preview expires after 30
seconds. Stale or undated data, a mismatched leg, a transaction or a missing
return cannot produce a usable preview. Separate quotes ignore the first
trade's effect, slippage, network fees and rent. They do not prove a token
can be sold. Nothing is signed or traded. The data is not used for training.

Choose **Track on paper** before the preview expires. **Paper** stores up
to 12 positions in local preferences, separate from Saved: mint, program,
decimals, symbol, exact units, virtual cost and entry time. **Check paper
exit** rechecks the mint with Jupiter and Shield before asking Jupiter for
one return quote using the original quantity. A flag, mismatched controls,
non-transferable mint, changed program or decimals, stale data or failed
check means the exit is unknown, not zero. Estimates expire within 30
seconds. Removing a position works offline and does not sell anything.

## Daily brief and research

- **Swappy Memory** is off by default. Enable it to save selected markets,
  briefing style and completed practice checks in private preferences.
  Cancel saves nothing. **Turn off and erase memory** removes this record,
  not separately saved boards, paper trades or reminders.
- `Show my morning briefing` opens 24-hour market moves, news and Bitcoin
  sentiment. Guided mode adds a lesson. The optional local model can choose
  a lesson from public pattern flags, not draft figures or transactions.
  **Check balances** is optional. The price effect on today's holdings is
  not actual P&L. Hide balances blocks this read.
- The optional **9 AM reminder** uses WorkManager and local notification
  permission. Android may delay or skip it. The worker sends no financial
  data and does not query a wallet, order or price provider.
- `Research SOL this week` opens a read-only report. Select a distinct
  comparison and 1D, 1W, 1M or 1Y. **Save report (.txt)** opens the system
  file picker with `Swappy-SOL-1W.txt` for this example. Saving or cancelling
  returns to the report. The file includes the displayed snapshot, public
  citations, check times, limits and missing sources, never prompts, wallet
  details or orders. Retrying a publisher preserves healthy source timestamps.

## Practice and markets

Open **Ask Swappy** on Swap. These examples need no model download.

- **Launch replay** works offline. Try `Show me how liquidity can disappear`.
  Guess whether recorded SOL reserves fell by half after the first minute,
  then compare the next 15 minutes' low with Swappy's estimate. These are
  ten historical Pump.fun examples, not live alerts, sell quotes or
  predictions for a new token. No wallet or Rift calls.
- **Practice** opens an offline trade lab. Try `Practice 25 USDC` or
  `What if SOL drops 10%?`. Change the amount and price move to see the
  result and break-even move before exit costs. The example assumes $1 per
  USDC, $50 per SOL, a $1 route cost and a separate $0.50 wallet fee. Three
  questions cover costs, gas and the receiving network. Practice never
  requests a quote, opens a wallet, changes the swap or moves funds.
- **Strategy Market** compares Steady buys, Follow the trend and Dip and
  rebound. Try `SWAPPY1:SOL:1W:100:DIP:5` in **Use a code** or Ask Swappy.
  This previews rules only. Tap **Copy strategy** to save up to 12 distinct
  plans in **My copies** on this device. Codes work on web and iPhone too;
  they contain no account, prices or results.
- **Agent dashboard** compares each copy with buying once using its own
  paper budget and post-copy Coinbase prices. An offline save waits for
  a price. Older, undated copies require **Track from today**. Editing a
  copy starts a new record for that copy alone. After the opening price,
  spot checks update valuations without triggering fills. The chart needs
  two decision samples at least 30 minutes (1W), two hours (1M) or one day
  (1Y) apart. **Risk & decisions** shows fees, drawdown, realised and open
  P&L and skipped signals. Only profitable exits count as wins. Checking
  Autopilot's separate balance and journal never starts or resumes a run.
- **Strategy Lab** compares one buy with four equal buys over 1W, 1M or 1Y.
  Try `Backtest $500 of SOL this month` or `Backtest it this week` after
  discussing a market. Each buy uses the first Coinbase sample at or after
  its scheduled time. Returns and peak-to-trough drawdowns include idle cash
  and $0.50 per buy, but not exit costs or slippage. Gaps or stale data can
  prevent a comparison. This is a simulation, not a forecast.
- `Backtest SMA on SOL this month` compares a moving-average rule against
  buying once. Choose fast (2/5/10) and slow (12/20/50) sample counts and
  25%, 50% or 100% of cash per entry. Only earlier samples drive the next
  fill. Each simulated buy or sale costs $0.50. Compare drawdown, fees and
  time invested. Open holdings are valued without a final sale.
- **Paper trade** starts with $10,000 in virtual cash. `Paper trade BTC` or
  `Paper buy $100 of ETH` opens a preview. Confirm a buy or sell all of one
  holding using a fresh reference price and a $0.50 fee. Missing prices hide
  the total. Performance history values holdings only at each fill's own
  observation time; missing prices leave gaps. The local ledger is separate
  from Swappy Memory. Resetting it has no effect on orders or wallets.
  No Lab mode requests a Rift quote,
  creates an order, connects a wallet or signs a transaction.
- **Market pulse** shows BTC, ETH, SOL, BNB, USDC and USDT over 1D or 1W.
  Try `Compare BTC and SOL this week`, then `Which had the biggest dip?`.
  Change compares endpoints, range divides the high-low spread by the first
  price, and biggest dip measures the largest fall from a peak to a later
  sample. Missing or stale markets prevent a ranking. Tap a market and drag
  across the chart to inspect samples. Coinbase receives the symbol and
  period, not your question or wallet. History is cached in memory for five
  minutes. These USD prices are not executable Rift quotes.
- **Ask a follow-up** keeps one market or comparison in the editor. With SOL
  selected, try `Compare it with BTC` or `Alert me below $50`. **Swap example**
  just fills the editor. After preparing a swap draft, **Change amount** lets
  you say `Make it 25` without changing either network. Review the new draft
  before **Get live quote**. Tap the topic to forget it or close Swappy.
- **Alerts**: `Alert me when ETH falls below $2,000` and `Base gas below
  1 gwei` open editable previews. Review the units and direction, then
  explicitly save. Targets are inclusive and one-time, not crossing rules:
  if already met, the next check can trigger them. Tap the bell to review
  or remove local price alerts. Price checks use current Coinbase USD rates,
  not chart samples. Like gas alerts, they run about once a minute in the
  foreground and request 15-minute WorkManager checks when connected.
  Android can delay checks and miss brief moves. Banners require notification
  permission. Alerts never request quotes or initiate trades.

For open-ended teaching questions, an available on-device model can select
a chart metric or a lesson. App code fixes the markets and period, validates
drafts and computes the figures. Alert targets never go to the model.

## Hyperliquid Perps and Swappy Autopilot

Open **Perps / Swappy Autopilot** on Swap or choose the paper tools in
**Ask Swappy**. The four modes are separate:

- **Paper** starts with $10,000 virtual cash, independent of Strategy Lab.
  Review a long, short or close without a wallet. A newer public mainnet
  book must fill the whole size within the reviewed 0.50% limit. Fees are
  0.045% per fill; funding and liquidation use observed prices only.
- **Autopilot** uses a separate virtual budget. Choose **Use words or a
  strategy code**, paste `SWAPPY1:SOL:1W:100:DIP:5` and tap **Preview rules**.
  Only market, window, budget and rule transfer. A code resets leverage to
  1x, loss to 10% and take profit to Off. Review and start separately.
  Replays use candle closes and 0.05% adverse fills, not historical funding.
  Leaving the screen, stale data or restarting pauses the run. The clock
  continues, positions stay open and missed signals are skipped on resume.
  This is not a WorkManager task and cannot sign.
- **Testnet** uses test funds on an already-funded Standard account for the
  [Privy](#privy-email-code) embedded Ethereum address. Set the public
  `PRIVY_APP_ID` and mobile `PRIVY_CLIENT_ID`, never an app secret. Checking
  the account sends its address to the selected Hyperliquid network.
- **Live** risks real money and is locked in local builds. The Gradle build
  environment variable `SWAPPER_PERPS_LIVE_HOST` is empty by default.
  A release requires a bare hostname and a fresh, uncached
  `https://<host>/perps-release` response with that exact HTTPS `origin`.
  The server's `SWAPPER_PERPS_LIVE_ORIGIN` controls release, not a user setting.

Testnet and Live require separate review, consent and Privy signature for
each HyperCore order, reduce-only close or leverage change. No agent grant,
deposits, withdrawals or automatic exits. New entries require no positions
or open orders, BTC/ETH/SOL, at most 3x isolated and $250 notional including
the buffer. The $100 check includes new margin and fee reserve plus 24h
losses, fees and funding paid. It does not guarantee a maximum loss.

After an uncertain reply, **Check original action** on the same account
and network. The app saves matching terms before dispatch in private,
backup-excluded storage, not the signature. Never clear app data or resend
to resolve uncertainty. A matching final order status or verified leverage
is required. Check Hyperliquid directly for partial fills.

**Release checks (2026-12-24 UTC):** Unit tests, lint and debug, test and unsigned
release APK builds passed. The Android 15 emulator passed the instrumentation
suites, including `GuideFlowTest`, `StrategyFlowTest` and `PerpFlowTest`.
Verify Privy, backgrounding, interruption and recovery on hardware. Public
testnet metadata responded; wallet dispatch used fixtures. Keep Live locked
through testnet and release review. Never use real funds in development.

## Scope

- Choose from 12 registered asset/network combinations across Ethereum, Base,
  Arbitrum, Bitcoin, Solana and BNB Chain. Input is a decimal string. Values
  with excess precision are rejected rather than rounded for a quote.
- The Rift client queues quotes, order creation, recovery and status checks
  at least 1.05 seconds apart. Editing invalidates old results. Tap **Route details**
  for venue steps or **Review best route** to request an optimal estimate.
  A shortened display amount does not replace the full review value.
- The star saves only the directed pair on the device, never amounts or
  addresses. Changing the sending asset clears the input.
- The app never asks for keys or recovery phrases. Privy or the selected
  external wallet signs. Bitcoin does not have an in-app signing integration.

Use the official [Solana Mobile fake wallet](https://github.com/solana-mobile/mobile-wallet-adapter/releases)
only on development emulators. Validate approval, refusal, app switching,
timeout and disconnection on a physical phone before release.

Fredoka is distributed under the SIL Open Font Licence (`Fredoka-OFL.txt`).
The token, chain, wallet and venue artwork comes from Swapper's iPhone catalogue,
including Web3Icons (`Web3Icons-LICENSE.txt`). Perps also uses Hyperliquid
and CoinGecko artwork. `drawable-nodpi/perp_coins.webp` and `raw/perp_symbols.txt`
are the same 96 px cells and exact-case labels as the web and iPhone sheets.
Update the two resources together. Unknown contracts show initials; artwork
never determines trading permissions or asset IDs. Marks belong to their owners.
