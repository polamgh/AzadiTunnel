import Foundation

/// Downloads and caches a compact DNS ad-block list (OISD Small with AdGuard DNS filter fallback)
/// into App Group storage as a packed UInt64 FNV-1a hash table for the Packet Tunnel extension.
enum AdBlockerListService {
    private static let sourceURLs: [URL] = [
        URL(string: "https://small.oisd.nl/domainswild2")!,
        URL(string: "https://cdn.jsdelivr.net/gh/AdguardTeam/FiltersRegistry@master/filters/filter_15_DnsFilter/filter.txt")!,
        URL(string: "https://adguardteam.github.io/AdGuardSDNSFilter/Filters/filter.txt")!,
    ]

    /// Refetch automatically only when cache is missing or older than 24 hours (unless `force`).
    private static let maxCacheAge: TimeInterval = 24 * 60 * 60

    enum RefreshResult {
        case updated(count: Int)
        case skippedFresh(count: Int)
        case usedCache(count: Int)
        case usedBundled(count: Int)
    }

    @discardableResult
    static func refresh(force: Bool) async -> RefreshResult {
        let store = SharedSettingsStore.shared
        let cachedCount = store.adBlockerListCount

        if !force,
           let updated = store.adBlockerListUpdatedAt,
           Date().timeIntervalSince(updated) < maxCacheAge,
           cachedCount > 0 {
            return .skippedFresh(count: store.effectiveAdBlockerListCount)
        }

        SharedLogger.shared.log(
            .adBlockerListFetchStarted,
            detail: "force=\(force) sources=\(sourceURLs.count)"
        )

        for url in sourceURLs {
            if let domains = await download(url) {
                store.storeAdBlockerDomains(domains)
                SharedLogger.shared.log(
                    .adBlockerListFetchOk,
                    detail: "count=\(domains.count) host=\(url.host ?? "?")"
                )
                _ = await VPNController.shared.sendProviderMessage("ad-blocker:reload")
                return .updated(count: store.effectiveAdBlockerListCount)
            }
        }

        if cachedCount > 0 {
            SharedLogger.shared.log(
                .adBlockerListCacheUsed,
                detail: "count=\(cachedCount) reason=fetch_failed"
            )
            return .usedCache(count: store.effectiveAdBlockerListCount)
        }

        SharedLogger.shared.log(
            .adBlockerListFetchFailed,
            detail: "reason=no_cache_using_bundled count=\(BundledAdBlockDomains.totalBuiltInCount)"
        )
        return .usedBundled(count: BundledAdBlockDomains.totalBuiltInCount)
    }

    private static func download(_ url: URL) async -> [String]? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let text = String(data: data, encoding: .utf8) else {
                SharedLogger.shared.log(
                    .adBlockerListFetchFailed,
                    detail: "url=\(url.host ?? "?") status=non_200"
                )
                return nil
            }
            let domains = AdBlockerEngine.parseBlocklistText(text)
            guard domains.count >= 500 else {
                SharedLogger.shared.log(
                    .adBlockerListFetchFailed,
                    detail: "url=\(url.host ?? "?") reason=too_few_domains count=\(domains.count)"
                )
                return nil
            }
            return domains
        } catch {
            SharedLogger.shared.log(
                .adBlockerListFetchFailed,
                detail: "url=\(url.host ?? "?") error=\(error.localizedDescription)"
            )
            return nil
        }
    }
}
