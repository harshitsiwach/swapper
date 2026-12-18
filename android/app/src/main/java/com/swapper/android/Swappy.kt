package com.swapper.android

import com.google.mlkit.genai.common.DownloadStatus
import com.google.mlkit.genai.common.ExperimentalGenAiApi
import com.google.mlkit.genai.common.FeatureStatus
import com.google.mlkit.genai.prompt.Feature
import com.google.mlkit.genai.prompt.GenerateContentRequest
import com.google.mlkit.genai.prompt.Generation
import com.google.mlkit.genai.prompt.TextPart
import com.google.mlkit.genai.prompt.generateTypedContentRequest
import com.google.mlkit.genai.schema.annotations.Generable
import com.google.mlkit.genai.schema.annotations.Guide
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withTimeoutOrNull

@OptIn(ExperimentalGenAiApi::class)
@Generable
data class ExtractedSwap(
    @Guide(description = "The asset ID paid by the user, exactly as listed.") val source: String,
    @Guide(description = "The asset ID the user wants to receive, exactly as listed.") val destination: String,
    @Guide(description = "The exact decimal input token quantity as written, without a symbol.") val amount: String
)

@OptIn(ExperimentalGenAiApi::class)
@Generable
data class CoachFocus(
    @Guide(description = "One lowercase topic from the provided choices, without punctuation.") val topic: String
)

class DraftError(message: String) : Exception(message)

internal class SwappyRequest(input: String) {
    val text: String
    val draft: SwapDraft
    private val simple: Boolean

    companion object {
        const val example = "Swap 100 USDC on Base to SOL on Solana"
        private const val unclear = "Try: $example. Use a token amount, not a dollar value."
        private const val unsupported = "Use supported tokens and networks only. Swappy cannot create orders, sign or send funds."
        private val commands = Regex("""(please )?((swap|trade|convert|exchange|quote) )?[0-9.]+ [a-z0-9]+( (on|from) [a-z0-9]+)? (to|into|for) [a-z0-9]+( on [a-z0-9]+)?""")
        private val filler = setOf("please", "swap", "trade", "convert", "exchange", "quote", "turn", "change",
            "on", "from", "my", "of", "how", "much", "would", "will", "could", "i",
            "get", "receive", "can", "you", "me", "if", "want", "the", "network")
    }

    init {
        if (input.length > 180) throw DraftError(unclear)
        val words = input.lowercase().replace("bnb chain", "bsc").trim().trimEnd('?').split(Regex("\\s+"))
        val split = words.indices.singleOrNull { words[it] in setOf("to", "into", "for", "with", "using") }
            ?: throw DraftError(unclear)
        val raw = words.singleOrNull { it.firstOrNull()?.isDigit() == true || it.startsWith('.') }
            ?: throw DraftError(unclear)
        val left = words.take(split)
        val right = words.drop(split + 1)
        val reverse = raw in right
        if (reverse && words[split] !in setOf("for", "using", "with") ||
            !reverse && words[split] in setOf("with", "using")) throw DraftError(unclear)
        val from = resolve(if (reverse) right else left, raw)
        val to = resolve(if (reverse) left else right, raw)
        if (from == to) throw DraftError("Choose a different receiving token or network.")
        val amount = exactAmount(raw, from.decimals)
            ?: throw DraftError("Use a positive amount with at most ${from.decimals} decimal places.")
        draft = SwapDraft(SwapPair(from, to), amount)
        text = words.joinToString(" ")
        simple = commands.matches(text)
    }

    // No arbitrary prompt text: account for each word before invoking Nano.
    private fun resolve(words: List<String>, raw: String): Asset {
        val terms = words.filterNot { it in filler || it == raw }
        val matches = Asset.entries.filter {
            val ticker = it.ticker.lowercase()
            val chain = it.id.substringBefore('.')
            terms == listOf(ticker) || terms == listOf(ticker, chain) || terms == listOf(chain, ticker)
        }
        if (matches.isEmpty()) throw DraftError(unsupported)
        return matches.singleOrNull() ?: throw DraftError("Which network for ${matches.first().ticker}? Add ‘on’ and the network after the token.")
    }

    fun validate(value: ExtractedSwap): SwapDraft {
        if (value.source != draft.pair.from.id || value.destination != draft.pair.to.id ||
            exactAmount(value.amount, draft.pair.from.decimals) != draft.amount) throw DraftError(unclear)
        return draft
    }

    fun fallback(): SwapDraft = if (simple) draft else throw DraftError(unclear)
}

enum class NanoState(val label: String) {
    Checking("Checking on-device AI..."),
    Ready("Gemini Nano · On device"),
    Downloadable("Gemini Nano optional · Local commands"),
    Downloading("Model downloading · Local commands"),
    Local("Local commands · No compatible AI model")
}

@OptIn(ExperimentalGenAiApi::class)
internal object Swappy {
    suspend fun status(download: Boolean = false): NanoState {
        try {
            val client = Generation.getClient()
            try {
                if (download && client.checkStatus() == FeatureStatus.DOWNLOADABLE) {
                    client.download().collect { if (it is DownloadStatus.DownloadFailed) error("Download failed") }
                }
                return when (client.checkStatus()) {
                    FeatureStatus.AVAILABLE -> if (Feature.STRUCTURED_OUTPUT in client.getAvailableFeatures())
                        NanoState.Ready else NanoState.Local
                    FeatureStatus.DOWNLOADABLE -> NanoState.Downloadable
                    FeatureStatus.DOWNLOADING -> NanoState.Downloading
                    else -> NanoState.Local
                }
            } finally { client.close() }
        } catch (_: Exception) {
            currentCoroutineContext().ensureActive()
            return NanoState.Local
        }
    }

    suspend fun coach(request: CoachRequest, state: NanoState): Pair<CoachAction, String> {
        val prompt = request.prompt
        if (prompt != null && state == NanoState.Ready) {
            val topic = try {
                withTimeoutOrNull(8_000) {
                    val client = Generation.getClient()
                    try {
                        val base = GenerateContentRequest.Builder(TextPart(prompt)).build()
                        val typed = generateTypedContentRequest(generateContentRequest = base, outputClass = CoachFocus::class)
                        client.generateContent(typed).candidates.firstOrNull()?.response?.topic
                    } finally { client.close() }
                }
            } catch (_: Exception) {
                currentCoroutineContext().ensureActive()
                null
            }
            currentCoroutineContext().ensureActive()
            topic?.let(request::focused)?.let { return it to "Gemini Nano" }
        }
        return request.action to "Local commands"
    }

    suspend fun prepare(input: String, state: NanoState): Pair<SwapDraft, String> {
        val request = SwappyRequest(input)
        if (state == NanoState.Ready) {
            val extracted = try {
                withTimeoutOrNull(12_000) {
                    val client = Generation.getClient()
                    try {
                        val pair = request.draft.pair
                        val ids = listOf(pair.from.id, pair.to.id).sorted().joinToString()
                        val prompt = "Extract a swap quote request only. Choose IDs from: $ids. " +
                            "Never calculate or recommend. Request: ${request.text}"
                        val base = GenerateContentRequest.Builder(TextPart(prompt)).build()
                        val typed = generateTypedContentRequest(generateContentRequest = base, outputClass = ExtractedSwap::class)
                        client.generateContent(typed).candidates.firstOrNull()?.response
                    } finally { client.close() }
                }
            } catch (_: Exception) {
                currentCoroutineContext().ensureActive()
                null
            }
            if (extracted != null) return request.validate(extracted) to "Gemini Nano"
        }
        return request.fallback() to "Local commands"
    }
}
