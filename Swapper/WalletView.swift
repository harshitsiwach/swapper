import SwiftUI

struct WalletView: View {
    @AppStorage(Preferences.hideBalances) private var hidden = false
    @EnvironmentObject private var wallets: WalletStore
    @Environment(\.dismiss) private var dismiss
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
                                QRCodeView(value: uri)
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
                        if wallets.supportsPrivy { privyCard }
                        switch preferred?.chain {
                        case "bitcoin": bitcoin; solana; evm
                        case "solana": solana; bitcoin; evm
                        default: evm; solana; bitcoin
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
        .interactiveDismissDisabled(wallets.busy)
        .presentationDetents(wallets.supportsPrivy || wallets.supportsRelay || wallets.connected ? [.large] : [.fraction(0.68), .large])
        .presentationDragIndicator(.visible)
    }

    private var privyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if wallets.privyAccounts != nil {
                Label("Privy connected", systemImage: "checkmark.circle.fill").font(.display(20))
                Text("Sign out to disconnect both accounts. Your orders stay on this iPhone.")
                Button("Sign out of Privy") {
                    Task { await wallets.performPrivy(.logout) }
                }.buttonStyle(.brutal())
            } else if !wallets.canOpenPrivy {
                Text("Disconnect external EVM and Solana wallets first to use Privy.")
            } else {
                Text("One sign-in, two wallets").font(.display(21))
                switch step {
                case .start:
                    Text("Use an email code to open or create your EVM and Solana wallets. This won't import funds from another wallet.")
                    Button("Continue with Privy") {
                        Task {
                            if await wallets.performPrivy(.open), wallets.privyAccounts == nil { step = .email }
                        }
                    }.buttonStyle(.brutal(fill: Palette.yellow))
                case .email:
                    Text("Email address").font(.headline)
                    TextField("you@example.com", text: $email)
                        .keyboardType(.emailAddress).textContentType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().brutalField()
                    let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
                    Button("Send email code") {
                        Task {
                            if await wallets.performPrivy(.send(address)) { email = address; step = .code }
                        }
                    }.buttonStyle(.brutal(fill: Palette.yellow))
                        .disabled(!address.contains("@") || address.contains(where: \.isWhitespace) || address.count > 254)
                case .code:
                    Text("Enter the six-digit code sent to \(email).")
                    SecureField("Email code", text: $code)
                        .textContentType(.oneTimeCode).keyboardType(.numberPad).brutalField()
                        .onChange(of: code) { _, value in code = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6)) }
                    Button("Verify and connect") {
                        let entered = code
                        code = ""
                        Task {
                            if await wallets.performPrivy(.verify(email, entered)) { email = ""; step = .start }
                        }
                    }.buttonStyle(.brutal(fill: Palette.yellow)).disabled(code.count != 6)
                    Button("Resend code") {
                        code = ""
                        Task { await wallets.performPrivy(.send(email)) }
                    }.frame(minHeight: 44)
                }
                if step != .start {
                    Button("Back to wallets") {
                        code = ""
                        step = .start
                        wallets.error = nil
                    }.frame(minHeight: 44)
                }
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
            if wallets.supportsPrivy {
                DisclosureGroup("Existing Reown Wallet") { quickStart }.font(.headline)
            } else { quickStart }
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
                    Text("No wallet yet?").font(.system(.title2, design: .rounded, weight: .black))
                    Text("Sign in to Reown Wallet for Ethereum, Base and more.")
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
                .brutalCard(fill: .white, radius: 14, shadow: 2)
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
                    .background(choice == .solflare ? Palette.ink : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
                Text(choice.rawValue).font(.display(18))
                Spacer()
                Image(systemName: choice.isQR ? "qrcode" : "arrow.up.right").font(.headline.bold())
            }
            .padding(.horizontal, 14).padding(.vertical, 9).brutalCard(fill: .white, radius: 16, shadow: 3)
        }
        .buttonStyle(.plain).accessibilityLabel(choice.rawValue)
    }
}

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
        .padding(.horizontal, 12).brutalCard(fill: .white, radius: 14, shadow: 2)
    }
}
