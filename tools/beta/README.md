# Swapper private beta: no-deposit tour

Run `npm run beta` in the web checkout. Open <http://127.0.0.1:4180/> in a
fresh browser profile. The address is local to this computer, not an
invite link. Restart after editing. For a remote session, demonstrate over
screen share rather than opening a port or showing a logged-in wallet.

**Host introduction:** "This is a practice build. It cannot connect a
wallet or place an order. Please don't paste an account, a recovery phrase
or other personal details. You can skip anything. I'm testing the product,
not you. What do you think you can do here?"

## A ten-minute session

| Stop | Give the tester this task | Listen for |
| --- | --- | --- |
| [Radar](http://127.0.0.1:4180/#radar) | Find a pool. Identify the full mint, tap **Check on Solana**, then read both columns of Shield. If the feed is empty, choose **Try sample Shield**. | A ticker is not an identity. Unknown is not disabled. A disagreement isn't a verdict. |
| [Research](http://127.0.0.1:4180/#research) | Compare SOL and BTC over one week. Find the biggest dip and the check time. | Can they name the source or explain which data is missing? |
| [Launch replay](http://127.0.0.1:4180/#launch-replay) | Guess whether reserves halved from the one-minute mark. Reveal the recorded low. | Can they distinguish a past observation from a price prediction? |
| [Practice](http://127.0.0.1:4180/#practice) | Try Flat and -10% with 100 simulated USDC. Complete the three checks. | Does a flat price erase the route cost and gas? |
| [Strategy Lab](http://127.0.0.1:4180/#lab) | Compare the worst dips for one simulated purchase and four. Change the window. | Does the tester notice missing samples, fees and the simulation label? |
| [Paper trade](http://127.0.0.1:4180/#paper) | Preview $100 of SOL. Cancel first. Optionally record it and inspect cash and performance history. | Only a local virtual balance changed. No signature, execution or funds. |

If a source is missing, skip that stop. Do not coach the tester to connect
a wallet or switch to the main app. Stop if a wallet prompt appears. For
an offline session load the overview before disconnecting, then use replay,
practice and the fictional Shield example. No service worker is installed.

## Feedback, not analytics

Ask "What would you open again tomorrow?" and "What, if anything, looked
like real money?" The last page offers **Copy feedback**, never sends it,
and keeps no form history in the app. Do not record identifiable notes
without consent. With permission, tally independently completed tasks,
skips due to unavailable data, first confusion and voluntary day-two return
as separate counts. Do not label skips successes. Any confusion between
real and simulated funds is a reason to fix that screen before expanding.
Use a separate profile per tester or ask the tester to remove their own
saved mints, Radar paper entries and Strategy Lab paper portfolio. Do
not clear main-app data.

This is a separate web entry, not a mode switch in the trading app. It builds
in memory with no Vite environment files, wallet SDKs, Rift client, order
pages, perps module or service worker. The server accepts GET only, with
only the existing bounded news and mint-check relays. Market sources still
receive normal network metadata and public queries, including searches
and saved mints when opening Saved. Opening a token requests its Jupiter
chart. **Buy > Check round trip** requests two read-only Jupiter quotes.
**Slide to buy** stores the virtual entry locally. **Check paper exit**
rechecks the mint with Jupiter and
Solana and sends the original quantity to Jupiter for one return quote.
A quote cannot guarantee a sale. External citations and Explorer open
other sites. Beta storage uses its own origin
and separate Radar and paper keys. Use `npm run test:beta` for both browser
engines with fixture feeds and wallet access checks.

The native apps have the same research and practice tools, **not** this
isolated shell. For an internal simulator walkthrough only, use Ask Swappy:
`Swappy Shield`, `Research SOL this week`, `Launch replay`, `Practice`,
`Strategy lab`, `Paper trading`. Physical wallet handoffs and signed
distribution remain separate release checks. No testers were contacted.
