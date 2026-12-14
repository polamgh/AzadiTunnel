import Foundation

/// User-facing settings (Android parity). Persisted in App Group; logged on change without secrets.
struct AppSettings: Codable, Equatable {
    var egressRegion: String = ""
    var upstreamProxyEnabled: Bool = false
    var upstreamProxyHost: String = ""
    var upstreamProxyPort: Int = 8080
    var upstreamProxyUseSystem: Bool = false
    var upstreamProxyUsername: String = ""
    var upstreamProxyPassword: String = ""
    var protocolSelection: ProtocolSelection = .auto
    /// Shiro `conduitModePreference`: auto / shirokhorshid / public (default public for fast Conduit connect).
    var conduitMode: ConduitMode = .publicOnly
    /// After auto-mode timeout, Shiro omits personal compartment (public conduits only).
    var conduitFallbackToPublic: Bool = false
    /// Shiro `conduitTimeoutPreference` default (seconds) before auto → public fallback.
    var conduitTimeoutSeconds: Int = 180
    /// Shiro `rejectCensoredCountryProxiesPreference` — block IR/CN/RU/etc. conduit peers.
    var rejectCensoredCountryProxies: Bool = true
    /// Shiro `cdnFrontingCustomIpListPreference` — extra edge IPs/CIDRs for scan + overrides.
    var cdnFrontingCustomIpList: String = ""
    /// Shiro `cdnFrontingCustomSniPreference` — extra SNI hostnames for scan + edge overrides.
    var cdnFrontingCustomSni: String = ""
    /// Shiro always sets `FrontedMeekCDNScanUseBuiltInSpec` true; toggle disables built-in scan spec.
    var cdnFrontingUseBuiltInScan: Bool = true
    /// Session-only strategy used by the bounded CDN recovery chain. Normal persisted settings
    /// leave this nil; recovery overlays try the core-managed scan before static app overrides.
    var cdnFrontingAttemptStrategy: CDNFrontingAttemptStrategy? = nil
    var beastModeEnabled: Bool = true
    /// When enabled, Auto tries Auto+Beast/Tactics → CDN fronting → Direct, with Public Conduit last
    /// when the configured Psiphon data permits it. Explicit Direct remains Direct only.
    var smartFallbackChainEnabled: Bool = true
    /// When the tunnel connects but the internet probe fails, disconnect and try fallback transports or another server.
    var autoRetryOnNoInternet: Bool = true
    var fallbackTimeoutCDN: TimeInterval = 120
    var fallbackTimeoutAutoBeast: TimeInterval = 120
    var fallbackTimeoutDirect: TimeInterval = 120
    var disableTimeouts: Bool = false
    var autoReconnect: Bool = true
    var connectOnLaunch: Bool = false
    /// iOS VPN On Demand — applied to NETunnelProviderManager (not only Settings app).
    var vpnOnDemandEnabled: Bool = false
    var vpnOnDemandMode: VPNOnDemandMode = .always
    var preferredLanguage: AppLanguage = .system
    var hasAcceptedVPNDisclosure: Bool = false
    /// First-connection legal disclaimer (persisted in App Group settings JSON).
    var hasAcceptedConnectionDisclaimer: Bool = false
    var hasCompletedOnboarding: Bool = false
    /// First-launch language picker completed (English or Persian chosen explicitly).
    var hasChosenLanguage: Bool = false

    /// When true, Psiphon runs without full-tunnel routing; only local HTTP/SOCKS listeners relay traffic.
    var proxyOnlyModeEnabled: Bool = false

    /// Share this iPhone's tunneled proxy with other devices on the same Wi-Fi.
    var shareProxyOnLocalNetworkEnabled: Bool = false
    /// LAN HTTP proxy listener port (1024…65535).
    var lanHttpProxyPort: Int = 8087
    /// LAN SOCKS5 proxy listener port (1024…65535).
    var lanSocksProxyPort: Int = 1088
    /// Reserved for future username/password challenge on LAN proxy.
    var lanProxyAuthEnabled: Bool = false
    var lanProxyUsername: String = ""
    var lanProxyPassword: String = ""

