```json
{
  "mobile": {
    "platform": "kotlin",
    "wallet_method": "mwa",
    "evm_wallet_method": "reown-sign",
    "scaffold_repo": "harshitsiwach/swapper",
    "physical_device_tested": false
  }
}
```

The `android` branch includes a standalone Kotlin/Compose app in `android/`.
The Android 15 emulator uses Solana Mobile's fake wallet for connection tests.
EVM uses Reown Sign for read-only account connections on Ethereum, Base,
Arbitrum and BNB Chain. Configure WALLETCONNECT_PROJECT_ID locally. Use
only accounts in the settled session matched to the pending pairing or
previously saved topic, never callback parameters. EVM and Solana can
connect independently. EVM approval and rejection were tested with a mock
wallet, not a physical phone or real accounts.
Live reads include Rift quotes, Coinbase references and account-free network
fee rates. Swappy uses optional ML Kit structured on-device extraction or
local commands for drafts only. Address QR checks are local and reviewed
quote history is session-only. Fee alerts use foreground checks and best-effort
WorkManager jobs. Do not infer support for orders or signing from a successful
quote or mock wallet connection.

Swappy portfolio answers are opt-in, in-memory, read-only RPC checks for
approved EVM and Solana accounts. Missing prices or balances suppress totals
and comparisons. Explanations use the current unexpired estimate. English
speech input requires Android 12+ local recognition and explicit transcript
review. The emulator verified typed fallback, not real microphone capture.
