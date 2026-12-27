# Swapper for iPhone

Native SwiftUI client for the Rift Router API. This project is on the `iphone`
branch; React/Vite is on `web` and Kotlin/Compose is on `android`. No JS
build is needed for this app.

For a beta, follow the [TestFlight release steps and tester notes](TESTFLIGHT.md).
A signed device build is not an App Store Connect distribution build.

Tap **Theme** next to the gear in the top bar and choose **Light**, **Dark**
or **System**. **Settings > Appearance** controls the same saved choice. System
follows iOS. The app and widget bundle Manrope locally; the system controls
the Lock Screen and widget appearance. The swap card keeps the quote and
review together. XP and levels are under **Awards**, history under **Activity**.

## Run

1. Open `Swapper.xcodeproj` with Xcode 16+ and let Swift Package Manager resolve the pinned packages. Deployment target: iOS 17+. Tested with Xcode 27.2.
2. Run the **Swapper** scheme in an iPhone simulator for quotes, routing, address entry and history. Simulator images do not include real mobile wallets.
3. For a device, select your signing team and a unique bundle ID in Signing & Capabilities. Install your wallet apps on the phone and run from Xcode. Use a unique registered callback scheme for a public distribution; the development scheme is `swapper-ios://`.

## Smarter swapping

- **Ask Swappy** groups tools by goal: **Practice** for simulations and lessons,
  **Markets** for prices, boards, research and alerts, and **My swap** for your
  quote, balances and network costs. Type `Swap 100 USDC on Base to SOL on Solana`
  or tap **Examples** to fill in a request. Changing goals doesn't submit or
  discard your text. **On device** describes the current engine. Tap **Prepare draft**
  to review the tokens, networks and amount. Choose **Edit request** to revise
  it or **Get live quote** to continue. No wallet, order or signing action is available to the model.
  The normal optimal review, address checks and separate wallet approval still
  apply. The app does not log or save prompts.
  Opening Swappy pauses pending quotes and foreground order checks. Closing
  it resumes tracking and interrupted estimates. A fresh quote remains
  available for explanation. Pausing checks does not stop an active order.
- Ask `What can you do?` or tap **On device > Browse Swappy tools** for
  19 editable commands and four guides. The bundled classifier can suggest
  a tool when a request isn't recognized. **Use** only fills the editor.
  Check the command, then tap again. Apple Intelligence is not required.
  Recognized requests for guaranteed income, price predictions, trades with
  essential money or delegated trading show limits instead of a suggestion.
  The RTX Qwen candidate regressed on the original evaluation, so the app
  still uses the compact v1 model.
- **Voice input** is optional. On a device with local English speech support,
  tap the microphone, then **Start listening**. Review the transcript, move
  it into the editor and correct amounts, symbols or networks. Dictation
  never submits a request. No cloud speech fallback is used. The simulator
  and unsupported devices retain keyboard input.
- **My portfolio**: try `How much Bitcoin do I own?`, `Show my stablecoins`
  or `Largest network`. Confirm **Check balances** before Swappy reads
  public addresses through the portfolio providers. Hide balances in Settings
  blocks this check, Swap's balance lookup and in-app deposit previews.
  Manual payment instructions are still available. Totals and comparisons require complete balances and
  fresh prices. Responses stay in memory and are not sent to a model.
- **Explain quote** and `Explain fees` use the current unexpired estimate on
  Swap, not unquoted editor text. Review also offers **Explain this quote**.
  In Activity, open an order and tap **Explain this status** to interpret
  the last recorded update. A wallet handoff is not proof of a payment.
- Build with an iOS 26+ SDK for optional Foundation Models extraction.
  Local commands also work on iOS 17+ without a model, including
  `How much SOL would I get for 100 USDC on Base?`. State the amount to
  **send**. `Swap SOL for 0.01 BTC` and incomplete networks are rejected
  before model extraction. Use tickers and specify ambiguous networks.
  No addresses or dollar conversions. Only built-in assets with known
  source precision are eligible.
- **Review swap** requests Rift's optional diagnostics only for optimal quotes.
  Compare distinct successful estimates for the same input, not graph rankings.
  The best-rate difference is net output versus the next estimate, not a
  guaranteed saving. Only the selected quote can create an order. Price impact
  is the signed difference in output value from the Coinbase reference, including
  route costs but not wallet gas. It is hidden with USD estimates and unavailable
  for unsupported or stale prices. It does not measure isolated pool slippage.
- Scan a receiving or refund QR during review. Address-only Bitcoin, Solana
  and Ethereum URIs are supported. Check network and ownership yourself: a
  bare EVM address cannot identify a chain. Payment parameters are rejected.
  Repeating a delivered, non-recovered swap starts a fresh quote with no
  recipient, deposit address or transaction carried over.
- **Gas tracker** checks registered EVM networks (gwei), Bitcoin (sat/vB)
  and Solana (median recent priority fee in micro-lamports per compute unit).
  Rates are not complete transaction fees. A local target fires once at or
  below its threshold. Open-app polling runs about once a minute. Background
  App Refresh is opportunistic and banners require permission. No server
  monitors gas targets. Use Reset local data to clear all targets.

