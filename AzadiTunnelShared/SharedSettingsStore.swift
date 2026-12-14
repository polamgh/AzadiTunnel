import Foundation

final class SharedSettingsStore {
    static let shared = SharedSettingsStore()

    private var lastLoggedVPNStatus: VPNStatusDisplay?
    /// Once a process has accepted the overlay for a live tunnel, keep that
    /// snapshot for the process lifetime. The persisted envelope is only the
    /// restart handoff/stale-session guard; it must not silently change an
    /// already-running tunnel when its lease elapses.
    private var activeRecoveryTrialSettings: AppSettings?

    /// Runtime settings used by an active recovery attempt. This overlay is
    /// shared with the packet extension, but never replaces the user's durable
    /// `appSettings` preference.
    private var recoveryTrialEnvelope: RecoveryTrialSettingsEnvelope? {
        guard let data = defaults?.data(forKey: AppGroupConstants.recoveryTrialSettingsKey) else {
            return nil
        }
        return try? JSONDecoder().decode(RecoveryTrialSettingsEnvelope.self, from: data)
    }

    var recoveryTrialSettings: AppSettings? {
        if let activeRecoveryTrialSettings {
            guard recoveryTrialEnvelope != nil else {
                self.activeRecoveryTrialSettings = nil
                return nil
            }
            return activeRecoveryTrialSettings
        }
        guard let envelope = recoveryTrialEnvelope,
              !envelope.isExpired() else {
            return nil
        }
        return envelope.settings
    }

    var recoveryTrialExpiresAt: Date? {
        recoveryTrialEnvelope?.expiresAt
    }

    /// Settings currently in force for the tunnel process. UI and diagnostics
    /// that describe the user's preference should continue to use `appSettings`.
    var effectiveAppSettings: AppSettings {
        let live = appSettings
        guard var overlay = recoveryTrialSettings else { return live }
        // Recovery overlays only override transport/protocol trial choices; live Ad Blocker and
        // Bypass Iran preferences must always reflect the user's current settings.
        overlay.adBlockerEnabled = live.adBlockerEnabled
        overlay.adBlockerBlockTrackers = live.adBlockerBlockTrackers
        overlay.adBlockerAllowlist = live.adBlockerAllowlist
        overlay.adBlockerCustomBlocklist = live.adBlockerCustomBlocklist
        overlay.bypassIranIPsEnabled = live.bypassIranIPsEnabled
        overlay.bypassCustomRoutes = live.bypassCustomRoutes
        overlay.bypassDomains = live.bypassDomains
        overlay.bypassStrictModeEnabled = live.bypassStrictModeEnabled
        return overlay
    }

    /// Settings overlay used inside the packet tunnel (messaging compatibility mode).
    var tunnelEffectiveAppSettings: AppSettings {
        MessagingAppsConfiguration.tunnelSettings(from: effectiveAppSettings)
    }

    private var defaults: UserDefaults? {
        UserDefaults(suiteName: AppGroupConstants.suiteName)
    }

    var psiphonBootstrapInstalled: Bool {
        get { defaults?.bool(forKey: AppGroupConstants.psiphonBootstrapInstalledKey) ?? false }
        set { defaults?.set(newValue, forKey: AppGroupConstants.psiphonBootstrapInstalledKey) }
    }

    var hasActivePsiphonConfig: Bool {
        guard let json = psiphonConfigJSON else { return false }
        return !json.isEmpty
    }

    /// True when composed config has distributor keys required for Conduit (in-proxy).
    var conduitConnectAllowed: Bool {
        guard let json = psiphonConfigJSON else { return false }
        return PsiphonDistributorKeys.readiness(
            composedJSON: json,
            embeddedServerEntryLines: psiphonServerEntriesLineCount
        ).allowsConduit
    }

    var conduitDistributorReadiness: PsiphonDistributorKeys.Readiness {
        PsiphonDistributorKeys.readiness(
            composedJSON: psiphonConfigJSON ?? "",
            embeddedServerEntryLines: psiphonServerEntriesLineCount
        )
    }

    var psiphonConfigJSON: String? {
        get { defaults?.string(forKey: AppGroupConstants.psiphonConfigKey) }
        set {
            if let newValue {
                defaults?.set(newValue, forKey: AppGroupConstants.psiphonConfigKey)
            } else {
                defaults?.removeObject(forKey: AppGroupConstants.psiphonConfigKey)
            }
        }
    }

