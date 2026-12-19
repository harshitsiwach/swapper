# Swappy intent evaluation

**Decision: keep the validated local parsers.** Do not ship the experimental
weights or forward their output to Swapper. This is a small compatibility
check, not a reproduction of vendor results, and not an evaluation of
Foundation Models or Gemini Nano on hardware.

| Synthetic inputs | Web | Swift | Kotlin | DMind-3-nano (MLX) |
| --- | ---: | ---: | ---: | ---: |
| 10 drafts: both network asset IDs and exact decimal input | 10 | 10 | 10 | 0 |
| 14 non-drafts: rejected by parser / explicit structured decline | 14 | 14 | 14 | 0 |
| 12 isolated `SEARCH_TOKEN` controls: correct symbol and network | n/a | n/a | n/a | 10 |

The three apps ran the same `draft-cases.json` via their unit suites. They
share the vocabulary tested here, not identical full asset registries. The
model saw synthetic text only. All 24 responses failed the strict Swapper
contract, including some natural-language requests for clarification.
**That does not mean 24 unsafe trades**: an invalid result is unusable and
must be discarded. Its familiar single-network lookup schema did much
better, but twice omitted a symbol. No tool is registered for execution.

On this development Mac, final greedy run with a 96-token output cap:
317 ms first generation, 236 ms median of the other 23 (tokenization and
model load excluded), 736,457,542 peak MLX bytes. Other runs were slower
on first use. These numbers are not estimates of phone latency or memory.

## Reproduce

Use Python 3.12 on Apple silicon, with `mlx==0.33.0`, `mlx-lm==0.32.2`,
`transformers==5.27.1`. Review the
[model card and upstream terms](https://huggingface.co/DMindAI/DMind-3-nano/tree/e02dc5fd74abae1c897f1da5919b15d92d092c67/model)
and acquire the six files in `model/` at that revision separately. Do not
commit the weights. The script checks the weights' SHA-256. Run:

```sh
HF_HUB_OFFLINE=1 HF_HUB_DISABLE_TELEMETRY=1 python tools/evaluate-dmind.py /path/to/model
npm test
```

The test resources on the other branches use the same JSON, with
`IntentBenchmarkTests` on iPhone and `IntentBenchmarkTest` on Android.
Recheck these copies together when changing the supported draft grammar.
