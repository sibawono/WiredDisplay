import Foundation
import Network

/// One WiredDisplay receiver discovered over Bonjour (`_wireddisplay._tcp`).
public struct BonjourPeer: Sendable, Equatable, Hashable {
    public let id: String
    public let name: String
    public let fingerprintPrefix: String?
    public let endpoint: NWEndpoint
    /// The direct Mac-iPad link (AWDL, as Sidecar uses) when Bonjour found
    /// the iPad on it: one hop through the air instead of two via the router.
    public let directInterface: NWInterface?

    public init(id: String, name: String, fingerprintPrefix: String?, endpoint: NWEndpoint,
                directInterface: NWInterface? = nil) {
        self.id = id
        self.name = name
        self.fingerprintPrefix = fingerprintPrefix
        self.endpoint = endpoint
        self.directInterface = directInterface
    }

    /// Direct peer-to-peer wireless interfaces between Apple devices: AWDL (`awdl0`, `llw0`)
    /// and Wi-Fi Aware / NAN (`nan0`). (`anri0` is USB-C RemoteXPC, not wireless.)
    public static func isDirect(_ interface: NWInterface) -> Bool {
        let n = interface.name
        return n.hasPrefix("awdl") || n.hasPrefix("llw") || n.hasPrefix("nan")
    }

    public func endpoint(via interface: NWInterface?) -> NWEndpoint {
        // A router-scoped Bonjour result must be resolved again on AWDL.
        guard case .service(let name, let type, let domain, _) = endpoint else { return endpoint }
        return .service(name: name, type: type, domain: domain, interface: interface)
    }
}

/// Discovers WiredDisplay iPad receivers on the local network via Bonjour.
public final class BonjourBrowser: @unchecked Sendable {
    private let queue = DispatchQueue(label: "wireddisplay.bonjour.browser", qos: .userInitiated)
    private let lock = NSLock()
    private var browser: NWBrowser?
    private var currentPeers: [BonjourPeer] = []
    private let onChange: @Sendable ([BonjourPeer]) -> Void

    public init(onChange: @escaping @Sendable ([BonjourPeer]) -> Void = { _ in }) {
        self.onChange = onChange
    }

    public var peers: [BonjourPeer] { lock.withLock { currentPeers } }

    public func start() {
        let shouldStart = lock.withLock { browser == nil }
        guard shouldStart else { return }
        let params = NWParameters()
        params.preferNoProxies = true
        params.includePeerToPeer = true // find the iPad on AWDL too (P1-156)
        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(type: TransportConstants.wifiServiceType, domain: nil)
        let nwBrowser = NWBrowser(for: descriptor, using: params)
        nwBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            var byID: [String: BonjourPeer] = [:]
            for result in results {
                guard case .service(let name, _, _, let endpointIface) = result.endpoint else { continue }
                var fpPrefix: String?
                if case .bonjour(let txt) = result.metadata {
                    fpPrefix = txt["id"]
                }
                let id = fpPrefix ?? name
                let direct = result.interfaces.first(where: BonjourPeer.isDirect)
                    ?? (endpointIface.flatMap { BonjourPeer.isDirect($0) ? $0 : nil })
                // A receiver may be reported on both paths. Keep its direct
                // interface even when the router result is enumerated last.
                if byID[id] == nil || direct != nil {
                    byID[id] = BonjourPeer(id: id, name: name, fingerprintPrefix: fpPrefix, endpoint: result.endpoint,
                                           directInterface: direct)
                }
            }
            var found = Array(byID.values)
            found.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            self.lock.withLock { self.currentPeers = found }
            self.onChange(found)
        }
        lock.withLock { browser = nwBrowser }
        nwBrowser.start(queue: queue)
    }

    public func stop() {
        let active = lock.withLock { () -> NWBrowser? in
            defer { browser = nil; currentPeers = [] }
            return browser
        }
        active?.cancel()
    }
}
