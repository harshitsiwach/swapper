# Swapper for Android

This native Kotlin and Jetpack Compose app runs on Android 8 or later. Open
this directory, not the parent web project, in Android Studio. Use Gradle JDK
17, Android SDK Platform 35 and Build Tools 35.0.0. Select an emulator in
Device Manager and run the `app` configuration.

## Run from the terminal

Set `JAVA_HOME` to JDK 17 and `ANDROID_HOME` to your SDK, or configure the SDK
through Android Studio's local properties. With an existing AVD:

```sh
./gradlew testDebugUnitTest assembleDebug
./run-emulator.sh Swapper
```

The helper starts the named emulator if necessary and targets only that AVD.
It recognises the project-local Swapper AVD on the development Mac. On a new
machine, create a virtual phone in Device Manager and supply its name instead.
The SDK, emulator data, local settings and debug APK are not tracked.

## Wallet connections

Set `WALLETCONNECT_PROJECT_ID` to your 32-character Reown project ID in
`android/local.properties` or the build environment, then rebuild. The
environment takes precedence. The ID is bundled with the app; it is not a
server secret. Allow `com.swapper.android` in your Reown project. Omitting the
ID disables EVM pairing without disabling Solana or quotes.

- **Connect** offers MetaMask, Rainbow and Coinbase Wallet via Android deep
  links scoped to their packages. **WalletConnect** can open another compatible
  wallet on this phone or show a QR code to scan on a second device.
- The Reown Sign proposal requests only `eth_accounts`, `eth_chainId`,
  `accountsChanged` and `chainChanged` for Ethereum (1), Base (8453),
  Arbitrum One (42161) and BNB Chain (56). The wallet can approve a subset.
  Only supported, unexpired, approved chain/address combinations are shown.
  Selecting an account is local to Swapper, not a wallet network switch.
- Approve in the wallet, then return to Swapper. The `swapper-android://wallet`
  callback only brings the app forward. It does not contain an approval.
  The SDK must report a session matching the current proposal. Close or cancel
  to stop waiting; late approvals cannot restore a cancelled request. Pairing
  expires after at most two minutes. Never share a pairing QR or URL.
- Reown maintains the EVM session across restarts. **Disconnect EVM** removes
  the local selection and requests disconnection from the wallet. If offline,
  also revoke the connection in the wallet. Solana uses its own in-memory
  Mobile Wallet Adapter connection and can stay connected independently.

Development checks used an Android 15 emulator, a test-only WalletConnect
peer with synthetic accounts and Solana Mobile's fake wallet. On a real phone,
test each named wallet, cross-device QR capture, rejected requests, background
return, changing accounts in the wallet, revocation and offline recovery.
No signing, payment, deposit or order creation is part of these checks.

## Smarter swapping

- **Ask Swappy** opens a dedicated editor. Type a request like `Swap 100 USDC
  on Base to SOL on Solana` or tap a quick pick to fill it in. Tap **More**
  for another set of examples, or **On device** to check the active engine.
  **Prepare draft** opens a preview. Check both networks and the exact amount,
  then tap **Edit request** to make changes or **Get live quote** to continue.
  Only the pair and amount go to Rift, not the sentence. No order or payment
  tools are exposed. The app does not save or log prompts.
- **Voice input** is optional. Tap the microphone, then **Start listening**
  on an Android 12+ device with local English recognition. Review the text,
  tap **Use transcript** (or **Replace request**) and correct any numbers,
  tickers or networks in the editor. Recording never submits a request.
  No cloud speech fallback is used. Typing works without microphone access.
- **My portfolio** and **View wallet balances** offer one-time balance
  checks. Try `How much ETH do I own?`, `Show my stablecoins` or `Largest
  network`. **Check balances** queries public RPC providers with addresses
  from approved accounts on the relevant networks. Includes ETH, BNB, SOL
  and registered USDC/USDT tokens, not arbitrary tokens or Bitcoin. Multiple
  approved accounts on the same chain are combined. USD estimates use public
  Coinbase rates. Missing data prevents a total or ranking. **Hide balances**
  in the wallet panel blocks checks. Balance sheets block screen capture.
- **Explain quote** and `Explain fees` read the current Rift estimate from
  the swap screen, not an unquoted draft. **Explain this quote** is also
  available during optimal review. Answers use app data, not model output.
- Gemini Nano uses ML Kit's on-device structured output (experimental, KSP).
  Devices with AICore, a ready model and structured output support can also
  interpret questions such as `How much SOL would I get for 100 USDC on Base?`.
  A download is optional and user-initiated. Simple commands work without
  a model. The emulator is not evidence of on-device AI availability. Unknown
  assets, ambiguous chains, unsupported precision and payment requests fail
  closed. No dollar conversions or addresses in prompts.
- **Review best route** compares successful, distinct live candidates for
  the same input. Estimates include route costs. The best-rate gap is versus
  the next estimate, not a guaranteed saving. Price impact compares output
  value to fresh Coinbase USD rates, excluding wallet gas. It is not isolated
  pool slippage. Rift can re-price at execution.
- In review, scan a recipient QR or paste an address for a local format check.
  This does not establish ownership, confirm a bare EVM address's network or
  create a payment. Address-only Bitcoin, Solana and Ethereum URIs work;
  payment parameters do not. **Saved pairs** can repeat the last six distinct
  reviewed inputs from this session with fresh quotes. They are not orders.
- **Gas** shows public, account-free rates for the six registered networks:
  EVM gas in gwei, Bitcoin sat/vB and Solana median recent priority fees in
  micro-lamports per compute unit. These are not total transaction fees.
  Local alerts fire once at or below the target. The foreground checks active
  targets about once per minute. WorkManager requests background checks every
  15 minutes when connected; Android can delay them. Enable notifications to
  see background banners. No server monitors these targets.

Test Nano availability, downloads, inference, QR capture and background alerts
on supported physical hardware before release.

## Scope

- Choose from 12 registered asset/network combinations across Ethereum, Base,
  Arbitrum, Bitcoin, Solana and BNB Chain. Input is a decimal string. Values
  with excess precision are rejected rather than rounded for a quote.
- The Rift client queues fast and optimal `POST /quote` requests at least
  1.05 seconds apart. Editing invalidates old results. Tap **Route details**
  for venue steps or **Review best route** to request an optimal estimate.
  A shortened display amount does not replace the full review value.
- The star saves only the directed pair on the device, never amounts or
  addresses. Changing the sending asset clears the input.
- EVM and Solana connections are for viewing public accounts and balances. The app does
  not ask for keys, sign messages or transactions, create orders, submit
  deposits or pass wallet addresses to Rift.

Use the official [Solana Mobile fake wallet](https://github.com/solana-mobile/mobile-wallet-adapter/releases)
only on development emulators. The GitHub project identity is not a verified
Android App Link. Before real-wallet testing, use an owned HTTPS origin with
Digital Asset Links for the correct package and signing certificate. Validate
approval, refusal, app switching, timeout and disconnection on a physical phone.
Bitcoin currently supports quotes, not wallet connections.

Fredoka is distributed under the SIL Open Font Licence (`Fredoka-OFL.txt`).
The token, chain, wallet and venue artwork comes from Swapper's iPhone catalogue,
including Web3Icons (`Web3Icons-LICENSE.txt`). Provider marks belong to their
respective owners.
