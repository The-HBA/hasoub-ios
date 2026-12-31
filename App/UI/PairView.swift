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
        Screen(title: T("Pair with Hasoub"), back: { dismiss() }) {
            Panel {
                Note(T("In Hasoub open Settings > Phone setup and press \"Show pairing code\". Scan it with the camera, or copy its text and paste it below. The code holds your token: never share or photograph it."))
                if canScan {
                    Button(T("Scan the pairing code")) { scanning = true }.buttonStyle(RetroButton())
                }
            }
            Panel(title: T("Or paste the code's text")) {
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 120)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .modifier(RetroField())
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityLabel(T("Or paste the code's text"))
                Button(T("Paste")) { text = UIPasteboard.general.string ?? "" }.buttonStyle(RetroButton())
            }
            if let error { Warning(error) }
        } footer: {
            Button(T("Pair")) { pair(text) }
                .buttonStyle(RetroButton(primary: true))
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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

    private func pair(_ value: String) {
        do {
            try store.pair(with: value)
            text = ""
            dismiss()
        } catch let e as PairingError {
            error = Self.words(e)
        } catch {
            self.error = T("The pairing could not be saved in the Keychain.")
        }
    }

    static func words(_ error: PairingError) -> String {
        switch error {
        case .notJSON: return T("This is not a Hasoub pairing code.")
        case .unsupportedVersion(let v): return T("Pairing code version %@ is not supported by this app. Update the app.", String(v))
        case .missingField: return T("The pairing code is not complete. Show a new one in Hasoub.")
        case .badURL: return T("The address in the pairing code is not valid.")
        case .insecureURL: return T("The address must start with https:// (plain http is allowed only for a local network address).")
        case .reservedHeader(let h): return T("The pairing code sets the header %@, which the app sets itself.", h)
        case .badHeader(let h): return T("The header %@ in the pairing code has no text value.", h)
        case .notIngestPath: return T("The address must be Hasoub's ingest address, ending in /ingest.")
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
        scanner.navigationItem.title = T("Scan the pairing code")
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
