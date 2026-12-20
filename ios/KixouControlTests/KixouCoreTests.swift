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
        XCTAssertEqual(Fmt.eur(1.5), "1.50 €")
        XCTAssertEqual(Fmt.kwh(0.25), "0.25 kWh")
    }

    func testStringAndBoolHelpers() {
        XCTAssertNil("".nilIfEmpty)
        XCTAssertEqual("x".nilIfEmpty, "x")
        XCTAssertEqual(true.onOff, "ON")
        XCTAssertEqual(false.onOff, "OFF")
    }

    func testIntFallbackAndRounding() {
        XCTAssertEqual(Fmt.int(nil), "--")
        XCTAssertEqual(Fmt.int(.infinity), "--")
        XCTAssertEqual(Fmt.int(61.6), "62")
        XCTAssertEqual(Fmt.int(61.4), "61")
    }

    func testClockAndBytesFallbacks() {
        XCTAssertEqual(Fmt.clock(nil), "--:--")
        XCTAssertNotEqual(Fmt.clock(0), "--:--")
        XCTAssertEqual(Fmt.bytes(nil), "--")
        XCTAssertFalse(Fmt.bytes(0).isEmpty)
    }
}

final class EcoScoreTests: XCTestCase {
    func testMissingOrInvalidBaselineReturnsZero() {
        XCTAssertEqual(EcoScore.value(savedW: nil, baselineW: 100), 0)
        XCTAssertEqual(EcoScore.value(savedW: 20, baselineW: nil), 0)
        XCTAssertEqual(EcoScore.value(savedW: 20, baselineW: 0), 0)
        XCTAssertEqual(EcoScore.value(savedW: 20, baselineW: -10), 0)
    }

    func testScoreIsPercentageAndClamped() {
        XCTAssertEqual(EcoScore.value(savedW: 25, baselineW: 100), 25)
        XCTAssertEqual(EcoScore.value(savedW: 30, baselineW: 80), 37)
        XCTAssertEqual(EcoScore.value(savedW: 0, baselineW: 100), 0)
        XCTAssertEqual(EcoScore.value(savedW: -15, baselineW: 100), 0)
        XCTAssertEqual(EcoScore.value(savedW: 140, baselineW: 100), 100)
    }
}

final class EnergyModelTests: XCTestCase {
    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    func testEnergySummaryDecodesSeriesWindowsAndTariff() throws {
        let json = """
        {
          "range": "24h",
          "days": 1,
          "bucket_seconds": 3600,
          "series": [
            {"t": 1700000000, "kwh": 0.05, "avg_w": 42.5, "peak_w": 88.0},
            {"t": 1700003600, "kwh": 0.04, "avg_w": 38.0, "peak_w": 70.5}
          ],
          "window": {"kwh": 1.2, "avg_w": 50.0, "peak_w": 120.0, "samples": 10, "cost_eur": 0.30},
          "today": {"kwh": 0.5, "avg_w": 20.8, "peak_w": 60.0, "samples": 5, "cost_eur": 0.12},
          "week": {"kwh": 3.4, "avg_w": 20.2, "peak_w": 100.0, "samples": 30, "cost_eur": 0.85},
          "tariff_eur_kwh": 0.2516,
          "config": {"tariff_eur_kwh": 0.2516}
        }
        """
        let summary = try makeDecoder().decode(EnergySummary.self, from: Data(json.utf8))
        XCTAssertEqual(summary.range, "24h")
        XCTAssertEqual(summary.days, 1)
        XCTAssertEqual(summary.bucketSeconds, 3600)
        XCTAssertEqual(summary.series.count, 2)
        XCTAssertEqual(summary.series[0].avgW ?? 0, 42.5, accuracy: 0.001)
        XCTAssertEqual(summary.series[1].t, 1700003600)
        XCTAssertEqual(summary.window?.costEur ?? 0, 0.30, accuracy: 0.001)
        XCTAssertEqual(summary.today?.samples, 5)
        XCTAssertEqual(summary.week?.avgW ?? 0, 20.2, accuracy: 0.001)
        XCTAssertEqual(summary.tariffEurKwh ?? 0, 0.2516, accuracy: 0.0001)
        XCTAssertEqual(summary.config?.tariffEurKwh ?? 0, 0.2516, accuracy: 0.0001)
    }

    func testMonthlyReportDecodesTotalsSeriesAndProfiles() throws {
        let json = """
        {
          "days": 30,
          "since": 1700000000,
          "kwh": 12.5,
          "cost_eur": 3.15,
          "co2_kg": 0.7,
          "avg_w": 17.4,
          "peak_w": 210.0,
          "samples": 1440,
          "tariff_eur_kwh": 0.2516,
          "co2_g_per_kwh": 56.0,
          "series": [
            {"date": "2026-12-19", "kwh": 0.42, "avg_w": 17.5, "peak_w": 85.0}
          ],
          "profiles": [
            {"profile": "ULTRA_ECO", "samples": 120, "avg_w": 12.0, "peak_w": 30.0},
            {"profile": "STOCK_GAMING", "samples": 60, "avg_w": 45.0, "peak_w": 120.0},
            {"profile": "UNKNOWN", "samples": 1, "avg_w": 10.0, "peak_w": 11.0}
          ]
        }
        """
        let report = try makeDecoder().decode(MonthlyReport.self, from: Data(json.utf8))
        XCTAssertEqual(report.days, 30)
        XCTAssertEqual(report.since, 1700000000)
        XCTAssertEqual(report.kwh ?? 0, 12.5, accuracy: 0.001)
        XCTAssertEqual(report.costEur ?? 0, 3.15, accuracy: 0.001)
        XCTAssertEqual(report.co2Kg ?? 0, 0.7, accuracy: 0.001)
        XCTAssertEqual(report.avgW ?? 0, 17.4, accuracy: 0.001)
        XCTAssertEqual(report.peakW ?? 0, 210.0, accuracy: 0.001)
        XCTAssertEqual(report.samples, 1440)
        XCTAssertEqual(report.tariffEurKwh ?? 0, 0.2516, accuracy: 0.0001)
        XCTAssertEqual(report.co2GPerKwh ?? 0, 56.0, accuracy: 0.001)
        XCTAssertEqual(report.series.count, 1)
        XCTAssertEqual(report.series[0].id, "2026-12-19")
        XCTAssertEqual(report.series[0].peakW ?? 0, 85.0, accuracy: 0.001)
        XCTAssertEqual(report.profiles.map(\.title), ["Ultra éco", "Stock", "UNKNOWN"])
        XCTAssertEqual(report.profiles[0].samples, 120)
    }

