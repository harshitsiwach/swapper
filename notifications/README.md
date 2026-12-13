# Optional push service

By default Swapper does not contact this service. Use Node 22.13+ (built-in
`node:sqlite`, no npm dependencies). From the iPhone repository root:

```sh
node --test notifications/monitor.test.mjs
```

Tests use in-memory SQLite, an ephemeral signing fixture and loopback HTTP/2.
They do not contact APNs, Coinbase or Rift.

## Private device testing

1. Enable Push Notifications on the Apple app ID and sign both targets with
   the same team. Provision the app with the push capability. Keep the APNs
   `.p8` file **only on the server**, outside the checkout. Never put it into
   the iOS build. Set `APNS_KEY_PATH`, `APNS_TEAM_ID`, `APNS_KEY_ID` and
   `APNS_ENV=sandbox` in the server environment. For TestFlight use
   `APNS_ENV=production` with a separate database and endpoint. The optional
   `APNS_BUNDLE_ID` defaults to `com.swapper.ios`.
2. Set `SWAPPER_DB` to a protected, persistent SQLite path. Run
   `node notifications/server.mjs`. One instance owns the database and the
   shared Rift limiter. It listens on `127.0.0.1` port `8787` (override `PORT`).
   Use a private HTTPS reverse proxy reachable by the test phone. Don't log
   request bodies or Authorization headers. Do not expose this dev service
   directly to the public internet.
3. In the app's ignored `Local.xcconfig`, add:

   ```xcconfig
   PUSH_SERVICE_URL = https:/$()/push.example.org
   CODE_SIGN_ENTITLEMENTS = Swapper/Push.entitlements
   ```

   Use your HTTPS base URL, without `/v1`. The entitlements file is for
   development; verify `aps-environment` in the signed archive for distribution.
   The widget does not register for push. Leave both settings unset for a
   local-only build. Regenerate with `xcodegen generate` if changing the project.
4. On a signed iPhone, enable notifications and **Check while closed** in
   Portfolio > Alerts. Check for the synced count, background the app and
   verify a one-time alert, tap-through, relaunch, deletion and opt-out.
   For a nonterminal order, **Update while closed** is a separate opt-in
   before **Show on Lock Screen**. Verify token registration, stale state,
   status transitions, tap-through and stop. Never send funds to test push.

## Protocol and limits

- `PUT /v1/prices` and `PUT /v1/activities` replace one installation's
  subscription set for that category. An empty `items` list removes it.
  The random installation capability is stored in the device-only Keychain.
  The server uses its SHA-256 hash as the owner identifier. This isolates
  installations but is **not** app attestation. Before public use add verified
  client enrollment (e.g. App Attest), token ownership checks, rate limits,
  storage quotas and monitoring at ingress.
- Price mode sends the APNs token and up to 64 active alert IDs, currency
  pairs, directions and decimal targets. Coinbase USD rates are sampled about
  every 30 seconds. The service compares integer fractions, records crossings
  before contacting Apple, retries transient failures and reports hits to
  the phone on sync. A sample may miss a brief move. Accepted by APNs does
  not guarantee display. Collapse IDs reduce duplicate notifications if
  delivery is uncertain; this is not exactly-once transport.
- Each opted-in Live Activity sends its activity token, Rift order ID and
  pending flag. The server reads `GET /order/{id}` only. Rift's response can
  include addresses and amounts; never log or persist it. Only status and
  check time go into the ActivityKit content state. The worker shares one
  read per order per cycle, spaces reads by at least 1.05 seconds, updates
  on changes or after 60 seconds, and ends on terminal/support states.
  APNs may throttle or delay updates. After outages the worker refreshes
  current status; it cannot reconstruct price moves between samples.
- SQLite contains push tokens, watch specs and delivery state. Use encrypted
  storage and restricted access. Price rows expire 30 days after sync and
  activity rows after 8 hours. Offline removals are retried on foreground
  sync; uninstalls, token invalidation, or inability to reach the server
  may leave records until expiry. Turning off server updates does not cancel
  any swap. No endpoint accepts transactions, wallet signing material,
  deposit addresses, or requests to create an order.
