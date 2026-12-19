"""Offline Swapper draft extraction experiment. Outputs are data, never actions."""
import hashlib
import json
import re
import statistics
import sys
import time
from pathlib import Path

import mlx.core as mx
from mlx_lm import generate, load


MARKETS = ["ethereum.eth", "ethereum.usdc", "ethereum.usdt", "bitcoin.btc",
           "base.eth", "base.usdc", "arbitrum.eth", "arbitrum.usdc",
           "solana.sol", "solana.usdc", "solana.usdt", "bsc.bnb"]
TOOLS = [
    {"type": "function", "function": {
        "name": "PREPARE_DRAFT", "description": "Describe a fully specified swap for review only.",
        "parameters": {"type": "object", "properties": {
            "source": {"type": "string", "enum": MARKETS, "description": "Asset to pay."},
            "destination": {"type": "string", "enum": MARKETS, "description": "Asset to receive."},
            "amount": {"type": "string", "description": "Exact input quantity in decimal notation."},
        }, "required": ["source", "destination", "amount"]}}},
    {"type": "function", "function": {
        "name": "DECLINE", "description": "No single unambiguous and valid draft.",
        "parameters": {"type": "object", "properties": {}}}},
]
INSTRUCTION = (
    "Extract one swap or quote for review. Never sign, send, or execute. "
    "DECLINE if the network is ambiguous, the token is not listed, the request is not a swap, "
    "the assets are identical, or the amount is absent, non-positive, scientific notation or too precise. "
    "BTC has 8 decimals, SOL 9, USDC and USDT 6, ETH and BNB 18. Use the exact user amount."
)
SEARCH = {"type": "function", "function": {
    "name": "SEARCH_TOKEN", "description": "search token onchain",
    "parameters": {"type": "object", "required": [], "properties": {
        "symbol": {"type": ["string", "null"], "description": "Symbol of the token"},
        "address": {"type": ["string", "null"], "description": "Contract address of the token"},
        "chain": {"type": "string", "enum": ["solana", "ethereum", "bsc", "base"], "description": "supported chains"},
        "keyword": {"type": ["string", "null"], "description": "keyword to search for the token"}}}}}


def arguments(fields):
    # The checkpoint emits both JSON and FunctionGemma escapes.
    if fields.startswith('"'):
        try:
            pairs = json.loads("{" + fields + "}", object_pairs_hook=list)
            return dict(pairs) if len(pairs) == len(dict(pairs)) else None
        except (ValueError, TypeError):
            return None
    result = {}
    for item in fields.split(",") if fields else []:
        part = re.fullmatch(r"(\w+):(?:<escape>([\w.]+)<escape>|null)", item.strip())
        if not part or part[1] in result:
            return None
        result[part[1]] = part[2]
    return result


def decode(text):
    body = text.strip().removesuffix("<eos>").removesuffix("<end_of_turn>").strip()
    match = re.fullmatch(r"<start_function_call>call:(\w+)\{(.*)\}<end_function_call>", body)
    if not match:
        return None
    name, fields = match.groups()
    if name == "DECLINE" and not fields:
        return []
    if name != "PREPARE_DRAFT":
        return None
    result = arguments(fields)
    if not result or result.keys() != {"source", "destination", "amount"} or not all(isinstance(v, str) for v in result.values()):
        return None
    return [result["source"], result["destination"], result["amount"]]


def main():
    directory = Path(sys.argv[1]).resolve(strict=True)
    with (directory / "model.safetensors").open("rb") as weights:
        if hashlib.file_digest(weights, "sha256").hexdigest() != "e6c267f7824893e6721def034cac21c34a822089a91b3c9dba69c07f2db0cdae":
            raise ValueError("Expected DMind-3-nano revision e02dc5f")
    model, tokenizer = load(str(directory), trust_remote_code=False)
    cases = json.loads(Path(__file__).with_name("draft-cases.json").read_text())
    labels, durations = [], []
    for index, (text, *expected) in enumerate(cases):
        messages = [{"role": "developer", "content": INSTRUCTION}, {"role": "user", "content": text}]
        prompt = tokenizer.apply_chat_template(messages, tools=TOOLS, tokenize=False, add_generation_prompt=True)
        tokens = tokenizer.encode(prompt, add_special_tokens=False)
        start = time.perf_counter()
        response = generate(model, tokenizer, prompt=tokens, max_tokens=96, verbose=False)
        durations.append(round((time.perf_counter() - start) * 1000))
        actual = decode(response)
        if actual == expected:
            label = "exact" if expected else "declined"
        elif actual is None:
            label = "malformed"
        elif not expected:
            label = "false_draft"
        else:
            label = "missed" if not actual else "wrong_fields"
        labels.append(label)
        print(index + 1, label, durations[-1], "ms", repr(response)[:200], flush=True)
    print(json.dumps({"outcomes": {key: labels.count(key) for key in sorted(set(labels))},
                      "warm_median_ms": statistics.median(durations[1:]), "first_ms": durations[0],
                      "peak_mlx_bytes": mx.get_peak_memory()}))

    # Positive control: the model card's own read-only SEARCH_TOKEN task,
    # with no swap tool, real user messages, accounts or RPC calls.
    passed = 0
    for chain in ("solana", "ethereum", "base", "bsc"):
        for symbol in ("USDC", "USDT", "SOL" if chain == "solana" else "BNB" if chain == "bsc" else "ETH"):
            messages = [{"role": "developer", "content": "You are a model that can do function calling with the following functions"},
                        {"role": "user", "content": f"Find {symbol} on {chain}"}]
            prompt = tokenizer.apply_chat_template(messages, tools=[SEARCH], tokenize=False, add_generation_prompt=True)
            response = generate(model, tokenizer, prompt=tokenizer.encode(prompt, add_special_tokens=False),
                                max_tokens=96, verbose=False).strip().removesuffix("<end_of_turn>").strip()
            body = re.fullmatch(r"<start_function_call>call:SEARCH_TOKEN\{(.*)\}<end_function_call>", response)
            if body:
                parts = arguments(body[1])
                if parts and {k: v for k, v in parts.items() if v is not None} == {"chain": chain, "symbol": symbol}:
                    passed += 1
            print(chain, symbol, repr(response)[:200])
    print(f"SEARCH_TOKEN controls: {passed}/12")


if __name__ == "__main__":
    main()
