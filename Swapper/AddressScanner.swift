import AVFoundation
import SwiftUI
import VisionKit

enum AddressQR {
    static func parse(_ raw: String, chain: String) -> String? {
        guard raw.utf8.count <= 160, !raw.contains(where: { $0.isWhitespace || "?#/%".contains($0) }) else { return nil }
        let parts = raw.components(separatedBy: ":")
        var address = raw
        if parts.count == 2 {
            address = parts[1]
            switch parts[0].lowercased() {
            case "bitcoin", "solana":
                guard parts[0].lowercased() == chain else { return nil }
            case "ethereum":
                guard let network = EVMNetwork.all[chain] else { return nil }
                let target = address.components(separatedBy: "@")
                guard target.count == 1 || (target.count == 2 && target[1] == String(network.id)) else { return nil }
                address = target[0]
            default: return nil
            }
        } else if parts.count != 1 { return nil }
        guard address != "So11111111111111111111111111111111111111112" else { return nil }
        return AddressValidator.isValid(chainId: chain, address: address) ? address : nil
    }
}

struct AddressScanner: View {
    let asset: Asset
    let use: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var ready = false
    @State private var input = ""
    @State private var issue: String?
    @State private var scanned: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label(asset.chainMeta.name, systemImage: "qrcode.viewfinder").font(.display(24))
                    if let scanned {
                        Text("Confirm this wallet can receive on \(asset.chainMeta.name). An address alone cannot prove the network.")
                        Text(scanned).font(.mono(15)).textSelection(.enabled).padding(14).brutalCard()
                        Button("Use address") { use(scanned); dismiss() }.buttonStyle(.brutal(fill: Palette.cyan))
                    } else if ready && issue == nil {
                        CameraReader(onValue: check, failed: { issue = "Camera unavailable. Paste the address instead." })
                            .frame(height: 280).clipShape(RoundedRectangle(cornerRadius: 20))
                    }
                    if let issue { Text(issue).foregroundStyle(Palette.danger).font(.subheadline.bold()) }
                    if scanned == nil {
                        Text("Address only. Payment requests with amounts, actions or links are not accepted.").font(.footnote)
                        TextField("Paste address or QR text", text: $input, axis: .vertical)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().brutalField()
                            .accessibilityIdentifier("qr-input")
                        Button("Check address") { check(input) }.buttonStyle(.brutal()).disabled(input.isEmpty)
                    }
                    if ready && (issue != nil || scanned != nil) {
                        Button("Scan again") { issue = nil; scanned = nil; input = "" }.buttonStyle(.brutal())
                    }
                }.padding(20)
            }.background(Palette.cream)
            .navigationTitle("Scan wallet").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() } }
            .task {
                guard DataScannerViewController.isSupported, await AVCaptureDevice.requestAccess(for: .video),
                      DataScannerViewController.isAvailable else {
                    issue = "Camera unavailable. Check camera permissions or paste the address."
                    return
                }
                ready = true
            }
        }.tint(Palette.ink)
    }

    private func check(_ text: String) {
        guard scanned == nil else { return }
        scanned = AddressQR.parse(text, chain: asset.chain)
        issue = scanned == nil ? "Not an address-only code for \(asset.chainMeta.name)." : nil
    }
}

private struct CameraReader: UIViewControllerRepresentable {
    let onValue: (String) -> Void
    let failed: () -> Void
    func makeCoordinator() -> Delegate { Delegate(self) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let camera = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                               recognizesMultipleItems: false, isHighlightingEnabled: true)
        camera.delegate = context.coordinator
        Task { @MainActor in
            do { try camera.startScanning() } catch { failed() }
        }
        return camera
    }
    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Delegate) {
        controller.stopScanning()
    }
    final class Delegate: NSObject, DataScannerViewControllerDelegate {
        let reader: CameraReader
        init(_ reader: CameraReader) { self.reader = reader }
        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard case .barcode(let code) = items.first, let text = code.payloadStringValue else { return }
            scanner.stopScanning()
            reader.onValue(text)
        }
        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            reader.failed()
        }
    }
}
