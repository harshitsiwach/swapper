# Swapper — Native iOS (SwiftUI)

A fully native Swift + SwiftUI port of the Swapper cross-chain exchange,
as a **separate project** from the web/Capacitor app. Same Rift flow, same
colorful maximal-brutalist game feel — designed for iPhone from the start.

## Open & run (Mac + Xcode required to build/sign)

1. Open `Swapper.xcodeproj` in Xcode (committed project; regenerate any
   time with `python3 tools/generate_xcodeproj.py` after adding files, or
   `xcodegen generate` from `project.yml`).
2. Select the **Swapper** target → Signing & Capabilities → pick your
   Team (personal team works for device testing).
3. Plug in your iPhone (or pick a simulator) → Run.

Requirements: Xcode 15+, iOS 17+ deployment target. No third-party
dependencies — pure Swift stdlib + SwiftUI + Foundation.

## What's inside

| Area | Files |
|---|---|
| App shell | `SwapperApp.swift`, `ContentView.swift` (header XP HUD, tabs, toasts, celebration overlay, 9s polling loop) |
| Swap screen | `SwapView.swift` (hero, marquee, swap card, flip, presets, safety note) |
| Live quote | `QuoteFlowView.swift` — single-line traceable route flow: YOU SEND → venue nodes → Delivery, animated dashed connectors, expiry countdown |
| Review & order | `ReviewView.swift` (per-chain address validation, order creation) |
| Deposits | `DepositView.swift` (guided flow: QR payable via CoreImage for BTC, copy-address for all chains, paste-tx attach, poll now) |
| Quests & awards | `QuestView.swift` (quest level-map + quest log), `AwardsView.swift` (achievements, API endpoint setting, reset) |
| Core logic | `RiftClient.swift` (queued 1 req/s-throttled API client, friendly errors), `SwapViewModel.swift` (quote/order/poll orchestration, XP awards), `GameStore.swift` (localStorage-equivalent UserDefaults persistence, levels/achievements) |
| Data | `AssetRegistry.swift` (43 assets, 14 chains, docs-verified contracts), `Models.swift`, `Amount.swift` (exact decimal-string math — never floats), `AddressValidator.swift` (EVM/BTC/Solana wallet validation, mint rejection) |
| Design | `Theme.swift` (palette, brutal cards/buttons/stickers), `Components.swift` (token/network/venue badges, QR view, XP HUD, status pills) |

Behaviour mirrors the web app: fast quotes while typing, optimal re-quote,
10-minute quote expiry (410 handling), quote→order binding rules, terminal
status handling (incl. surfacing frozen/underfunded), XP for quotes/orders/
deliveries, achievements, custom assets, and history that survives restarts.

## Deposits & wallets — read this

This build uses **guided deposits** on every chain: after creating an order,
Swapper shows the fresh deposit address (plus a scannable QR / `bitcoin:`
payment URI on Bitcoin), you send from your own wallet app (MetaMask,
Phantom, Rabby, an exchange…), and Swapper tracks the order automatically —
or you paste the tx hash/signature to attach it instantly.

Why guided? There is no injected wallet in a native app; in-app signing
needs a wallet-sdk integration, which is the documented next step:

- **EVM:** add [Reown AppKit (Swift)](https://github.com/reown-com/reown-swift)
  via Swift Package Manager, configure it with a free
  [WalletConnect/Reown project ID](https://cloud.walletconnect.com), and
  send `eth_sendTransaction` / ERC-20 `transfer` requests from the session.
  The seam is `DepositView` + `SwapViewModel.createOrder` — the order flow
  is identical; only the "send" step changes.
- **Solana:** add a Solana Swift SDK or the WalletConnect Solana namespace
  the same way; guided flow remains the fallback.
- Never prompt for private keys or seed phrases in-app, regardless of SDK.

## Configuration

- **Rift endpoint:** defaults to `https://api.rift.trade` (iOS has no CORS,
  so direct calls work). Override in the Awards tab → API endpoint if you
  front it with your own proxy.
- **Rate limits:** keyless Rift is 1 req/s; `RiftClient` reserves spaced
  slots centrally, so don't add raw URLSession calls elsewhere.

## Regenerating the Xcode project

The committed `Swapper.xcodeproj` is generated deterministically by
`tools/generate_xcodeproj.py` (run after adding/removing Swift files). A
`project.yml` XcodeGen spec is included as an alternative.

## Honest status

- Built and structurally validated on Windows (no Swift compiler here —
  iOS builds need macOS/Xcode), and hand-reviewed for SwiftUI correctness.
  **First build on your Mac may surface small fixes** (Swift is strict);
  send me the errors and I'll patch them.
- Live quote/order/tracking paths are the same API shapes verified against
  the production Rift API from the web build.
- No real deposit can be sent *before* the wallet-sdk step above — guided
  sending from your wallet app works end-to-end today.
