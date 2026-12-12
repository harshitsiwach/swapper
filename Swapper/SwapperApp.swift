import SwiftUI

@main
struct SwapperApp: App {
    @StateObject private var store: GameStore
    @StateObject private var viewModel: SwapViewModel

    init() {
        let sharedStore = GameStore()
        _store = StateObject(wrappedValue: sharedStore)
        _viewModel = StateObject(wrappedValue: SwapViewModel(store: sharedStore))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(viewModel)
        }
    }
}
