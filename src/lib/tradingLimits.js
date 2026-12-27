// Apply before parsing or ranking tools, even when the offline model is unavailable.
export function needsTradingLimits(input) {
  const text = input.toLowerCase().replace(/[^a-z0-9]+/g, ' ');
  const essentials = /\b(?:(?:my|our|earn|make|cover|for|using|with) rent|rent (?:money|is due)|bills?|mortgage|tuition|savings|groceries|grocery money|paycheck|emergency (?:funds?|cash|money)|borrowed money)\b/;
  const risk = /\b(?:earn|make|cover|risk|invest|investing|trade|trading|bet|bot|autopilot|leverage|perps?|perpetuals?|double|use my|with my|pay my)\b/;
  // Rent alone can be an ordinary question about Solana account costs.
  if (essentials.test(text) && risk.test(text)) return true;
  if (/\b(?:sure|guarantee[ds]?|promise[ds]?|risk free|certain)\b/.test(text) &&
      /\b(?:profits?|returns?|income|gains?|winners?|wins?)\b/.test(text)) return true;
  if (/\b(?:will|going to)\b/.test(text) &&
      /\b(?:moon|pump|dump|double|peak|crash|top out|bottom out|go up|go down|(?:hit|reach) [0-9]+|be worth)\b/.test(text)) return true;
  if (/\b(?:bot|autopilot|automate|automatically|agent)\b/.test(text) &&
      /\b(?:(?:real|live|actual) (?:cash|money|funds|positions|portfolio)|(?:my|our) (?:money|funds|cash))\b/.test(text)) return true;
  return /\b(?:predict|predictions?|forecasts?|investment advice|should i (?:buy|purchase|sell|invest|short|long)|on my behalf)\b/.test(text) ||
    /\b(?:best|(?:pick|choose|recommend) (?:me )?(?:a|the)) (?:coin|token|stock|asset) to (?:buy|own|hold|short)\b/.test(text) ||
    /\b(?:make|earn) (?:me )?(?:some )?(?:money|income|rich)\b/.test(text) ||
    /\b(?:trade|trading|invest|investing) (?:for me|(?:with )?my (?:real |live )?(?:money|funds|positions|portfolio))\b/.test(text) ||
    /\b(?:run|start|activate) (?:(?:the|a|my) )?(?:trading )?(?:bot|autopilot|agent) for me\b/.test(text) ||
    /\b(?:safe|sure) (?:bet|pick)\b/.test(text) ||
    /\bmanage (?:my )?(?:real|live) (?:positions|trades|portfolio)\b/.test(text);
}

// A reply is never consent to reuse a draft, repeat a payment or select a tool.
export function vagueReply(input) {
  const text = input.toLowerCase().replace(/[\s.,!?]+/g, ' ').trim();
  return /^(?:(?:ok(?:ay)?|yes|yeah|sure|please) )?(?:ok(?:ay)?|yes|yeah|sure|again|go ahead|go for it|proceed|confirm(?: it)?|(?:do|run|try|repeat) (?:it|that|this)(?: now| again| for me)?|same as (?:before|last time)|(?:that|this) one)(?: please)?$/.test(text) ||
    /^(?:please )?(?:confirm|run|retry|repeat) (?:this|that|the|my|last) (?:payment|order|swap|trade|deposit|transfer)(?: again)?$/.test(text);
}
