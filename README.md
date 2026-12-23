# Swapper

**Native Android preview (Android 9+):** open the [Android Studio project](android/README.md).
It includes [Privy email sign-in](android/README.md#wallet-connections),
Rift quotes and orders, deposit review for EVM and Solana wallets,
tracking and recovery, [Swappy Boards](android/README.md#swappy-boards),
[memory, briefings and research](android/README.md#daily-brief-and-research)
and a separate Strategy Lab. Execution has been tested with fixtures, not
real funds. Use the `web` branch for the current React app and `iphone` for
the native SwiftUI project. The web files here are the older starting point.

**Swap anything. Anywhere.** A colorful, maximal-brutalist, game-like
cross-chain exchange front-end built on the [Rift Router API](https://www.rift.trade/docs):
live quotes across 30+ venues, one-deposit execution, and a quest tracker
that follows your swap from deposit to delivery.

## What it does

- **Live quotes** — type an amount, get a priced multi-hop route (venue legs,
  execution cost, 10-minute expiry countdown) in `fast` or `optimal` mode.
- **Any-to-any assets** — EVM chains, Bitcoin, Hyperliquid, and Solana:
  native coins, stables, tokens, vault shares, and tokenized stocks.
  Search a curated registry or add any custom asset by contract/mint.
- **In-app deposits** — EVM (injected wallet via viem) and Solana
  (Phantom/Solflare/Backpack) send deposits without leaving the app.
  Bitcoin and Hyperliquid use a guided flow (deposit address + QR/payment
  link, paste-your-tx attachment, automatic tracking).
- **Quest tracking** — orders move through `awaiting_deposit → funded →
  executing → delivered` on an animated level map, with local history,
  XP/levels, and achievement stickers. Everything game-related lives in
  your browser's localStorage — no accounts.
- **Icons everywhere** — token, network, wallet, and venue icons from
  [`@web3icons/react`](https://www.npmjs.com/package/@web3icons/react).

## Run it

```sh
npm install
npm run dev        # http://localhost:5173
```

The dev server proxies `/rift` to `https://api.rift.trade`, so no CORS or
API-key setup is needed locally. For a production build:

```sh
npm run build
npm run preview    # http://127.0.0.1:4173
```

### iPhone

**Test on your phone today (PWA):** run `npm run dev -- --host` on this PC,
open `http://<your-PC-LAN-IP>:5173` in iPhone Safari on the same Wi-Fi, then
Share → **Add to Home Screen**. Quotes, tracking, XP/history, and guided
deposits work over LAN HTTP. For EVM wallet connect/deposits on iPhone,
create a free project at https://cloud.walletconnect.com and set
`VITE_WALLETCONNECT_PROJECT_ID` in `.env.local`, then restart the dev
server — Swapper will offer WalletConnect pairing (MetaMask/Rabby/etc.).
Solana deposits on mobile are guided (send from Phantom/Solflare, Swapper
tracks the order; attach the signature if you want it linked immediately).

**Native iOS app (Capacitor)** lives in `ios/` (app id `com.swapper.app`):

```sh
npm run cap:sync   # fresh web build + sync into ios/
npm run cap:open   # open Xcode (requires a Mac with Xcode)
```

On the Mac: open the project, pick your signing team, run on your iPhone
or archive for TestFlight. Re-run `cap:sync` after any web change; icons
and splash live in `ios/App/App/Assets.xcassets` (source PNGs in
`public/icons/`). Note: a real signed build/TestFlight submission needs
macOS + Xcode + an Apple Developer account — the PWA path above needs none.

### Environment variables (optional, see `.env.example`)

- `VITE_RIFT_API_URL` — Rift API base URL (default `/rift`, the Vite proxy).
  Set this to `https://api.rift.trade` only if your hosting adds its own proxy/CORS handling.
- `VITE_SOLANA_RPC_URL` — Solana RPC endpoint (default public mainnet-beta).
- `VITE_RIFT_API_KEY` — **not recommended in the browser**: anything `VITE_*`
  is bundled publicly. Prefer keyless calls (1 req/s, handled by the client
  queue) or a server-side proxy.

## Safety model

- Swapper **never** asks for seed phrases or private keys. Your wallet signs.
- Creating an order moves no funds. Sending a deposit always requires an
  explicit confirmation screen naming the asset, amount, network, and address.
- Deposits are irreversible. Only the `from` asset on the `from` chain counts
  toward an order, and token deposits need a little gas coin.
- Quotes are indicative: Rift re-prices at execution and fills at the best
  available rate. There is no slippage setting.
- XP is cosmetic and stored locally.

## Tests

```sh
npm test   # exact-decimal amount math, asset registry rules, game logic
```

## Layout

- `src/lib/rift.js` — Rift API client (queued, rate-limit friendly)
- `src/lib/assets.js` — asset registry + deposit-mode rules
- `src/lib/chains.js` — EVM chain definitions, explorers
- `src/lib/wallets/` — EVM (viem) and Solana (injected provider) deposits
- `src/lib/game.js` — XP, levels, achievements
- `src/components/` — picker, quote card, review modal, deposit panel,
  quest tracker, history, icon wrapper
- `llms.txt` / `openAPI.txt` — upstream Rift documentation snapshots
  (`openAPI.txt` is JSON despite the extension)
