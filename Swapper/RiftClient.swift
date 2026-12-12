import Foundation

// Rift Router API client.
// iOS has no CORS, so the default base URL talks to the API directly.
// Override in Settings (Awards tab) if you front it with your own proxy.
// Keyless Rift limit is 1 req/s — requests are reserved through a shared
// throttle so polling + quoting can't burst past it.

enum RiftError: Error {
    case http(status: Int, message: String)
    case network(String)
    case decoding(String)

    var status: Int {
        switch self {
        case .http(let s, _): return s
        default: return 0
        }
    }

    var rawMessage: String {
        switch self {
        case .http(_, let m): return m
        case .network(let m): return m
        case .decoding(let m): return m
        }
    }

    var friendlyTitle: String {
        switch status {
        case 400: return "Bad request"
        case 401: return "Bad API key"
        case 403: return "Address screened out"
        case 404: return "Order not found"
        case 409: return "Quote already used"
        case 410: return "Quote expired"
        case 422: return "No route found"
        case 429: return "Too fast!"
        case 503: return "Rift is busy"
        case 0: return "Cannot reach Rift"
        default: return "Something broke"
        }
    }

    var isRetryable: Bool {
        switch status {
        case 409, 410, 429, 503, 0: return true
        default: return status >= 500
        }
    }

    var friendlyMessage: String {
        switch status {
        case 410: return "Quotes live for 10 minutes. Grab a fresh one and go again."
        case 409: return "This quote is already bound to an order with different addresses. Get a fresh quote."
        case 429: return "Rate limited. Give it a second and try again."
        case 403: return "One of the addresses failed sanctions screening and cannot be used for this order."
        case 401: return "The configured API key was rejected."
        case 0: return rawMessage
        default: return rawMessage
        }
    }
}

/// Type-erased Encodable so request bodies can be passed generically.
private struct AnyEncodable: Encodable {
    let value: Encodable
    func encode(to encoder: Encoder) throws {
        try value.encode(to: encoder)
    }
}

final class RiftClient {
    static let shared = RiftClient()

    static let baseURLKey = "riftBaseURL"
    static let defaultBaseURL = "https://api.rift.trade"

    private var baseURLString: String {
        let saved = UserDefaults.standard.string(forKey: Self.baseURLKey) ?? ""
        let trimmed = saved.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? Self.defaultBaseURL : trimmed
    }

    private let lock = NSLock()
    private var nextSlot: Date = .distantPast
    private let minInterval: TimeInterval = 1.05

    private init() {}

    /// Reserve the next request slot so concurrent callers stay spaced.
    private func reserveSlot() async {
        lock.lock()
        let now = Date()
        let slot = max(now, nextSlot)
        nextSlot = slot.addingTimeInterval(minInterval)
        lock.unlock()
        let wait = slot.timeIntervalSince(now)
        if wait > 0 {
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
    }

    private func request<T: Decodable>(
        path: String,
        method: String = "GET",
        body: Encodable? = nil
    ) async throws -> T {
        await reserveSlot()
        guard let url = URL(string: baseURLString + path) else {
            throw RiftError.network("Invalid API endpoint")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(AnyEncodable(body))
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw RiftError.network("Could not reach the Rift API. Check your connection and try again.")
        }
        guard let http = response as? HTTPURLResponse else {
            throw RiftError.decoding("Unexpected response from Rift API")
        }
        if !(200...299).contains(http.statusCode) {
            let message = (try? JSONDecoder().decode(APIErrorBody.self, from: data))?.error
                ?? String(data: data, encoding: .utf8)?.prefix(200).description
                ?? "Request failed (\(http.statusCode))"
            throw RiftError.http(status: http.statusCode, message: message)
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw RiftError.decoding("Could not read the Rift response (\(error.localizedDescription))")
        }
    }

    func createQuote(_ payload: QuoteRequest) async throws -> QuoteResponse {
        try await request(path: "/quote", method: "POST", body: payload)
    }

    func createOrder(_ payload: CreateOrderRequest) async throws -> OrderResponse {
        try await request(path: "/order", method: "POST", body: payload)
    }

    func getOrder(id: String) async throws -> OrderResponse {
        try await request(path: "/order/\(id)")
    }

    func findOrdersByDeposit(_ tx: String) async throws -> [OrderResponse] {
        let escaped = tx.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? tx
        let res: FindByDepositResponse = try await request(path: "/order?deposit_tx=\(escaped)")
        return res.orders
    }
}
