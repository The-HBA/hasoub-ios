import SwiftUI
import UIKit
import VisionKit
import HasoubCore

struct PairView: View {
    @EnvironmentObject var store: CaptureStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var error: String?
    @State private var scanning = false

    private var canScan: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("In hasoub open Settings > Phone setup and press \"Show pairing code\". Scan it with the camera, or copy its text and paste it below. The code holds your token: never share or photograph it.")
                        .font(.callout)
                }
                if canScan {
                    Section {
                        Button("Scan the pairing code") { scanning = true }
                    }
                }
                Section("Or paste the code's text") {
                    TextEditor(text: $text)
                        .frame(minHeight: 120)
                        .font(.system(.footnote, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("Paste") { text = UIPasteboard.general.string ?? "" }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Pair with hasoub")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Pair") { pair(text) }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .fullScreenCover(isPresented: $scanning) {
                ScannerView { payload in
                    scanning = false
                    text = payload
                    pair(payload)
                } onCancel: {
                    scanning = false
                }
                .ignoresSafeArea()
            }
        }
    }

    private func pair(_ value: String) {
        do {
            try store.pair(with: value)
            text = ""
            dismiss()
        } catch let e as PairingError {
            error = e.description
        } catch {
            self.error = "\(error)"
        }
    }
}

/// A full-screen QR scanner (VisionKit). Returns the first QR code's text.
struct ScannerView: UIViewControllerRepresentable {
    var onCode: (String) -> Void
    var onCancel: () -> Void

    func makeUIViewController(context: Context) -> UINavigationController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                qualityLevel: .balanced,
                                                isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        scanner.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { _ in onCancel() })
        scanner.navigationItem.title = "Scan the pairing code"
        try? scanner.startScanning()
        return UINavigationController(rootViewController: scanner)
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        private var done = false
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for item in items {
                if case .barcode(let code) = item, let value = code.payloadStringValue {
                    done = true
                    scanner.stopScanning()
                    onCode(value)
                    return
                }
            }
        }
    }
}
