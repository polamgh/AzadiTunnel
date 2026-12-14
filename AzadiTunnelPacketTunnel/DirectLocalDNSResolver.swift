import Foundation
import Network

/// Resolves Iranian and user-bypassed DNS queries directly over UDP/53 outside the VPN tunnel
/// using Iranian public DNS servers (via `NWConnection`, which iOS routes over the extension's
/// physical Wi-Fi/Cellular interface rather than `utun`).
///
/// Always returns `nil` on timeout/failure so `TunnelDnsForwarder` can transparently fall back
/// to the tunnel's normal DNS path (safe both inside Iran and abroad).
enum DirectLocalDNSResolver {
    /// Public Iranian DNS servers (non-RFC1918 so iOS Local Network Privacy is never triggered).
    /// Ordered with widely reachable Iranian ISP / public resolvers first.
    private static let defaultServers: [String] = [
        "217.218.127.127", // TCI / Mokhaberat Iran
        "178.22.122.100",  // Shecan Iran
        "185.51.200.2",    // Shecan secondary Iran
        "78.157.42.100",   // Electro Iran
        "217.218.155.155", // TCI secondary Iran
    ]

    private static let perServerTimeoutNanos: UInt64 = 1_600_000_000 // 1.6s
    private static let maxAttemptsPerQuery = 2

    private actor State {
        private let cache = SecureDNSCache()
        private var preferredServer: String?

        func cachedResponse(for key: Data) async -> Data? {
            await cache.value(for: key)
        }

        func storeResponse(_ response: Data, for key: Data, lifetime: TimeInterval) async {
            await cache.insert(response: response, for: key, lifetime: lifetime)
        }

        func orderedServers() -> [String] {
            guard let preferred = preferredServer else { return defaultServers }
            var list = [preferred]
            for s in defaultServers where s != preferred {
                list.append(s)
            }
            return list
        }

        func markPreferred(_ server: String) {
            preferredServer = server
        }

        func reset() async {
            preferredServer = nil
            await cache.removeAll()
        }
    }

    private static let state = State()
    private static let ioQueue = DispatchQueue(
        label: "com.polamgh.ali.AzadiTunnel.direct-local-dns",
        qos: .userInitiated,
        attributes: .concurrent
    )

    static func reset() {
        Task { await state.reset() }
    }

    /// Resolves a raw RFC 1035 DNS query directly outside the VPN. Returns `nil` if unreachable.
    static func resolve(wireQuery: Data) async -> Data? {
        guard let queryMessage = try? SecureDNSWire.parse(wireQuery),
              !queryMessage.isResponse,
              let cacheKey = try? SecureDNSWire.cacheKey(for: wireQuery) else {
            return nil
        }

        let queryID = queryMessage.id
        if let cached = await state.cachedResponse(for: cacheKey),
           let retagged = try? SecureDNSWire.responseWithID(cached, id: queryID),
           (try? SecureDNSWire.validateResponse(retagged, for: wireQuery, expectedID: queryID)) != nil {
            return retagged
        }

        let servers = await state.orderedServers()
        for server in servers.prefix(maxAttemptsPerQuery) {
            guard !Task.isCancelled else { return nil }
            guard let response = await queryUDP(server: server, payload: wireQuery) else {
                continue
            }
            guard let validated = try? SecureDNSWire.validateResponse(
                response,
                for: wireQuery,
                expectedID: queryID
            ) else {
                continue
            }
            // If an Iranian resolver returned SERVFAIL/REFUSED (e.g. geo-restricted when user is
            // outside Iran), try the next server or let caller fall back to tunnel DNS.
            guard validated.rcode == 0 || validated.rcode == 3 else {
                continue
            }
            await state.markPreferred(server)
            if let lifetime = SecureDNSWire.cacheLifetime(for: validated) {
                await state.storeResponse(response, for: cacheKey, lifetime: lifetime)
            }
            return response
        }

        return nil
    }

    private static func queryUDP(server: String, payload: Data) async -> Data? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            let host = NWEndpoint.Host(server)
            let port = NWEndpoint.Port(integerLiteral: 53)
            let connection = NWConnection(host: host, port: port, using: .udp)

            let finishLock = NSLock()
            var finished = false
            var timeoutWorkItem: DispatchWorkItem?

            @Sendable func finish(_ result: Data?) {
                finishLock.lock()
                if finished {
                    finishLock.unlock()
                    return
                }
                finished = true
                let timer = timeoutWorkItem
                timeoutWorkItem = nil
                finishLock.unlock()
                timer?.cancel()
                connection.stateUpdateHandler = nil
                connection.cancel()
                continuation.resume(returning: result)
            }

            let timer = DispatchWorkItem {
                finish(nil)
            }
            finishLock.lock()
            timeoutWorkItem = timer
            finishLock.unlock()
            ioQueue.asyncAfter(
                deadline: .now() + .nanoseconds(Int(perServerTimeoutNanos)),
                execute: timer
            )

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: payload, completion: .contentProcessed { sendErr in
                        if sendErr != nil {
                            finish(nil)
                            return
                        }
                        connection.receiveMessage { data, _, _, recvErr in
                            if recvErr != nil {
                                finish(nil)
                                return
                            }
                            finish(data)
                        }
                    })
                case .failed, .cancelled:
                    finish(nil)
                default:
                    break
                }
            }

            connection.start(queue: ioQueue)
        }
    }
}