Before release, test camera access, device model availability, extraction,
fallback and notification delivery on a signed physical phone. Simulators
exercise the local command path, not model quality. Set `TEST_RUNNER_LIVE_RATES=1`
for public fee provider checks or `TEST_RUNNER_LIVE_LOCAL_MODEL=1` on a supported
physical iPhone for a structured extraction check.

## Swappy Boards

Open **Ask Swappy > Markets > Swappy Boards** or try:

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

Radar saves up to 12 unique mint IDs in UserDefaults. Remove them offline;
an unreadable list requires an explicit reset. Jupiter Tokens V2 receives
searches, mint refreshes and the IDs when loading **Saved**. Opening
Explorer shares the selected mint or pool address with Solana Explorer.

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
to 12 positions in UserDefaults, separate from Saved: mint, program,
decimals, symbol, exact units, virtual cost and entry time. **Check paper
exit** rechecks the mint with Jupiter and Shield before asking Jupiter for
one return quote using the original quantity. A flag, mismatched controls,
non-transferable mint, changed program or decimals, stale data or failed
check means the exit is unknown, not zero. Estimates expire within 30
seconds. Removing a position works offline and does not sell anything.

`MemeRadarTests` covers validation, corrupted storage and quote checks.
The simulator UI test uses fixture responses and a separate watchlist to
verify the exact return without changing the editor or creating a draft.

## Daily brief and research

- **Swappy Memory** starts off. Enable it to store selected markets, briefing
  style and completed practice checks in local preferences. Cancel saves
  nothing. **Turn off and erase memory** removes this record, not saved
  boards, paper trades or independently enabled reminders.
- `Show my morning briefing` opens 24-hour market moves, news and Bitcoin
  sentiment. Guided mode adds a lesson. An available local model can choose
  a lesson from public pattern flags, not draft figures or transactions.
  **Check balances** is optional. The price effect on today's holdings is
  not actual P&L. Hide balances blocks this read.
- The **9 AM reminder** is a local iOS notification. It needs permission,
  not APNs. It contains no financial data. Delivery depends on system
  notification settings. It does not monitor prices or fetch a report.
- `Research SOL this week` opens a read-only report. Select a distinct
  comparison and 1D, 1W, 1M or 1Y. **Save report (.txt)** opens Files with
  `Swappy-SOL-1W.txt` for this example. Export uses the displayed snapshot,
  with public links, check times, limits and missing sources. No prompts,
  wallet details or order data are included. Cancel returns to the report.
  Retry refreshes missing publishers without re-dating healthy sources.

## Practice and markets

Open **Ask Swappy** on Swap. These examples need no model download.

- **Practice > Launch replay** works offline. Try `Show me how liquidity
  can disappear`. Guess whether recorded SOL reserves fell by half after
  the first minute, then compare the next 15 minutes' low with Swappy's
  estimate. These are ten historical Pump.fun examples, not live alerts,
  sell quotes or predictions for a new token. No wallet or Rift calls.
- **Practice > Practice a swap** opens an offline trade lab. Try `Practice 25 USDC` or
  `What if SOL drops 10%?`. Change the amount and price move to see the
  result and break-even move before exit costs. The example assumes $1 per
  USDC, $50 per SOL, a $1 route cost and a separate $0.50 wallet fee. Three
  questions cover costs, gas and the receiving network. Practice never
  requests a quote, opens a wallet, changes the swap or moves funds.
- **Practice > Copy a strategy** opens the strategy library. Pick a plan,
  change the coin, virtual budget, time window or rule, then tap **Copy strategy**.
  Reopen it in **My copies** to change or remove it. The library holds up to
  12 distinct plans locally; browsing and editing do not save automatically.
  **Share code** shares only those simulated settings, not results, account
  data or an executable program. Paste a code such as `SWAPPY1:BTC:1M:500:SPLIT`
  into Ask Swappy and tap **Ask Swappy** to preview before copying. Unsupported
  settings are rejected. All three rules are Swapper templates, not a
  trader's verified track record. Plans don't follow traders or place orders.
  Each replay starts with $10,000 in virtual cash, uses the selected budget
  and leaves the rest in cash. Returns, drawdowns and fees in the comparison
  describe the selected budget. The final practice balance includes the rest.
- **Practice > Agent dashboard** compares each saved copy with buying once
  from its first post-copy Coinbase price. Choose **Track from today** for
  an undated copy. Editing a copy starts a new record for that copy only.
  A refresh can update its value, but spot updates after the opening price
  never trigger fills. The chart needs two decision samples at least 30
  minutes (1W), two hours (1M) or one day (1Y) apart. Check **Risk & decisions**
  for open and realized P&L, fees, drawdown and any skipped signals. Only
  profitable closed trades count as wins. Offline, the last saved checks
  remain available. The separate Autopilot journal never resumes a run.
