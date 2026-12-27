import SwiftUI

struct WalletView: View {
    @AppStorage(Preferences.hideBalances) private var hidden = false
    @EnvironmentObject private var wallets: WalletStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var selectedChain: String?
    @State private var email = ""
    @State private var code = ""
    @State private var step = LoginStep.start
    private enum LoginStep { case start, email, code }
    var preferred: Asset?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let progress = wallets.progress {
                        VStack(spacing: 16) {
                            ProgressView()
                            Text(progress).font(.display(21))
                            if wallets.checkingPrivy {
                                Text("Connecting never sends a deposit.").font(.subheadline)
                            } else if let uri = wallets.pairingURI {
                                QRCodeView(value: uri).accessibilityLabel("WalletConnect pairing code")
                                Text("Scan in WalletConnect on another device. Keep this code private.")
                            } else if wallets.signingIn != nil {
                                Text("Sign in and approve the connection in your browser. Come back here when you're done.")
                                Text("Swapper never sees your password. Connecting doesn't send funds.")
                                    .font(.subheadline).foregroundStyle(Palette.muted)
                            } else if wallets.discoveringBitcoin {
                                Text("Reading wallet addresses for Portfolio. No payment or signature is requested.")
                            } else {
                                Text("Approve the connection in your wallet, then return to Swapper.")
                            }
                            if wallets.canCancel {
                                Button("Stop waiting") { wallets.cancelRequest() }.buttonStyle(.brutal())
                            }
                        }
                        .multilineTextAlignment(.center).padding(22)
                        .frame(maxWidth: .infinity).brutalCard()
                    } else {
                        if let error = wallets.error {
                            Label(error, systemImage: "exclamationmark.circle.fill")
                                .foregroundStyle(Palette.danger).font(.subheadline.bold())
                        }
                        privyCard
                        if step == .start || !wallets.canOpenPrivy {
                            switch preferred?.chain {
                            case "bitcoin": bitcoin; solana; evm
                            case "solana": solana; bitcoin; evm
                            default: evm; solana; bitcoin
                            }
                        }
                        Label("Connecting never authorizes a deposit. Check the sending account, amount, address and fees in swap details.",
                              systemImage: "lock.shield.fill")
                            .font(.subheadline.weight(.medium)).foregroundStyle(Palette.muted)
                    }
                }
                .frame(maxWidth: 500).padding(.horizontal, 20).padding(.vertical, 14)
            }
            .background(Palette.cream)
            .navigationTitle("Wallets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.disabled(wallets.busy) }
        }
        .tint(Palette.ink)
        .onAppear { wallets.error = nil }
        .task { await wallets.restoreSavedPrivy() }
        .alert("Can't open \(wallets.unavailableWallet?.rawValue ?? "wallet")", isPresented: Binding(
            get: { wallets.unavailableWallet != nil },
            set: { if !$0 { wallets.unavailableWallet = nil } }
        ), presenting: wallets.unavailableWallet) { choice in
            if let url = choice.appStoreURL {
                Button("View in App Store") { openURL(url) }
            }
            if wallets.supportsRelay && (choice.nativeRelayEndpoint != nil || choice == .coinbase) {
                Button("Use WalletConnect QR") {
                    Task { await wallets.connect(choice.isBitcoin ? .bitcoinQR : .qr) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { choice in
            Text("Install or update \(choice.rawValue) on this iPhone. If it's already installed, check that it isn't hidden, open it once, then try again.")
        }
        .onChange(of: wallets.privySessionOnly) { _, signedIn in
            if signedIn { clearLogin() }
        }
        .interactiveDismissDisabled(wallets.busy)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func clearLogin() {
        email = ""
        code = ""
        step = .start
    }

    private func openPrivy() {
        Task {
            if await wallets.performPrivy(.open), wallets.privyAccounts == nil { step = .email }
        }
    }

    private var privyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: wallets.privyAccounts == nil ? "envelope.fill" : "checkmark.circle.fill")
                    .font(.title3).accessibilityHidden(true)
                Text(wallets.privyAccounts == nil ? "Privy wallet" : "Privy connected")
                    .font(.display(21)).accessibilityIdentifier("privy-title")
            }
            if !wallets.supportsPrivy {
                Text(PrivySettings.bundled.appID == nil
                     ? "Privy email sign-in isn't set up for this build. You can still use the wallets below."
                     : "Email sign-in needs a public mobile client ID from Privy. You can still use the wallets below.")
                    .accessibilityIdentifier("privy-unavailable")
                #if DEBUG || PRIVY_DEVICE_SETUP
                if PrivySettings.bundled.localKey != nil { LocalPrivySetup() }
                #endif
            } else if wallets.privyAccounts != nil {
                Text("Sign out to use an external Ethereum or Solana wallet. Your orders stay on this iPhone.")
            } else if !wallets.canOpenPrivy {
                Text("Disconnect your other Ethereum or Solana wallet below to use Privy. Bitcoin can stay connected.")
            } else if wallets.privySessionOnly {
                Text("You're signed in, but your Ethereum and Solana wallets aren't connected. Finish setup or sign out.")
                ActionButton(title: "Finish connecting", action: openPrivy)
            } else {
                switch step {
                case .start:
                    Text("Use an email code to open or create Ethereum and Solana wallets. This won't import another wallet.")
                    ActionButton(title: "Continue with Privy", action: openPrivy)
                    #if DEBUG || PRIVY_DEVICE_SETUP
                    if let key = PrivySettings.bundled.localKey, UserDefaults.standard.string(forKey: key) == nil {
                        Text("Test client selected. To change it before sign-in, quit and reopen Swapper.")
                            .font(.footnote).foregroundStyle(Palette.muted)
                    }
                    #endif
                case .email:
                    Text("Email address").font(.headline)
                    TextField("you@example.com", text: $email)
                        .keyboardType(.emailAddress).textContentType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().brutalField()
                        .accessibilityLabel("Email address").privacySensitive()
                    let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
                    let parts = address.split(separator: "@", omittingEmptySubsequences: false)
                    Button("Send email code") {
                        Task {
                            if await wallets.performPrivy(.send(address)) { email = address; step = .code }
                        }
                    }.buttonStyle(.brutal(fill: Palette.yellow))
                        .disabled(parts.count != 2 || parts.contains(where: \.isEmpty) || address.contains(where: \.isWhitespace) || address.count > 254)
                case .code:
                    Text("Enter the six-digit code sent to \(email).").privacySensitive()
                    SecureField("Email code", text: $code)
                        .textContentType(.oneTimeCode).keyboardType(.numberPad).brutalField()
                        .onChange(of: code) { _, value in code = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6)) }
                    Button("Verify and connect") {
                        let entered = code
                        code = ""
                        Task {
                            if await wallets.performPrivy(.verify(email, entered)) { clearLogin() }
                        }
                    }.buttonStyle(.brutal(fill: Palette.yellow)).disabled(code.count != 6)
                    Button("Resend code") {
                        code = ""
                        Task { await wallets.performPrivy(.send(email)) }
                    }.frame(minHeight: 44)
                }
                if step != .start {
                    Button("Back to wallets") {
                        clearLogin()
                        wallets.error = nil
                    }.frame(minHeight: 44)
                }
            }
            if wallets.privyAccounts != nil || wallets.privySessionOnly {
                Button("Sign out of Privy") {
                    Task { await wallets.performPrivy(.logout) }
                }.buttonStyle(.brutal())
            }
        }
        .font(.subheadline.weight(.semibold))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16).brutalCard(fill: Palette.mint, shadow: 4)
    }

    private var bitcoin: some View {
        VStack(alignment: .leading, spacing: 12) {
            Sticker(text: "BITCOIN", fill: Palette.orange)
            if let account = wallets.bitcoinAccount {
                connected(wallets.bitcoinName ?? "Bitcoin wallet", account: account)
                if wallets.supportsDiscovery {
                    Text("Portfolio can check up to 50 addresses shared by your wallet. mempool.space or Blockstream may link them. Swap and deposit checks still use the connected address only.")
                        .font(.footnote.weight(.medium))
                    if let group = wallets.portfolioAddresses {
                        Label("Addresses in Portfolio: \(group.addresses.count)", systemImage: "checkmark.circle")
                            .font(.subheadline.bold())
                        Button("Use connected address only") { wallets.forgetBitcoinAddresses() }
                            .frame(minHeight: 44).font(.subheadline.bold())
                    }
                    Button(wallets.portfolioAddresses == nil ? "Include wallet addresses" : "Refresh wallet addresses") {
                        Task { await wallets.discoverBitcoin() }
                    }.buttonStyle(.brutal(fill: Palette.cyan))
                }
            } else if wallets.supportsRelay {
                option(.bifrost, icon: "WalletBifrost")
                option(.bitcoinQR, icon: "WalletWalletConnect")
                Text("Connect one mainnet account for address reads. You'll approve payment access separately. You can also pay manually by QR.")
                    .font(.footnote.weight(.medium))
            } else {
                Text("Pay from your Bitcoin wallet with the QR code in swap details.").font(.subheadline)
            }
            if wallets.supportsRelay && !wallets.supportsDiscovery {
                Text("BTC checks use mempool.space or Blockstream for the connected address. Reconnect with a compatible wallet to include more addresses in Portfolio.")
                    .font(.footnote).foregroundStyle(Palette.muted)
            }
        }
    }

    private var solana: some View {
        VStack(alignment: .leading, spacing: 12) {
            Sticker(text: "SOLANA", fill: Palette.cyan)
            if let address = wallets.solanaAddress, let sol = AssetRegistry.asset(id: "solana.sol") {
                connected(wallets.privyAccounts != nil ? "Privy" : wallets.solana?.provider.rawValue ?? "Solana",
                          account: WalletAccount(native: sol, address: address))
            } else {
                option(.phantom, icon: "WalletPhantom")
                option(.solflare, icon: "WalletSolflare")
                option(.backpack, icon: "WalletBackpack")
            }
        }
    }

    @ViewBuilder private var evm: some View {
        if wallets.supportsRelay && wallets.evmName == nil {
            DisclosureGroup { quickStart } label: {
                Text("Existing Reown Wallet").font(.headline).frame(minHeight: 44)
            }
        }
        VStack(alignment: .leading, spacing: 10) {
            Sticker(text: "ETHEREUM & EVM", fill: Palette.yellow)
            let accounts = wallets.evmAccounts
            if let name = wallets.evmName, let account = accounts.first(where: { $0.id == (selectedChain ?? preferred?.chain) }) ?? accounts.first {
                connected(name, account: account, networks: accounts)
                if let preferred, EVMNetwork.all[preferred.chain] != nil, wallets.address(for: preferred) == nil {
                    Label("\(preferred.chainMeta.name) isn't approved. Disconnect and choose an account that supports it.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.bold()).foregroundStyle(Palette.danger)
                }
            } else {
                option(.coinbase, icon: "WalletCoinbase")
                if wallets.supportsRelay {
                    option(.metamask, icon: "WalletMetamask")
                    option(.rainbow, icon: "WalletRainbow")
                    option(.qr, icon: "WalletWalletConnect")
                } else {
                    Text("Other EVM wallets can send manually using the deposit address.")
                        .font(.subheadline).foregroundStyle(Palette.muted)
                }
            }
        }
    }

    private var quickStart: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Reown Wallet").font(.display(22))
                    Text("Sign in through your browser for Ethereum, Base and more.")
                        .font(.subheadline.weight(.semibold))
                }
                Spacer(minLength: 0)
                CoinArt().frame(width: 86, height: 60).accessibilityHidden(true)
            }
            Button { Task { await wallets.connect(.apple) } } label: {
                Label("Continue with Apple", systemImage: "apple.logo")
                    .font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(.black, in: RoundedRectangle(cornerRadius: 14))
            }
            Button { Task { await wallets.connect(.google) } } label: {
                HStack(spacing: 9) {
                    Image("GoogleSignIn").resizable().scaledToFit().frame(width: 20, height: 20)
                        .accessibilityHidden(true)
                    Text("Continue with Google").font(.headline)
                }
                .frame(maxWidth: .infinity, minHeight: 48)
                .brutalCard(fill: Palette.surface, radius: 14, shadow: 2)
            }
            Button { Task { await wallets.connect(.email) } } label: {
                Label("Continue with email", systemImage: "envelope.fill")
                    .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 4)
        .brutalCard(fill: Palette.yellow, radius: 22, shadow: 4)
    }

    private func connected(_ name: String, account: WalletAccount, networks: [WalletAccount] = []) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(name, systemImage: "checkmark.circle.fill").font(.display(20))
            let networkLabel = HStack {
                NetworkBadge(chainId: account.id).accessibilityHidden(true)
                Text(account.native.chainMeta.name).font(.headline)
                if networks.count > 1 { Image(systemName: "chevron.down") }
            }
            if networks.count > 1 {
                Menu {
                    ForEach(networks) { network in
                        Button(network.native.chainMeta.name) { selectedChain = network.id }
                    }
                } label: {
                    networkLabel.frame(minHeight: 44)
                }
                .accessibilityHint("Choose a network to view balances")
            } else { networkLabel }
            Text(account.address).font(.mono(14)).textSelection(.enabled)
            if hidden {
                Label("Balances hidden in Settings", systemImage: "eye.slash").font(.footnote.bold())
            } else {
                WalletBalances(assets: account.balanceAssets(preferred: preferred), owner: account.address)
                    .id("\(account.id):\(account.address)")
            }
            HStack {
                CopyButton(value: account.address)
                Spacer()
                if !wallets.usesPrivy(account.native) {
                    Button("Disconnect") {
                        wallets.disconnect(chain: account.id)
                        selectedChain = nil
                    }
                        .font(.subheadline.bold()).foregroundStyle(Palette.danger).frame(minHeight: 44)
                }
            }
        }
        .padding(16).brutalCard(fill: Palette.mint, shadow: 4)
    }

    private func option(_ choice: WalletChoice, icon: String) -> some View {
        Button {
            Task { await wallets.connect(choice) }
        } label: {
            HStack(spacing: 14) {
                Image(icon).resizable().scaledToFit().frame(width: 34, height: 34)
                    .background(choice == .solflare ? Palette.black : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.rawValue).font(.display(18))
                    if choice.isQR {
                        Text("Scan from another device").font(.footnote).foregroundStyle(Palette.muted)
                    }
                }
                Spacer()
                Image(systemName: choice.isQR ? "qrcode" : "arrow.up.right").font(.headline.bold())
            }
            .padding(.horizontal, 14).padding(.vertical, 9).brutalCard(fill: Palette.surface, radius: 16, shadow: 3)
        }
        .buttonStyle(.plain).accessibilityLabel(choice.rawValue)
        .accessibilityHint(choice.isQR ? "Scan from another device" : "Opens the app on this iPhone")
    }
}

