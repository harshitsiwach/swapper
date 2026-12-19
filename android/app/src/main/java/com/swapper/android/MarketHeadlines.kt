package com.swapper.android

import org.xml.sax.Attributes
import org.xml.sax.InputSource
import org.xml.sax.helpers.DefaultHandler
import java.io.StringReader
import java.time.Duration
import java.time.Instant
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import javax.xml.parsers.SAXParserFactory

internal data class MarketHeadline(
    val title: String, val source: NewsSource, val published: Instant, val author: String?, val url: String, val checked: Instant
) {
    fun fresh(now: Instant) = checked <= now && checked > now.minus(IntelSample.lifetime) &&
        published <= now && published > now.minus(Duration.ofDays(3))

    fun mentions(assets: List<Asset>) = title.split(Regex("[^\\p{L}\\p{N}]+")).any { PulseQuery.asset(it) in assets }

    companion object {
        fun latest(items: List<MarketHeadline>) = items.sortedByDescending { it.published }
            .distinctBy { it.url }.distinctBy { it.title.lowercase() }
    }
}

// Only article permalinks, never arbitrary feed URLs, tracking or deep links.
internal enum class NewsSource(val label: String, val feed: String, private val article: Regex) {
    CoinDesk("CoinDesk", "https://www.coindesk.com/arc/outboundfeeds/rss/",
        Regex("""https://www\.coindesk\.com/[a-z0-9-]+/[0-9]{4}/[0-9]{2}/[0-9]{2}/[a-zA-Z0-9_-]+/?""")),
    Decrypt("Decrypt", "https://decrypt.co/feed", Regex("""https://decrypt\.co/[0-9]+/[a-zA-Z0-9_-]+/?"""));

    fun allows(url: String) = url.length <= 360 && url.matches(article)

    fun headlines(xml: String, now: Instant): List<MarketHeadline> {
        require(xml.length <= 256_000 && '\u0000' !in xml && "<!DOCTYPE" !in xml && "<!ENTITY" !in xml)
        val reader = RSSReader()
        SAXParserFactory.newInstance().newSAXParser().parse(InputSource(StringReader(xml)), reader)
        require(reader.items.isNotEmpty())
        return reader.items.take(100).mapNotNull { item ->
            val title = item["title"]?.intelLabel(240) ?: return@mapNotNull null
            val url = item["link"]?.trim()?.takeIf(::allows) ?: return@mapNotNull null
            val date = runCatching {
                ZonedDateTime.parse(item["pubDate"]?.trim(), DateTimeFormatter.RFC_1123_DATE_TIME).toInstant()
            }.getOrNull() ?: return@mapNotNull null
            if (date > now || date <= now.minus(Duration.ofDays(3))) return@mapNotNull null
            MarketHeadline(title, this, date, item["dc:creator"]?.intelLabel(90), url, now)
        }
    }
}

// Only direct RSS fields are displayed. No HTML, remote images or model input.
private class RSSReader : DefaultHandler() {
    val items = mutableListOf<Map<String, String>>()
    private val path = mutableListOf<String>()
    private val item = listOf("rss", "channel", "item")
    private val fields = mutableMapOf<String, StringBuilder>()

    override fun resolveEntity(publicId: String?, systemId: String?): InputSource = InputSource(StringReader(""))

    override fun startElement(uri: String?, localName: String?, qName: String, attributes: Attributes?) {
        path.add(qName)
        require(path.size <= 24)
        if (path == item) fields.clear()
    }

    override fun characters(ch: CharArray, start: Int, length: Int) {
        if (path.size == 4 && path[2] == "item" && path[3] in listOf("title", "link", "pubDate", "dc:creator"))
            fields.getOrPut(path[3]) { StringBuilder() }.append(ch, start, length)
    }

    override fun endElement(uri: String?, localName: String?, qName: String) {
        if (path == item) items.add(fields.mapValues { it.value.toString() })
        path.removeAt(path.lastIndex)
    }
}
