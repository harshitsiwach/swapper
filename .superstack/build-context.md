```json
{
  "review": {
    "scope": "Browser client and automated fixtures, not live settlement",
    "security_score": "B",
    "quality_score": "B",
    "ready_for_mainnet": false,
    "findings": [
      {
        "severity": "high",
        "category": "release",
        "description": "A static build does not include the development proxies.",
        "fix": "Route /rift to Rift and mount marketNews before the SPA fallback on the production HTTPS origin."
      },
      {
        "severity": "high",
        "category": "testing",
        "description": "Browser fixtures do not verify mobile wallet handoff.",
        "fix": "Allow the deployed origin in Reown and exercise account changes, refusal, timeout and return on real devices."
      }
    ]
  }
}
```

Use `web` for React/Vite, `iphone` for SwiftUI and `android` for Compose.
Run `npm test`, `npm run build` and `npm run test:swappy`. The Chromium flows
use fixtures. Live smoke checks stop at quotes or health, never orders or
deposits. Keep the public Reown ID in local or CI build settings.

Swappy pauses automatic Rift reads. Memory is opt-in. Briefs, research,
boards and Strategy Lab cannot sign or place orders. Preserve source times
when retrying missing publishers. Test the shared synthetic draft cases on
all three branches. The DMind experiment runs separately, never in the app.

Require a current history snapshot and reviewed optimal quote at dispatch.
Use the deposit deadline after order creation. Keep the payment marker
independent of history. A declined or interrupted transfer stays locked
until the user checks wallet activity and Rift confirms the same unpaid
order. Manual instructions disable wallet dispatch. Recovery is tracking only.
