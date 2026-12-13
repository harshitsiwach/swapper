```json
{
  "mobile": {
    "platform": "kotlin",
    "wallet_method": "mwa",
    "scaffold_repo": "harshitsiwach/swapper",
    "physical_device_tested": false
  }
}
```

The `android` branch includes a standalone Kotlin/Compose app in `android/`.
The Android 15 emulator uses Solana Mobile's fake wallet for connection tests.
The only live workflow is Rift quote retrieval. Do not infer support for
orders or signing from a successful quote or mock wallet connection.
