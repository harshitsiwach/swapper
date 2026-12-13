import ActivityKit
import SwiftUI

@MainActor
enum LiveSwap {
    static var activities: [Activity<SwapAttributes>] {
        Activity<SwapAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .stale }
    }

    static var trackedIDs: Set<String> { Set(activities.map(\.attributes.localId)) }

    static func content(_ order: LocalOrder, now: Date = Date()) -> ActivityContent<SwapAttributes.ContentState> {
        let pending = order.walletPending == true || order.submittedTx != nil || order.depositTx != nil
        let status = order.status == "awaiting_deposit" && pending ? "pending" : order.status
        var stale = now.addingTimeInterval(90)
        if status == "awaiting_deposit", let deadline = ISO8601Parser.date(order.depositDeadline) {
            stale = min(stale, deadline)
        }
        return ActivityContent(state: .init(status: status, checkedAt: now), staleDate: order.isTerminal ? nil : stale)
    }

    static func start(_ order: LocalOrder, from: Asset, to: Asset, remote: Bool = false) throws {
        guard !order.isTerminal, !trackedIDs.contains(order.localId) else { return }
        let attributes = SwapAttributes(localId: order.localId,
                                        pair: "\(from.custom ? "Custom" : from.ticker) → \(to.custom ? "Custom" : to.ticker)",
                                        route: "\(from.chainMeta.name) → \(to.chainMeta.name)", remote: remote)
        _ = try Activity.request(attributes: attributes, content: content(order), pushType: remote ? .token : nil)
    }

    static func sync(_ order: LocalOrder) async {
        for activity in activities where activity.attributes.localId == order.localId {
            if order.isTerminal {
                await activity.end(content(order), dismissalPolicy: .after(Date().addingTimeInterval(180)))
            } else if activity.content.state.status != content(order).state.status ||
                        Date().timeIntervalSince(activity.content.state.checkedAt) >= 45 {
                await activity.update(content(order))
            }
        }
    }

    static func stop(_ localId: String) async {
        for activity in activities where activity.attributes.localId == localId {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    static func destination(_ url: URL) -> String? {
        guard url.scheme == "swapper-ios", url.host == "activity", url.pathComponents.count == 2,
              let id = UUID(uuidString: url.lastPathComponent) else { return nil }
        return id.uuidString
    }
}

struct LiveSwapControl: View {
    @Environment(\.scenePhase) private var scene
    @EnvironmentObject private var updates: RemoteUpdates
    let order: LocalOrder
    let from: Asset
    let to: Asset
    let refresh: () async -> LocalOrder?
    @State private var tracking = false
    @State private var remote = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if updates.available && !tracking && UUID(uuidString: order.orderId) != nil {
                Toggle("Update while closed", isOn: $remote).font(.headline).disabled(busy)
                Text("Shares this order ID and a Live Activity token with Swapper's server for up to 8 hours. Rift can return addresses and amounts for that ID.")
                    .font(.footnote).foregroundStyle(Palette.muted)
            }
            Button {
                busy = true
                error = nil
                Task {
                    defer { busy = false }
                    if tracking {
                        await LiveSwap.stop(order.localId)
                        tracking = false
                        remote = false
                        updates.refresh(prices: false)
                    } else if !ActivityAuthorizationInfo().areActivitiesEnabled {
                        error = "Enable Live Activities for Swapper in Settings."
                    } else if let fresh = await refresh(), !fresh.isTerminal, scene == .active {
                        do {
                            try LiveSwap.start(fresh, from: from, to: to, remote: remote)
                            tracking = true
                            if remote { updates.refresh(prices: false) }
                        } catch { self.error = "Couldn't start a Live Activity. Check Settings and try again." }
                    } else { error = "Refresh the order before starting a Live Activity." }
                }
            } label: {
                HStack {
                    if busy { ProgressView() }
                    Label(tracking ? "Stop Live Activity" : "Show on Lock Screen", systemImage: "iphone")
                        .font(.headline).frame(minHeight: 44)
                }
            }
            .disabled(busy)
            .accessibilityIdentifier("live-swap")
            Text("Shows pair, networks and status, not amounts or addresses. Updates can pause in the background.")
                .font(.footnote).foregroundStyle(Palette.muted)
            if let status = updates.activityStatus, remote || !tracking {
                Text(status).font(.footnote.bold())
            }
            if let error { Text(error).font(.footnote.bold()).foregroundStyle(Palette.danger) }
        }
        .onChange(of: scene, initial: true) { _, phase in
            if phase == .active {
                let active = LiveSwap.activities.first { $0.attributes.localId == order.localId }
                tracking = active != nil
                remote = active?.attributes.remote == true
            }
        }
    }
}
