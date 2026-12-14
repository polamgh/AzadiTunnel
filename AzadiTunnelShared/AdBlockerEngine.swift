import Foundation

/// Ultra-low-memory DNS ad & tracker blocker designed for iOS `NEPacketTunnelProvider`.
///
/// Stores blocked domains as a sorted array of 64-bit FNV-1a hashes (8 bytes per domain), so a
/// 65,000-domain list consumes ~520 KB of RAM with zero per-domain heap allocations and O(log N)
/// suffix matching on the hot UDP/53 packet path.
final class AdBlockerEngine: @unchecked Sendable {
    static let shared = AdBlockerEngine()

    private struct Snapshot {
        let enabled: Bool
        let revision: Int
        let blockedHashes: [UInt64]
        let allowlistHashes: [UInt64]
        let protectedHashes: [UInt64]
    }

    private let lock = NSLock()
    private var snapshot: Snapshot?
    private var lastConfigCheckTime: TimeInterval = 0
    private var pendingBlockedDelta: Int = 0
    private var lastStatsFlushTime: TimeInterval = 0

    /// Re-check App Group revision at most once every 2 seconds on hot DNS packets.
    private static let configCheckInterval: TimeInterval = 2.0
    /// Flush blocked counter to App Group UserDefaults at most once every 2 seconds.
    private static let statsFlushInterval: TimeInterval = 2.0

    private init() {}

    /// Evaluates whether a canonical DNS query name (e.g. `pagead2.googlesyndication.com`) should
    /// be blocked. Safe to call directly on the UDP/53 packet receive path.
    func shouldBlock(domain rawDomain: String, settings: AppSettings) -> Bool {
        guard settings.adBlockerEnabled else { return false }

        let current = currentSnapshot(settings: settings)
        guard current.enabled, !current.blockedHashes.isEmpty else { return false }

        let domain = Self.normalizeDomain(rawDomain)
        guard !domain.isEmpty else { return false }

        // Never block essential protected infrastructure domains (exact match so ad subdomains like
        // adservice.google.com remain blockable) or user allowlisted domains (suffix match).
        if Self.matchesExact(domain, in: current.protectedHashes) {
            return false
        }
        if !current.allowlistHashes.isEmpty, Self.matchesAnySuffix(domain, in: current.allowlistHashes) {
            return false
        }

        let blocked = Self.matchesAnySuffix(domain, in: current.blockedHashes)
        if blocked {
            recordBlockedHit()
        }
        return blocked
    }

    /// Forces a reload from App Group storage (called at tunnel start or on `ad-blocker:reload`).
    func reload(settings: AppSettings? = nil) {
        let activeSettings = settings ?? SharedSettingsStore.shared.tunnelEffectiveAppSettings
        let built = buildSnapshot(settings: activeSettings)
        lock.lock()
        snapshot = built
        lastConfigCheckTime = CFAbsoluteTimeGetCurrent()
        lock.unlock()
        SharedLogger.shared.log(
            .adBlockerReloaded,
            detail: "enabled=\(built.enabled) hashes=\(built.blockedHashes.count) allow=\(built.allowlistHashes.count) rev=\(built.revision)"
        )
    }

    /// Flushes any pending blocked-query counts before tunnel teardown.
    func flushStats() {
        lock.lock()
        let delta = pendingBlockedDelta
        pendingBlockedDelta = 0
        lastStatsFlushTime = CFAbsoluteTimeGetCurrent()
        lock.unlock()
        guard delta > 0 else { return }
        SharedSettingsStore.shared.incrementAdBlockerBlockedCount(by: delta)
    }

    /// Resets the in-memory snapshot and session counter when starting a new tunnel session.
    func startSession(settings: AppSettings) {
        SharedSettingsStore.shared.resetAdBlockerSessionBlockedCount()
        reload(settings: settings)
    }

    // MARK: - Snapshot management

    private func currentSnapshot(settings: AppSettings) -> Snapshot {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        let existing = snapshot
        let shouldCheck = existing == nil || (now - lastConfigCheckTime) >= Self.configCheckInterval
        if shouldCheck {
            lastConfigCheckTime = now
        }
        lock.unlock()

        if let existing, !shouldCheck {
            return existing
        }

        let revision = SharedSettingsStore.shared.adBlockerRevision
        if let existing,
           existing.enabled == settings.adBlockerEnabled,
           existing.revision == revision {
            return existing
        }

        let rebuilt = buildSnapshot(settings: settings)
        lock.lock()
        snapshot = rebuilt
        lock.unlock()
        return rebuilt
    }