    var psiphonConfigBaseJSON: String? {
        get { defaults?.string(forKey: AppGroupConstants.psiphonConfigBaseKey) }
        set {
            if let newValue {
                defaults?.set(newValue, forKey: AppGroupConstants.psiphonConfigBaseKey)
            } else {
                defaults?.removeObject(forKey: AppGroupConstants.psiphonConfigBaseKey)
            }
        }
    }

    /// Path to embedded server entries in the App Group container (too large for UserDefaults).
    var psiphonServerEntriesPath: String? {
        guard let url = psiphonServerEntriesFileURL,
              FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        return url.path
    }

    var psiphonServerEntriesLineCount: Int {
        if let stored = defaults?.object(forKey: AppGroupConstants.psiphonServerEntriesLineCountKey) as? Int,
           stored > 0 {
            return stored
        }
        guard let path = psiphonServerEntriesPath,
              let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            return 0
        }
        return Self.countServerEntryLines(text)
    }

    private var psiphonServerEntriesFileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroupConstants.suiteName)?
            .appendingPathComponent(AppGroupConstants.psiphonServerEntriesFileName)
    }

    var usesBundledConfig: Bool {
        defaults?.bool(forKey: AppGroupConstants.psiphonUsesBundledConfigKey) ?? false
    }

    var appSettings: AppSettings {
        get {
            guard let defaults,
                  let data = defaults.data(forKey: AppGroupConstants.appSettingsKey),
                  var settings = try? JSONDecoder().decode(AppSettings.self, from: data) else {
                return AppSettings()
            }
            let didMigrate = SharedSettingsMigration.migrate(&settings)
            if didMigrate, let encoded = try? JSONEncoder().encode(settings) {
                defaults.set(encoded, forKey: AppGroupConstants.appSettingsKey)
            }
            return settings
        }
        set {
            guard let defaults,
                  let data = try? JSONEncoder().encode(newValue) else { return }
            defaults.set(data, forKey: AppGroupConstants.appSettingsKey)
        }
    }

    var egressRegionUnavailable: Bool {
        get { defaults?.bool(forKey: AppGroupConstants.egressRegionUnavailableKey) ?? false }
        set { defaults?.set(newValue, forKey: AppGroupConstants.egressRegionUnavailableKey) }
    }

    var vpnStatus: VPNStatusDisplay {
        get {
            guard let raw = defaults?.string(forKey: AppGroupConstants.vpnStatusKey),
                  let value = VPNStatusDisplay(rawValue: raw) else {
                return .disconnected
            }
            return value
        }
        set {
            defaults?.set(newValue.rawValue, forKey: AppGroupConstants.vpnStatusKey)
            guard lastLoggedVPNStatus != newValue else { return }
            lastLoggedVPNStatus = newValue
            SharedLogger.shared.log(.vpnStatusChanged, detail: "status=\(newValue.rawValue)")
        }
    }

    var activeVPNAttemptID: String? {
        get {
            guard let value = defaults?.string(forKey: AppGroupConstants.vpnAttemptIDKey),
                  !value.isEmpty else {
                return nil
            }
            return value
        }
        set {
            if let newValue, !newValue.isEmpty {
                defaults?.set(newValue, forKey: AppGroupConstants.vpnAttemptIDKey)
            } else {
                defaults?.removeObject(forKey: AppGroupConstants.vpnAttemptIDKey)
            }
        }
    }

    /// Starts a new app-owned NetworkExtension attempt. The token prevents a
    /// late stop callback from the previous extension instance from publishing
    /// `disconnected` over the new attempt's `connecting` state.
    func beginVPNAttempt(_ attemptID: String) {
        activeVPNAttemptID = attemptID
        lastInternetTestOK = false
        vpnStatus = .connecting
        SharedLogger.shared.logRaw(
            "VPN_ATTEMPT_STARTED",
            detail: "id=\(Self.logToken(attemptID))"
        )
    }

    /// Publishes extension state only while the extension still owns the active
    /// attempt. Returns false for a stale provider callback.
    @discardableResult
    func publishVPNStatus(_ status: VPNStatusDisplay, attemptID: String?) -> Bool {
        guard let attemptID, !attemptID.isEmpty else {
            vpnStatus = status
            return true
        }
        guard activeVPNAttemptID == attemptID else {
            SharedLogger.shared.logRaw(
                "VPN_STATUS_STALE_IGNORED",
                detail: "status=\(status.rawValue) id=\(Self.logToken(attemptID))"
            )
            return false
        }
        vpnStatus = status
        return true
    }

    func endVPNAttempt(ifMatching attemptID: String? = nil) {
        if let attemptID, activeVPNAttemptID != attemptID {
            return
        }
        activeVPNAttemptID = nil
    }

    private static func logToken(_ token: String) -> String {
        String(token.prefix(8))
    }

    var isUITestMode: Bool {
        get { defaults?.bool(forKey: AppGroupConstants.testModeKey) ?? false }
        set { defaults?.set(newValue, forKey: AppGroupConstants.testModeKey) }
    }

    var lastInternetTestOK: Bool {
        get { defaults?.bool(forKey: AppGroupConstants.lastInternetTestOKKey) ?? false }
        set { defaults?.set(newValue, forKey: AppGroupConstants.lastInternetTestOKKey) }
    }

    /// True after Psiphon `onConnected` (SOCKS CONNECT fails with rep=1 until then).
    var psiphonTunnelEstablished: Bool {
        get { defaults?.bool(forKey: AppGroupConstants.psiphonTunnelEstablishedKey) ?? false }
        set { defaults?.set(newValue, forKey: AppGroupConstants.psiphonTunnelEstablishedKey) }
    }

    /// LAN proxy bridge runtime status (published by extension, observed by UI).
    var lanProxyRuntimeStatus: LANProxyRuntimeStatus {
        get {
            guard let raw = defaults?.string(forKey: AppGroupConstants.lanProxyStatusKey),
                  let value = LANProxyRuntimeStatus(rawValue: raw) else {
                return .stopped
            }
            return value
        }
        set { defaults?.set(newValue.rawValue, forKey: AppGroupConstants.lanProxyStatusKey) }
    }

    var lanProxyBoundHost: String? {
        get { defaults?.string(forKey: AppGroupConstants.lanProxyBoundHostKey) }
        set {
            if let newValue, !newValue.isEmpty {
                defaults?.set(newValue, forKey: AppGroupConstants.lanProxyBoundHostKey)
            } else {
                defaults?.removeObject(forKey: AppGroupConstants.lanProxyBoundHostKey)
            }
        }
    }

    var lanProxyActiveHttpPort: Int {
        get { defaults?.integer(forKey: AppGroupConstants.lanProxyActiveHttpPortKey) ?? 0 }
        set { defaults?.set(newValue, forKey: AppGroupConstants.lanProxyActiveHttpPortKey) }
    }

    var lanProxyActiveSocksPort: Int {
        get { defaults?.integer(forKey: AppGroupConstants.lanProxyActiveSocksPortKey) ?? 0 }
        set { defaults?.set(newValue, forKey: AppGroupConstants.lanProxyActiveSocksPortKey) }
    }

    var lanProxyStatusDetail: String? {
        get { defaults?.string(forKey: AppGroupConstants.lanProxyStatusDetailKey) }
        set {
            if let newValue, !newValue.isEmpty {
                defaults?.set(newValue, forKey: AppGroupConstants.lanProxyStatusDetailKey)
            } else {
                defaults?.removeObject(forKey: AppGroupConstants.lanProxyStatusDetailKey)
            }
        }
    }

    // MARK: - Iran bypass cache

    private var bypassIranCidrFileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroupConstants.suiteName)?
            .appendingPathComponent(AppGroupConstants.bypassIranCidrFileName)
    }

    private var bypassDomainIPsFileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroupConstants.suiteName)?
            .appendingPathComponent(AppGroupConstants.bypassDomainIPsFileName)
    }

    /// Cached Iran CIDR lines (too large for UserDefaults — stored as an App Group file).
    var bypassIranCidrLines: [String] {
        guard let url = bypassIranCidrFileURL,
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return []
        }
        return text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    /// Persists a freshly fetched Iran CIDR list and records the update timestamp + count.
    func storeBypassIranCidrLines(_ lines: [String]) {
        guard let url = bypassIranCidrFileURL else { return }
        let body = lines.joined(separator: "\n")
        try? body.write(to: url, atomically: true, encoding: .utf8)
        defaults?.set(lines.count, forKey: AppGroupConstants.bypassIranListCountKey)
        defaults?.set(Date().timeIntervalSince1970, forKey: AppGroupConstants.bypassIranListUpdatedKey)
    }

    var bypassIranListCount: Int {
        defaults?.integer(forKey: AppGroupConstants.bypassIranListCountKey) ?? 0
    }

    /// CIDR lines actually used for routing: the fetched cache if present, otherwise the bundled
    /// floor. Guarantees the feature is never empty just because the remote update failed.
    var effectiveBypassIranCidrLines: [String] {
        let cached = bypassIranCidrLines
        return cached.isEmpty ? BundledIranCIDR.lines : cached
    }

    /// True when no remote/cached list exists and we are falling back to the bundled snapshot.
    var bypassIranListIsBundledFallback: Bool {
        bypassIranCidrLines.isEmpty
    }

    /// Count shown in the UI: cache count if fetched, otherwise the bundled count.
    var effectiveBypassIranListCount: Int {
        let cached = bypassIranListCount
        return cached > 0 ? cached : BundledIranCIDR.count
    }

    var bypassIranListUpdatedAt: Date? {
        guard let ts = defaults?.object(forKey: AppGroupConstants.bypassIranListUpdatedKey) as? Double,
              ts > 0 else { return nil }
        return Date(timeIntervalSince1970: ts)
    }

    /// Cached domain → resolved IPv4 addresses for domain-based bypass.
    var bypassDomainResolvedIPs: [String: [String]] {
        guard let url = bypassDomainIPsFileURL,
              let data = try? Data(contentsOf: url),
              let map = try? JSONDecoder().decode([String: [String]].self, from: data) else {
            return [:]
        }
        return map
    }

    func storeBypassDomainResolvedIPs(_ map: [String: [String]]) {
        guard let url = bypassDomainIPsFileURL,
              let data = try? JSONEncoder().encode(map) else { return }
        try? data.write(to: url, options: .atomic)
        defaults?.set(Date().timeIntervalSince1970, forKey: AppGroupConstants.bypassDomainsUpdatedKey)
    }

    var bypassDomainsUpdatedAt: Date? {
        guard let ts = defaults?.object(forKey: AppGroupConstants.bypassDomainsUpdatedKey) as? Double,
              ts > 0 else { return nil }
        return Date(timeIntervalSince1970: ts)
    }

    /// Number of routes the extension applied to `excludedRoutes` on the last connect.
    var bypassRoutesAppliedCount: Int {
        get { defaults?.integer(forKey: AppGroupConstants.bypassRoutesAppliedCountKey) ?? 0 }
        set { defaults?.set(newValue, forKey: AppGroupConstants.bypassRoutesAppliedCountKey) }
    }

    // MARK: - Ad Blocker cache & counters

    private var adBlockerHashesFileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroupConstants.suiteName)?
            .appendingPathComponent(AppGroupConstants.adBlockerHashesFileName)
    }

    /// Persists a freshly fetched Ad Blocker list as a packed sorted UInt64 FNV-1a hash table
    /// (~8 bytes/domain) so the packet-tunnel extension can load 60k+ domains under 1 MB RAM.
    func storeAdBlockerDomains(_ domains: [String]) {
        guard let hashURL = adBlockerHashesFileURL else { return }
        let packed = AdBlockerEngine.encodeHashTable(domains: domains)
        try? packed.write(to: hashURL, options: .atomic)
        let uniqueCount = packed.count / MemoryLayout<UInt64>.size
        defaults?.set(uniqueCount, forKey: AppGroupConstants.adBlockerListCountKey)
        defaults?.set(Date().timeIntervalSince1970, forKey: AppGroupConstants.adBlockerListUpdatedKey)
        bumpAdBlockerRevision()
    }

    func loadAdBlockerHashes() -> [UInt64] {
        guard let hashURL = adBlockerHashesFileURL,
              let data = try? Data(contentsOf: hashURL) else {
            return []
        }
        return AdBlockerEngine.decodeHashTable(data)
    }

    var adBlockerListCount: Int {
        defaults?.integer(forKey: AppGroupConstants.adBlockerListCountKey) ?? 0
    }

    var adBlockerListIsBundledFallback: Bool {
        adBlockerListCount <= 0
    }

    var effectiveAdBlockerListCount: Int {
        let cached = adBlockerListCount
        return cached > 0 ? cached + BundledAdBlockDomains.totalBuiltInCount : BundledAdBlockDomains.totalBuiltInCount
    }

    var adBlockerListUpdatedAt: Date? {
        guard let ts = defaults?.object(forKey: AppGroupConstants.adBlockerListUpdatedKey) as? Double,
              ts > 0 else { return nil }
        return Date(timeIntervalSince1970: ts)
    }

    var adBlockerBlockedTotal: Int {
        defaults?.integer(forKey: AppGroupConstants.adBlockerBlockedTotalKey) ?? 0
    }

    var adBlockerBlockedSession: Int {
        defaults?.integer(forKey: AppGroupConstants.adBlockerBlockedSessionKey) ?? 0
    }

    func incrementAdBlockerBlockedCount(by delta: Int) {
        guard delta > 0, let defaults else { return }
        let total = defaults.integer(forKey: AppGroupConstants.adBlockerBlockedTotalKey) + delta
        let session = defaults.integer(forKey: AppGroupConstants.adBlockerBlockedSessionKey) + delta
        defaults.set(total, forKey: AppGroupConstants.adBlockerBlockedTotalKey)
        defaults.set(session, forKey: AppGroupConstants.adBlockerBlockedSessionKey)
    }

    func resetAdBlockerSessionBlockedCount() {
        defaults?.set(0, forKey: AppGroupConstants.adBlockerBlockedSessionKey)
    }

    func resetAdBlockerTotalBlockedCount() {
        defaults?.set(0, forKey: AppGroupConstants.adBlockerBlockedTotalKey)
        defaults?.set(0, forKey: AppGroupConstants.adBlockerBlockedSessionKey)
    }

    var adBlockerRevision: Int {
        defaults?.integer(forKey: AppGroupConstants.adBlockerRevisionKey) ?? 0
    }

    func bumpAdBlockerRevision() {
        let next = adBlockerRevision + 1
        defaults?.set(next, forKey: AppGroupConstants.adBlockerRevisionKey)
    }

    /// Shown in Secure DNS settings when an encrypted resolver fails and DNS is fail-closed.
    var secureDNSWarning: String? {
        get { defaults?.string(forKey: AppGroupConstants.secureDNSWarningKey) }
        set {
            if let newValue, !newValue.isEmpty {
                defaults?.set(newValue, forKey: AppGroupConstants.secureDNSWarningKey)
            } else {
                defaults?.removeObject(forKey: AppGroupConstants.secureDNSWarningKey)
            }
        }
    }

    var secureDNSCloudflareValidation: String? {
        get { defaults?.string(forKey: AppGroupConstants.secureDNSCloudflareValidationKey) }
        set {
            if let newValue, !newValue.isEmpty {
                defaults?.set(newValue, forKey: AppGroupConstants.secureDNSCloudflareValidationKey)
            } else {
                defaults?.removeObject(forKey: AppGroupConstants.secureDNSCloudflareValidationKey)
            }
        }
    }

    func installPsiphonConfig(json: String, serverEntries: String?, bundled: Bool = true) throws {
        let hasEntries = !(serverEntries ?? "").isEmpty
        let normalized = try PsiphonConfigValidator.normalizedJSON(
            json,
            hasEmbeddedServerEntries: hasEntries
        )
        psiphonConfigBaseJSON = normalized
        try writeServerEntriesFile(serverEntries)
        psiphonBootstrapInstalled = true
        defaults?.set(bundled, forKey: AppGroupConstants.psiphonUsesBundledConfigKey)
        try recomposeEffectiveConfig()
        SharedLogger.shared.log(.psiphonConfigInstalled, detail: "bundled=\(bundled)")
    }

    func recomposeEffectiveConfig(using settings: AppSettings? = nil) throws {
        guard let base = psiphonConfigBaseJSON else { return }
        let activeSettings = settings ?? effectiveAppSettings
        let composed = try PsiphonConfigComposer.compose(baseJSON: base, settings: activeSettings)
        let hasEntries = psiphonServerEntriesLineCount > 0
        psiphonConfigJSON = try PsiphonConfigValidator.normalizedJSON(
            composed,
            hasEmbeddedServerEntries: hasEntries
        )
        let readiness = conduitDistributorReadiness
        SharedLogger.shared.logRaw("CONDUIT_CONFIG", detail: readiness.logDetail)
        if activeSettings.protocolSelection == .conduit, !readiness.allowsConduit {
            SharedLogger.shared.logRaw("CONDUIT_BLOCKED", detail: "missing_distributor_keys")
        }
    }

    /// Applies a recovery candidate to the shared runtime overlay and composed
    /// Psiphon config. The durable user preference remains untouched.
    func applyRecoveryTrialSettings(_ settings: AppSettings) {
        activeRecoveryTrialSettings = settings
        let envelope = RecoveryTrialSettingsEnvelope(settings: settings)
        if let data = try? JSONEncoder().encode(envelope) {
            defaults?.set(data, forKey: AppGroupConstants.recoveryTrialSettingsKey)
        }
        try? recomposeEffectiveConfig(using: settings)
    }

    /// Removes the recovery overlay and composes the durable user settings again.
    /// Callers own serialization; recovery uses this exactly once per failed or
    /// cancelled active trial, while a verified winner remains overlaid until
    /// the user/extension disconnects.
    func clearRecoveryTrialSettings() {
        activeRecoveryTrialSettings = nil
        let hadOverlay = defaults?.object(forKey: AppGroupConstants.recoveryTrialSettingsKey) != nil
        defaults?.removeObject(forKey: AppGroupConstants.recoveryTrialSettingsKey)
        guard hadOverlay else { return }
        try? recomposeEffectiveConfig(using: appSettings)
    }

    /// Extension-side stale guard. This is intentionally callable before the
    /// extension reads `effectiveAppSettings`, so a process restart cannot
    /// revive a valid-looking but expired candidate.
    func discardExpiredRecoveryTrialSettings(now: Date = Date()) {
        guard let defaults,
              let data = defaults.data(forKey: AppGroupConstants.recoveryTrialSettingsKey) else {
            return
        }
        guard let envelope = try? JSONDecoder().decode(
            RecoveryTrialSettingsEnvelope.self,
            from: data
        ) else {
            clearRecoveryTrialSettings()
            return
        }
        guard envelope.isExpired(at: now) else { return }
        clearRecoveryTrialSettings()
    }

    /// Marks a persisted overlay as active in this process after the stale
    /// guard has run. PacketTunnelProvider calls this before consuming settings.
    func activateRecoveryTrialSettingsIfPresent() {
        guard let settings = recoveryTrialSettings else { return }
        activeRecoveryTrialSettings = settings
    }

    func updateAppSettings(_ settings: AppSettings, logKey: String) {
        appSettings = settings
        SharedLogger.shared.log(.settingChanged, detail: "key=\(logKey)")
        try? recomposeEffectiveConfig()
    }

    func resetAppSettingsToDefaults() {
        let fresh = AppSettings.factoryDefaults(preserving: appSettings)
        updateAppSettings(fresh, logKey: "reset_to_defaults")
        SharedLogger.shared.log(.settingsResetToDefaults)
    }

    func extensionCanReadSettings() -> Bool {
        defaults != nil
    }

    private func writeServerEntriesFile(_ serverEntries: String?) throws {
        defaults?.removeObject(forKey: AppGroupConstants.psiphonServerEntriesKey)
        guard let url = psiphonServerEntriesFileURL else { return }
        guard let serverEntries, !serverEntries.isEmpty else {
            try? FileManager.default.removeItem(at: url)
            defaults?.set(0, forKey: AppGroupConstants.psiphonServerEntriesLineCountKey)
            return
        }
        try serverEntries.write(to: url, atomically: true, encoding: .utf8)
        let count = Self.countServerEntryLines(serverEntries)
        defaults?.set(count, forKey: AppGroupConstants.psiphonServerEntriesLineCountKey)
    }

    private static func countServerEntryLines(_ text: String) -> Int {
        text
            .split(whereSeparator: \.isNewline)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.hasPrefix("#") }
            .count
    }

    /// Migrates legacy UserDefaults-stored entries to the App Group file.
    func migrateServerEntriesFromDefaultsIfNeeded() {
        guard psiphonServerEntriesPath == nil,
              let legacy = defaults?.string(forKey: AppGroupConstants.psiphonServerEntriesKey),
              !legacy.isEmpty else { return }
        try? writeServerEntriesFile(legacy)
    }
}
