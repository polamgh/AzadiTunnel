import XCTest
@testable import AzadiTunnel

final class OutsideIranDonationPolicyTests: XCTestCase {
    func testPromptsOutsideIranWhenNotYetSupporter() {
        XCTAssertTrue(OutsideIranDonationPolicy.shouldPrompt(originCountryCode: "CA", purchaseState: .notPurchased))
        XCTAssertTrue(OutsideIranDonationPolicy.shouldPrompt(originCountryCode: "us", purchaseState: .unknown))
        XCTAssertTrue(OutsideIranDonationPolicy.shouldPrompt(originCountryCode: " DE ", purchaseState: .expired))
    }

    func testNeverPromptsInsideIranOrUnknownOrigin() {
        XCTAssertFalse(OutsideIranDonationPolicy.shouldPrompt(originCountryCode: "IR", purchaseState: .notPurchased))
        XCTAssertFalse(OutsideIranDonationPolicy.shouldPrompt(originCountryCode: "ir", purchaseState: .unknown))
        XCTAssertFalse(OutsideIranDonationPolicy.shouldPrompt(originCountryCode: nil, purchaseState: .notPurchased))
        XCTAssertFalse(OutsideIranDonationPolicy.shouldPrompt(originCountryCode: "", purchaseState: .notPurchased))
        XCTAssertFalse(OutsideIranDonationPolicy.shouldPrompt(originCountryCode: "123", purchaseState: .notPurchased))
    }

    func testSkipsActiveSupportersAndUITestMode() {
        XCTAssertFalse(OutsideIranDonationPolicy.shouldPrompt(originCountryCode: "CA", purchaseState: .purchased))
        XCTAssertFalse(OutsideIranDonationPolicy.shouldPrompt(originCountryCode: "CA", purchaseState: .subscribed))
        XCTAssertFalse(OutsideIranDonationPolicy.shouldPrompt(originCountryCode: "CA", purchaseState: .notPurchased, isUITestMode: true))
    }
}
