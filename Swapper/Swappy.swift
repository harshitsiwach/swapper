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
    case unclear, ambiguous(String), precision(Int), sameAsset, unsupported
    var errorDescription: String? {
        switch self {
        case .unclear: return "Try: Swap 100 USDC on Base to SOL on Solana. Use a token amount, not a dollar value."
        case .ambiguous(let ticker): return "Which network for \(ticker.uppercased())? Add ‘on’ and the network after the token."
        case .precision(let n): return "Use a positive amount with at most \(n) decimal places."
        case .sameAsset: return "Choose a different receiving token or network."
        case .unsupported: return "Use supported tokens and networks only. Swappy cannot create orders, sign or send funds."
        }
    }
}

struct SwappyRequest {
    static let example = "Swap 100 USDC on Base to SOL on Solana"
    let text: String
    let draft: SwapDraft
    let simple: Bool

    init(_ input: String) throws {
        guard input.utf8.count <= 180 else { throw SwappyError.unclear }
        let words = input.lowercased().replacingOccurrences(of: "bnb chain", with: "bsc")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "?")))
            .split(whereSeparator: \.isWhitespace).map(String.init)
        let separators = words.indices.filter { ["to", "into", "for", "with", "using"].contains(words[$0]) }
        let amounts = words.filter { $0.first?.isNumber == true || $0.first == "." }
        guard separators.count == 1, let split = separators.first, amounts.count == 1,
              let raw = amounts.first, let amount = Amounts.canonical(raw) else { throw SwappyError.unclear }
        let left = Array(words[..<split]), right = Array(words.dropFirst(split + 1))
        let reverse = right.contains(raw)
        guard !reverse || ["for", "using", "with"].contains(words[split]) else { throw SwappyError.unclear }
        guard reverse || !["using", "with"].contains(words[split]) else { throw SwappyError.unclear }
        let source = reverse ? right : left
        let target = reverse ? left : right
        let from = try Self.resolve(source, amount: raw)
        let to = try Self.resolve(target, amount: raw)
        guard from != to else { throw SwappyError.sameAsset }
        guard let decimals = from.decimals else { throw SwappyError.unsupported }
        guard (try? Amounts.baseUnitsString(raw, decimals: decimals)) != nil else { throw SwappyError.precision(decimals) }
        draft = SwapDraft(from: from, to: to, amount: amount)
        text = words.joined(separator: " ")
        simple = text.range(of: #"^(please )?((swap|trade|convert|exchange|quote) )?[0-9.]+ [a-z0-9]+( (on|from) [a-z0-9]+)? (to|into|for) [a-z0-9]+( on [a-z0-9]+)?$"#,
                            options: .regularExpression) != nil
    }

    // Every non-grammar word must be accounted for by a registered ticker or
    // network. Unknown words, plaintext addresses and extra assets fail closed.
    private static func resolve(_ words: [String], amount: String) throws -> Asset {
        let filler = Set(["please", "swap", "trade", "convert", "exchange", "quote", "turn", "change",
                          "on", "from", "my", "of", "how", "much", "would", "will", "could", "i",
                          "get", "receive", "can", "you", "me", "if", "want", "the", "network", amount])
        let terms = words.filter { !filler.contains($0) }
        guard (1...2).contains(terms.count) else { throw SwappyError.unsupported }
        let matches = AssetRegistry.all.filter { asset in
            let ticker = asset.ticker.lowercased()
            return terms.count == 1 ? ticker == terms[0] :
                terms == [ticker, asset.chain] || terms == [asset.chain, ticker]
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
