import SwiftUI
import VisionKit

struct QRScanner: UIViewControllerRepresentable {
    let completion: (Ticket?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])])
        scanner.delegate = context.coordinator
        Task { @MainActor in
            do { try scanner.startScanning() } catch { context.coordinator.done(nil) }
        }
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(
        _ controller: DataScannerViewController, coordinator: Coordinator
    ) {
        controller.stopScanning()
        controller.delegate = nil
    }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var callback: ((Ticket?) -> Void)?
        init(completion: @escaping (Ticket?) -> Void) { callback = completion }

        func done(_ ticket: Ticket?) {
            callback?(ticket)
            callback = nil
        }

        func dataScanner(
            _ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
            allItems: [RecognizedItem]
        ) {
            for case .barcode(let item) in addedItems {
                guard let qr = item.payloadStringValue,
                      let url = URL(string: qr),
                      let ticket = Ticket(invocationURL: url) else { continue }
                scanner.stopScanning()
                done(ticket)
                return
            }
        }
    }
}
