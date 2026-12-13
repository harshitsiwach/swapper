```json
{
  "mobile": {
    "platform": "swift",
    "wallet_method": "phantom-deeplink",
    "scaffold_repo": "harshitsiwach/swapper",
    "physical_device_tested": false
  },
  "pipeline": {
    "ingestion_method": "rpc-polling",
    "data_types": ["order-status", "reference-prices", "historical-prices", "portfolio-observations"],
    "storage": "custom",
    "backfill_implemented": false
  }
}
```

Solana uses Phantom, Solflare or Backpack. EVM uses Coinbase Wallet or Reown Sign, including Reown's
browser-based social wallet. Keep the public project ID in local build settings.
Testing is simulator-only. Never create live orders or send deposits in tests.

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
