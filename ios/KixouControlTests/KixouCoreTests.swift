import XCTest
@testable import KixouControl

final class KixouSharedTests: XCTestCase {
    func testBaseURLUsesHTTPByDefault() {
        XCTAssertEqual(
            KixouShared.baseURL(host: "192.168.1.60", port: "8080", useHTTPS: false),
            "http://192.168.1.60:8080"
        )
    }

    func testBaseURLUsesHTTPSWhenEnabled() {
        XCTAssertEqual(
            KixouShared.baseURL(host: "kixou.local", port: "8443", useHTTPS: true),
            "https://kixou.local:8443"
        )
    }
}

final class ProfileEnumTests: XCTestCase {
    func testWakeProfileRawValuesMatchBackend() {
        XCTAssertEqual(WakeProfile.keep.rawValue, "KEEP")
        XCTAssertEqual(WakeProfile.stock.rawValue, "STOCK_GAMING")
        XCTAssertEqual(WakeProfile.lightEco.rawValue, "LIGHT_ECO")
        XCTAssertEqual(WakeProfile.ultraEco.rawValue, "ULTRA_ECO")
        XCTAssertEqual(WakeProfile.supremeEco.rawValue, "SUPREME_ECO")
        XCTAssertEqual(WakeProfile.allCases.count, 5)
    }

    func testBootProfileRawValuesMatchBackend() {
        XCTAssertEqual(
            BootProfile.allCases.map(\.rawValue),
            ["STOCK_GAMING", "LIGHT_ECO", "ULTRA_ECO", "SUPREME_ECO"]
        )
    }

    func testProfileTitlesAndDetailsAreNotEmpty() {
        for profile in WakeProfile.allCases {
            XCTAssertFalse(profile.title.isEmpty)
            XCTAssertFalse(profile.detail.isEmpty)
        }
        for profile in BootProfile.allCases {
            XCTAssertFalse(profile.title.isEmpty)
            XCTAssertFalse(profile.detail.isEmpty)
        }
    }
}

final class FormatterTests: XCTestCase {
    func testNumberHandlesNilAndInfinity() {
        XCTAssertEqual(Fmt.number(nil), "--")
        XCTAssertEqual(Fmt.number(.infinity), "--")
        XCTAssertEqual(Fmt.number(12.345, digits: 1), "12.3")
    }

    func testUnits() {
        XCTAssertEqual(Fmt.watts(42.0), "42.0 W")
        XCTAssertEqual(Fmt.celsius(61.6), "62 °C")
        XCTAssertEqual(Fmt.percent(50.4), "50 %")
        XCTAssertEqual(Fmt.mbps(12.34), "12.3 Mbps")
        XCTAssertEqual(Fmt.eur(1.5), "1.50 €")
        XCTAssertEqual(Fmt.kwh(0.25), "0.25 kWh")
    }

    func testStringAndBoolHelpers() {
        XCTAssertNil("".nilIfEmpty)
        XCTAssertEqual("x".nilIfEmpty, "x")
        XCTAssertEqual(true.onOff, "ON")
        XCTAssertEqual(false.onOff, "OFF")
    }
}

final class KeychainTests: XCTestCase {
    func testRoundTripAndDelete() {
        let account = "unit-test-\(UUID().uuidString)"
        KixouKeychain.set("secret", for: account)
        XCTAssertEqual(KixouKeychain.string(for: account), "secret")

        KixouKeychain.set("", for: account)
        XCTAssertNil(KixouKeychain.string(for: account))
    }
}
