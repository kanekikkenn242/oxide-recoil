import Foundation

/// Finds the iPhone's remote-pairing (RSD) listener and opens the pairing
/// tunnel.
///
/// Two device conditions make the default `10.7.0.1:49152` dial fail with
/// `Connection refused` even when LocalDevVPN is connected:
/// 1. `remotepairingd` moves off 49152 after it restarts (ephemeral port).
/// 2. LocalDevVPN 1.3.0+ defaults (utun `10.7.1.1/32`, peer `10.7.0.1/32`)
///    leave the peer off-link, so iOS sends `10.7.0.1` out of Wi-Fi instead
///    of the tunnel.
/// This connector therefore probes the LocalDevVPN peer, the tunnel address
/// and the phone's own Wi-Fi address, on the remembered port, 49152, the
/// Bonjour-advertised ports and the first open port in the ephemeral range.
enum TunnelConnector {
    static let portKey = "oxide.tunnel.port"
    static let hostKey = "oxide.tunnel.host"

    private static func cachedPort() -> UInt16? {
        let value = UserDefaults.standard.integer(forKey: portKey)
        guard value > 0, value <= Int(UInt16.max) else { return nil }
        return UInt16(value)
    }

    private static func cachedHost() -> String? {
        let value = UserDefaults.standard.string(forKey: hostKey)
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    private static func store(host: String, port: UInt16) {
        UserDefaults.standard.set(Int(port), forKey: portKey)
        UserDefaults.standard.set(host, forKey: hostKey)
        log("pairing: remembered RSD endpoint \(host):\(port)", level: .info)
    }

    /// IPv4 addresses of the loopback tunnel LocalDevVPN creates (10.7.x).
    static func localDevVPNAddresses() -> [String] {
        addresses { ip in
            ip.hasPrefix("10.7.") || ip.hasPrefix("10.0.0.")
        }
    }

    /// The phone's own LAN addresses (Wi-Fi). `remotepairingd` also listens
    /// there, and that route does not depend on LocalDevVPN's /32 routing.
    static func wifiAddresses() -> [String] {
        addresses { ip in
            !ip.hasPrefix("127.")
                && !ip.hasPrefix("169.254.")
                && !ip.hasPrefix("10.7.")
                && !ip.hasPrefix("10.0.0.")
        }
    }

    private static func addresses(matching: (String) -> Bool) -> [String] {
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
            if matching(ip) && !results.contains(ip) {
                results.append(ip)
            }
        }
        return results
    }

    /// Ports the device advertises for `_remotepairing._tcp` on the local
    /// network.
    static func discoverRSDPorts(timeout: TimeInterval = 1.6) -> [UInt16] {
        let collector = RSDPortCollector()
        return collector.collect(timeout: timeout)
    }

    /// Quick TCP connect probe. A refused port answers at once; an open one
    /// completes the handshake.
    static func portIsOpen(host: String, port: UInt16, timeout: TimeInterval = 0.2) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else { return false }
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        let rc = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.connect(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc == 0 { return true }
        if errno != EINPROGRESS { return false }
        var descriptor = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard poll(&descriptor, 1, Int32(timeout * 1000)) > 0 else { return false }
        var socketError: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &socketError, &length) == 0 else {
            return false
        }
        return socketError == 0
    }

    static func connect(pairingPath: String) throws -> AirliftTunnel {
        let vpn = localDevVPNAddresses()
        let wifi = wifiAddresses()
        if vpn.isEmpty {
            log(
                "pairing: no LocalDevVPN interface (no 10.7.x address on this iPhone)",
                level: .warning
            )
        } else {
            log(
                "pairing: LocalDevVPN interface \(vpn.joined(separator: ", "))",
                level: .info
            )
        }
        log(
            "pairing: Wi-Fi addresses \(wifi.isEmpty ? "none" : wifi.joined(separator: ", "))",
            level: .info
        )

        // Hosts to dial, in order: remembered, LocalDevVPN peer, the tunnel
        // interface itself (10.7.0.2, where remotepairingd also listens on
        // newer LocalDevVPN setups), then Wi-Fi.
        var hosts: [String] = []
        if let cached = cachedHost(), cached.hasPrefix("10.7.") || cached.hasPrefix("10.0.0.") || wifi.contains(cached) {
            hosts.append(cached)
        }
        for host in ["10.7.0.1"] + vpn + wifi where !hosts.contains(host) {
            hosts.append(host)
        }

        let advertised = discoverRSDPorts()
        log(
            "pairing: advertised RSD ports "
                + (advertised.isEmpty ? "none" : advertised.map(String.init).joined(separator: ", ")),
            level: .info
        )

        var basePorts: [UInt16] = []
        if let cached = cachedPort() { basePorts.append(cached) }
        if !basePorts.contains(49152) { basePorts.append(49152) }
        for port in advertised where !basePorts.contains(port) {
            basePorts.append(port)
        }

        // Build an ordered endpoint list: open ports first, then a short
        // ephemeral scan on each host for a moved remotepairingd.
        var endpoints: [(String, UInt16)] = []
        func append(_ host: String, _ port: UInt16) {
            if !endpoints.contains(where: { $0.0 == host && $0.1 == port }) {
                endpoints.append((host, port))
            }
        }
        for host in hosts {
            for port in basePorts where portIsOpen(host: host, port: port) {
                append(host, port)
            }
        }
        if endpoints.isEmpty {
            for host in hosts {
                for port in UInt16(49153)...UInt16(49255) where portIsOpen(host: host, port: port) {
                    log(
                        "pairing: open port \(port) on \(host) — trying it as RSD",
                        level: .info
                    )
                    append(host, port)
                    break
                }
            }
        }
        if endpoints.isEmpty {
            for host in hosts {
                for port in basePorts {
                    append(host, port)
                }
            }
        }

        var lastError: Error = PatchServiceError.noAccess("no RSD endpoint to try")
        for (host, port) in endpoints {
            do {
                let tunnel = try AirliftTunnel()
                do {
                    try tunnel.connect(pairingPath: pairingPath, host: host, port: port)
                } catch {
                    tunnel.close()
                    throw error
                }
                log("pairing: tunnel connected on \(host):\(port)", level: .success)
                if port != 49152 || host != "10.7.0.1" {
                    store(host: host, port: port)
                }
                return tunnel
            } catch {
                lastError = error
                let detail = (error as? PatchServiceError)?.errorDescription
                    ?? error.localizedDescription
                log("pairing: tunnel \(host):\(port) failed — \(detail)", level: .info)
            }
        }

        let detail = (lastError as? PatchServiceError)?.errorDescription
            ?? lastError.localizedDescription
        let tried = endpoints.map { "\($0.0):\($0.1)" }.joined(separator: ", ")
        let hint: String
        if vpn.isEmpty && wifi.isEmpty {
            hint = " No network route to the phone. Turn Wi-Fi on and connect LocalDevVPN."
        } else if vpn.isEmpty {
            hint = " LocalDevVPN is off. Open LocalDevVPN, turn it on, then try again."
        } else {
            hint = " No remote-pairing listener answered on \(tried)."
                + " Keep Wi-Fi connected, turn Developer Mode on, reboot the iPhone, then try again."
                + " If LocalDevVPN is 1.3.0 or newer, set Tunnel IP 10.7.0.2/30 and Device IP 10.7.0.1/32."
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
