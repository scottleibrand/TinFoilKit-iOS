import SafariServices
import SwiftUI
import VisionKit
import ZIMArchive

struct DesktopKitView: View {
    let library: InstalledLibrary
    let home: HouseholdPlace?
    let onImport: () async -> Void
    @AppStorage("lastOfflineMapPosition") private var lastMapPosition = ""
    @State private var kit: DesktopKitConnection?
    @State private var catalog: DesktopKitConnection.Catalog?
    @State private var operation: Task<Void, Never>?
    @State private var progress: Double?
    @State private var message: String?
    @State private var showingScanner = false
    @State private var address = ""
    @State private var connection: DesktopConnection?
    @State private var invalidAddress = false
    @State private var choosingMapArea: DesktopKitConnection.Part?
    @State private var transferID: UUID?

    var body: some View {
        Form {
            Section {
                TextField("Desktop invitation link", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .privacySensitive()
                Button("Connect and copy files", action: connect)
                    .disabled(operation != nil || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    Button("Scan invitation QR code", systemImage: "qrcode.viewfinder") { showingScanner = true }
                        .disabled(operation != nil)
                }
                Button("Open desktop kit") {
                    if let url = Self.localURL(from: address) {
                        connection = DesktopConnection(url: url)
                    } else {
                        invalidAddress = true
                    }
                }
                .disabled(operation != nil || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } footer: {
                Text("On the computer running Tinfoil Kit, open Share with family. Scan its QR code or paste its invitation link while connected to the same Wi-Fi.")
            }
            if let catalog {
                Section(catalog.name) {
                    ForEach(catalog.books, id: \.id) { part in
                        ForEach(part.files, id: \.path) { asset in
                            copyButton(part.title, asset: asset)
                        }
                    }
                    if let map = catalog.map {
                        ForEach(map.files, id: \.path) { asset in
                            copyButton("Copy desktop basemap", asset: asset)
                        }
                        if !map.mapAreas.isEmpty {
                            Button("Choose a smaller map area", systemImage: "map") { choosingMapArea = map }
                                .disabled(operation != nil)
                        }
                    }
                }
            }
            if operation != nil {
                Section {
                    if let progress { ProgressView("Copying file", value: progress) }
                    else { ProgressView() }
                    Button("Cancel", role: .cancel) { operation?.cancel() }
                }
            }
            if let message { Text(message) }
        }
        .navigationTitle("Desktop kit")
        .alert("Check the invitation link", isPresented: $invalidAddress) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Enter a Tinfoil Kit link for a private home-network address.")
        }
        .sheet(isPresented: $showingScanner) {
            NavigationStack {
                DesktopInvitationScanner { result in
                    showingScanner = false
                    switch result {
                    case let .success(link):
                        address = link
                        connect()
                    case .failure:
                        message = "The camera couldn’t scan the invitation. Paste the link to connect."
                    }
                }
                .ignoresSafeArea()
                .navigationTitle("Scan desktop invitation")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showingScanner = false }
                    }
                }
            }
        }
        .onDisappear { operation?.cancel() }
        .sheet(item: $connection) { connection in
            DesktopBrowser(url: connection.url)
                .ignoresSafeArea()
        }
        .sheet(item: $choosingMapArea) { part in
            DesktopMapAreaPicker(areas: part.mapAreas, home: home?.coordinate,
                                 initialCoordinate: MapPosition(lastMapPosition)?.coordinate) { bounds, name in
                copyArea(part, bounds: bounds, name: name)
            }
        }
    }

    private func connect() {
        guard operation == nil else { return }
        let link = address
        kit = nil
        catalog = nil
        message = nil
        operation = Task {
            defer { operation = nil }
            do {
                let connection = try await DesktopKitConnection.pair(link: link)
                let files = try await connection.catalog()
                try Task.checkCancellation()
                kit = connection
                catalog = files
                address = ""
            } catch is CancellationError {
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func copyButton(_ title: String, asset: DesktopKitConnection.Asset) -> some View {
        Button {
            copy(asset)
        } label: {
            LabeledContent(title, value: asset.bytes.formatted(.byteCount(style: .file)))
        }
        .disabled(operation != nil)
    }

    private func copy(_ asset: DesktopKitConnection.Asset) {
        guard let kit else { return }
        startCopy(asset: asset) { directory, progress in
            let file = directory.appendingPathComponent(asset.filename)
            try await kit.download(asset, to: file) { received, total in
                if total > 0 { progress(Double(received) / Double(total)) }
            }
            return file
        }
    }

    private func copyArea(_ part: DesktopKitConnection.Part, bounds: RoutingPack.Bounds, name: String) {
        guard let kit else { return }
        let title = name.replacingOccurrences(of: "/", with: "-")
        startCopy(mapArea: true) { directory, progress in
            let file = directory.appendingPathComponent(title + ".pmtiles")
            try await kit.copyMapArea(part, bounds: bounds, to: file, progress: progress)
            return file
        }
    }

    private func startCopy(
        mapArea: Bool = false,
        asset: DesktopKitConnection.Asset? = nil,
        retrieve: @escaping (URL, @escaping @Sendable (Double) -> Void) async throws -> URL
    ) {
        guard operation == nil else { return }
        message = nil
        progress = 0
        let id = UUID()
        transferID = id
        operation = Task {
            defer {
                operation = nil
                progress = nil
                transferID = nil
            }
            let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
                let file = try await retrieve(directory) { fraction in
                    Task { @MainActor in
                        if transferID == id, let current = progress { progress = max(current, fraction) }
                    }
                }
                try Task.checkCancellation()
                if file.pathExtension == "pmtiles" {
                    let map = try await MapStorage().importMap(from: file, movingSource: true)
                    if mapArea {
                        let span = max(map.maxLongitude - map.minLongitude, map.maxLatitude - map.minLatitude)
                        let zoom = min(Double(map.maxZoom), max(0, log2(180 / span)))
                        lastMapPosition = MapPosition(coordinate: map.center, zoom: zoom).encoded
                    }
                    NotificationCenter.default.post(name: .desktopBasemapImported, object: nil)
                    message = mapArea ? "Selected area added to Map." : "Basemap added to Map."
                } else {
                    try await importBook(file, asset: asset)
                }
            } catch where Task.isCancelled {
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func importBook(_ file: URL, asset: DesktopKitConnection.Asset?) async throws {
        if let asset, let pack = PackCatalog.entries.map(\.pack).first(where: {
            $0.sha256 == asset.sha256 && $0.sizeEstimate == asset.bytes
        }) {
            _ = try await library.installDownloadedPublishedPack(pack, from: file)
        } else {
            _ = try await library.importDownloadedArchive(from: file)
        }
        await onImport()
        message = "Book added to Library."
    }

    private static func localURL(from address: String) -> URL? {
        guard let parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host?.lowercased(), parts.user == nil, parts.password == nil else { return nil }
        let components = host.split(separator: ".", omittingEmptySubsequences: false)
        let octets = components.compactMap { UInt8($0) }
        let privateIP = components.count == 4 && octets.count == 4 && (
            octets[0] == 10
            || (octets[0] == 172 && (16...31).contains(octets[1]))
            || (octets[0] == 192 && octets[1] == 168)
            || (octets[0] == 169 && octets[1] == 254)
            || (octets[0] == 100 && (64...127).contains(octets[1]))
        )
        let localName = [".local", ".lan", ".home", ".internal", ".home.arpa"].contains { host.hasSuffix($0) }
        return privateIP || localName ? parts.url : nil
    }

    private struct DesktopConnection: Identifiable {
        let id = UUID()
        let url: URL
    }
}

private struct DesktopBrowser: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}


extension Notification.Name {
    static let desktopBasemapImported = Notification.Name("desktopBasemapImported")
}

private struct DesktopInvitationScanner: UIViewControllerRepresentable {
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
