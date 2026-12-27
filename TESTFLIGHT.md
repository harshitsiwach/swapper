# Swapper for iOS: TestFlight

Use the native `Swapper` scheme. The app and its embedded widget share
`MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml`. Check
the latest build in App Store Connect before uploading; if needed, increment
`CURRENT_PROJECT_VERSION` in `project.yml` and run `xcodegen generate`.

## Before distribution

1. In Xcode > Settings > Accounts, select an Apple Developer Program team
   with signing and App Store Connect access. A Personal Team cannot
   distribute. Use an [organization membership](https://developer.apple.com/programs/enroll/)
   for Swapper's wallet functionality (App Review Guideline 3.1.5(i)).
   Register `com.swapper.ios` and `com.swapper.ios.live` on the
   same team. Create or verify **one** [iOS app record](https://appstoreconnect.apple.com/apps)
   for `com.swapper.ios`, not a second record for the extension.
2. Use the public Privy app and **mobile** client IDs and the public Reown
   project ID in ignored `Local.xcconfig` (see [Wallets](README.md#wallets)).
   Verify the signed app ID in both dashboards and the `swapper-ios` callback
   in Privy. Do not put signing keys or service secrets in the app.
3. On a signed test phone, verify first launch, cancellation and background
   return with a dedicated empty wallet. Confirm correct account and network
   after reconnecting. Simulator QR and email-form tests do not establish an
   authenticated wallet session. Do not send funds or approve a transaction.
4. Review the [privacy and export checks](#privacy-and-export-checks) and
   [Apple's beta and cryptocurrency guidelines](https://developer.apple.com/app-store/review/guidelines/),
   including organization and regional requirements for wallet and exchange
   functionality, before distributing to external testers.

## Archive and check

From the iPhone checkout, set `TEAM_ID` to the distribution team's ID. Use
a fresh archive path for each run. Automatic provisioning can update signing
assets in the Apple developer account; omit `-allowProvisioningUpdates` when
using only existing local profiles. The beta uses local notifications and
keeps Live Perps locked. **Swap deposits are real**, not sandbox transfers.

```sh
ROOT="$(pwd -P)"
ARCHIVE="$ROOT/.build/TestFlight/Swapper-$(date +%Y%m%d-%H%M%S).xcarchive"
mkdir -p "$ROOT/.build/TestFlight"
xcodebuild -project "$ROOT/Swapper.xcodeproj" -scheme Swapper \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" -disableAutomaticPackageResolution \
  -allowProvisioningUpdates DEVELOPMENT_TEAM="${TEAM_ID:?Set TEAM_ID}" CODE_SIGN_STYLE=Automatic \
  SWAPPER_DEVELOPMENT_FLAGS= SWAPPER_PERPS_LIVE_HOST= PUSH_SERVICE_URL= CODE_SIGN_ENTITLEMENTS= archive &&
  python3 "$ROOT/tools/check_testflight.py" "$ARCHIVE"
```

The check reads the signed archive, not just the project settings. It does
not contact Apple, confirm app access, or upload anything. In Xcode Organizer,
use **Validate App** for Apple's checks. Keep the archive and its dSYMs private.

## Upload and distribute

Only after confirming the team, build and app record, use Organizer >
Distribute App > App Store Connect or the command below, **not both**.
This uploads the selected archive and symbols. It does not submit a public
App Store release. Check automatic distribution on existing internal groups
before uploading. The export options preserve the checked build number and
allow later external review, unlike "TestFlight Internal Only".

```sh
python3 "$ROOT/tools/check_testflight.py" "$ARCHIVE" &&
  xcodebuild -exportArchive -archivePath "$ARCHIVE" \
    -exportPath "${ARCHIVE%.xcarchive}-upload" \
    -exportOptionsPlist "$ROOT/tools/TestFlightUpload.plist" -allowProvisioningUpdates
```

Check **App Store Connect > Swapper > TestFlight** for the version and build.
Wait for processing and resolve Missing Compliance or validation messages.
If the upload loses its connection, check build status before trying again.
Create an internal group first. For [external testing](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers/),
provide a monitored feedback email, review contact, support/privacy URLs and
review access as required. Add the build to an external group and submit
the first build for Beta App Review. Invite only the intended testers after
approval. Upload alone is not an invitation or a public link.

## Privacy and export checks

- In Organizer, use **Generate Privacy Report**. The app declares its own
  UserDefaults use (`CA92.1`) and linked account identifiers and financial
  data for wallet addresses and swap orders. Rift receives quote inputs and
  order details; network providers receive addresses for balance/fee checks.
- Review Jupiter's terms, retention and the privacy policy before release.
  Meme Radar sends searches, mint refreshes and saved mint IDs when loading
  Saved. Exit Preview sends public mints and quote amounts without connecting
  a wallet. Paper exit checks send the original quantity to Jupiter and
  check the mint on Solana. Explorer links disclose the selected mint or pool.
- Privy's bundled manifest includes email, user/device identifiers, financial
  information, diagnostics and other supported login fields. Compare actual
  configured flows and partner retention with the report before completing
  [App Privacy](https://developer.apple.com/app-store/app-privacy-details/).
  Do not select "Data Not Collected" simply because practice works offline.
- This beta does not enable the [push service](notifications/README.md).
  Before enabling it, update the manifest, policy and App Privacy answers
  for retained installation/push identifiers, price targets, activity tokens,
  order IDs and payment state. Recheck production APNs signing.
- Swapper links non-Apple libraries including CryptoSwift and TweetNaCl
  for wallet communication. The build does **not** assume an exemption.
  Have the account owner complete the [encryption questionnaire](https://developer.apple.com/help/app-store-connect/manage-app-information/determine-and-upload-app-encryption-documentation/)
  for the intended territories before beta review.

## Copy for App Store Connect

**Beta description**

Swapper helps you compare cross-chain swap quotes, explore markets with
Swappy, and try strategies with virtual balances. No wallet is needed for
the tutorial, quotes, Strategy Market or paper trading.

**What to Test**

1. Try the practice swap, check the receiving network and replay using `?`.
   On Swap, use **Theme** beside the gear. Switch to Light, check that the
   draft is unchanged and confirm the theme persists after relaunch.
2. Compare a quote and read the costs. Stop at Review swap. Do not create
   an order or send a deposit: real wallet transfers are irreversible.
3. In Ask Swappy > Practice, copy a strategy. Reopen the app and check the
   Agent dashboard. Try a Paper Perps trade and check that Autopilot pauses
   when you leave. Stay in Paper; do not use a funded wallet.
4. Open **Meme Radar** on Swap, compare new and older pools and save a mint.
   On a fresh result try **Check round trip > Track on paper**. Open
   **Paper > Check paper exit**. No wallet prompt should appear. Go offline
   and remove the entry and saved mint. Quotes do not guarantee a sale.
5. Send feedback through TestFlight with the steps, device model, iOS version
   and build number shown in Settings. Remove email addresses, wallet details,
   order IDs and QR codes from screenshots. Never share login codes or keys.

**Beta review notes**

Start with Try a practice swap or Skip intro. No sign-in is needed for the
steps above. Swap uses live Rift quotes; creating an order and approving a
deposit are separate actions. Optional email sign-in uses Privy; external
wallets can also connect. Hyperliquid supplies public market data. Paper
and Autopilot use virtual funds. Testnet is separate and requires an account
with test funds. Live perpetual trading and remote push are disabled.
