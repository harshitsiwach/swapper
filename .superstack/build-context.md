```json
{
  "debug": {
    "issues_resolved": [
      {
        "error": "Wallet choices disappeared on mobile or when cancelling WalletConnect",
        "cause": "No injected wallet was present, or Escape closed both the SDK picker and the reopened dialog.",
        "fix": "Keep alternatives visible, consume Escape once and restore only the selected provider or matching read session. Test with tools/external-wallet-smoke.mjs through npm run test:pwa."
      }
    ],
    "last_debug_session": "2026-12-23T23:14:28Z"
  },
  "review": {
    "scope": "Local production web server, Chromium and WebKit, public health, quotes and market data. Standalone display is simulated; no live settlement.",
    "security_score": "B",
    "quality_score": "B",
    "ready_for_mainnet": false,
    "findings": [
      {
        "severity": "high",
        "category": "release",
        "description": "The production server works locally. A static-only deployment would omit both API relays.",
        "fix": "Run npm start behind HTTPS with the original Host. Verify /rift/health, quotes, /market-news and /sw.js on the deployed origin. Never cache API traffic."
      },
      {
        "severity": "high",
        "category": "testing",
        "description": "Browser fixtures do not verify mobile wallet handoff.",
        "fix": "Allow the deployed origin in Privy and Reown. Check browser and installed-app storage, account and chain changes, refusal, timeout, interruption, restart and return on real devices."
      },
      {
        "severity": "medium",
        "category": "capacity",
        "description": "The browser request queue cannot guarantee a shared relay quota across users.",
        "fix": "Arrange Rift and RPC capacity, configure rate limits at the edge and supply RIFT_API_KEY only to the server process if needed."
      }
    ]
  }
}
```

Use `web` for React/Vite, `iphone` for SwiftUI and `android` for Compose.
Run `npm test`, `npm run build`, `npm run test:swappy`, `npm run test:perps`,
`npm run test:pwa` and `npm run test:privy`. Browser suites use fixtures in
Chromium and WebKit. The PWA suite includes the workspace checks. Live smoke
checks stop at public reads, quotes or health, never orders or deposits.
Keep public Privy and Reown IDs in local or CI build settings. The browser
does not read a Rift API key or a Privy secret.

`/strategies` and `/agents` share a local library of up to 12 copies.
Use only post-copy observations. An undated copy needs an explicit start.
Spot refreshes after the first price only mark holdings. Keep the dashboard
and research independent of wallet restoration and the swap draft.

`/perps` starts in Paper. `/autopilot` and SWAPPY1 previews have no wallet
authority. Keep the two virtual ledgers separate. Testnet and Live use
individually reviewed Privy Ethereum HyperCore actions. Never retry a
submission; reconcile the original ID. Keep `SWAPPER_PERPS_LIVE_ORIGIN`
unset locally and `/perps-release` outside the service worker. See README
for the corresponding native build gates and outstanding device checks.

Lazy-load Privy only on selection or restoring an opted-in session. Email
sign-in connects the user's primary embedded EVM and Solana wallets. It never
authorizes a deposit. Pin the checked provider and require a fresh review if
either account or the session changes. Retain external wallets and guided Bitcoin.

Swappy pauses automatic Rift reads. Memory is opt-in. Briefs, research,
boards and Strategy Lab cannot sign or place orders. Preserve source times
when retrying missing publishers. Test the shared synthetic draft cases on
all three branches. The DMind experiment runs separately, never in the app.

Require a current history snapshot and reviewed optimal quote at dispatch.
Use the deposit deadline after order creation. Keep the payment marker
independent of history. A declined or interrupted transfer stays locked
until the user checks wallet activity and Rift confirms the same unpaid
order. Manual instructions disable wallet dispatch. Recovery is tracking only.
Read-only network receipts never establish Rift delivery or unlock payments.
Share only the catalog tokens and network labels of a delivered swap.
Keep `launchPaths` shared by the host and worker. Installed-app storage
can differ from browser storage. Alerts use local foreground checks, not
server push. See README for the release checklist.
