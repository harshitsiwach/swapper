import SwiftUI

private struct BrutalField: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.ink, lineWidth: 2.5))
    }
}

extension View {
    func brutalField() -> some View { modifier(BrutalField()) }
}

struct AssetPickerView: View {
    @ObservedObject var store: GameStore
    let title: String
    let selectedId: String
    var onSelect: (Asset) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query: String = ""
    @State private var chainFilter: String = "all"
    @State private var kindFilter: String = "all"
    @State private var favoritesOnly = false
    @State private var showCustom: Bool = false

    // Custom asset form
    @State private var cChain: String = "ethereum"
    @State private var cAsset: String = ""
    @State private var cTicker: String = ""
    @State private var cName: String = ""
    @State private var cKind: AssetKind = .token
    @State private var cDecimals: String = ""
    @State private var cAddress: String = ""
    @State private var formError: String?

    private var chainsPresent: [String] {
        let present = Set(store.allAssets.map { $0.chain })
        return AssetRegistry.chains.keys.filter { present.contains($0) }
            .sorted { (AssetRegistry.chains[$0]?.name ?? "") < (AssetRegistry.chains[$1]?.name ?? "") }
    }

    private var filtered: [Asset] {
        var list = AssetRegistry.search(query, in: store.allAssets)
        if chainFilter != "all" { list = list.filter { $0.chain == chainFilter } }
        if kindFilter != "all" { list = list.filter { $0.kind.rawValue == kindFilter } }
        if favoritesOnly { return list.filter { store.favorites.contains($0.id) } }
        return list
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        TextField("Search tokens and networks", text: $query)
                            .brutalField()
                            .accessibilityIdentifier("asset-search")
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button { favoritesOnly.toggle() } label: {
                            Image(systemName: favoritesOnly ? "star.fill" : "star")
                                .font(.headline).frame(width: 44, height: 44)
                                .brutalCard(fill: favoritesOnly ? Palette.yellow : .white, radius: 14, shadow: 3)
                        }.buttonStyle(.plain).accessibilityIdentifier("favorites-filter")
                            .accessibilityLabel(favoritesOnly ? "Show all tokens" : "Show favorite tokens")
                            .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
                    }