- **Steady buys** compares one buy with four equal buys over 1W, 1M or 1Y.
  Try `Backtest $500 of SOL this month` or `Backtest it this week` after
  discussing a market. Each buy uses the first Coinbase sample at or after
  its scheduled time. Returns and peak-to-trough drawdowns include idle cash
  and $0.50 per buy, but not exit costs or slippage. Gaps or stale data can
  prevent a comparison. This is a simulation, not a forecast.
- **Follow the trend** (`Backtest SMA on SOL this month`) compares a moving-average rule against
  buying once. Choose fast (2/5/10) and slow (12/20/50) sample counts and
  25%, 50% or 100% of cash per entry. Only earlier samples drive the next
  fill. Each simulated buy or sale costs $0.50. Compare drawdown, fees and
  time invested. Open holdings are valued without a final sale.
- **Dip and rebound** (`Backtest dip on SOL`) spends half the available cash
  after a 3%, 5% or 10% fall from the running high. It exits on a recovery
  to that high. Both signals fill one sample later, with the same $0.50 fee.
  The price may never recover. None of these replays touches the paper ledger.
- **Paper trading** starts with $10,000 in virtual cash. `Paper trade BTC` or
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
  sample. Missing or stale markets prevent a ranking. The charts use sampled
  Coinbase USD prices, not executable Rift quotes.
- **Ask a follow-up** keeps one market or comparison in the editor. With SOL
  selected, try `Compare it with BTC` or `Alert me below $50`. **Swap example**
  just fills the editor. After preparing a swap draft, **Change amount** lets
  you say `Make it 25` without changing either network. Review the new draft
  before **Get live quote**. Tap the topic to forget it or close Swappy.
- **Alerts**: `Alert me when ETH falls below $2,000` and `Base gas below
  1 gwei` open editable previews. Review the units and direction, then
  explicitly save. Targets are inclusive and one-time, not crossing rules:
  if already met, the next check can trigger them. **Markets > Price alerts**
  opens the editor. Local checks can miss brief moves; notifications are optional.

For open-ended teaching questions, an available on-device model can select
a chart metric or a lesson. App code fixes the markets and period, validates
drafts and computes the figures. Alert targets never go to the model.

## Hyperliquid Perps and Swappy Autopilot

Tap **Perps** in the main navigation or **Ask Swappy > Practice** for
**Paper perps** and **Swappy Autopilot**. Neither simulation needs Privy.

- **Paper** has $10,000 virtual cash separate from Strategy Lab. Review a
  long, short or close. A newer public mainnet book must fill the whole size
  within the reviewed 0.50% limit. Fees are 0.045% per fill. Funding and
  isolated liquidation are estimates from observed prices.
- **Autopilot** has its own virtual budget and journal. Choose **Use a
  strategy** or paste `SWAPPY1:SOL:1W:100:DIP:5`, then **Preview rules**.
  Codes import only market, window, budget and rule. They reset leverage to
  1x, loss to 10% and take profit to Off. Replay uses closed candles and
  0.05% adverse fills without historical funding. Review and start separately.
  Leaving, stale data or restarting pauses observation, not the clock.
  Positions stay open. Resume explicitly; missed signals are not replayed.
