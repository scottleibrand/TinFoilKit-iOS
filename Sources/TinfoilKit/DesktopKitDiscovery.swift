import Combine
import Darwin
import dnssd
import Foundation
import Network

@MainActor
final class DesktopKitDiscovery: ObservableObject {
    static let serviceType = "_tinfoilkit._tcp"
    private static let domain = "local."

    enum State: Equatable { case idle, starting, browsing, waiting, permissionDenied, failed }

    struct Kit: Identifiable, Hashable, Sendable {
        let id: String
        let name: String
        fileprivate let serviceName: String
        fileprivate let interfaces: [UInt32]
    }

    @Published private(set) var state = State.idle
    @Published private(set) var kits: [Kit] = []
    private var browser: NWBrowser?
    private var generation: UUID?
    private var resolver: DesktopKitAddressResolution?

    deinit { browser?.cancel() }

    func start() {
        guard browser == nil else { return }
        let generation = UUID()
        self.generation = generation
        state = .starting
        let parameters = NWParameters.tcp
        parameters.prohibitedInterfaceTypes = [.cellular, .loopback, .other]
        let browser = NWBrowser(for: .bonjour(type: Self.serviceType, domain: Self.domain), using: parameters)
        browser.stateUpdateHandler = { [weak self] update in
            MainActor.assumeIsolated { self?.handle(update, for: generation) }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated {
                guard let self, self.generation == generation else { return }
                self.kits = Self.kits(from: results)
            }
        }
        self.browser = browser
        browser.start(queue: .main)
    }

    func stop() { close(.idle) }

    func resolve(_ kit: Kit) async throws -> URL {
        guard let run = generation, state == .browsing,
              let current = kits.first(where: { $0.id == kit.id }), resolver == nil else {
            throw DiscoveryError.unavailable
        }
        let resolution = DesktopKitAddressResolution()
        resolver = resolution
        defer { resolver = nil }
        for interface in current.interfaces {
            do {
                return try await resolution.resolve(current.serviceName, interface: interface,
                                                    type: Self.serviceType, domain: Self.domain)
            } catch {
                try Task.checkCancellation()
                guard generation == run, state == .browsing else { throw CancellationError() }
                if error is CancellationError { throw error }
            }
        }
        throw DiscoveryError.noLocalAddress
    }

    private func close(_ next: State) {
        generation = nil
        browser?.cancel()
        browser = nil
        resolver?.cancel()
        kits = []
        state = next
    }

    private func handle(_ update: NWBrowser.State, for generation: UUID) {
        guard generation == self.generation else { return }
        switch update {
        case .ready: state = .browsing
        case let .waiting(error):
            resolver?.cancel()
            kits = []
            state = Self.isPolicyDenied(error) ? .permissionDenied : .waiting
        case let .failed(error): close(Self.isPolicyDenied(error) ? .permissionDenied : .failed)
        case .cancelled: close(.idle)
        default: break
        }
    }

    private static func isPolicyDenied(_ error: NWError) -> Bool {
        if case let .dns(code) = error { return code == kDNSServiceErr_PolicyDenied }
        return false
    }

    private static func kits(from results: Set<NWBrowser.Result>) -> [Kit] {
        var services: [String: Set<UInt32>] = [:]
        for result in results {
            guard case let .service(name, type, domain, interface) = result.endpoint,
                  type == Self.serviceType, domain.lowercased() == Self.domain,
                  !name.isEmpty, name.utf8.count <= 255, !name.utf8.contains(0) else { continue }
            let available = interface.map { [$0] } ?? result.interfaces
            let indexes = available.compactMap { interface -> UInt32? in
                let type = interface.type
                guard type == .wifi || type == .wiredEthernet else { return nil }
                return UInt32(exactly: interface.index)
            }.filter { $0 != 0 }
            guard !indexes.isEmpty else { continue }
            services[name, default: []].formUnion(indexes)
        }
        let kits = services.map { name, indexes in
            Kit(id: name, name: displayName(name), serviceName: name, interfaces: Array(indexes.sorted().prefix(3)))
        }
        return Array(kits.sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }.prefix(32))
    }

    static func displayName(_ name: String) -> String {
        let safe = name.unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: false
            default: true
            }
        }
        let display = String(String.UnicodeScalarView(safe)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return display.isEmpty ? "Unnamed kit" : String(display.prefix(63))
    }

    static func localOrigin(address: UInt32, port: UInt16) -> URL? {
        let first = address >> 24
        let second = (address >> 16) & 255
        let local = first == 10 || (first == 172 && (16...31).contains(second))
            || (first == 192 && second == 168) || (first == 169 && second == 254)
            || (first == 100 && (64...127).contains(second))
        guard port > 0, local else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "\(first).\(second).\((address >> 8) & 255).\(address & 255)"
        components.port = Int(port)
        return components.url
    }

    enum DiscoveryError: LocalizedError {
        case unavailable, noLocalAddress

        var errorDescription: String? {
            switch self {
            case .unavailable: "That desktop kit is no longer listed. Find it again or use its invitation link directly."
            case .noLocalAddress: "Couldn’t find a local address for this desktop kit. Check that sharing is on and both devices are on the same network."
            }
        }
    }
}

