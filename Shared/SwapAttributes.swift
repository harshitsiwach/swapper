import ActivityKit
import Foundation

struct SwapAttributes: ActivityAttributes {
    let localId: String
    let pair: String
    let route: String
    var remote: Bool?

    var url: URL? {
        guard let id = UUID(uuidString: localId) else { return nil }
        return URL(string: "swapper-ios://activity/\(id.uuidString)")
    }

    struct ContentState: Codable, Hashable {
        let status: String
        let checkedAt: Date

        var title: String {
            switch status {
            case "awaiting_deposit": return "Waiting for deposit"
            case "pending": return "Confirming deposit"
            case "funded": return "Deposit received"
            case "executing": return "Swapping"
            case "delivered": return "Delivered"
            case "refunded": return "Refunded"
            case "expired": return "Order expired"
            case "frozen", "underfunded": return "Needs attention"
            default: return "Check swap status"
            }
        }

        var symbol: String {
            switch status {
            case "pending": return "hourglass"
            case "funded": return "arrow.down.circle.fill"
            case "delivered": return "checkmark.circle.fill"
            case "refunded": return "arrow.uturn.backward.circle.fill"
            case "expired", "frozen", "underfunded": return "exclamationmark.triangle.fill"
            case "executing": return "arrow.left.arrow.right"
            default: return "clock.fill"
            }
        }

        var stage: Int {
            switch status {
            case "awaiting_deposit", "pending": return 1
            case "funded": return 2
            case "executing": return 3
            case "delivered": return 4
            default: return 0
            }
        }
    }
}

// The same stale rule must apply to all four presentations, including minimal.
struct SwapGlance {
    let state: SwapAttributes.ContentState
    let stale: Bool

    var stage: Int { stale ? 0 : state.stage }
    var title: String { stale ? "Open Swapper for the latest status" : state.title }
    var symbol: String { stale ? "arrow.clockwise" : state.symbol }
    var compact: String {
        if stale { return "Open" }
        switch state.status {
        case "awaiting_deposit": return "Wait"
        case "pending": return "Check"
        case "funded": return "Seen"
        case "executing": return "Swap"
        case "delivered": return "Done"
        case "refunded": return "Refund"
        case "expired": return "Ended"
        case "underfunded", "frozen": return "Help"
        default: return "Open"
        }
    }
}
