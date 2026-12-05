import Foundation
import XCTest
@testable import RulvoMacRules

final class RulvoMacCoreTests: XCTestCase {
    func testAppSelectionAndBypassTools() {
        XCTAssertTrue(MacFocusRules.canSelect("com.example.game", owner: "com.hengshuimode.simulator.mac"))
        XCTAssertFalse(MacFocusRules.canSelect("com.apple.Finder", owner: "com.hengshuimode.simulator.mac"))
        XCTAssertFalse(MacFocusRules.canSelect("com.apple.ActivityMonitor", owner: "com.hengshuimode.simulator.mac"))
        XCTAssertTrue(MacFocusRules.isBypassTool("com.apple.Terminal"))
        XCTAssertFalse(MacFocusRules.isBypassTool("com.apple.Safari"))
    }

    func testCuratedCategoryFallback() {
        XCTAssertEqual(MacApplicationCategory.identifier(for: nil, bundleIdentifier: "com.tencent.xinWeChat"), "social-networking")
        XCTAssertEqual(MacApplicationCategory.identifier(for: nil, bundleIdentifier: "com.valvesoftware.steam"), "games")
        XCTAssertEqual(MacApplicationCategory.identifier(for: nil, bundleIdentifier: "tv.danmaku.bili"), "video")
    }

    func testDomainMatcherAndWebsitePolicy() {
        XCTAssertEqual(MacDomainMatcher.normalize("https://www.Bilibili.com/video/BV123"), "bilibili.com")
        XCTAssertTrue(MacDomainMatcher.matches(host: "https://live.bilibili.com/1", rule: "bilibili.com"))
        XCTAssertFalse(MacDomainMatcher.matches(host: "https://notbilibili.com", rule: "bilibili.com"))

        let policy = MacApplicationRestrictionPolicy(
            scope: .selectedApplications,
            websiteBlockingEnabled: true,
            blockedDomains: ["bilibili.com", "youtube.com"]
        )
        XCTAssertTrue(policy.isConfigured)
        XCTAssertEqual(policy.matchedBlockedDomain(for: "https://space.bilibili.com/99"), "bilibili.com")
        XCTAssertNil(policy.matchedBlockedDomain(for: "https://developer.apple.com"))
    }

    func testExchangeProtocolAndLegacyDecode() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let exchange = MacRestrictionExchange(directory: dir)
        let now = Date(timeIntervalSince1970: 1000)

        let status = MacRestrictionExchange.ServiceStatus(
            instanceID: UUID(),
            updatedAt: now,
            configured: true,
            scopeTitle: "全部应用",
            blockedCount: 0,
            allowedCount: 2,
            websiteRuleCount: 4,
            enforcementMode: "terminate",
            version: "1.0.0"
        )
        try exchange.publishServiceStatus(status)
        XCTAssertEqual(exchange.serviceStatus(), status)

        let legacyJSON = #"{"instanceID":"268AB1DF-CA07-436A-A1C2-3FD059EE2D82","updatedAt":1000,"configured":true}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(MacRestrictionExchange.ServiceStatus.self, from: legacyJSON)
        XCTAssertTrue(decoded.configured)
        XCTAssertNil(decoded.scopeTitle)

        let schedule = MacRestrictionExchange.Schedule(
            windows: [
                .init(id: "hengshui.class.1", start: now, end: now.addingTimeInterval(60), label: "作息屏蔽"),
                .init(id: "hengshui.exam.1", start: now.addingTimeInterval(120), end: now.addingTimeInterval(180), label: "考试屏蔽")
            ],
            hardcoreDeadline: now.addingTimeInterval(30)
        )
        XCTAssertTrue(schedule.isActive(at: now))
        XCTAssertFalse(schedule.isActive(at: now.addingTimeInterval(40)))
        XCTAssertTrue(schedule.isActive(at: now.addingTimeInterval(150)))
    }

    func testWatchdogPlistGeneration() throws {
        let data = try WatchdogLaunchAgent.plistData(executablePath: "/Applications/RulvoMac.app/Contents/MacOS/RulvoMac")
        let plist = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(plist["Label"] as? String, WatchdogLaunchAgent.label)
        let keepAlive = try XCTUnwrap(plist["KeepAlive"] as? [String: Bool])
        XCTAssertEqual(keepAlive["SuccessfulExit"], false)
    }

    func testAntiDeleteImmutableLockAndUnlock() throws {
        let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("rulvo-lock-test-\(UUID().uuidString).txt")
        try "locked".write(to: tempFile, atomically: true, encoding: .utf8)
        defer {
            try? AppDeleteProtection.setImmutable(false, at: tempFile)
            try? FileManager.default.removeItem(at: tempFile)
        }
        try AppDeleteProtection.setImmutable(true, at: tempFile)
        XCTAssertTrue(AppDeleteProtection.isImmutable(at: tempFile))
        XCTAssertThrowsError(try FileManager.default.removeItem(at: tempFile))

        try AppDeleteProtection.setImmutable(false, at: tempFile)
        XCTAssertFalse(AppDeleteProtection.isImmutable(at: tempFile))
        XCTAssertNoThrow(try FileManager.default.removeItem(at: tempFile))
    }
}
