```json
{
  "review": {
    "scope": "Local production web server, Chromium and WebKit, live health and quotes only. Standalone display is simulated; no live settlement.",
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
Run `npm test`, `npm run build`, `npm run test:swappy`, `npm run test:pwa`
and `npm run test:privy`. Browser suites use fixtures in Chromium and WebKit. The PWA suite
includes the workspace checks. Live smoke checks stop at quotes or health,
never orders or deposits. Keep public Privy and Reown IDs in local or CI build
settings. The browser does not read a Rift API key or a Privy secret.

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
