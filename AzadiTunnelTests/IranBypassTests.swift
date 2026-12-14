import XCTest
@testable import AzadiTunnel

final class IranBypassTests: XCTestCase {
    func testShouldBypassDNSMatchesIrNonIrAndCustomDomains() {
        var settings = AppSettings()
        settings.bypassIranIPsEnabled = false
        XCTAssertFalse(IranBypassDomains.shouldBypassDNS(domain: "samanbank.ir", settings: settings))

        settings.bypassIranIPsEnabled = true
        settings.bypassDomains = "mybank.example.com, custom-iran.org"

        XCTAssertTrue(IranBypassDomains.shouldBypassDNS(domain: "samanbank.ir", settings: settings))
        XCTAssertTrue(IranBypassDomains.shouldBypassDNS(domain: "ebanking.bankmellat.ir", settings: settings))
        XCTAssertTrue(IranBypassDomains.shouldBypassDNS(domain: "digikala.com", settings: settings))
        XCTAssertTrue(IranBypassDomains.shouldBypassDNS(domain: "cdn.aparat.com", settings: settings))
        XCTAssertTrue(IranBypassDomains.shouldBypassDNS(domain: "varzesh3.com", settings: settings))
        XCTAssertTrue(IranBypassDomains.shouldBypassDNS(domain: "api.mybank.example.com", settings: settings))
        XCTAssertTrue(IranBypassDomains.shouldBypassDNS(domain: "custom-iran.org", settings: settings))

        // Protected foreign & messaging domains must NEVER bypass the VPN tunnel.
        XCTAssertFalse(IranBypassDomains.shouldBypassDNS(domain: "google.com", settings: settings))
        XCTAssertFalse(IranBypassDomains.shouldBypassDNS(domain: "www.youtube.com", settings: settings))
        XCTAssertFalse(IranBypassDomains.shouldBypassDNS(domain: "instagram.com", settings: settings))
        XCTAssertFalse(IranBypassDomains.shouldBypassDNS(domain: "telegram.org", settings: settings))
        XCTAssertFalse(IranBypassDomains.shouldBypassDNS(domain: "web.whatsapp.com", settings: settings))
    }

    func testBypassRoutesAggregateMergesAdjacentAndRedundantCIDRs() {
        let input = BypassRoutes.parseList([
            "185.143.232.0/24",
            "185.143.233.0/24",
            "185.143.233.122/32", // redundant inside 185.143.233.0/24
            "5.106.4.1/32",
            "5.106.0.0/16",       // supersedes 5.106.4.1/32
        ])
        let aggregated = BypassRoutes.aggregate(input)
        let cidrs = aggregated.map(\.cidr)
        XCTAssertEqual(cidrs, ["5.106.0.0/16", "185.143.232.0/23"])
    }

    func testBundledIranCIDRCoversKeyIranianServices() {
        let routes = BypassRoutes.parseList(BundledIranCIDR.lines)
        XCTAssertGreaterThan(routes.count, 1500)
        // Digikala, Snapp/ArvanCloud, Divar, Shaparak, Bank Mellat, MCI
        let keyIPs = [
            "185.188.104.12",
            "185.143.233.122",
            "185.166.104.6",
            "185.167.73.34",
            "176.56.157.136",
            "5.106.4.1",
        ]
        for ip in keyIPs {
            XCTAssertTrue(
                routes.contains { BypassRoutes.contains(ip: ip, in: $0) },
                "Expected bundled Iran CIDR list to cover \(ip)"
            )
        }
    }
}
