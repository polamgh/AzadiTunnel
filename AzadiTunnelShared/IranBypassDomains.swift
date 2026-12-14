import Foundation

/// Identifies Iranian domains and user-configured bypass domains whose DNS queries should resolve
/// directly via local/Iranian DNS (outside the VPN tunnel) and stay on IPv4 when Bypass Iran is ON.
///
/// Resolving `.ir` and Iranian services through a foreign Psiphon exit often fails (banks and
/// Iranian authoritative DNS servers geo-block non-Iranian IPs) or returns foreign CDN edge IPs
/// that miss Iran's IPv4 `excludedRoutes`.
enum IranBypassDomains {
    /// Major non-`.ir` domains hosted/operated for Iranian users (banks, e-commerce, media,
    /// payment gateways, messengers, and services that enforce Iranian-IP access).
    static let nonIrIranianDomains: Set<String> = [
        // E-commerce, marketplaces & delivery
        "digikala.com",
        "digistyle.com",
        "fidibo.com",
        "okala.com",
        "basalam.com",
        "torob.com",
        "sheypoor.com",
        "alopeyk.com",
        "snapp.market",
        "snapp.doctor",
        "snapp.cab",
        "snapp.express",
        "snapp.trip",
        "snappfood.com",
        "snapptrip.com",
        "jabama.com",
        "mrbilit.com",
        "flightio.com",
        "timcheh.com",
        "esam.ir",
        "banimode.com",
        "khanoumi.com",
        "kalatik.com",
        "mobit.ir",
        "meghdadit.com",

        // Media, streaming, sports & news
        "aparat.com",
        "filimo.com",
        "telewebion.com",
        "varzesh3.com",
        "tarafdari.com",
        "tasnimnews.com",
        "mehrnews.com",
        "asriran.com",
        "entekhab.ir",
        "digiato.com",
        "downloadha.com",
        "yasdl.com",
        "sarzamindownload.com",
        "virgool.io",
        "namasha.com",
        "tamasha.com",
        "anten.ir",

        // Banking, payment gateways & fintech
        "zarinpal.com",
        "blubank.com",
        "behpardakht.com",
        "sb24.com",
        "mydigipay.com",
        "asanpardakht.com",
        "nextpay.org",
        "vandar.io",
        "ramzinex.com",
        "exir.io",
        "tabdeal.org",
        "ompfinex.com",
        "aban.io",
        "abantether.com",
        "bankino.digital",
        "abplus.ir",

        // Iranian apps, maps, cloud, jobs & education
        "bale.ai",
        "eitaa.com",
        "gap.im",
        "igap.net",
        "neshan.org",
        "arvancloud.com",
        "abrnoc.com",
        "parspack.com",
        "iran.host",
        "karboom.io",
        "quera.org",
        "maktabkhooneh.org",
        "faradars.org",
        "toplearn.com",
        "ghasedak.me",
        "kavenegar.com",
        "raychat.io",
        "goftino.com",
        "sibapp.com",
        "sibche.com",
        "anardoni.com",
        "pishkhan24.com",
        "bimebazar.com",
        "bimeh.com",
        "azki.com",
    ]

    /// Global/foreign domains that must ALWAYS resolve inside the VPN tunnel, even if a user
    /// accidentally types them or a list overlaps.
    private static let neverBypassSuffixes: [String] = [
        "google.com",
        "googleapis.com",
        "gstatic.com",
        "youtube.com",
        "youtu.be",
        "googlevideo.com",
        "instagram.com",
        "cdninstagram.com",
        "facebook.com",
        "fbcdn.net",
        "twitter.com",
        "x.com",
        "twimg.com",
        "tiktok.com",
        "telegram.org",
        "t.me",
        "whatsapp.com",
        "whatsapp.net",
        "signal.org",
        "apple.com",
        "icloud.com",
        "github.com",
        "psiphon3.com",
        "s3.amazonaws.com",
    ]

    /// True when `rawDomain` should resolve via direct local/Iranian DNS and suppress AAAA
    /// so its IPv4 traffic hits `NEIPv4Settings.excludedRoutes`.
    static func shouldBypassDNS(domain rawDomain: String, settings: AppSettings) -> Bool {
        guard settings.bypassIranIPsEnabled else { return false }

        let domain = normalize(rawDomain)
        guard !domain.isEmpty else { return false }

        if MessagingAppsConfiguration.isProtectedDomain(domain) || matchesProtected(domain) {
            return false
        }

        // 1. All `.ir` domains (banks, gov, Shaparak, Snapp, Divar, Irancell, MCI, etc.).
        if domain == "ir" || domain.hasSuffix(".ir") {
            return true
        }

        // 2. Curated major non-`.ir` Iranian domains (exact or subdomain).
        if matchesAnySuffix(domain, in: nonIrIranianDomains) {
            return true
        }

        // 3. User-configured custom bypass domains (exact or subdomain).
        if !settings.bypassDomains.isEmpty {
            let custom = parsedCustomBypassDomains(settings.bypassDomains)
            if !custom.isEmpty, matchesAnySuffix(domain, in: custom) {
                return true
            }
        }

        return false
    }

    static func parsedCustomBypassDomains(_ blob: String) -> Set<String> {
        var out = Set<String>()
        for token in BypassRoutes.tokenize(blob) {
            let norm = normalize(token)
            if !norm.isEmpty && !BypassRoutes.isValidIPv4(norm) {
                out.insert(norm)
            }
        }
        return out
    }

    private static func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("https://") { s.removeFirst(8) }
        else if s.hasPrefix("http://") { s.removeFirst(7) }
        if let slash = s.firstIndex(of: "/") { s = String(s[..<slash]) }
        if let colon = s.firstIndex(of: ":") { s = String(s[..<colon]) }
        if s.hasPrefix("*.") { s.removeFirst(2) }
        while s.hasPrefix(".") { s.removeFirst() }
        while s.hasSuffix(".") { s.removeLast() }
        return s
    }

    private static func matchesProtected(_ domain: String) -> Bool {
        for suffix in neverBypassSuffixes {
            if domain == suffix || domain.hasSuffix(".\(suffix)") {
                return true
            }
        }
        return false
    }

    private static func matchesAnySuffix(_ domain: String, in set: Set<String>) -> Bool {
        var current = domain[...]
        while !current.isEmpty {
            if set.contains(String(current)) {
                return true
            }
            guard let dot = current.firstIndex(of: ".") else { break }
            current = current[current.index(after: dot)...]
        }
        return false
    }
}
