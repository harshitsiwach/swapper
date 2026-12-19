import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

struct SwapDraft: Equatable {
    let from: Asset
    let to: Asset
    let amount: String
    var pair: SwapPair { SwapPair(fromId: from.id, toId: to.id) }
}

enum SwappyError: LocalizedError {
    case unclear, direction, ambiguous(String), precision(Int), sameAsset, unsupported
    var errorDescription: String? {
        switch self {
        case .unclear: return "Try: Swap 100 USDC on Base to SOL on Solana. Use a token amount, not a dollar value."
        case .direction: return "Put the amount before the token you want to send. Try: Swap 1 SOL for BTC."
        case .ambiguous(let ticker): return "Which network for \(ticker.uppercased())? Add ‘on’ and the network after the token."
        case .precision(let n): return "Use a positive amount with at most \(n) decimal places."
        case .sameAsset: return "Choose a different receiving token or network."
        case .unsupported: return "Use supported tokens and networks only. Swappy cannot create orders, sign or send funds."
        }
    }
}

struct SwappyRequest {
    static let example = "Swap 100 USDC on Base to SOL on Solana"
    private static let payment = "(?<raw>[0-9.]+) (?<source>[a-z][a-z0-9.]*)(?: (?:on|from) (?<sourceChain>[a-z0-9]+))?"
    private static let receipt = "(?<target>[a-z][a-z0-9.]*)(?: on (?<targetChain>[a-z0-9]+))?"
    private static let pair = "\(payment) (?:to|into|for) \(receipt)"
    private static let command = "^(?:please )?(?:(?:swap|trade|convert|exchange|quote|turn|change) (?:my )?)?\(pair)(?: please)?$"
    private static let receiveQuestion = "^how much \(receipt)(?: (?:would|will|could|can) i (?:get|receive))? (?:for|using|with) \(payment)$"
    private static let conversational = "^(?:can|could|would|will) you (?:please )?(?:swap|trade|convert|exchange|quote|turn|change) (?:my )?\(pair)$"
    let text: String
    let draft: SwapDraft
    let simple: Bool

    init(_ input: String) throws {
        guard input.utf8.count <= 180 else { throw SwappyError.unclear }
        var normalized = input.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if normalized.last == "?" { normalized.removeLast() }
        let text = normalized.replacingOccurrences(of: "bnb chain", with: "bsc")
        self.text = text
        func match(_ pattern: String) -> NSTextCheckingResult? {
            let regex = try? NSRegularExpression(pattern: pattern)
            return regex?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        }
        let local = match(Self.command) ?? match(Self.receiveQuestion)
        simple = local != nil
        guard let fields = local ?? match(Self.conversational) else { throw SwappyError.direction }
        func field(_ name: String) -> String? {
            Range(fields.range(withName: name), in: text).map { String(text[$0]) }
        }
        guard let raw = field("raw"), let amount = Amounts.canonical(raw) else { throw SwappyError.unclear }
        let from = try Self.resolve(field("source"), network: field("sourceChain"))
        let to = try Self.resolve(field("target"), network: field("targetChain"))
        guard from != to else { throw SwappyError.sameAsset }
        guard let decimals = from.decimals else { throw SwappyError.unsupported }
        guard (try? Amounts.baseUnitsString(raw, decimals: decimals)) != nil else { throw SwappyError.precision(decimals) }
        draft = SwapDraft(from: from, to: to, amount: amount)
    }

    // A network must qualify its own ticker, even if the token only exists on one chain.
    private static func resolve(_ symbol: String?, network: String?) throws -> Asset {
        let matches = AssetRegistry.all.filter { asset in
            asset.ticker.lowercased() == symbol && (network == nil || network == asset.chain)
        }
        guard let first = matches.first else { throw SwappyError.unsupported }
        guard matches.count == 1 else { throw SwappyError.ambiguous(first.ticker) }
        return first
    }

    func validate(fromID: String, toID: String, amount: String) throws -> SwapDraft {
        guard AssetRegistry.sameID(fromID, draft.from.id), AssetRegistry.sameID(toID, draft.to.id),
              Amounts.canonical(amount) == draft.amount else { throw SwappyError.unclear }
        return draft
    }

    func fallback() throws -> SwapDraft {
        guard simple else { throw SwappyError.unclear }
        return draft
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
private struct ExtractedSwap {
    @Guide(description: "The asset ID paid by the user, exactly as listed.")
    var source: String
    @Guide(description: "The asset ID the user wants to receive, exactly as listed.")
    var destination: String
    @Guide(description: "The exact decimal input token quantity as written, without a symbol.")
    var amount: String
}

@available(iOS 26.0, *)
@Generable
private struct CoachFocus {
    @Guide(description: "One lowercase topic from the provided choices, without punctuation.")
    var topic: String
}
#endif

enum Swappy {
    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    static func extract(_ request: SwappyRequest) async throws -> SwapDraft {
        let options = [request.draft.from.id, request.draft.to.id].sorted().joined(separator: ", ")
        let session = LanguageModelSession(model: SystemLanguageModel.default,
            instructions: "Extract the two asset identifiers and the literal quantity from the sentence. Valid identifiers: \(options).")
        let value = try await session.respond(to: request.text, generating: ExtractedSwap.self).content
        try Task.checkCancellation()
        return try request.validate(fromID: value.source, toID: value.destination, amount: value.amount)
    }
    #endif

    static var status: String {
        #if canImport(FoundationModels) && !targetEnvironment(simulator)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return "Apple Intelligence · On device"
            case .unavailable(.appleIntelligenceNotEnabled): return "Apple Intelligence off · Local commands"
            case .unavailable(.modelNotReady): return "Model not ready · Local commands"
            default: break
            }
        }
        #endif
        return "Local commands · On device"
    }

    static func coach(_ request: CoachRequest) async throws -> (action: CoachAction, engine: String) {
        #if canImport(FoundationModels) && !targetEnvironment(simulator)
        if #available(iOS 26.0, *), let prompt = request.prompt, case .available = SystemLanguageModel.default.availability {
            let session = LanguageModelSession(model: SystemLanguageModel.default)
            if let result = try? await session.respond(to: prompt, generating: CoachFocus.self).content,
               let focus = request.focused(result.topic) {
                try Task.checkCancellation()
                return (focus, "Apple Intelligence")
            }
        }
        #endif
        try Task.checkCancellation()
        return (request.action, "Local commands")
    }

    static func prepare(_ input: String) async throws -> (draft: SwapDraft, engine: String) {
        let request = try SwappyRequest(input)
        // Some simulators report .available without any model assets installed.
        #if canImport(FoundationModels) && !targetEnvironment(simulator)
        if #available(iOS 26.0, *), case .available = SystemLanguageModel.default.availability {
            do { return (try await extract(request), "Apple Intelligence") }
            catch let issue as SwappyError { throw issue }
            catch { try Task.checkCancellation() }
        }
        #endif
        try Task.checkCancellation()
        return (try request.fallback(), "Local commands")
    }
}
