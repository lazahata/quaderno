import Foundation
import Network

/// A Quaderno / Digital Paper device discovered on USB or local Wi-Fi.
public struct DiscoveredDevice: Identifiable, Sendable, Hashable {
    public enum TransportHint: String, Sendable, Hashable {
        case bonjour = "Bonjour"
        case usbHostname = "USB / mDNS"
        case manual = "Manual"
    }

    public let id: String
    public let name: String
    public let address: String
    public let registrationPort: Int
    public let serviceType: String?
    public let serialNumber: String?
    public let modelName: String?
    public let transport: TransportHint

    public init(
        id: String? = nil,
        name: String,
        address: String,
        registrationPort: Int = 8080,
        serviceType: String? = nil,
        serialNumber: String? = nil,
        modelName: String? = nil,
        transport: TransportHint
    ) {
        self.id = id ?? serialNumber ?? address
        self.name = name
        self.address = address
        self.registrationPort = registrationPort
        self.serviceType = serviceType
        self.serialNumber = serialNumber
        self.modelName = modelName
        self.transport = transport
    }
}

/// Discovers Quaderno A4 Gen 1 devices via Bonjour (`_dp_fujitsu._tcp`, `_digitalpaper._tcp`)
/// and well-known USB mDNS hostnames (`digitalpaper.local`, `Android.local`).
public final class BonjourDiscovery: @unchecked Sendable {
    public static let serviceTypes = [
        "_dp_fujitsu._tcp",
        "_digitalpaper._tcp",
        "_dp_readmoo._tcp",
    ]

    public static let wellKnownHostnames = [
        "digitalpaper.local",
        "Android.local",
    ]

    private let queue = DispatchQueue(label: "com.quaderno.manager.discovery")
    private var browsers: [NWBrowser] = []
    private var resolveTasks: [Task<Void, Never>] = []
    private var discoveredByKey: [String: DiscoveredDevice] = [:]
    private var onUpdate: (@Sendable ([DiscoveredDevice]) -> Void)?
    private let probeSession: URLSession

    public init(sessionConfiguration: URLSessionConfiguration = .ephemeral) {
        let config = sessionConfiguration
        config.timeoutIntervalForRequest = 3
        config.timeoutIntervalForResource = 5
        self.probeSession = URLSession(configuration: config)
    }

    /// Starts continuous Bonjour browsing and well-known USB hostname probing.
    public func start(onUpdate: @escaping @Sendable ([DiscoveredDevice]) -> Void) {
        stop()
        self.onUpdate = onUpdate

        for serviceType in Self.serviceTypes {
            let descriptor = NWBrowser.Descriptor.bonjour(type: serviceType, domain: "local.")
            let params = NWParameters.tcp
            params.includePeerToPeer = true
            let browser = NWBrowser(for: descriptor, using: params)

            browser.browseResultsChangedHandler = { [weak self] results, _ in
                self?.handleBrowseResults(results, serviceType: serviceType)
            }
            browser.start(queue: queue)
            browsers.append(browser)
        }

        // Also probe standard USB CDC/ECM hostnames immediately.
        for hostname in Self.wellKnownHostnames {
            let task = Task { [weak self] in
                guard let self else { return }
                if let info = try? await Self.probeRegistrationInfo(
                    host: hostname,
                    port: 8080,
                    session: self.probeSession
                ) {
                    let device = DiscoveredDevice(
                        name: info.modelName ?? "Quaderno (\(hostname))",
                        address: hostname,
                        registrationPort: 8080,
                        serialNumber: info.serialNumber,
                        modelName: info.modelName,
                        transport: .usbHostname
                    )
                    self.record(device)
                }
            }
            resolveTasks.append(task)
        }
    }

    public func stop() {
        queue.sync {
            for browser in browsers {
                browser.cancel()
            }
            browsers.removeAll()
            for task in resolveTasks {
                task.cancel()
            }
            resolveTasks.removeAll()
            discoveredByKey.removeAll()
            onUpdate = nil
        }
    }

    /// Queries `GET http://<host>:<port>/register/information` to verify reachability and read serial/model.
    public static func probeRegistrationInfo(
        host: String,
        port: Int = 8080,
        session: URLSession = .shared
    ) async throws -> DeviceRegistrationInfo {
        let formattedHost = QuadernoURLBuilder.formatHostForURL(host)
        guard let url = URL(string: "http://\(formattedHost):\(port)/register/information") else {
            throw QuadernoError.invalidAddress(host)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3.5
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw QuadernoError.networkError("Device at \(host) did not respond to /register/information")
        }
        return try JSONDecoder().decode(DeviceRegistrationInfo.self, from: data)
    }

    private func handleBrowseResults(_ results: Set<NWBrowser.Result>, serviceType: String) {
        for result in results {
            guard case .service(let name, _, _, _) = result.endpoint else { continue }
            let task = Task { [weak self] in
                guard let self else { return }
                guard let resolved = await Self.resolveEndpoint(result.endpoint) else { return }
                let info = try? await Self.probeRegistrationInfo(
                    host: resolved.host,
                    port: resolved.port,
                    session: self.probeSession
                )
                let device = DiscoveredDevice(
                    name: info?.modelName ?? name,
                    address: resolved.host,
                    registrationPort: resolved.port,
                    serviceType: serviceType,
                    serialNumber: info?.serialNumber,
                    modelName: info?.modelName,
                    transport: .bonjour
                )
                self.record(device)
            }
            resolveTasks.append(task)
        }
    }

    private func record(_ device: DiscoveredDevice) {
        queue.async { [weak self] in
            guard let self else { return }
            let key = device.serialNumber ?? device.address
            self.discoveredByKey[key] = device
            let snapshot = self.discoveredByKey.values.sorted {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            self.onUpdate?(snapshot)
        }
    }

    /// Resolves a Bonjour `NWEndpoint` to an IP address and port by starting a lightweight TCP connection.
    private static func resolveEndpoint(_ endpoint: NWEndpoint) async -> (host: String, port: Int)? {
        await withCheckedContinuation { continuation in
            let state = ResolverOnce()
            let conn = NWConnection(to: endpoint, using: .tcp)
            let resolveQueue = DispatchQueue(label: "com.quaderno.manager.resolve")

            resolveQueue.asyncAfter(deadline: .now() + 3.0) {
                if state.tryFinish() {
                    conn.cancel()
                    continuation.resume(returning: nil)
                }
            }

            conn.stateUpdateHandler = { newState in
                switch newState {
                case .ready:
                    if state.tryFinish() {
                        var result: (String, Int)?
                        if let remote = conn.currentPath?.remoteEndpoint,
                           case .hostPort(let host, let port) = remote {
                            let hostStr = Self.cleanHostString(host)
                            result = (hostStr, Int(port.rawValue))
                        }
                        conn.cancel()
                        continuation.resume(returning: result)
                    }
                case .failed, .cancelled:
                    if state.tryFinish() {
                        conn.cancel()
                        continuation.resume(returning: nil)
                    }
                default:
                    break
                }
            }
            conn.start(queue: resolveQueue)
        }
    }

    private static func cleanHostString(_ host: NWEndpoint.Host) -> String {
        switch host {
        case .ipv4(let addr):
            return "\(addr)"
        case .ipv6(let addr):
            return "\(addr)"
        case .name(let name, _):
            return name
        @unknown default:
            return "\(host)"
        }
    }
}

private final class ResolverOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false

    func tryFinish() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if finished { return false }
        finished = true
        return true
    }
}