#if DEBUG || PRIVY_DEVICE_SETUP
private struct LocalPrivySetup: View {
    @EnvironmentObject private var wallets: WalletStore
    @State private var expanded = false
    @State private var clientID = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { expanded.toggle() } label: {
                Label("Set up Privy on this iPhone", systemImage: expanded ? "chevron.up" : "chevron.down")
                    .frame(minHeight: 44)
            }.accessibilityIdentifier("privy-setup").accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if expanded {
                Text("Test build only. In Privy, open App settings > Basics > Domains and clients. Edit the Mobile client, add \(Bundle.main.bundleIdentifier ?? "this app") to Allowed app identifiers and save.")
                Text("Public mobile client ID").font(.headline)
                TextField("Paste client ID", text: $clientID)
                    .keyboardType(.asciiCapable).textInputAutocapitalization(.never).autocorrectionDisabled().brutalField()
                    .accessibilityLabel("Public mobile client ID")
                    .accessibilityIdentifier("privy-client-id")
                Text("Never enter a secret. The ID is saved on this iPhone only after you sign in.")
                    .font(.footnote).foregroundStyle(Palette.muted)
                Button("Use client ID") { wallets.useLocalPrivyClient(clientID) }
                    .buttonStyle(.brutal(fill: Palette.yellow))
                    .disabled(PrivySettings.bundled.withLocalClient(clientID).clientID == nil)
                    .accessibilityIdentifier("privy-use-client")
            }
        }
    }
}
#endif

