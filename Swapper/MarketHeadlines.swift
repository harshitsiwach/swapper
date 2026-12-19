import Foundation

enum NewsSource: String, CaseIterable {
    case coinDesk = "CoinDesk", decrypt = "Decrypt"

    var feed: String {
        switch self {
        case .coinDesk: "https://www.coindesk.com/arc/outboundfeeds/rss/"
        case .decrypt: "https://decrypt.co/feed"
        }
    }

    func article(_ link: String) -> URL? {
        // Only article permalinks, never arbitrary feed URLs, tracking or deep links.
        let pattern = switch self {
        case .coinDesk: #"^https://www\.coindesk\.com/[a-z0-9-]+/[0-9]{4}/[0-9]{2}/[0-9]{2}/[a-zA-Z0-9_-]+/?$"#
        case .decrypt: #"^https://decrypt\.co/[0-9]+/[a-zA-Z0-9_-]+/?$"#
        }
        guard link.count <= 360, link.range(of: pattern, options: .regularExpression) != nil else { return nil }
        return URL(string: link)
    }
}

struct MarketHeadline: Identifiable {
    let title: String
    let source: NewsSource
    let published: Date
    let author: String?
    let url: URL
    let checked: Date
    var id: URL { url }

    func fresh(at now: Date) -> Bool {
        (0..<IntelSample.lifetime).contains(now.timeIntervalSince(checked)) &&
        (0..<259_200).contains(now.timeIntervalSince(published))
    }

    func mentions(_ assets: [Asset]) -> Bool {
        title.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains {
            guard let asset = PulseQuery.asset(String($0)) else { return false }
            return assets.contains(asset)
        }
    }

    static func latest(_ items: [Self]) -> [Self] {
        var titles = Set<String>(), links = Set<URL>()
        return items.sorted { $0.published > $1.published }.filter {
            links.insert($0.url).inserted && titles.insert($0.title.lowercased()).inserted
        }
    }
}

// Read only direct text fields from RSS items. Descriptions, images and
// embedded markup are never displayed or passed to Swappy.
private final class RSSReader: NSObject, XMLParserDelegate {
    var items: [[String: String]] = []
    private var path: [String] = []
    private var fields: [String: String] = [:]

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        path.append(name)
        if path == ["rss", "channel", "item"] { fields = [:] }
        if path.count > 24 { parser.abortParsing() }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if path.count == 4, path[2] == "item", ["title", "link", "pubDate", "dc:creator"].contains(path[3]) {
            fields[path[3], default: ""].append(string)
        }
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        self.parser(parser, foundCharacters: String(decoding: data, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if path == ["rss", "channel", "item"] { items.append(fields) }
        path.removeLast()
    }
}

extension NewsSource {
    func headlines(_ data: Data, now: Date) throws -> [MarketHeadline] {
        guard data.count <= 256_000, let xml = String(data: data, encoding: .utf8),
              !xml.contains("\0"), !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY") else {
            throw URLError(.cannotParseResponse)
        }
        let reader = RSSReader()
        let parser = XMLParser(data: data)
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        guard parser.parse(), !reader.items.isEmpty else { throw URLError(.cannotParseResponse) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, d MMM yyyy HH:mm:ss Z"
        return reader.items.prefix(100).compactMap { item in
            guard let title = item["title"]?.intelLabel(limit: 240),
                  let link = item["link"]?.trimmingCharacters(in: .whitespacesAndNewlines), let url = article(link),
                  let raw = item["pubDate"], let date = formatter.date(from: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
                  (0..<259_200).contains(now.timeIntervalSince(date)) else { return nil }
            return MarketHeadline(title: title, source: self, published: date,
                                  author: item["dc:creator"]?.intelLabel(limit: 90), url: url, checked: now)
        }
    }
}
