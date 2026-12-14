import XCTest
@testable import AzadiTunnel

final class AdBlockerEngineTests: XCTestCase {
    override func tearDown() {
        var settings = AppSettings()
        settings.adBlockerEnabled = false
        AdBlockerEngine.shared.reload(settings: settings)
        super.tearDown()
    }

    func testBlocksGlobalAndIranianAdsAndSubdomains() {
        var settings = AppSettings()
        settings.adBlockerEnabled = true
        settings.adBlockerBlockTrackers = true
        AdBlockerEngine.shared.reload(settings: settings)

        XCTAssertTrue(AdBlockerEngine.shared.shouldBlock(domain: "doubleclick.net", settings: settings))
        XCTAssertTrue(AdBlockerEngine.shared.shouldBlock(domain: "pubads.g.doubleclick.net", settings: settings))
        XCTAssertTrue(AdBlockerEngine.shared.shouldBlock(domain: "adservice.google.com", settings: settings))
        XCTAssertTrue(AdBlockerEngine.shared.shouldBlock(domain: "cdn.yektanet.com", settings: settings))
        XCTAssertTrue(AdBlockerEngine.shared.shouldBlock(domain: "api.tapsell.ir", settings: settings))
        XCTAssertTrue(AdBlockerEngine.shared.shouldBlock(domain: "adivery.com", settings: settings))
        XCTAssertFalse(AdBlockerEngine.shared.shouldBlock(domain: "www.google.com", settings: settings))
        XCTAssertFalse(AdBlockerEngine.shared.shouldBlock(domain: "google.com", settings: settings))
        XCTAssertFalse(AdBlockerEngine.shared.shouldBlock(domain: "apple.com", settings: settings))
    }

    func testAllowlistAndCustomBlocklist() {
        var settings = AppSettings()
        settings.adBlockerEnabled = true
        settings.adBlockerAllowlist = "yektanet.com\n"
        settings.adBlockerCustomBlocklist = "custom-ads.example"
        AdBlockerEngine.shared.reload(settings: settings)

        XCTAssertFalse(AdBlockerEngine.shared.shouldBlock(domain: "cdn.yektanet.com", settings: settings))
        XCTAssertTrue(AdBlockerEngine.shared.shouldBlock(domain: "banner.custom-ads.example", settings: settings))
    }

    func testTrackerToggleControlsAnalyticsBlocking() {
        var settings = AppSettings()
        settings.adBlockerEnabled = true
        settings.adBlockerBlockTrackers = false
        AdBlockerEngine.shared.reload(settings: settings)
        XCTAssertFalse(AdBlockerEngine.shared.shouldBlock(domain: "google-analytics.com", settings: settings))

        settings.adBlockerBlockTrackers = true
        AdBlockerEngine.shared.reload(settings: settings)
        XCTAssertTrue(AdBlockerEngine.shared.shouldBlock(domain: "google-analytics.com", settings: settings))
    }

    func testParsesOISDAdGuardAndHostsFormats() {
        let sample = """
        # comment
        ! adguard comment
        @@||allowed.example.com^
        ads.oisd.example
        ||banner.adguard.example^
        ||special.example^$dnsrewrite=1.2.3.4
        0.0.0.0 hosts.ad.example
        127.0.0.1 www.google.com
        """
        let parsed = AdBlockerEngine.parseBlocklistText(sample)
        XCTAssertTrue(parsed.contains("ads.oisd.example"))
        XCTAssertTrue(parsed.contains("banner.adguard.example"))
        XCTAssertTrue(parsed.contains("hosts.ad.example"))
        XCTAssertFalse(parsed.contains("allowed.example.com"))
        XCTAssertFalse(parsed.contains("special.example"))
        XCTAssertFalse(parsed.contains("www.google.com"))
    }

    func testHashTableRoundTripAndLegacySettingsDecode() throws {
        let encoded = AdBlockerEngine.encodeHashTable(domains: ["ads.example.com", "tracker.example.org"])
        let decoded = AdBlockerEngine.decodeHashTable(encoded)
        XCTAssertEqual(decoded.count, 2)
        XCTAssertTrue(AdBlockerEngine.matchesAnySuffix("sub.ads.example.com", in: decoded))
        XCTAssertFalse(AdBlockerEngine.matchesAnySuffix("example.com", in: decoded))

        // Legacy JSON missing all adBlocker* keys must still decode without losing existing preferences.
        let legacyJSON = #"{"egressRegion":"DE","hasCompletedOnboarding":true,"hasChosenLanguage":true}"#
        let decodedSettings = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decodedSettings.egressRegion, "DE")
        XCTAssertTrue(decodedSettings.hasCompletedOnboarding)
        XCTAssertTrue(decodedSettings.hasChosenLanguage)
        XCTAssertFalse(decodedSettings.adBlockerEnabled)
        XCTAssertTrue(decodedSettings.adBlockerBlockTrackers)
    }
}
