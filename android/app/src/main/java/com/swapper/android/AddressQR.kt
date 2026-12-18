package com.swapper.android

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import org.bouncycastle.crypto.digests.KeccakDigest
import java.math.BigInteger
import java.security.MessageDigest

// Only bare wallet addresses and address-only URIs. Never interpret a QR as
// an amount, transfer instruction, remote request or app deep link.
object AddressQR {
    private val mints = setOf(
        "So11111111111111111111111111111111111111112",
        "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v",
        "Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB",
        "2b1kV6DkPAnxd5ixfnxCpjxmKwqjjaYmCZfHsFu24GXo",
        "J1toso1uCk3RLmjorhTtrVwY9HJ7X8V9yYac6Y7kGCPn",
        "NVDAVuiB7hwd3m5Wa1JuHNovPaPG6BH1QNztbKFxNjv",
        "AAPLEDt8RpzPgXyhvFzkMBofvFSQw9gpeMCoUdPdLnB8"
    )
    private val contracts = setOf(
        "0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48", "0xdac17f958d2ee523a2206206994597c13d831ec7",
        "0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2", "0xbeeff2c5bf38f90e3482a8b19f12e5a6d2fca757",
        "0x833589fcd6edb6e08f4c7c32d4f71b54bda02913", "0x4200000000000000000000000000000000000006",
        "0xfde4c96c8593536e31f229ea8f37b2ada2699bb2", "0xbeef010f9cb27031ad51e3333f9af9c6b1228183",
        "0x050ce30b927da55177a4914ec73480238bad56f0", "0xaf88d065e77c8cc2239327c5edb3a432268e5831",
        "0xfd086bc7cd5c481dcc9c85ebe478a1c0b69fcbb9", "0x55d398326f99059ff775485246999027b3197955",
        "0x8ac76a51cc950d9822d68b83fe1ad97b32cd580d"
    )

    fun parse(raw: String, asset: Asset): String? {
        if (raw.length !in 1..160 || raw.any { it.isWhitespace() || it in "?#/%" }) return null
        val chain = FeeChain.entries.single { it.token.network == asset.network }
        val address = if (':' !in raw) raw else {
            val target = raw.substringAfter(':')
            when (raw.substringBefore(':').lowercase()) {
                "bitcoin" -> target.takeIf { chain == FeeChain.Bitcoin }
                "solana" -> target.takeIf { chain == FeeChain.Solana }
                "ethereum" -> target.substringBefore('@').takeIf { chain.chainId != null &&
                    ('@' !in target || target.substringAfter('@') == chain.chainId.toString()) }
                else -> null
            } ?: return null
        }
        return address.takeIf {
            when (chain) {
                FeeChain.Solana -> {
                    val key = base58(it)
                    it.length in 32..44 && it !in mints && key?.size == 32 && key.any { byte -> byte != 0.toByte() } &&
                        publicAddress(key) == it
                }
                FeeChain.Bitcoin -> bitcoin(it)
                else -> evm(it)
            }
        }
    }

    internal fun evm(value: String): Boolean {
        if (!value.matches(Regex("0x[0-9a-fA-F]{40}")) || value.lowercase() in contracts) return false
        val hex = value.drop(2)
        if (hex.all { it == '0' }) return false
        if (hex == hex.lowercase() || hex == hex.uppercase()) return true
        val hash = ByteArray(32)
        KeccakDigest(256).apply { update(hex.lowercase().toByteArray(), 0, 40); doFinal(hash, 0) }
        return hex.indices.all { i ->
            val mask = if (i % 2 == 0) 128 else 8
            !hex[i].isLetter() || hex[i].isUpperCase() == (hash[i / 2].toInt() and mask != 0)
        }
    }

    internal fun base58(text: String): ByteArray? {
        if (text.length !in 26..88) return null
        var n = BigInteger.ZERO
        for (char in text) {
            val digit = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz".indexOf(char)
            if (digit < 0) return null
            n = n * BigInteger.valueOf(58) + BigInteger.valueOf(digit.toLong())
        }
        val zeros = ByteArray(text.takeWhile { it == '1' }.length)
        return zeros + n.toByteArray().dropWhile { it == 0.toByte() }.toByteArray()
    }

    private fun bitcoin(value: String): Boolean {
        if (value.startsWith('1') || value.startsWith('3')) {
            val bytes = base58(value) ?: return false
            if (bytes.size != 25 || bytes[0].toInt() !in listOf(0, 5)) return false
            val sha = MessageDigest.getInstance("SHA-256")
            return sha.digest(sha.digest(bytes.copyOf(21))).take(4) == bytes.takeLast(4)
        }
        // Mainnet SegWit v0 and Taproot, including Bech32(m) padding and checksum.
        if (value.length !in listOf(42, 62) || !value.startsWith("bc1", ignoreCase = true) ||
            (value != value.lowercase() && value != value.uppercase())) return false
        val words = value.lowercase().drop(3).map { "qpzry9x8gf2tvdw0s3jn54khce6mua7l".indexOf(it) }
        if (-1 in words || words.first() !in 0..1 || (words.first() == 1 && value.length != 62) ||
            (value.length == 62 && (words[words.size - 7] and 15) != 0)) return false
        val generators = intArrayOf(0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3)
        var checksum = 1
        for (word in listOf(3, 3, 0, 2, 3) + words) {
            val top = checksum ushr 25
            checksum = ((checksum and 0x1ffffff) shl 5) xor word
            for (i in generators.indices) if ((top and (1 shl i)) != 0) checksum = checksum xor generators[i]
        }
        return checksum == if (words.first() == 0) 1 else 0x2bc830a3
    }
}

@Composable
internal fun OrderAddressField(
    asset: Asset, title: String, input: String, connected: String?, change: (String) -> Unit
) {
    var issue by remember(asset) { mutableStateOf<String?>(null) }
    val scanner = rememberLauncherForActivityResult(ScanContract()) { result ->
        val code = result.contents
        val parsed = code?.let { AddressQR.parse(it, asset) }
        change(parsed.orEmpty())
        issue = when {
            code == null -> "Scan cancelled or no camera. Try pasting an address."
            parsed == null -> "Not an address-only QR for ${asset.network}."
            else -> null
        }
    }
    val invalid = input.isNotEmpty() && AddressQR.parse(input.trim(), asset) == null
    OutlinedTextField(input, { issue = null; change(it.take(161)) }, Modifier.fillMaxWidth(),
        textStyle = TextStyle(fontFamily = FontFamily.Monospace),
        label = { Text(title) }, maxLines = 4, isError = issue != null || invalid,
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Ascii))
    if (issue != null || invalid) Text(issue ?: "Use a ${asset.network} address, without payment instructions.", color = Red)
    Row {
        TextButton(modifier = Modifier.semantics { contentDescription = "Scan QR: $title" }, onClick = {
            change("")
            scanner.launch(ScanOptions().setDesiredBarcodeFormats(ScanOptions.QR_CODE)
                .setPrompt("Scan a ${asset.network} wallet address").setBeepEnabled(false))
        }) { Text("Scan QR") }
        if (connected != null) TextButton(onClick = { issue = null; change(connected) }) {
            Text("Use ${connected.take(6)}...${connected.takeLast(4)}")
        }
    }
}