                    if !favoritesOnly, query.isEmpty, chainFilter == "all", kindFilter == "all", !store.favorites.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(store.allAssets.filter { store.favorites.contains($0.id) }) { asset in
                                    Button { onSelect(asset); dismiss() } label: {
                                        HStack(spacing: 6) {
                                            AssetBadge(asset: asset, size: 27)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(asset.ticker).font(.display(14))
                                                Text(asset.chainMeta.name).font(.caption2.bold())
                                            }
                                        }.padding(.horizontal, 10).frame(minHeight: 44)
                                            .brutalCard(fill: Palette.yellow, radius: 15, shadow: 2)
                                    }.buttonStyle(.plain).accessibilityIdentifier("quick-\(asset.id)")
                                }
                            }.padding(3)
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            chip("All chains", active: chainFilter == "all") {
                                chainFilter = "all"
                            }
                            ForEach(chainsPresent, id: \.self) { c in
                                chipWithBadge(AssetRegistry.chain(id: c).name, active: chainFilter == c, badge: {
                                    NetworkBadge(chainId: c, size: 18)
                                }) {
                                    chainFilter = c
                                }
                            }
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            kindChip("Everything", value: "all")
                            kindChip("Gas coins", value: "native")
                            kindChip("Stables", value: "stable")
                            kindChip("Tokens", value: "token")
                            kindChip("Vaults", value: "vault")
                            kindChip("Stocks", value: "stock")
                        }
                    }

                    if filtered.isEmpty {
                        Text(favoritesOnly && store.favorites.isEmpty ? "Tap the star by Search to see all tokens, then star a token to save it." :
                             "No matches. Try another token or change your network filter.")
                            .font(.body.weight(.semibold))
                            .foregroundColor(Palette.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                            ForEach(filtered) { asset in
                                Button {
                                    onSelect(asset)
                                    dismiss()
                                } label: {
                                    VStack(spacing: 6) {
                                        TokenBadge(asset: asset, size: 46)
                                        Text(asset.ticker)
                                            .font(.display(15))
                                            .foregroundColor(Palette.ink)
                                            .lineLimit(1)
                                        Text(asset.name)
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(Palette.muted)
                                            .lineLimit(1)
                                        HStack(spacing: 4) {
                                            NetworkBadge(chainId: asset.chain, size: 16)
                                            Text(AssetRegistry.chain(id: asset.chain).name)
                                                .font(.caption2.weight(.bold))
                                                .foregroundColor(Palette.ink)
                                        }
                                        Text(asset.id)
                                            .font(.mono(9, weight: .medium))
                                            .foregroundColor(Palette.muted)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .padding(.horizontal, 8)
                                    .background(asset.id == selectedId ? Palette.lime : Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Palette.ink, lineWidth: 3))
                                    .compositingGroup()
                                    .shadow(color: Palette.ink, radius: 0, x: 3, y: 3)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("asset-\(asset.id)")
                                .accessibilityLabel("\(asset.ticker), \(asset.name), on \(AssetRegistry.chain(id: asset.chain).name)")
                                .overlay(alignment: .topTrailing) {
                                    let favorite = store.favorites.contains(asset.id)
                                    Button { store.toggleFavorite(asset) } label: {
                                        Image(systemName: favorite ? "star.fill" : "star")
                                            .font(.system(size: 16, weight: .bold))
                                            .frame(width: 30, height: 30)
                                            .background(favorite ? Palette.yellow : Color.clear, in: Circle())
                                            .frame(width: 44, height: 44).contentShape(Rectangle())
                                    }.buttonStyle(.plain).accessibilityIdentifier("favorite-\(asset.id)")
                                        .accessibilityLabel("\(favorite ? "Unfavorite" : "Favorite") \(asset.ticker) on \(asset.chainMeta.name)")
                                        .accessibilityAddTraits(favorite ? .isSelected : [])
                                }
                            }
                        }
                    }

                    Button {
                        showCustom.toggle()
                    } label: {
                        Text(showCustom ? "Hide custom asset form" : "+ Add a custom asset")
                    }
                    .buttonStyle(.brutal(fill: Palette.purple, foreground: .white))

                    if showCustom {
                        customForm
                    }
                }
                .padding(18)
            }
            .background(Palette.cream)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private func chip(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundColor(Palette.ink)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(active ? Palette.yellow : Color.white)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Palette.ink, lineWidth: 2))
                .compositingGroup()
                .shadow(color: Palette.ink, radius: 0, x: active ? 2 : 0, y: active ? 2 : 0)
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func chipWithBadge<Extra: View>(_ label: String, active: Bool,
                                            @ViewBuilder badge: () -> Extra,
                                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                badge()
                Text(label)
            }
            .font(.system(size: 13, weight: .bold, design: .rounded))
            .foregroundColor(Palette.ink)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(active ? Palette.yellow : Color.white)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Palette.ink, lineWidth: 2))
            .compositingGroup()
            .shadow(color: Palette.ink, radius: 0, x: active ? 2 : 0, y: active ? 2 : 0)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func kindChip(_ label: String, value: String) -> some View {
        chip(label, active: kindFilter == value) { kindFilter = value }
    }

    private var customForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Enter a Rift ID, symbol or contract on the selected network. Custom assets use manual deposits only.")
                .font(.caption.weight(.semibold)).foregroundColor(Palette.muted)

            Picker("Chain", selection: $cChain) {
                ForEach(Array(AssetRegistry.chains.values).sorted { $0.name < $1.name }, id: \.id) { meta in
                    Text("\(meta.name) (\(meta.id))").tag(meta.id)
                }
            }
            .brutalField()

            TextField("Asset (symbol / address / full id)", text: $cAsset)
                .brutalField().textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("Ticker (display)", text: $cTicker)
                .brutalField().textInputAutocapitalization(.never)
            TextField("Name", text: $cName)
                .brutalField()
            Picker("Type", selection: $cKind) {
                Text("Token").tag(AssetKind.token)
                Text("Stablecoin").tag(AssetKind.stable)
                Text("Vault share").tag(AssetKind.vault)
                Text("Tokenized stock").tag(AssetKind.stock)
                Text("Native gas coin").tag(AssetKind.native)
            }
            .brutalField()
            TextField("Decimals (blank = unknown)", text: $cDecimals)
                .keyboardType(.numberPad).brutalField()
            TextField("Contract / mint (if asset was a symbol)", text: $cAddress)
                .brutalField().textInputAutocapitalization(.never).autocorrectionDisabled()

            if let formError {
                Text(formError).font(.footnote.weight(.bold)).foregroundColor(Color(hex: 0xB00020))
            }
            Text("Double-check the contract/mint before depositing — a wrong-address transfer cannot be undone.")
                .font(.caption.weight(.semibold)).foregroundColor(Color(hex: 0x9A4A00))

            Button("Add & select") { submitCustom() }
                .buttonStyle(.brutal(fill: Palette.yellow))
        }
        .padding(16)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(Palette.ink, style: StrokeStyle(lineWidth: 2.5, dash: [6, 5])))
    }

    private func submitCustom() {
        do {
            let asset = try buildCustomAsset()
            if let existing = AssetRegistry.asset(id: asset.id, in: store.allAssets) {
                onSelect(existing)
                dismiss()
                return
            }
            store.addCustomAsset(asset)
            onSelect(asset)
            dismiss()
        } catch {
            formError = error.localizedDescription
        }
    }

    private enum FormProblem: LocalizedError {
        case message(String)
        var errorDescription: String? {
            switch self { case .message(let m): return m }
        }
    }

    private func buildCustomAsset() throws -> Asset {
        let meta = AssetRegistry.chain(id: cChain)
        var assetPart = cAsset.trimmingCharacters(in: .whitespaces)
        guard !assetPart.isEmpty else { throw FormProblem.message("Enter the asset part (symbol or contract/mint address).") }
        if let parsed = AssetRegistry.parseAssetId(assetPart) {
            guard parsed.chain == cChain else {
                throw FormProblem.message("That id belongs to \(parsed.chain), not \(cChain).")
            }
            assetPart = parsed.asset
        }
        let isEVMAddress = AddressValidator.isEVMAddress(assetPart)
        let isSolanaMint = meta.type == .solana && assetPart.count >= 32 && assetPart.count <= 44
            && assetPart.allSatisfy { "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz".contains($0) }
        let addressLike = isEVMAddress || isSolanaMint
        let tickerRaw = cTicker.trimmingCharacters(in: .whitespaces)
        let ticker = (tickerRaw.isEmpty
            ? (addressLike ? String(assetPart.prefix(6)).uppercased() : assetPart.uppercased())
            : tickerRaw.uppercased())
        var decimals: Int?
        let decText = cDecimals.trimmingCharacters(in: .whitespaces)
        if !decText.isEmpty {
            guard let d = Int(decText), (0...18).contains(d) else {
                throw FormProblem.message("Decimals must be a whole number 0–18 (or blank).")
            }
            decimals = d
        }
        let address = addressLike ? assetPart : (cAddress.trimmingCharacters(in: .whitespaces).isEmpty ? nil : cAddress.trimmingCharacters(in: .whitespaces))
        return Asset(
            id: "\(cChain).\(assetPart)",
            chain: cChain,
            riftSymbol: assetPart,
            ticker: String(ticker.prefix(14)),
            name: cName.trimmingCharacters(in: .whitespaces).isEmpty ? ticker : cName.trimmingCharacters(in: .whitespaces),
            kind: cKind,
            decimals: decimals,
            address: address,
            custom: true
        )
    }
}
