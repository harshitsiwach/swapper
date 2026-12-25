```json
{
  "mobile": {
    "platform": "kotlin",
    "wallet_method": "embedded",
    "evm_wallet_method": "embedded",
    "wallet_provider": "privy",
    "wallet_fallbacks": ["mwa", "reown-sign"],
    "scaffold_repo": "harshitsiwach/swapper",
    "physical_device_tested": false
  },
  "debug": {
    "issues_resolved": [
      {
        "error": "External wallet did not open or a timeout appeared as a decline",
        "cause": "Empty wc: preflight, no second launch after an intent failed, and a shared MWA failure message",
        "fix": "Keep both launch formats package-scoped, offer store or QR recovery, distinguish timeouts and discard cancelled MWA results."
      }
    ],
    "last_debug_session": "2026-12-23T23:11:19Z"
  },
  "pipeline": {
    "ingestion_method": "rpc-polling",
    "data_types": ["order-status", "reference-prices", "historical-prices", "market-volume", "search-trends", "bitcoin-sentiment", "chain-tvl", "news-headlines"],
    "storage": "custom",
    "backfill_implemented": false
  },
  "review": {
    "scope": "Kotlin client and emulator fixtures, not live settlement. Perps unit tests, APK builds and PerpFlowTest on the Android 15 emulator passed.",
    "security_score": "B",
    "quality_score": "B",
    "ready_for_mainnet": false,
    "findings": [
      {
        "severity": "high",
        "category": "release",
        "description": "The development wallet identity is unverified.",
        "fix": "Set the wallet identity to an owned HTTPS origin, publish Digital Asset Links for the signed app and test MWA and Reown on hardware."
      }
    ]
  }
}
```

The `android` branch includes a Kotlin/Compose app for Android 9+ in `android/`.
Privy uses email codes and the primary embedded EVM and Solana wallets.
Configure the public PRIVY_APP_ID and Android PRIVY_CLIENT_ID locally or in
CI, never an app secret. A silent restore cannot provision wallets. Verify
both account identities and the session on payment. The Android 15 emulator
uses a fake Privy client for sign-in, review, cancellation and explicit send.
The Android 15 emulator uses Solana Mobile's fake wallet for connection tests.
External EVM wallets use Reown Sign on Ethereum, Base,
Arbitrum and BNB Chain. Configure WALLETCONNECT_PROJECT_ID locally. Use
only accounts in the settled session matched to the pending pairing or
previously saved topic, never callback parameters. EVM and Solana can
connect independently. Normal EVM sessions, including restored sessions, are
read-only. An open order can request a separate, in-memory Reown session
for the selected CAIP-10 account on the source network. Changing the
selection revokes this access. Keep permission separate from payment.
Live reads include Rift quotes, Coinbase references and account-free network
fee rates. Swappy uses optional ML Kit structured on-device extraction or
local commands for drafts only. Address QR checks are local and reviewed
quote history is session-only. Fee alerts use foreground checks and best-effort
WorkManager jobs. Do not infer support for orders or signing from a successful
quote or mock wallet connection.

All Rift calls share one queue. Only an unexpired, reviewed optimal quote
can be bound to addresses. The app-private order ledger restores foreground
tracking; a recovered order cannot authorize a deposit. An explicit preflight
verifies network, balances, fees and unsigned transfer. On Solana the
simulated payer debit must equal the transfer plus the independently
checked message fee and any SPL rent. Hide balances blocks preflight.
Approval checks the order again, then commits a payment lock before requesting
eth_sendTransaction, a Privy signature or MWA sign-and-send. Verify the exact
Solana message and signer before broadcasting. Ambiguous results remain locked. Network receipts
and Swappy status explanations do not establish Rift delivery. Bitcoin payment
is manual. Use fixtures for orders, RPCs and wallet requests in tests. Never
run a live order or deposit as a smoke check. The GitHub identity is unverified;
configure an owned HTTPS origin with Digital Asset Links before release testing.
An Android 15 emulator verified read-only reconnect, a scoped permission
refusal and approval, and a single synthetic request rejected by a keyless
Reown peer. Solana Mobile's fake wallet also declined a test transfer.
These checks do not verify physical wallets, broadcast or settlement.

Swappy portfolio answers are opt-in, in-memory, read-only RPC checks for
approved EVM and Solana accounts. Missing prices or balances suppress totals
and comparisons. Explanations use the current unexpired estimate. English
speech input requires Android 12+ local recognition and explicit transcript
review. The emulator verified typed fallback, not real microphone capture.

Swappy keeps one in-memory market or draft topic. Market pulse uses 1D and
1W Coinbase history and fresh references, not Rift quotes. The optional
model can choose a chart metric or teaching topic, never alert thresholds.
Trade lab uses fixed offline examples only. One-shot price and gas watches
require explicit confirmation. Foreground checks and WorkManager share hit
state. Test notifications and model inference separately on physical hardware.

Strategy Lab additionally uses sampled Coinbase history for 1W/1M/1Y
backtests and fresh references for its separate virtual ledger. Starting cash
is $10,000, each buy or sale costs $0.50, and no partial total or leverage is
allowed. Swappy may open a simulation, never confirm a paper or live trade.

Strategy Market and Agent dashboard use bounded, conflict-checked local
copies. Require a start for undated copies. Only post-copy prices count.
Check feed freshness at full precision before persisting milliseconds.
StrategyFlowTest covers offline save and the first price on reconnect.

Perps has separate Paper and foreground-only Autopilot ledgers. SWAPPY1
codes only preview settings. For Testnet or Live, review and sign each
HyperCore action with Privy Ethereum; a lost reply requires reconciliation,
never resubmission. Leave `SWAPPER_PERPS_LIVE_HOST` empty locally. See
`android/README.md` for the release gate and hardware checks.

Swappy Boards stores up to eight explicitly saved names and validated layouts
in private preferences. Boards share Market pulse readings, not the swap model.
Only the chart metric can be selected by a model. Public CoinGecko, Alternative.me,
DefiLlama, CoinDesk and Decrypt snapshots are read-only and cached in memory
for at most five minutes. Re-fetch incomplete feeds; never route provider
text, links or tickers to the model, asset registry or transaction code.
No chain event ingestion or deployment is needed for these snapshots.

Swappy Memory is opt-in. WorkManager reminders do not fetch a brief.
Export only the displayed research snapshot with source times and missing
sources. Moving-average fills use prior samples. Keep the 24 draft cases in
sync with web and iPhone; DMind is not an app dependency.

Order lookup is read-only until the user chooses one recipient and order.
Reown deposit access is for one reviewed order only. A declined or
interrupted transfer keeps its durable reservation until the user checks
wallet activity and Rift confirms the same unpaid order. Manual instructions
disable wallet dispatch. SPL simulation checks both token balances.