- **Testnet** uses test funds in an already-funded Standard account for the
  [Privy](#privy-email-code) embedded Ethereum address. Set the public
  `PRIVY_APP_ID` and mobile `PRIVY_CLIENT_ID` in `Local.xcconfig` or CI.
  Account checks disclose the address to the selected network.
- **Live** risks real funds and is locked locally. Leave the Xcode setting
  `SWAPPER_PERPS_LIVE_HOST` empty. A released build needs a bare hostname
  and a fresh `https://<host>/perps-release` response with the exact HTTPS
  `origin` allowed by the server's `SWAPPER_PERPS_LIVE_ORIGIN`. A missing or
  mismatched response keeps Live locked.

Each wallet order, reduce-only close or isolated leverage change requires
its own review, consent and Privy signature. There are no agent grants,
deposits, withdrawals or automatic exits. BTC/ETH/SOL entries require no
positions or open orders, at most 3x isolated and $250 notional including
the buffer. The $100 entry check counts new margin and fee reserve plus
24h losses, fees and funding paid. It is not a guaranteed loss limit.

An uncertain submission blocks another review. **Check original action**
on the same device, account and network. The app saves the original ID
and matching terms before sending in protected, backup-excluded storage,
never the signature. Only a matching final order status or verified leverage
clears uncertainty. Check positions directly on Hyperliquid for partial
fills. Do not reinstall, clear data or resend to bypass a pending action.

## First swap tutorial

On first launch, Swappy lands on the arcade pad. Tap the circular arrow
to replay the landing, **Try a practice swap** for a sample ETH-to-USDC
swap, or **Skip intro** to go straight to live quotes. With Reduce Motion
enabled, the illustration stays still and the arrow is hidden.
The guide uses fixed examples, not live prices. It never connects a wallet,
creates an order or changes your swap. Finishing or skipping is remembered on
this device. Saved wallets, orders (even unreadable history), trading records,
active alerts and market links bypass the welcome so tracking stays accessible.
Tap **?** next to the wallet button to replay the guide from any tab.

## Wallets

### Privy (email code)

Select the same Privy app as web and Android. Verify the app name and enable
**Email** under [User management > Authentication](https://dashboard.privy.io/apps?page=login-methods).
In [App settings > Basics > Domains and clients](https://dashboard.privy.io/apps?setting=domains&page=settings),
find the mobile ID under **Configure by client** and choose **Edit > Mobile**.
Add `com.swapper.ios` to **Allowed app identifiers** and click **Save Changes**.
An empty list blocks native requests even when the
email form opens. A [mobile client](https://docs.privy.io/basics/get-started/dashboard/app-clients)
can also allow `com.swapper.android` as a separate entry. For redirects,
register `swapper-ios` under **Allowed app URL schemes**. Match these to the signed app.
Use the **public** app ID and **mobile client ID** in the ignored
`Local.xcconfig` next to `Swapper.xcconfig`, or supply them as Xcode build settings:

```xcconfig
PRIVY_APP_ID = your_public_app_id
PRIVY_CLIENT_ID = your_public_mobile_client_id
```

Rebuild after changing the IDs. Dashboard allowlist changes alone require no
rebuild. Do not use a Privy app secret or web client ID.
**Connect** shows **Privy wallet** first even if setup
is missing. Reown's browser login and the other wallet options are separate.
Test sign-in on a signed phone before release.

For local testing only, Debug builds and builds explicitly compiled with
`SWAPPER_DEVELOPMENT_FLAGS=PRIVY_DEVICE_SETUP` allow **Set up Privy on this iPhone** if the app ID
is present but its client ID is missing. Enter the public mobile client ID
for that same project. Before a successful login, quit and reopen the app
to correct it; the SDK can only initialize once per process. A successful
sign-in remembers the client ID for that project. A bundled client always
takes precedence. Distribution builds must bundle both IDs and must not
enable the local setup flag.

**Continue with Privy** opens an existing session or shows the email form.
Only **Send email code** requests the first code. After verification the SDK
opens or creates both primary embedded wallets (Ethereum and Solana). If the
email is verified but a wallet is missing, select **Finish connecting** to retry without a
new email code or sign out. Opening **Wallets** checks a saved Privy session.
Opening a market or practice shortcut does not trigger this check. Restoring
a session never creates additional wallets.
Disconnect external EVM and Solana wallets before
switching; Bitcoin stays separate. **Sign out of Privy** disconnects both
accounts without deleting local orders. Connecting never authorizes payment.
**Send with Privy** can move funds immediately, without an external prompt.
Changing accounts or leaving the app invalidates the review.

### Supported connections

| Wallet | Connection | Supported flow |
| --- | --- | --- |
| Privy | Native Swift SDK, email code | Embedded EVM and Solana wallets. Approve the reviewed deposit in Swapper. |
| Phantom, Solflare, Backpack | Encrypted universal links, no API key | Mainnet SOL and registered SPL tokens. Approve `signTransaction` in the selected wallet. Swapper checks the signature and exact message before submitting to Solana. |
| Bifrost Wallet, Bitcoin WalletConnect QR | Reown Sign, separate from EVM | One Bitcoin mainnet account. The wallet chooses inputs and signs and broadcasts only after a separate deposit approval. |
| Coinbase Wallet | Coinbase Wallet Mobile SDK, no API key | Native assets and verified ERC-20 transfers on networks supported by the wallet. |
| MetaMask, Rainbow, WalletConnect QR | Reown Sign | EVM accounts and chains specifically authorized by the wallet. Requires a Reown project ID. |
| Apple, Google, email | Reown Wallet in the default browser, via Reown Sign | EVM only. Sign in and approve the connection in the browser; return there to review deposit requests. No password or code is collected in Swapper. |
| Other wallets | Manual deposit | Send the exact asset on the named network. Bitcoin has a BIP-21 QR. Hyperliquid uses a spot transfer. Custom assets are always manual. |

Use **Connect** and tap the wallet's name to open its app on this iPhone.
If Privy is connected, sign out before selecting another EVM or Solana wallet.
If iOS can't open the app, **View in App Store** opens its listing without
sending a pairing link. Check that the wallet is installed, not hidden, and
set up. Return and tap its name again. **Use WalletConnect QR** is for a
compatible EVM or Bitcoin wallet on a *second* device, not an install link.
For Phantom, `app_url` and `redirect_link` must use the same custom scheme
([redirect rules](https://docs.phantom.com/phantom-deeplinks/specifying-redirects)).
Solflare and Backpack use the HTTPS project URL for app metadata. Swapper
opens Solana requests as universal links only, never a browser fallback.

Reown connections start read-only (`eth_accounts` and `eth_chainId` for
EVM, `getAccountAddresses` for Bitcoin). **Allow deposit access** opens a
second proposal for `eth_sendTransaction` or `sendTransfer`. Swapper accepts
only the connected account on the sending chain for the current order.
Access expires after two minutes or sooner if the session changes. It is
consumed before the wallet request, even if that request is declined.
Granting access does not send a transaction. **Review deposit** checks the
amount, funds and fees before a separate wallet approval. A wallet that
cannot grant these permissions separately may require manual payment.

In [Reown Dashboard](https://dashboard.reown.com), add the signed bundle ID
(`com.swapper.ios` by default) under Mobile Application IDs. In Accounts &
Authentication, enable Apple, Google and email for this project and apply the
changes. Set the **public** 32-character project ID in
`Local.xcconfig` next to `Swapper.xcconfig` (ignored by Git):

```xcconfig
WALLETCONNECT_PROJECT_ID = your_project_id_here
```

Rebuild after changing settings. Set the same build setting for CI and distribution.
Omitting the Reown ID disables Reown pairing, not Privy, Coinbase, the Solana wallets or manual deposits.
The app uses the signed application's default Keychain access group for Reown.
The simulator tests cover missing apps and cancellation. With a configured
project, `TEST_RUNNER_WALLETCONNECT_PREVIEW=1` enables the opt-in
`testWalletConnectPreviewAndCancel` check. It backgrounds and resumes a
read-only QR, cancels, then retries without scanning, connecting an account
or requesting a signature.
The selected Solana wallet's channel state is stored in the device-only Keychain. Old Phantom sessions remain readable. All transfers are
signed in a wallet, not with keys supplied to Swapper. Never enter a seed phrase,
wallet signing key or secret API key into the app or build settings.

Reown's [Swift SDK](https://docs.reown.com/appkit/features) doesn't ship a social login
picker. Swapper follows the [Reown mobile browser flow](https://github.com/reown-com/appkit-react-native/blob/main/packages/appkit/src/views/w3m-connecting-social-view/index.tsx):
open a fresh pairing with the selected provider on `https://web-wallet.walletconnect.org/wc`,
then wait for the matching approval through WalletConnect. Returning to Swapper alone
never authenticates a user. Only the selected session and its approved accounts are used.
Disconnect ends the connection to Swapper, not the provider's browser login. Reconnect if
the wallet's browser session expires. Do not share the pairing link or QR.

Tap the connected wallet, choose an approved network, and expand **Balances** to
read its gas coin and the selected token (or USDC where registered). Changing this
view does not change the swap or authorize a chain. Failed reads are not zero balances.

### Bitcoin

Use [Bifrost Wallet](https://docs.bifrostwallet.com/integrate/walletconnect/utxo-blockchains/)
on the same phone (return to Swapper manually if necessary) or scan the
**Bitcoin WalletConnect** pairing QR with a second device. It is not the BIP-21
payment QR. Both [Bitcoin sessions](https://docs.walletconnect.com/wallets/chains/bitcoin)
must use mainnet `bip122:000000000019d6689c085ae165831e93`.
Xverse's [documented mobile flow](https://docs.xverse.app/sats-connect/guides/mobile-integration)
requires its in-app browser, not the native handoff used here.

For Swap, Wallets and deposit checks, Swapper queries mempool.space (Blockstream
as a backup) for confirmed unspent outputs **at the connected address only**. It estimates
a standard payment and change using the half-hour fee recommendation, or the
backup's three-block rate rounded up to whole sat/vB, and largest inputs first. A
wallet's actual coin selection, fee rate and final fee may differ. Insufficient
confirmed funds, an unsupported witness script or unavailable fee data block
the wallet request. Check the exact destination, satoshis and fee before
approval. You can still pay manually with the BIP-21 link or QR. If a request
times out or a fee bump replaces the transaction, check wallet activity and
track the latest txid; **do not send another payment**.

**Portfolio only:** With a compatible wallet, open **Wallets > Bitcoin >
Include wallet addresses** to request `getAccountAddresses`. Older sessions may
need reconnecting to grant that method. No signature or payment is requested.
Checking multiple addresses lets public providers link them. The list is kept
in memory, not restored on launch, and can be turned off at any time. After
opt-in, `bip122_addressesChanged` updates the list for that session and chain.
Swapper accepts up to 50 mainnet entries including the connected account. It
deduplicates addresses, counts confirmed outputs once and rejects conflicting
outpoints or incomplete reads. The displayed result covers only what the wallet
shared; it is not HD wallet recovery. Additional funds do not increase the
amount available to the payment preflight.

## Swap lifecycle

- Choose assets and enter a decimal amount. Typing waits 300 ms for the next edit. Opening the swap screen and tapping a preset skip that wait, subject to the same Rift rate limit. Equivalent inputs such as `0.05` and `0.050` keep the same valid quote.
- Tap **Save** to keep the selected tokens, networks and direction on this phone. **Pairs** opens saved pairs and quick picks. No amount, address or quote is saved with a pair. Switching to a different sending asset clears the amount.
- Tap the venue logos or **Route details** to see each step, delivery and execution cost. The optimal route may differ from the initial quote. Activity and swap details show the original quoted venues for new orders, not a claim about final execution. Older orders without that data still open normally.
- Review swap obtains an optimal quote. Use an approved wallet address or enter a destination on the receiving chain. Refunds belong on the sending chain. Quotes are indicative and repriced at execution. The cost breakdown uses Rift's delivery step. Execution and any integrator fee are already deducted from the estimated receipt; Swapper requests no integrator fee.
- Create order binds the reviewed quote to those addresses; it does **not** send funds. Verify the deposit amount, network, token and full address before the separate deposit approval. Wallet network fees and Solana account rent are extra.
- Review deposit checks the sending balance and estimates network costs. EVM uses `eth_call`, `eth_estimateGas` and `eth_gasPrice`; extra L1 data fees on rollups and wallet adjustments may apply. Check the wallet's final total. Solana simulates the exact unsigned message, verifies SPL account owners, mint and balance changes, and checks the fee and any new account rent. Missing or failed simulation data blocks signing. After 45 seconds, an account change or a changed order, review again before sending.
- **Send manually** confirms a permanent choice for this order before showing instructions. It disables in-app payment even after a restart. Do not use it if a transaction or approval might still be pending.
- Activity stores orders locally and resumes sequential checks in the foreground. The order's deposit deadline, not the quote expiry, applies after creation. Swapper saves a payment lock before opening a wallet. After a declined or interrupted transfer, check wallet activity and pending approvals before selecting **My transfer failed or wasn't sent**. Swapper rechecks the unpaid order with Rift before allowing a fresh review. Never pay twice. For a Bitcoin replacement transaction use the new txid; Solana signatures are case-sensitive. Contact Rift for frozen or underfunded orders.
- The app uses Rift's keyless HTTPS endpoint with one centralized request limiter. `RIFT_API_URL` is a build setting rather than an editable in-app field because the endpoint supplies deposit addresses. If using a trusted proxy, set `RIFT_API_URL = https:/$()/your-host.example/rift` in `Local.xcconfig` (no trailing slash). Public chain RPCs can rate-limit.

## Recovery and support

- **Activity > Recover a swap** (also in Settings) accepts a Rift order UUID, EVM/HyperCore deposit hash, Bitcoin txid or Solana signature. Keep a private copy of your order ID before leaving for a wallet. After reinstalling, you need one of these references; reconnecting a wallet does not reconstruct its history.
- The app uses the same throttled read endpoints as normal tracking. A transaction can fund several orders. Check the date, pair and full recipient before choosing **Add to Activity** for each match. Only verified `formatted` responses on supported networks are imported. This does not establish ownership.
- Recovered entries are tracking-only across launches: no deposit address, QR or wallet approval is offered, no rewards are granted and an existing local order is never replaced. Removing a tracker does not cancel or refund the order.
- In a local order, **Already sent?** pauses new payment attempts while checking the deposit transaction. A timeout or empty result does not mean payment failed. Check your wallet and explorer. Only confirm another attempt when nothing was sent or pending; Swapper rechecks the same order and deadline first. Never top up a frozen or underfunded order.
- **Help & support** explains pending, expired and refunded orders. An order ID can reveal transaction details. Share it only with trusted support. Never share wallet keys or recovery phrases.

## Settings and network reads

- Tap the gear to manage wallets, alerts, iPhone notifications, saved addresses, USD display, balance masking and local data. Hidden balances do not hide swap amounts, addresses or Activity. Resetting clears and pauses portfolio history, resets the watchlist, forgets additional Bitcoin addresses and deletes saved Radar mints, boards, paper trades, contacts, order history, awards, favorite tokens, pairs, alerts and custom assets. Wallets stay connected. Active orders block reset.
- **Address book** stores names and public wallet addresses on the device. The book buttons in Review only show the relevant network, even between two EVM chains. Selecting a contact fills one field and never creates an order. Verify the full address every time.
- Star individual tokens in either asset picker. Use the star beside Search to filter, or pick a favorite directly from the shortcut row. Each favorite includes its network. Changing the sending asset clears the previous quantity.
- USD amounts on Swap and Review are optional Coinbase references calculated with integer fractions, not executable prices or a fee calculation. Stale, missing or unsupported prices do not become zero. Quote requests do not wait on Coinbase.
- On transient provider failures, public balance and fee reads can restart once on a second provider. The app checks the EVM chain ID or Solana genesis and checks Bitcoin genesis before using Blockstream. PublicNode covers Solana and nine EVM networks; Ink uses dRPC. Plasma remains single-provider. A backup can see the same public address and simulation details as the primary. Wrong networks, invalid data and failed simulations do not trigger retries. Wallet approvals, broadcasts and Rift order creation are never replayed by this mechanism.

## Portfolio and price alerts

- Open **Portfolio > Watchlist > Edit** to follow USD markets without connecting a wallet. The initial list is BTC, ETH and SOL. Changes persist on this device. A market is shared across networks; a swap favorite is network-specific.
- Tap a market or holding for token details, a chart, price alerts and the sending network for **Swap**. Swap always opens with a blank amount. For 1D, 1W, 1M and 1Y, drag or use the VoiceOver adjustable action to inspect actual samples. The daily change compares the earliest available day sample with the current reference, not the user's cost basis. Highs and lows are sampled, not exchange OHLC extrema.
- Price charts use Coinbase's public [historical price response](https://api.coinbase.com/v2/prices/BTC-USD/historic?period=day), cached in memory for five minutes. Coinbase receives the market symbol and period, not balances or wallet addresses. This API can change or lack sufficient data; the chart shows a retry state rather than inventing prices. History never drives quotes, signing or alert triggers.
- Connected Bitcoin, Solana and EVM accounts show registered balances on their authorized networks, not an exhaustive wallet index. Filter by network to change holdings, total and value history. **Filter > Hide under $1** changes the list, never the total. Unavailable balances and unpriced positions remain visible and are excluded from totals. The arrow button beside a holding opens Swap directly.
- Choose **Check balance** on Swap or **Check balances** in Portfolio to share the connected addresses with public RPCs. Portfolio then refreshes manually, roughly every five minutes while active and on returning after a pause. Changing accounts requires a fresh check. History starts at the first complete check per network or account group. A missing balance or missing price for a nonzero holding skips that observation. Value changes include deposits, withdrawals and fees; **not profit or loss**. No retroactive positions are inferred from token prices.
- **Settings > Save value history** controls recording. USD observations are kept in a protected, backup-excluded file on the phone, grouped by hashes of the network/account sets. The file contains no raw addresses. Older samples are downsampled and entries older than 365 days are pruned on recording. **Hide balances** hides holdings and stops Portfolio checks. **Clear value history** erases it and pauses recording without removing orders.
- Tap **Alert** in token details or **Alerts** on Portfolio to choose an inclusive upper or lower target. Save a pair on Swap to watch a supported cross rate. Pairs representing the same market on two networks are not separate prices. One-time targets and hits stay on this device by default. Notifications are optional; enable them from the alert sheet. Alerts never submit orders or open a wallet.
- The public [Coinbase exchange rates](https://api.coinbase.com/v2/exchange-rates?currency=USD) request contains no wallet addresses, balances or target values. These are indicative market prices, not executable quotes. The app checks roughly once a minute in the foreground while Portfolio is open, Swap has USD display enabled or a target is active. A price move between checks can be missed.

## Home and Lock Screen widgets

Long-press the Home Screen, choose **Edit > Add Widget** and search for
**Swapper**. Choose **Favourite prices**. Long-press the widget and select
**Edit Widget** to choose one USD market (small), three (medium) or six
(large). On the Lock Screen, choose the inline or rectangular price. Each
widget has its own configuration, independent of the in-app watchlist. A tap
opens token details, not a swap or wallet request.

The widget requests Coinbase's public USD rates, never wallet data. The time
is the last successful check. WidgetKit decides the actual schedule: Swapper
requests a refresh after 15 minutes and supplies an unavailable entry after
30 minutes if a fresh timeline has not arrived. Missing prices never become
zero. Verify gallery configuration, individual links and refresh scheduling
on a signed device.

**Practice desk** opens Paper Perps. Its medium size adds a separate Agent
dashboard shortcut. There is also a circular Paper shortcut for the Lock
Screen. These links never supply order settings, select Live or start a
run. They will not replace a wallet review, pending swap or active desk.

## Journeys and receipts

Open an order in **Activity** to see the four stages. The coin follows the
same status as the Live Activity, never an estimated completion time. Waiting
for a wallet or transaction confirmation does not imply receipt of funds.
Refunds, expiry and issues replace the progress track. Reduce Motion disables
the travel animation.

For delivered orders with registered assets, **Preview shareable receipt**
opens a local PNG preview. **Share receipt** opens the system share sheet
with that image only. The image shows the public token pair and networks,
not amounts, wallet addresses, dates, transaction hashes or order IDs.
It is a keepsake, not verifiable evidence of payment. Custom tokens and
non-delivered orders do not offer a receipt.

## Live Activities

Open a nonterminal order under **Activity**, then choose **Show on Lock Screen**.
This starts a Live Activity for that order only. The Lock Screen and Dynamic
Island show the pair, networks and last known status, not amounts, wallet
addresses or Rift IDs. Tap to return to the local order. **Stop Live Activity**
only removes the display; it does not cancel the order. Terminal states end
tracking. After 90 seconds without a refresh (or sooner at the deposit deadline)
the display prompts you to open the app for current status.

On supported iPhones the compact Dynamic Island shows a status word and a
four-part indicator. Minimal mode retains the icon and indicator. Long-press
to see the pair, networks, stage and check time. The segments represent
confirmed stages, not a time estimate. A stale activity replaces the
indicator with a refresh symbol. Other iPhones use the Lock Screen display;
apps cannot draw in a static notch.

Both alerts and Live Activities use iOS Background App Refresh when available.
The system decides when to run it and may not run it at all. This is not an
always-on monitor. For optional updates while suspended, see the
[notification service setup](notifications/README.md). The app does not
require a push key for local updates.
Sign both `Swapper` and `SwapperLive` with the same team. If changing the
app bundle ID, update the extension ID to keep the parent prefix. On a signed
iPhone verify notification permission, backgrounding, stale display, tapping
the activity, stopping, and final delivery/refund transitions.

## Development

`project.yml` is the source of truth for the committed Xcode project. Install XcodeGen
(`brew install xcodegen`) only for regeneration after source or target changes.
Run `xcodegen generate` or `python3 tools/generate_xcodeproj.py`.

```sh
xcodebuild -scheme Swapper -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.1' -parallel-testing-enabled NO test
xcodebuild -scheme Swapper -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
node --test notifications/monitor.test.mjs
```

Choose an installed simulator via `xcrun simctl list devices available`.
The unsigned build checks compilation, not provisioning or TestFlight.
The optional notification tests use Node 22.13+, in-memory SQLite and
loopback fixtures. They neither deploy the service nor verify APNs.
`IntentBenchmarkTests` uses the same 24 draft cases, 96 classifier examples,
35 protected inputs and ten replay scores as Android and web. The `web`
branch documents the compact model in `public/swappy_notices.txt` and
the separate DMind experiment in `tools/intent-evaluation.md`. Neither the
teacher's transformer weights nor DMind ships in the app.

`BoardTests` and `MarketIntelTests` cover commands, storage, pricing and feed
failures with fixtures. Set `TEST_RUNNER_LIVE_INTEL=1` for public provider
checks and the board, Strategy Lab, briefing and Files export simulator flows.

Run `PerpTests`, `PerpExchangeTests` and `PerpUITests` in the simulator.
`TEST_RUNNER_LIVE_PERPS=1` adds read-only market and candle checks, including
searching the public contract list and checking the selected paper ticket.
Sample-price UI tests disable wallet actions. `TEST_RUNNER_PRIVY_FORM=1`
also checks the signed-out Testnet handoff without requesting a code.

**Release checks (2026-12-24 UTC):** Signed version 1.0 was installed with
`CURRENT_PROJECT_VERSION=10` and an empty `PerpsLiveHost`. Launch and the
Agent dashboard were checked on an iPhone 15 Pro. Paper Perps, strategy
previews, foreground-only runs and lost-response recovery passed in the
simulator. Public testnet metadata responded; signing and dispatch used
fixtures. Check Privy sign-in, wallet handoff, session changes, interruption
and testnet recovery on hardware before release. Keep Live locked and
never use real funds in development.

On a signed-out simulator with both public Privy IDs bundled, set
`TEST_RUNNER_PRIVY_FORM=1` to check that **Continue with Privy** opens the
email form and can be cancelled. This does not request a code or prove the
mobile app identifier is allowed. Verify the allowlist in the dashboard.

Set `TEST_RUNNER_LIVE_QUOTE=1` on the test command for the fast-to-optimal quote, BTC and SOL quote checks, historical price windows and live reference price/alert UI flow. Set `TEST_RUNNER_LIVE_ACTIVITY=1` for an ActivityKit simulator lifecycle check with a mock order. UI launches can fetch fast quotes. Order creation, polling transitions, Bitcoin address discovery and cryptographic fixtures use offline tests; the suite never places a live order or sends funds. Before release, verify real wallet connections, Bitcoin address changes, account changes, rejection, timeout and app return on a signed physical iPhone. A real swap requires separate, explicit approval.

## Artwork

Icons ship in the asset catalog and never require a request at display time.
`RouteVenue.catalog` maps the [Rift venue IDs](https://www.rift.trade/docs/openapi.json)
and known live variants to their marks. New venues get a generic swap symbol and
their name. Custom tokens never borrow a verified logo by ticker. `RouteToken`
is display-only; it must not be used to determine which assets can be sent.

Perps uses local Hyperliquid, CoinGecko and Web3Icons artwork. Update the
`PerpCoins` and `PerpSymbols` datasets together with web and Android. Each
row lists the exact names for the 96 px cells in the same image row. A new
contract gets initials until its mark is verified, not a logo for a similar
symbol. The artwork never determines market IDs or trading eligibility.

Token, network, venue and wallet marks: `@web3icons/react` 4.1.28 (MIT,
`Web3Icons-LICENSE.txt`), [Rift](https://www.rift.trade/), [DefiLlama](https://defillama.com/),
[CoinGecko](https://www.coingecko.com/), [Trust Wallet](https://github.com/trustwallet/assets),
[Mayan](https://mayan.finance/) and [Transit](https://www.transit.finance/).
The Bifrost Wallet icon comes from [Bifrost](https://www.bifrostwallet.com/icons/icon-144x144.png).
Third-party marks belong to their respective owners.
Google sign-in mark: [Google Identity](https://developers.google.com/static/identity/images/g-logo.png).
