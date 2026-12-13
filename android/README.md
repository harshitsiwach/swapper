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
- **Connect** requests a Solana mainnet public account from an installed
  Mobile Wallet Adapter wallet. Connection state lives in memory. The app
  does not ask for keys, sign messages or transactions, create orders, submit
  deposits or pass wallet addresses to Rift.

Use the official [Solana Mobile fake wallet](https://github.com/solana-mobile/mobile-wallet-adapter/releases)
only on development emulators. The GitHub project identity is not a verified
Android App Link. Before real-wallet testing, use an owned HTTPS origin with
Digital Asset Links for the correct package and signing certificate. Validate
approval, refusal, app switching, timeout and disconnection on a physical phone.
Bitcoin and EVM currently support quotes, not wallet connections.

Fredoka is distributed under the SIL Open Font Licence (`Fredoka-OFL.txt`).
The token, chain and venue artwork comes from Swapper's iPhone catalogue,
including Web3Icons (`Web3Icons-LICENSE.txt`). Provider marks belong to their
respective owners.
