import ActivityKit
import Foundation

struct SwapAttributes: ActivityAttributes {
    let localId: String
    let pair: String
    let route: String
    var remote: Bool?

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