    /// When true, Iranian IPv4 ranges (and custom/domain bypass entries) are added to the tunnel's
    /// `excludedRoutes` so they leave through the device's normal interface instead of the VPN.
    var bypassIranIPsEnabled: Bool = false
    /// User-supplied IPs / CIDRs (newline or comma separated), e.g. `1.2.3.4` or `1.2.3.0/24`.
    var bypassCustomRoutes: String = ""
    /// User-supplied hostnames (newline or comma separated) resolved to /32 excluded routes.
    var bypassDomains: String = ""
    /// EXPERIMENTAL. When true, the in-tunnel system HTTP proxy is dropped while bypass routes are
    /// active so excludedRoutes are honored for proxy-using apps too. Off by default because it can
    /// break general internet / public-IP checks in this architecture (system proxy carries them).
    var bypassStrictModeEnabled: Bool = false

    /// Optional RFC 8484 DoH for intercepted tunnel DNS. Default is off so DNS
    /// uses Psiphon transparent DNS.
    var secureDNSMode: SecureDNSMode = .off
    var secureDNSProvider: SecureDNSProvider = .cloudflare
    var customDoHURL: String = ""
    /// Legacy DoT host retained only so old settings can decode; cleared on migration.
    var customDoTHost: String = ""
    /// When DoH is on, failures stay fail-closed (no cleartext DNS fallback).
    var blockCleartextDNS: Bool = true
    /// One-shot: existing installs that had mandatory DoH are reset to Off once.
    /// After this flag is true, the user's Off/DoH choice is preserved.
    var hasMigratedSecureDNSOptionalDefault: Bool = false

    /// Explicit compatibility toggle. Secure DNS never changes this user's choice.
    var messagingAppsCompatibilityModeEnabled: Bool = false
    /// Applied when ``messagingAppsCompatibilityModeEnabled`` is on (default 1280).
    var messagingAppsTunnelMTU: MessagingTunnelMTU = .compat1280

    /// DNS-level Ad Blocker (blocks ad & optional tracker domains inside the packet tunnel).
    var adBlockerEnabled: Bool = false
    /// When ``adBlockerEnabled`` is on, also block analytics and tracking domains.
    var adBlockerBlockTrackers: Bool = true
    /// User-supplied domains excluded from blocking (newline or comma separated).
    var adBlockerAllowlist: String = ""
    /// User-supplied extra domains to block (newline or comma separated).
    var adBlockerCustomBlocklist: String = ""

    enum ConduitMode: String, Codable, CaseIterable, Identifiable {
        case auto
        case shiroCommunity = "shirokhorshid"
        case publicOnly = "public"

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .auto: return "Auto (community then public)"
            case .shiroCommunity: return "Community"
            case .publicOnly: return "Public"
            }
        }
    }

    enum ProtocolSelection: String, Codable, CaseIterable, Identifiable {
        case auto
        case direct
        case cdnFronting
        case conduit

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .auto: return "Auto"
            case .direct: return "Direct"
            case .cdnFronting: return "CDN fronting"
            case .conduit: return "Conduit"
            }
        }
    }

    enum CDNFrontingAttemptStrategy: String, Codable {
        /// Core-managed CDN scan without static dial overrides. Used as an iOS recovery
        /// fallback after Shiro-compatible static edges fail activation.
        case dynamicTCP = "dynamic_tcp"
        /// Shiro-compatible built-in/static edge overrides, with UDP/QUIC excluded.
        case staticTCP = "static_tcp"
        /// Full Shiro-compatible static route and three-protocol set, including QUIC.
        case staticAll = "static_all"
    }

    enum VPNOnDemandMode: String, Codable, CaseIterable, Identifiable {
        case always
        case wifi
        case cellular

        var id: String { rawValue }
    }

    enum AppLanguage: String, Codable, CaseIterable, Identifiable {
        case system
        case english = "en"
        case persian = "fa"

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .system: return "System"
            case .english: return "English"
            case .persian: return "فارسی"
            }
        }
    }

    /// Fresh factory defaults while keeping onboarding, disclaimer, and language choice.
    static func factoryDefaults(preserving from: AppSettings) -> AppSettings {
        var fresh = AppSettings()
        fresh.hasAcceptedConnectionDisclaimer = from.hasAcceptedConnectionDisclaimer
        fresh.hasAcceptedVPNDisclosure = from.hasAcceptedVPNDisclosure
        fresh.hasCompletedOnboarding = from.hasCompletedOnboarding
        fresh.hasChosenLanguage = from.hasChosenLanguage
        fresh.preferredLanguage = from.preferredLanguage
        // Factory reset already uses the optional-default (Off); skip the one-shot migration.
        fresh.hasMigratedSecureDNSOptionalDefault = true
        return fresh
    }
}