/// Resolves a selected Bonjour service without opening a connection. Both DNS-SD requests and
/// their cancellation run on the main queue, so the callback context remains valid until deallocation.
@MainActor
private final class DesktopKitAddressResolution {
    private var reference: DNSServiceRef?
    private var timeout: Task<Void, Never>?
    private var result: CheckedContinuation<URL, Error>?
    private var interface: UInt32 = 0
    private var resolvedPort: UInt16 = 0

    func resolve(_ name: String, interface: UInt32, type: String, domain: String) async throws -> URL {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { result in
                self.result = result
                self.interface = interface
                let status = DNSServiceResolve(&reference, 0, interface, name, type, domain, Self.serviceReply,
                                               Unmanaged.passUnretained(self).toOpaque())
                schedule(status)
                guard self.result != nil else { return }
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(4)) }
                    catch { return }
                    self?.finish(.failure(DesktopKitDiscovery.DiscoveryError.noLocalAddress))
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancel() }
        }
    }

    func cancel() { finish(.failure(CancellationError())) }

    private static let serviceReply: DNSServiceResolveReply = { _, _, interface, error, _, host, port, _, _, context in
        guard let context else { return }
        MainActor.assumeIsolated {
            let resolution = Unmanaged<DesktopKitAddressResolution>.fromOpaque(context).takeUnretainedValue()
            guard error == kDNSServiceErr_NoError, let host else {
                resolution.finish(.failure(DesktopKitDiscovery.DiscoveryError.noLocalAddress))
                return
            }
            resolution.resolveHost(String(cString: host), interface: interface, port: UInt16(bigEndian: port))
        }
    }

    private func resolveHost(_ host: String, interface: UInt32, port: UInt16) {
        releaseReference()
        // A unicast DNS name supplied by an mDNS advertisement would leak this lookup outside the LAN.
        guard host.lowercased().hasSuffix(".local."), interface == self.interface, port != 0 else {
            finish(.failure(DesktopKitDiscovery.DiscoveryError.noLocalAddress))
            return
        }
        let status = DNSServiceGetAddrInfo(&reference, 0, interface, UInt32(kDNSServiceProtocol_IPv4), host,
                                           Self.addressReply, Unmanaged.passUnretained(self).toOpaque())
        resolvedPort = port
        schedule(status)
    }

    private static let addressReply: DNSServiceGetAddrInfoReply = { _, flags, interface, error, _, address, _, context in
        guard let context else { return }
        MainActor.assumeIsolated {
            let resolution = Unmanaged<DesktopKitAddressResolution>.fromOpaque(context).takeUnretainedValue()
            guard error == kDNSServiceErr_NoError else {
                resolution.finish(.failure(DesktopKitDiscovery.DiscoveryError.noLocalAddress))
                return
            }
            guard interface == resolution.interface, flags & UInt32(kDNSServiceFlagsAdd) != 0, let address,
                  address.pointee.sa_family == AF_INET, Int(address.pointee.sa_len) >= MemoryLayout<sockaddr_in>.size else { return }
            let ip = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            if let url = DesktopKitDiscovery.localOrigin(address: UInt32(bigEndian: ip), port: resolution.resolvedPort) {
                resolution.finish(.success(url))
            }
        }
    }

    private func schedule(_ status: DNSServiceErrorType) {
        guard status == kDNSServiceErr_NoError, let reference,
              DNSServiceSetDispatchQueue(reference, .main) == kDNSServiceErr_NoError else {
            finish(.failure(DesktopKitDiscovery.DiscoveryError.noLocalAddress))
            return
        }
    }

    private func releaseReference() {
        if let reference { DNSServiceRefDeallocate(reference) }
        reference = nil
    }

    private func finish(_ outcome: Result<URL, Error>) {
        timeout?.cancel()
        timeout = nil
        releaseReference()
        let continuation = result
        result = nil
        continuation?.resume(with: outcome)
    }
}
