import SwiftUI

struct AddressBookView: View {
    @EnvironmentObject private var store: GameStore
    @Environment(\.dismiss) private var dismiss
    var network: String?
    var onSelect: ((String) -> Void)?
    @State private var editing: SavedAddress?
    @State private var removing: SavedAddress?

    var body: some View {
        let entries = store.contacts(on: network)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let network {
                    HStack {
                        NetworkBadge(chainId: network)
                        Text("\(AssetRegistry.chain(id: network).name) only").font(.headline)
                    }
                    Text("Choose an address to fill the field, then verify it in the review. Nothing is sent.")
                        .font(.subheadline)
                }
                if entries.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "person.crop.circle.badge.plus").font(.system(size: 44, weight: .bold))
                        Text("No saved addresses").font(.display(22))
                        Text("Save a trusted wallet for one network at a time. Don't save a temporary deposit address.")
                            .font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                    }.padding(22).frame(maxWidth: .infinity).brutalCard(fill: Palette.mint)
                }
                ActionButton(title: "Add address", symbol: "plus") {
                    editing = SavedAddress(id: UUID(), name: "", chain: network ?? "ethereum", address: "")
                }.accessibilityIdentifier("new-contact")
                ForEach(entries) { entry in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            NetworkBadge(chainId: entry.chain, size: 26)
                            Text(entry.name).font(.display(18))
                            Spacer()
                            Text(AssetRegistry.chain(id: entry.chain).name).font(.caption.bold())
                        }
                        Text(entry.address).font(.mono(14)).textSelection(.enabled).privacySensitive()
                        if let onSelect, entry.chain == network {
                            Button {
                                guard entry.isValid, store.contacts.contains(entry) else { return }
                                onSelect(entry.address)
                                dismiss()
                            } label: {
                                Label("Use this address", systemImage: "checkmark.circle.fill")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }.buttonStyle(.brutal(fill: Palette.cyan)).accessibilityLabel("Use \(entry.name)")
                        } else {
                            HStack {
                                CopyButton(value: entry.address)
                                Spacer()
                                Button("Edit") { editing = entry }.frame(minWidth: 44, minHeight: 44)
                                Button(role: .destructive) { removing = entry } label: {
                                    Image(systemName: "trash").frame(width: 44, height: 44)
                                }.foregroundStyle(Palette.danger).accessibilityLabel("Delete \(entry.name)")
                            }.font(.headline)
                        }
                    }.padding(16).brutalCard(fill: Palette.surface, shadow: 4)
                }
                Text("Stored on this device. A valid address doesn't prove who owns it.")
                    .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
            }.padding(20).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .background(Palette.cream)
        .navigationTitle("Address book").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { draft in ContactEditor(draft: draft, fixedNetwork: network != nil) }
        .confirmationDialog("Remove this address?", isPresented: Binding(get: { removing != nil },
            set: { if !$0 { removing = nil } }), presenting: removing) { entry in
            Button("Delete \(entry.name)", role: .destructive) { store.removeContact(entry.id) }
        }
    }
}

private struct ContactEditor: View {
    @EnvironmentObject private var store: GameStore
    @Environment(\.dismiss) private var dismiss
    let draft: SavedAddress
    let fixedNetwork: Bool
    @State private var name: String
    @State private var chain: String
    @State private var address: String
    @State private var confirming = false
    @FocusState private var focused: Bool

    init(draft: SavedAddress, fixedNetwork: Bool) {
        self.draft = draft
        self.fixedNetwork = fixedNetwork
        _name = State(initialValue: draft.name)
        _chain = State(initialValue: draft.chain)
        _address = State(initialValue: draft.address)
    }

    var body: some View {
        let network = AssetRegistry.chain(id: chain).name
        let entry = SavedAddress(id: draft.id, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                 chain: chain, address: address.trimmingCharacters(in: .whitespacesAndNewlines))
        let error = store.contactError(entry)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Network").font(.headline)
                    Menu {
                        ForEach(AssetRegistry.chains.values.sorted { $0.name < $1.name }, id: \.id) { item in
                            Button(item.name) {
                                if chain != item.id { chain = item.id; address = "" }
                            }
                        }
                    } label: {
                        HStack {
                            NetworkBadge(chainId: chain)
                            Text(network).font(.headline)
                            Spacer()
                            if !fixedNetwork { Image(systemName: "chevron.down") }
                        }.frame(minHeight: 44).padding(.horizontal, 12).brutalCard(fill: Palette.mint, shadow: 3)
                    }.disabled(fixedNetwork).accessibilityLabel("Network: \(network)")
                    Text("Name").font(.headline)
                    TextField("e.g. Savings", text: $name).brutalField().focused($focused)
                        .accessibilityLabel("Name").accessibilityIdentifier("contact-name")
                    Text("Wallet address").font(.headline)
                    TextField(AddressValidator.hint(chainId: chain), text: $address, axis: .vertical)
                        .autocorrectionDisabled().textInputAutocapitalization(.never).font(.mono(15))
                        .focused($focused).brutalField().accessibilityLabel("Wallet address").accessibilityIdentifier("contact-address")
                    if !entry.address.isEmpty && !AddressValidator.isValid(chainId: chain, address: entry.address) {
                        Text("Enter a valid \(network) wallet address.").font(.footnote.bold()).foregroundStyle(Palette.danger)
                    } else if name.count > 40 {
                        Text("Use 40 characters or fewer.").font(.footnote.bold()).foregroundStyle(Palette.danger)
                    } else if let error, !name.isEmpty, !address.isEmpty {
                        Text(error).font(.footnote.bold()).foregroundStyle(Palette.danger)
                    }
                    ActionButton(title: "Review address", symbol: "checkmark") { focused = false; confirming = true }
                        .disabled(error != nil)
                    Text("Only save a permanent wallet address you have verified on \(network).").font(.footnote)
                }.padding(20).frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively).background(Palette.cream)
            .navigationTitle(draft.name.isEmpty ? "Add address" : "Edit address").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .alert("Save on \(network)?", isPresented: $confirming) {
                Button("Save address") { if store.saveContact(entry) { dismiss() } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("\(entry.name)\n\(entry.address)\n\nCheck the entire address before saving.") }
        }.tint(Palette.ink)
    }
}