extension AppSettings {
    /// Upgrade-safe decoder: missing keys fall back to default property values so adding new
    /// settings never wipes an existing install's persisted preferences.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        egressRegion = try c.decodeIfPresent(String.self, forKey: .egressRegion) ?? egressRegion
        upstreamProxyEnabled = try c.decodeIfPresent(Bool.self, forKey: .upstreamProxyEnabled) ?? upstreamProxyEnabled
        upstreamProxyHost = try c.decodeIfPresent(String.self, forKey: .upstreamProxyHost) ?? upstreamProxyHost
        upstreamProxyPort = try c.decodeIfPresent(Int.self, forKey: .upstreamProxyPort) ?? upstreamProxyPort
        upstreamProxyUseSystem = try c.decodeIfPresent(Bool.self, forKey: .upstreamProxyUseSystem) ?? upstreamProxyUseSystem
        upstreamProxyUsername = try c.decodeIfPresent(String.self, forKey: .upstreamProxyUsername) ?? upstreamProxyUsername
        upstreamProxyPassword = try c.decodeIfPresent(String.self, forKey: .upstreamProxyPassword) ?? upstreamProxyPassword
        protocolSelection = try c.decodeIfPresent(ProtocolSelection.self, forKey: .protocolSelection) ?? protocolSelection
        conduitMode = try c.decodeIfPresent(ConduitMode.self, forKey: .conduitMode) ?? conduitMode
        conduitFallbackToPublic = try c.decodeIfPresent(Bool.self, forKey: .conduitFallbackToPublic) ?? conduitFallbackToPublic
        conduitTimeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .conduitTimeoutSeconds) ?? conduitTimeoutSeconds
        rejectCensoredCountryProxies = try c.decodeIfPresent(Bool.self, forKey: .rejectCensoredCountryProxies) ?? rejectCensoredCountryProxies
        cdnFrontingCustomIpList = try c.decodeIfPresent(String.self, forKey: .cdnFrontingCustomIpList) ?? cdnFrontingCustomIpList
        cdnFrontingCustomSni = try c.decodeIfPresent(String.self, forKey: .cdnFrontingCustomSni) ?? cdnFrontingCustomSni
        cdnFrontingUseBuiltInScan = try c.decodeIfPresent(Bool.self, forKey: .cdnFrontingUseBuiltInScan) ?? cdnFrontingUseBuiltInScan
        cdnFrontingAttemptStrategy = try c.decodeIfPresent(CDNFrontingAttemptStrategy.self, forKey: .cdnFrontingAttemptStrategy) ?? cdnFrontingAttemptStrategy
        beastModeEnabled = try c.decodeIfPresent(Bool.self, forKey: .beastModeEnabled) ?? beastModeEnabled
        smartFallbackChainEnabled = try c.decodeIfPresent(Bool.self, forKey: .smartFallbackChainEnabled) ?? smartFallbackChainEnabled
        autoRetryOnNoInternet = try c.decodeIfPresent(Bool.self, forKey: .autoRetryOnNoInternet) ?? autoRetryOnNoInternet
        fallbackTimeoutCDN = try c.decodeIfPresent(TimeInterval.self, forKey: .fallbackTimeoutCDN) ?? fallbackTimeoutCDN
        fallbackTimeoutAutoBeast = try c.decodeIfPresent(TimeInterval.self, forKey: .fallbackTimeoutAutoBeast) ?? fallbackTimeoutAutoBeast
        fallbackTimeoutDirect = try c.decodeIfPresent(TimeInterval.self, forKey: .fallbackTimeoutDirect) ?? fallbackTimeoutDirect
        disableTimeouts = try c.decodeIfPresent(Bool.self, forKey: .disableTimeouts) ?? disableTimeouts
        autoReconnect = try c.decodeIfPresent(Bool.self, forKey: .autoReconnect) ?? autoReconnect
        connectOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .connectOnLaunch) ?? connectOnLaunch
        vpnOnDemandEnabled = try c.decodeIfPresent(Bool.self, forKey: .vpnOnDemandEnabled) ?? vpnOnDemandEnabled
        vpnOnDemandMode = try c.decodeIfPresent(VPNOnDemandMode.self, forKey: .vpnOnDemandMode) ?? vpnOnDemandMode
        preferredLanguage = try c.decodeIfPresent(AppLanguage.self, forKey: .preferredLanguage) ?? preferredLanguage
        hasAcceptedVPNDisclosure = try c.decodeIfPresent(Bool.self, forKey: .hasAcceptedVPNDisclosure) ?? hasAcceptedVPNDisclosure
        hasAcceptedConnectionDisclaimer = try c.decodeIfPresent(Bool.self, forKey: .hasAcceptedConnectionDisclaimer) ?? hasAcceptedConnectionDisclaimer
        hasCompletedOnboarding = try c.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? hasCompletedOnboarding
        hasChosenLanguage = try c.decodeIfPresent(Bool.self, forKey: .hasChosenLanguage) ?? hasChosenLanguage
        proxyOnlyModeEnabled = try c.decodeIfPresent(Bool.self, forKey: .proxyOnlyModeEnabled) ?? proxyOnlyModeEnabled
        shareProxyOnLocalNetworkEnabled = try c.decodeIfPresent(Bool.self, forKey: .shareProxyOnLocalNetworkEnabled) ?? shareProxyOnLocalNetworkEnabled
        lanHttpProxyPort = try c.decodeIfPresent(Int.self, forKey: .lanHttpProxyPort) ?? lanHttpProxyPort
        lanSocksProxyPort = try c.decodeIfPresent(Int.self, forKey: .lanSocksProxyPort) ?? lanSocksProxyPort
        lanProxyAuthEnabled = try c.decodeIfPresent(Bool.self, forKey: .lanProxyAuthEnabled) ?? lanProxyAuthEnabled
        lanProxyUsername = try c.decodeIfPresent(String.self, forKey: .lanProxyUsername) ?? lanProxyUsername
        lanProxyPassword = try c.decodeIfPresent(String.self, forKey: .lanProxyPassword) ?? lanProxyPassword
        bypassIranIPsEnabled = try c.decodeIfPresent(Bool.self, forKey: .bypassIranIPsEnabled) ?? bypassIranIPsEnabled
        bypassCustomRoutes = try c.decodeIfPresent(String.self, forKey: .bypassCustomRoutes) ?? bypassCustomRoutes
        bypassDomains = try c.decodeIfPresent(String.self, forKey: .bypassDomains) ?? bypassDomains
        bypassStrictModeEnabled = try c.decodeIfPresent(Bool.self, forKey: .bypassStrictModeEnabled) ?? bypassStrictModeEnabled
        secureDNSMode = try c.decodeIfPresent(SecureDNSMode.self, forKey: .secureDNSMode) ?? secureDNSMode
        secureDNSProvider = try c.decodeIfPresent(SecureDNSProvider.self, forKey: .secureDNSProvider) ?? secureDNSProvider
        customDoHURL = try c.decodeIfPresent(String.self, forKey: .customDoHURL) ?? customDoHURL
        customDoTHost = try c.decodeIfPresent(String.self, forKey: .customDoTHost) ?? customDoTHost
        blockCleartextDNS = try c.decodeIfPresent(Bool.self, forKey: .blockCleartextDNS) ?? blockCleartextDNS
        hasMigratedSecureDNSOptionalDefault = try c.decodeIfPresent(Bool.self, forKey: .hasMigratedSecureDNSOptionalDefault) ?? hasMigratedSecureDNSOptionalDefault
        messagingAppsCompatibilityModeEnabled = try c.decodeIfPresent(Bool.self, forKey: .messagingAppsCompatibilityModeEnabled) ?? messagingAppsCompatibilityModeEnabled
        messagingAppsTunnelMTU = try c.decodeIfPresent(MessagingTunnelMTU.self, forKey: .messagingAppsTunnelMTU) ?? messagingAppsTunnelMTU
        adBlockerEnabled = try c.decodeIfPresent(Bool.self, forKey: .adBlockerEnabled) ?? adBlockerEnabled
        adBlockerBlockTrackers = try c.decodeIfPresent(Bool.self, forKey: .adBlockerBlockTrackers) ?? adBlockerBlockTrackers
        adBlockerAllowlist = try c.decodeIfPresent(String.self, forKey: .adBlockerAllowlist) ?? adBlockerAllowlist
        adBlockerCustomBlocklist = try c.decodeIfPresent(String.self, forKey: .adBlockerCustomBlocklist) ?? adBlockerCustomBlocklist
    }
}
