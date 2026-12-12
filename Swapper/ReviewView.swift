import SwiftUI

/// Final confirmation before POST /order binds the quote to addresses.
/// Nothing is sent on-chain here — order creation only reserves a deposit
/// address. The irreversible step (sending the deposit) happens afterwards
/// in DepositView with its own review copy.
struct ReviewView: View {
    @ObservedObject var viewModel: SwapViewModel
    var onCreated: (LocalOrder) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var toAddress: String = ""
    @State private var refundAddress: String = ""
    @State private var touched: Bool = false
    @State private var creating: Bool = false
    @State private var error: RiftError?

    private var fromAsset: Asset? { viewModel.fromAsset }
    private var toAsset: Asset? { viewModel.toAsset }

    private var toValid: Bool {
        guard let toAsset else { return false }
        return AddressValidator.isValid(chainId: toAsset.chain, address: toAddress)
    }

    private var refundValid: Bool {
        let trimmed = refundAddress.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return true }
        guard let fromAsset else { return false }
        return AddressValidator.isValid(chainId: fromAsset.chain, address: trimmed)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    summary
                    fields
                    if let error {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(error.friendlyTitle.uppercased()).font(.display(13))
                            Text(error.friendlyMessage).font(.body.weight(.semibold))
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(hex: 0xFFE3E3))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.ink, lineWidth: 3))
                    }
                    Text("Creating the order reserves a fresh deposit address and binds this quote to it (10-minute quote window). No funds move yet — you'll review once more before sending the deposit.")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Palette.muted)
                    HStack(spacing: 12) {
                        Button("Not yet") { dismiss() }
                            .buttonStyle(.brutal())
                        Button {
                            submit()
                        } label: {
                            if creating {
                                ProgressView().tint(Palette.ink)
                                Text("Creating order…")
                            } else {
                                Text("Create order →")
                            }
                        }
                        .buttonStyle(.brutal(fill: Palette.yellow))
                        .disabled(!(toValid && refundValid) || creating)
                        .opacity((toValid && refundValid && !creating) ? 1 : 0.55)
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(18)
            }
            .background(Palette.cream)
            .navigationTitle("Confirm the quest")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private var summary: some View {
        HStack(alignment: .center, spacing: 10) {
            if let fromAsset {
                TokenBadge(asset: fromAsset, size: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Amounts.formatted(viewModel.quote?.amountIn ?? viewModel.amount, maxFrac: 8)) \(fromAsset.ticker)")
                        .font(.mono(15))
                    HStack(spacing: 4) {
                        NetworkBadge(chainId: fromAsset.chain, size: 16)
                        Text("\(fromAsset.chainMeta.name) · you send").font(.caption.weight(.bold)).foregroundColor(Palette.muted)
                    }
                }
            }
            Spacer()
            Text("→").font(.display(22)).foregroundColor(Palette.pink)
            Spacer()
            if let toAsset {
                TokenBadge(asset: toAsset, size: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text("≈ \(Amounts.formatted(viewModel.quote?.estimatedAmountOut, maxFrac: 8)) \(toAsset.ticker)")
                        .font(.mono(15))
                    HStack(spacing: 4) {
                        NetworkBadge(chainId: toAsset.chain, size: 16)
                        Text("\(toAsset.chainMeta.name) · you receive").font(.caption.weight(.bold)).foregroundColor(Palette.muted)
                    }
                }
            }
        }
        .padding(14)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Palette.ink, lineWidth: 3))
        .shadow(color: Palette.ink, radius: 0, x: 4, y: 4)
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let toAsset {
                Text("Destination address — on \(toAsset.chainMeta.name)")
                    .font(.body.weight(.bold))
                Text("\(AddressValidator.hint(chainId: toAsset.chain)). Rift delivers to exactly this address; transfers can't be reversed.")
                    .font(.caption.weight(.semibold)).foregroundColor(Palette.muted)
                TextField(AddressValidator.hint(chainId: toAsset.chain), text: $toAddress)
                    .font(.mono(14, weight: .semibold))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background((touched && !toValid) ? Color(hex: 0xFFF1F1) : Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke((touched && !toValid) ? Palette.red : Palette.ink, lineWidth: 3))
                if touched && !toValid {
                    Text("That doesn't look like a valid \(toAsset.chainMeta.name) destination address.")
                        .font(.footnote.weight(.bold)).foregroundColor(Color(hex: 0xB00020))
                }
            }

            if let fromAsset {
                Text("Refund address — on \(fromAsset.chainMeta.name) (optional)")
                    .font(.body.weight(.bold))
                    .padding(.top, 8)
                Text("Where funds return if the route fails. Blank = back to whoever sent the deposit\(fromAsset.chain == "bitcoin" ? " (dangerous from exchanges — set this explicitly!)" : "").")
                    .font(.caption.weight(.semibold)).foregroundColor(Palette.muted)
                TextField(AddressValidator.hint(chainId: fromAsset.chain), text: $refundAddress)
                    .font(.mono(14, weight: .semibold))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background((touched && !refundValid) ? Color(hex: 0xFFF1F1) : Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke((touched && !refundValid) ? Palette.red : Palette.ink, lineWidth: 3))
                if touched && !refundValid {
                    Text("Refund addresses must be on \(fromAsset.chainMeta.name).")
                        .font(.footnote.weight(.bold)).foregroundColor(Color(hex: 0xB00020))
                }
            }
        }
    }

    private func submit() {
        touched = true
        guard toValid, refundValid, !creating else { return }
        creating = true
        error = nil
        let dest = toAddress.trimmingCharacters(in: .whitespaces)
        let refund = refundAddress.trimmingCharacters(in: .whitespaces)
        Task {
            do {
                let local = try await viewModel.createOrder(
                    toAddress: dest,
                    refundAddress: refund.isEmpty ? nil : refund
                )
                creating = false
                dismiss()
                onCreated(local)
            } catch let err as RiftError {
                creating = false
                error = err
                if err.status == 410 {
                    viewModel.quote = nil
                }
            } catch {
                creating = false
                self.error = .network(error.localizedDescription)
            }
        }
    }
}