    private func buildSnapshot(settings: AppSettings) -> Snapshot {
        let store = SharedSettingsStore.shared
        let revision = store.adBlockerRevision

        guard settings.adBlockerEnabled else {
            return Snapshot(
                enabled: false,
                revision: revision,
                blockedHashes: [],
                allowlistHashes: [],
                protectedHashes: []
            )
        }

        var hashes = store.loadAdBlockerHashes()
        // Always layer built-in curated global + Iranian ad domains so offline & Persian sites work immediately.
        hashes.reserveCapacity(hashes.count + BundledAdBlockDomains.totalBuiltInCount + 32)
        for domain in BundledAdBlockDomains.adDomains {
            let norm = Self.normalizeDomain(domain)
            if !norm.isEmpty { hashes.append(Self.fnv1a64(norm)) }
        }
        if settings.adBlockerBlockTrackers {
            for domain in BundledAdBlockDomains.trackerDomains {
                let norm = Self.normalizeDomain(domain)
                if !norm.isEmpty { hashes.append(Self.fnv1a64(norm)) }
            }
        }
        for domain in Self.parseUserDomainBlob(settings.adBlockerCustomBlocklist) {
            hashes.append(Self.fnv1a64(domain))
        }
        let sortedBlocked = Self.sortedUnique(hashes)

        let allowlist = Self.sortedUnique(
            Self.parseUserDomainBlob(settings.adBlockerAllowlist).map(Self.fnv1a64)
        )
        let protected = Self.sortedUnique(
            BundledAdBlockDomains.protectedDomains.map { Self.fnv1a64(Self.normalizeDomain($0)) }
        )

        return Snapshot(
            enabled: true,
            revision: revision,
            blockedHashes: sortedBlocked,
            allowlistHashes: allowlist,
            protectedHashes: protected
        )
    }

    private func recordBlockedHit() {
        let now = CFAbsoluteTimeGetCurrent()
        var deltaToFlush = 0
        lock.lock()
        pendingBlockedDelta += 1
        if pendingBlockedDelta == 1 || (now - lastStatsFlushTime) >= Self.statsFlushInterval {
            deltaToFlush = pendingBlockedDelta
            pendingBlockedDelta = 0
            lastStatsFlushTime = now
        }
        lock.unlock()
        if deltaToFlush > 0 {
            SharedSettingsStore.shared.incrementAdBlockerBlockedCount(by: deltaToFlush)
        }
    }

    // MARK: - Domain parsing & hashing (pure, unit-testable)

    /// Parses OISD wildcards, AdGuard `||domain.com^`, `/etc/hosts`, or plain domain lists into
    /// normalized hostnames. Rejects allow rules (`@@`), comments, IP literals, and wildcards.
    static func parseBlocklistText(_ text: String, maxDomains: Int = 80_000) -> [String] {
        var unique = Set<String>()
        unique.reserveCapacity(min(maxDomains, 16_384))
        var result: [String] = []
        result.reserveCapacity(min(maxDomains, 16_384))

        for rawLine in text.split(whereSeparator: \.isNewline) {
            if result.count >= maxDomains { break }
            guard let domain = extractDomain(fromRuleLine: rawLine) else { continue }
            guard !BundledAdBlockDomains.protectedDomains.contains(domain) else { continue }
            if unique.insert(domain).inserted {
                result.append(domain)
            }
        }
        return result
    }

    /// Parses newline/comma/whitespace-separated user input for allowlist or custom blocklist.
    static func parseUserDomainBlob(_ blob: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for token in blob.split(whereSeparator: { ",; \n\r\t".contains($0) }) {
            let candidate = normalizeDomain(String(token))
            guard !candidate.isEmpty, seen.insert(candidate).inserted else { continue }
            out.append(candidate)
        }
        return out
    }

    /// Encodes a domain list as packed little-endian sorted unique 64-bit FNV-1a hashes.
    static func encodeHashTable(domains: [String]) -> Data {
        let sorted = sortedUnique(domains.map(fnv1a64))
        var data = Data(capacity: sorted.count * MemoryLayout<UInt64>.size)
        for value in sorted {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        return data
    }

    /// Decodes a packed little-endian `[UInt64]` table produced by ``encodeHashTable(domains:)``.
    static func decodeHashTable(_ data: Data) -> [UInt64] {
        let stride = MemoryLayout<UInt64>.size
        let count = data.count / stride
        guard count > 0 else { return [] }
        var out = [UInt64](repeating: 0, count: count)
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            for i in 0..<count {
                var val: UInt64 = 0
                memcpy(&val, base.advanced(by: i * stride), stride)
                out[i] = UInt64(littleEndian: val)
            }
        }
        return out
    }

    /// Checks whether `domain` matches an entry in `sortedHashes` exactly.
    static func matchesExact(_ domain: String, in sortedHashes: [UInt64]) -> Bool {
        guard !sortedHashes.isEmpty, !domain.isEmpty else { return false }
        return binarySearch(fnv1a64(domain), in: sortedHashes)
    }