private struct WalletBalances: View {
    let assets: [Asset]
    let owner: String
    @State private var expanded = false
    @State private var refresh = 0
    @State private var amounts: [String: String] = [:]

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            if expanded {
                VStack(spacing: 12) {
                    ForEach(assets) { asset in
                        HStack {
                            TokenBadge(asset: asset, size: 28).accessibilityHidden(true)
                            Text(asset.ticker).font(.headline)
                            Spacer()
                            if let amount = amounts[asset.id] {
                                Text(amount).font(.mono(14)).textSelection(.enabled)
                            } else {
                                ProgressView().accessibilityLabel("Fetching \(asset.ticker) balance")
                            }
                        }
                    }
                    Button { refresh += 1 } label: {
                        Label("Refresh balances", systemImage: "arrow.clockwise")
                            .font(.subheadline.bold()).frame(minHeight: 44)
                    }.disabled(amounts.count != assets.count)
                }
                .task(id: refresh) {
                    amounts = [:]
                    for asset in assets {
                        guard !Task.isCancelled else { return }
                        let balance = try? await ChainRPC.balance(asset, owner: owner)
                        guard !Task.isCancelled else { return }
                        amounts[asset.id] = balance?.amount ?? "Unavailable"
                    }
                }
            }
        } label: {
            Label("Balances", systemImage: "chart.pie.fill").font(.headline).frame(minHeight: 44)
        }
        .padding(.horizontal, 12).brutalCard(fill: Palette.surface, radius: 14, shadow: 2)
    }
}
