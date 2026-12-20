import Foundation

/// Finds the iPhone's remote-pairing (RSD) listener and opens the pairing
/// tunnel through LocalDevVPN.
///
/// iOS does not always keep RSD on 49152: `remotepairingd` takes the next
/// free port after 49152 when it restarts and advertises it over Bonjour as
/// `_remotepairing._tcp`. A fixed 49152 dial then answers `Connection
/// refused` even when LocalDevVPN is connected. This connector tries the
/// cached port, 49152, and every port the device advertises.
enum TunnelConnector {
    static let portKey = "oxide.tunnel.port"

    private static func cachedPort() -> UInt16? {
        let value = UserDefaults.standard.integer(forKey: portKey)
        guard value > 0, value <= Int(UInt16.max) else { return nil }
        return UInt16(value)
    }

    private static func storePort(_ port: UInt16) {
        UserDefaults.standard.set(Int(port), forKey: portKey)
        log("pairing: remembered RSD port \(port)", level: .info)
    }

    /// IPv4 addresses of the loopback tunnel LocalDevVPN creates (10.7.0.x).
    /// An empty list means LocalDevVPN is off: no port can answer then.
    static func localDevVPNAddresses() -> [String] {
        var results: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ptr = cursor {
            defer { cursor = ptr.pointee.ifa_next }
            let flags = Int32(ptr.pointee.ifa_flags)
            guard flags & IFF_UP != 0,
                  let addr = ptr.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let length = socklen_t(addr.pointee.sa_len)
            guard getnameinfo(
                addr,
                length,
                &host,
                socklen_t(host.count),
                nil,
                0,
                NI_NUMERICHOST
            ) == 0 else { continue }
            let ip = String(cString: host)
            if ip.hasPrefix("10.7.") || ip.hasPrefix("10.0.0.") {
                results.append(ip)
            }
        }
        return results
    }

    /// Ports the device advertises for `_remotepairing._tcp` on the local
    /// network. Browsing is short on purpose: a paired device advertises all
    /// the time, so a miss means the service is not there.
    static func discoverRSDPorts(timeout: TimeInterval = 1.6) -> [UInt16] {
        let collector = RSDPortCollector()
        return collector.collect(timeout: timeout)
    }

    static func connect(pairingPath: String) throws -> AirliftTunnel {
        let interfaces = localDevVPNAddresses()
        if interfaces.isEmpty {
            log(
                "pairing: no LocalDevVPN interface (no 10.7.x address on this iPhone)",
                level: .warning
            )
        } else {
            log(
                "pairing: LocalDevVPN interface \(interfaces.joined(separator: ", "))",
                level: .info
            )
        }

        var ports: [UInt16] = []
        if let cached = cachedPort() { ports.append(cached) }
        if !ports.contains(49152) { ports.append(49152) }
        let advertised = discoverRSDPorts()
        log(
            "pairing: advertised RSD ports "
                + (advertised.isEmpty ? "none" : advertised.map(String.init).joined(separator: ", ")),
            level: .info
        )
        for port in advertised where !ports.contains(port) {
            ports.append(port)
        }

        var lastError: Error = PatchServiceError.noAccess("no RSD port to try")
        for port in ports {
            do {
                let tunnel = try AirliftTunnel()
                do {
                    try tunnel.connect(pairingPath: pairingPath, port: port)
                } catch {
                    tunnel.close()
                    throw error
                }
                log("pairing: tunnel connected on port \(port)", level: .success)
                if port != 49152 { storePort(port) }
                return tunnel
            } catch {
                lastError = error
                let detail = (error as? PatchServiceError)?.errorDescription
                    ?? error.localizedDescription
                log("pairing: tunnel port \(port) failed — \(detail)", level: .info)
            }
        }

        let detail = (lastError as? PatchServiceError)?.errorDescription
            ?? lastError.localizedDescription
        let hint: String
        if interfaces.isEmpty {
            hint = "LocalDevVPN is off. Open LocalDevVPN, turn it on, then try again."
        } else {
            hint = " LocalDevVPN is on, but iOS has no remote-pairing listener on ports "
                + "\(ports.map(String.init).joined(separator: ", ")). "
                + "Keep Wi-Fi connected, turn Developer Mode on, reboot the iPhone, then try again."
        }
        throw PatchServiceError.noAccess(detail + "." + hint)
    }
}

private final class RSDPortCollector: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private var ports: [UInt16] = []
    private var browser: NetServiceBrowser?
    private var resolving: [NetService] = []

    func collect(timeout: TimeInterval) -> [UInt16] {
        let browser = NetServiceBrowser()
        browser.delegate = self
        self.browser = browser
        browser.searchForServices(ofType: "_remotepairing._tcp.", inDomain: "local.")
        RunLoop.current.run(until: Date().addingTimeInterval(timeout))
        browser.stop()
        for service in resolving {
            service.stop()
            service.remove(from: .current, forMode: .default)
            if service.port > 0 { append(UInt16(service.port)) }
        }
        return ports
    }

    func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didFind service: NetService,
        moreComing: Bool
    ) {
        if service.port > 0 {
            append(UInt16(service.port))
        }
        service.delegate = self
        service.schedule(in: .current, forMode: .default)
        resolving.append(service)
        service.resolve(withTimeout: 0.8)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        if sender.port > 0 {
            append(UInt16(sender.port))
        }
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        // The port from the browse record is already recorded.
    }

    private func append(_ port: UInt16) {
        if !ports.contains(port) {
            ports.append(port)
        }
    }
}
