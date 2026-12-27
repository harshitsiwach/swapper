# Finalized launch samples

This local research tool is not part of Meme Radar, the PWA, Launch Replay
or the training kit. It reads the public Solana mainnet RPC directly. No
Jupiter data, app state, watchlist, wallet, signer or API key is used. It
does not run in the background when someone opens Swapper.

From the web checkout with dependencies installed and Node 22.13+:

```sh
node --test tools/observe-launches.test.mjs      # fixtures, in memory
node tools/observe-launches.mjs                  # one sample and due checks
node tools/observe-launches.mjs --samples 12     # 12 samples, 30 s apart
node tools/observe-launches.mjs --follow --samples 12  # due checks only
node tools/observe-launches.mjs --slot 486127254 # one known finalized slot
```

Use a positive slot number for `--slot`. Each run stops after 1-60
iterations; there is no scheduler. A regular iteration samples **one block**
20 slots behind the finalized head, not every intervening block. A fixed
slot can backfill discovery, not a past account balance. The public RPC
can skip, throttle or lack historical data. Failed reads set a nonzero exit
status and subsequent iterations can still run.

## Reading the journal

The local SQLite file is `.swappy.local/radar/launches.sqlite` (ignored by
Git). No raw blocks or transaction payloads are saved.

- `samples` records a successfully parsed block, including a genuine zero
  matching launches. `discovery_gaps` records the first failed attempt per
  known slot or an unknown slot when the head could not be read. A successful
  retry resolves that slot in `discoveryGaps` without removing the record.
  This count does not include unsampled slots or time when the tool was off.
- `launches` records successful Pump.fun create instructions with a matching
  bonding curve address, including inner calls and address table lookups.
  A repeated slot cannot duplicate a launch or its scheduled checks.
- `readings` targets launch, 1, 5 and 15 minutes, 1 and 6 hours, 1 day and
  7 days from block time. The tool checks up to 100 due curves per iteration.
  Only finalized account times in `[due, due + 45 s]` qualify. An incomplete
  RPC read stays `pending`; `overdue` counts pending targets over 45 s late
  by the local clock. A later verified sample marks missed targets `gap`.
- Only `observed` supplies integer reserve strings in lamports and token
  base units. `complete`, `mayhem`, `other_currency`, `missing`,
  `unrecognized`, `gap` and `pending` have **no** usable reserve. Never
  coerce a missing value to zero or treat graduation as a reserve loss.

```sh
sqlite3 -readonly .swappy.local/radar/launches.sqlite \
  "PRAGMA quick_check; PRAGMA foreign_key_check;
   SELECT count(*) AS sampled_blocks, sum(launches) AS launches FROM samples;
   SELECT state, count(*), count(reserve_lamports) FROM readings GROUP BY state;
   SELECT slot, datetime(missed_at,'unixepoch') FROM discovery_gaps
     WHERE NOT EXISTS (SELECT 1 FROM samples WHERE samples.slot=discovery_gaps.slot);
   SELECT datetime(min(due),'unixepoch') AS next_utc FROM readings WHERE state='pending';"
```

Keep the journal and the results of these queries local. A successful
collection check does not establish that the samples form a training set.
Sparse snapshots cannot identify the minimum reserve between checks or
validate an exit price. Review source rights, coverage and the pinned
[program layout](https://github.com/pump-fun/pump-public-docs/blob/e244b35ba70864c029411e81ed1bbd4dee4d2926/idl/pump.json)
before any separate modeling work.