    func testEnergySavingsDecodesPowerAndTotals() throws {
        let json = """
        {
          "current_w": 20.0,
          "baseline_w": 80.0,
          "saved_w": 60.0,
          "saved_kwh_day": 1.44,
          "saved_eur_day": 0.36,
          "saved_eur_month": 10.9,
          "cumulative_wh_saved": 500.0,
          "lifetime_wh_saved": 9000.0,
          "kwh_price": 0.25
        }
        """
        let savings = try makeDecoder().decode(EnergySavings.self, from: Data(json.utf8))
        XCTAssertEqual(savings.currentW ?? 0, 20.0, accuracy: 0.001)
        XCTAssertEqual(savings.baselineW ?? 0, 80.0, accuracy: 0.001)
        XCTAssertEqual(savings.savedW ?? 0, 60.0, accuracy: 0.001)
        XCTAssertEqual(savings.savedEurMonth ?? 0, 10.9, accuracy: 0.001)
        XCTAssertEqual(savings.lifetimeWhSaved ?? 0, 9000.0, accuracy: 0.001)
        XCTAssertEqual(EcoScore.value(savedW: savings.savedW, baselineW: savings.baselineW), 75)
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

final class AppleIntelligenceTests: XCTestCase {
    func testFolderNameMapsDotsToUnderscores() {
        XCTAssertEqual(AppleIntelligenceCatalog.folderName(forAssetType: "com.apple.MobileAsset.UAF.FM.GenerativeModels"),
                       "com_apple_MobileAsset_UAF_FM_GenerativeModels")
    }

    func testCatalogCoversThreeUAFTypesAndLocations() {
        XCTAssertEqual(AppleIntelligenceCatalog.types.map(\.id), [
            "com.apple.MobileAsset.UAF.FM.GenerativeModels",
            "com.apple.MobileAsset.UAF.FM.Overrides",
            "com.apple.MobileAsset.UAF.FM.Visual"
        ])
        let generative = AppleIntelligenceCatalog.types[0]
        XCTAssertEqual(AppleIntelligenceCatalog.assetsFolder(for: generative),
                       "/private/var/MobileAsset/AssetsV2/com_apple_MobileAsset_UAF_FM_GenerativeModels")
        XCTAssertEqual(AppleIntelligenceCatalog.purposeFolder(for: generative),
                       AppleIntelligenceCatalog.assetsFolder(for: generative) + "/purpose_auto")
        XCTAssertEqual(AppleIntelligenceCatalog.preinstalledRoots.count, 2)
        XCTAssertTrue(AppleIntelligenceCatalog.types.allSatisfy { !$0.assetSets.isEmpty })
    }

    func testAppleIntelligenceFolderFilter() {
        XCTAssertTrue(AppleIntelligenceCatalog.isAppleIntelligenceFolder("com_apple_MobileAsset_UAF_FM_Visual"))
        XCTAssertTrue(AppleIntelligenceCatalog.isAppleIntelligenceFolder("/var/MobileAsset/AssetsV2/com_apple_MobileAsset_UAF_FM_GenerativeModels"))
        XCTAssertFalse(AppleIntelligenceCatalog.isAppleIntelligenceFolder("com_apple_MobileAsset_TTSAXResourceModelAssets"))
        XCTAssertFalse(AppleIntelligenceCatalog.isAppleIntelligenceFolder("com_apple_MobileAsset_UAF_IF_Planner"))
    }

    func testQueryParserReadsAssetsAndErrors() {
        let assets: [[String: Any]] = [
            ["id": "hash.asset", "state": 3, "size": 33_800_000, "downloadSize": 12_000_000],
            ["id": "", "state": 1]
        ]
        let parsed = AppleIntelligenceQueryParser.parse([
            "ok": true,
            "code": 0,
            "assets": assets
        ])
        XCTAssertTrue(parsed.ok)
        XCTAssertNil(parsed.error)
        XCTAssertEqual(parsed.assets.count, 1)
        XCTAssertEqual(parsed.assets[0].size, 33_800_000)
        XCTAssertEqual(parsed.assets[0].state, 3)

        let scan = AppleIntelligenceScan(type: AppleIntelligenceCatalog.types[0], queryOK: false, assets: parsed.assets)
        XCTAssertEqual(scan.totalBytes, 33_800_000)

        let denied = AppleIntelligenceQueryParser.parse([
            "ok": false,
            "code": 2,
            "error": "requête refusée (code 2)"
        ])
        XCTAssertFalse(denied.ok)
        XCTAssertEqual(denied.code, 2)
        XCTAssertTrue(denied.assets.isEmpty)
    }
}
