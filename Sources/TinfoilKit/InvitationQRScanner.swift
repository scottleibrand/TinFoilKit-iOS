import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import VisionKit

struct InvitationQRScanner: UIViewControllerRepresentable {
    let onResult: (Result<String, Error>) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onResult: onResult) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])])
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onResult = onResult
        if !scanner.isScanning {
            do { try scanner.startScanning() }
            catch {
                let coordinator = context.coordinator
                Task { @MainActor in coordinator.complete(.failure(error), scanner: scanner) }
            }
        }
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onResult: (Result<String, Error>) -> Void
        private var handled = false

        init(onResult: @escaping (Result<String, Error>) -> Void) { self.onResult = onResult }

        func complete(_ result: Result<String, Error>, scanner: DataScannerViewController) {
            guard !handled else { return }
            handled = true
            scanner.stopScanning()
            onResult(result)
        }

        func dataScanner(_ scanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            complete(.failure(error), scanner: scanner)
        }

        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            guard !handled else { return }
            for case let .barcode(barcode) in addedItems {
                guard let link = barcode.payloadStringValue else { continue }
                complete(.success(link), scanner: scanner)
                return
            }
        }
    }
}

enum InvitationQRImage {
    private static let context = CIContext()

    static func make(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let image = filter.outputImage else { return nil }
        return context.createCGImage(image, from: image.extent)
    }
}
