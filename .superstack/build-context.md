```json
{
  "mobile": {
    "platform": "swift",
    "wallet_method": "embedded",
    "wallet_provider": "privy",
    "wallet_fallbacks": ["phantom-deeplink", "solflare", "backpack", "coinbase", "reown-sign"],
    "scaffold_repo": "harshitsiwach/swapper",
    "physical_device_tested": false
  },
  "debug": {
    "issues_resolved": [
      {
        "error": "A wallet tap could fail without an actionable recovery path",
        "cause": "iOS cannot open unavailable apps. Phantom also requires matching app and callback schemes.",
        "fix": "Match Phantom's redirect scheme and offer the selected App Store listing or a compatible second-device QR. Simulator recovery passed; installed-wallet handoff still needs a phone."
      }
    ],
    "last_debug_session": "2026-12-23T23:14:28Z"
  },
  "pipeline": {
    "ingestion_method": "rpc-polling",
    "data_types": ["order-status", "reference-prices", "historical-prices", "portfolio-observations", "market-volume", "search-trends", "bitcoin-sentiment", "chain-tvl", "news-headlines"],
    "storage": "custom",
    "backfill_implemented": false
  },
  "review": {
    "scope": "Swift client and simulator fixtures, not live settlement",
    "security_score": "B",
    "quality_score": "B",
    "ready_for_mainnet": false,
    "findings": [
      {
        "severity": "high",
        "category": "testing",
        "description": "Simulator tests cannot verify physical wallet handoff or push delivery.",
        "fix": "Sign Swapper and SwapperLive with one team, register the bundle ID in Reown and verify wallet return, interruption and notifications on a physical iPhone."
      }
    ]
  }
}
```

Privy uses email codes and the primary embedded Ethereum and Solana wallets.
Use the public PRIVY_APP_ID and iOS PRIVY_CLIENT_ID in Local.xcconfig or CI;
never use an app secret. The local client entry is for development only
(DEBUG or PRIVY_DEVICE_SETUP), never distribution. Restore read access only. Check both wallet identities
before sending a reviewed deposit. A late signature cannot authorize a broadcast.
Solana fallbacks are Phantom, Solflare or Backpack. EVM fallbacks are Coinbase
Wallet and Reown Sign, including Reown's browser-based social wallet. Keep
the public Reown project ID in local build settings.
Signed iPhone 15 Pro smoke check: installed, launched and displayed a live
quote. Wallet tests still use simulator fixtures; real Privy sign-in and
wallet handoff are unverified. Never create live orders or send deposits in tests.

Portfolio reads registered Solana and EVM assets plus confirmed BTC at the
connected address, optionally including wallet-reported addresses for this
session. Bitcoin uses Bifrost or bip122 QR, with manual BIP-21 fallback.
Additional addresses never feed payment checks. Coinbase reference rates
drive displays and price alerts. Historical USD prices are display-only.
The watchlist groups registered markets across chains. Value history records
only complete reads per account group in a protected, backup-excluded local
file. No historical positions or investment returns are inferred.
The SwapperLive extension bundles ActivityKit and configurable Home Screen
prices. It fetches public USD reference rates independently of app sessions.
Market links only open registered token details. The in-app journey uses the
Live Activity stages. Receipt images render only registered token pairs and
networks for delivered orders. Local refresh remains the default. The
optional Node/SQLite service in notifications/ polls current state, not chain
history. APNs requires server configuration, in-app consent and signed device testing.

Order references can restore tracking-only entries, never permission to deposit.
Settings includes network-specific contacts, display preferences, recovery and
support. Token favorites are distinct from saved pairs. Public RPC backups apply
only to reads, not order creation, signatures or broadcasts. Plasma retains one provider.

Swappy uses optional iOS 26 Foundation Models guided extraction or local
commands. Drafts never contain addresses or authorise transactions. Optimal
review compares successful candidates and fresh reference prices. Gas targets
are local, independent of server price alerts. Camera QR intake accepts addresses
only. Repeat is restricted to delivered, non-recovered orders and starts a new quote.

Swappy reuses PortfolioScope for explicit, privacy-gated balance checks.
Explanations read existing quotes and recorded order status, not model
predictions. Voice uses optional on-device English recognition and an editable
transcript. Simulator testing exercises the keyboard fallback only.

Swappy keeps one in-memory market or draft topic. Market pulse uses the 1D
and 1W Coinbase history and fresh references, not Rift quotes. The optional
model can choose a chart metric or teaching topic, never alert thresholds.
Trade lab uses fixed offline examples only. Price and gas requests open the
existing alert editors for explicit confirmation. Recheck the practice,
market follow-up and draft-resize UI tests when changing these boundaries.

Strategy Lab additionally uses sampled Coinbase history for 1W/1M/1Y
backtests and fresh references for its separate virtual ledger. Starting cash
is $10,000, each buy or sale costs $0.50, and no partial total or leverage is
allowed. Swappy may open a simulation, never confirm a paper or live trade.
Keep the Strategy Lab preview UI test isolated from the live swap draft.
Practice > Copy a strategy saves a dated copy. Shared SWAPPY1 codes only
preview settings. Agent dashboard uses post-copy Coinbase observations,
not replay results. Undated copies need an explicit start. Trend and
dip/rebound signals fill at the next scheduled sample, never on a spot
refresh. Keep these budgets separate from paper portfolios and wallets.

Perps has separate Paper and foreground-only Autopilot ledgers. Testnet
and Live require a separate review and Privy Ethereum signature for each
HyperCore action. Reconcile uncertain actions by original ID; never retry.
Leave `SWAPPER_PERPS_LIVE_HOST` empty locally. Perps simulator tests passed.
Signed build 10 installed and opened the Agent dashboard on iPhone 15 Pro.
The physical wallet flow is still unverified.

Swappy Boards stores up to eight explicitly saved names and validated layouts
in UserDefaults. Boards share Market pulse readings, not the swap model. Only
the chart metric can be selected by a model. Public CoinGecko, Alternative.me,
DefiLlama, CoinDesk and Decrypt snapshots are read-only and cached in memory
for at most five minutes. Re-fetch incomplete feeds; never route provider
text, links or tickers to the model, asset registry or transaction code.
No chain event ingestion or deployment is needed for these snapshots.

Swappy Memory is opt-in. Daily brief reminders are local notifications,
separate from APNs. Export only the displayed research snapshot with source
times and missing sources. Moving-average fills use prior samples. Keep the
24 draft cases in sync with web and Android; DMind is not an app dependency.

Reown read sessions cannot send. A fresh deposit grant covers one reviewed
order, account and network. Persist the reservation before wallet handoff;
rejection or interruption does not remove it. Require a wallet-history check
and fresh unpaid Rift status before retrying. Keep manual orders manual and
preserve unreadable history, including legacy preferences.