    /// Checks whether `domain` or any of its parent domains (e.g. `doubleclick.net` for
    /// `ad.doubleclick.net`) appears in `sortedHashes`.
    static func matchesAnySuffix(_ domain: String, in sortedHashes: [UInt64]) -> Bool {
        guard !sortedHashes.isEmpty, !domain.isEmpty else { return false }
        let utf8 = domain.utf8
        var start = utf8.startIndex
        let end = utf8.endIndex
        while start < end {
            let h = fnv1a64(utf8[start..<end])
            if binarySearch(h, in: sortedHashes) {
                return true
            }
            guard let dot = utf8[start..<end].firstIndex(of: UInt8(ascii: ".")) else {
                break
            }
            start = utf8.index(after: dot)
        }
        return false
    }

    static func normalizeDomain(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("https://") { s.removeFirst(8) }
        else if s.hasPrefix("http://") { s.removeFirst(7) }
        if let slash = s.firstIndex(of: "/") { s = String(s[..<slash]) }
        if let colon = s.firstIndex(of: ":") { s = String(s[..<colon]) }
        if s.hasPrefix("*.") { s.removeFirst(2) }
        while s.hasPrefix(".") { s.removeFirst() }
        while s.hasSuffix(".") { s.removeLast() }

        guard !s.isEmpty, s.count <= 253, s.contains(".") else { return "" }
        // Reject IPv4 literals and invalid characters.
        var allDigitsAndDots = true
        for byte in s.utf8 {
            let isDigit = byte >= 48 && byte <= 57
            let isLower = byte >= 97 && byte <= 122
            let isAllowed = isDigit || isLower || byte == 45 || byte == 46 || byte == 95
            if !isAllowed { return "" }
            if !isDigit && byte != 46 { allDigitsAndDots = false }
        }
        if allDigitsAndDots { return "" }
        if s.contains("..") || s.hasPrefix("-") || s.hasSuffix("-") { return "" }
        return s
    }

    static func fnv1a64(_ string: String) -> UInt64 {
        fnv1a64(string.utf8[...])
    }

    private static func fnv1a64(_ slice: String.UTF8View.SubSequence) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in slice {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return hash
    }

    private static func extractDomain(fromRuleLine rawLine: Substring) -> String? {
        var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("!") || line.hasPrefix("@@") {
            return nil
        }
        // Strip inline comments.
        if let hashIdx = line.firstIndex(of: "#") {
            line = line[..<hashIdx].trimmingCharacters(in: .whitespaces)
        }
        guard !line.isEmpty else { return nil }

        // AdGuard / AdBlock DNS syntax: `||example.com^` or `||example.com^$important`
        if line.hasPrefix("||") {
            var body = String(line.dropFirst(2))
            if let caret = body.firstIndex(of: "^") {
                let modifier = body[body.index(after: caret)...]
                // Skip complex modifiers (e.g. $dnsrewrite, $denyallow) that don't map to plain block.
                if modifier.contains("dnsrewrite") || modifier.contains("denyallow") || modifier.contains("ctag") {
                    return nil
                }
                body = String(body[..<caret])
            }
            guard !body.contains("*"), !body.contains("/"), !body.contains("$") else { return nil }
            let norm = normalizeDomain(body)
            return norm.isEmpty ? nil : norm
        }

        // Skip other AdBlock/cosmetic rules.
        if line.contains("$") || line.contains("/") || line.contains("*") || line.contains("|") {
            return nil
        }

        // Hosts-file syntax: `0.0.0.0 ads.example.com` or `127.0.0.1 ads.example.com`
        if line.hasPrefix("0.0.0.0 ") || line.hasPrefix("0.0.0.0\t")
            || line.hasPrefix("127.0.0.1 ") || line.hasPrefix("127.0.0.1\t") {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2 else { return nil }
            let norm = normalizeDomain(String(parts[1]))
            return norm.isEmpty ? nil : norm
        }

        // Plain domain / OISD wildcard syntax (`ads.example.com`).
        let norm = normalizeDomain(line)
        return norm.isEmpty ? nil : norm
    }

    private static func sortedUnique(_ values: [UInt64]) -> [UInt64] {
        guard !values.isEmpty else { return [] }
        var sorted = values.sorted()
        var write = 1
        for read in 1..<sorted.count where sorted[read] != sorted[write - 1] {
            sorted[write] = sorted[read]
            write += 1
        }
        sorted.removeSubrange(write..<sorted.count)
        return sorted
    }

    private static func binarySearch(_ target: UInt64, in sorted: [UInt64]) -> Bool {
        var low = 0
        var high = sorted.count - 1
        while low <= high {
            let mid = low + ((high - low) >> 1)
            let value = sorted[mid]
            if value == target { return true }
            if value < target { low = mid + 1 } else { high = mid - 1 }
        }
        return false
    }
}
