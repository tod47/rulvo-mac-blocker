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
                .init(id: "hengshui.class.2", start: now.addingTimeInterval(120), end: now.addingTimeInterval(180), label: "作息屏蔽"),
                .init(id: "hengshui.reserved.2026-12-09.1", start: now.addingTimeInterval(86400), end: now.addingTimeInterval(90000), label: "次日预约")
            ],
            hardcoreDeadline: nil,
            sessionLock: .init(locked: true, expiresAt: now.addingTimeInterval(240), label: "作息会话进行中")
        )
        // Class 1 active: both blocking and config lock are on
        XCTAssertTrue(schedule.isActive(at: now.addingTimeInterval(10)))
        XCTAssertTrue(schedule.isConfigurationLocked(at: now.addingTimeInterval(10)))
        // Break between Class 1 and Class 2: apps are NOT blocked, but config stays LOCKED
        XCTAssertFalse(schedule.isActive(at: now.addingTimeInterval(90)))
        XCTAssertTrue(schedule.isConfigurationLocked(at: now.addingTimeInterval(90)))
        // Trailing non-blocking stage before returning to Home: config still LOCKED via sessionLock
        XCTAssertFalse(schedule.isActive(at: now.addingTimeInterval(210)))
        XCTAssertTrue(schedule.isConfigurationLocked(at: now.addingTimeInterval(210)))
        // After session ends and returns to Home (only future-day reservation remains): config UNLOCKED
        let homeWithFutureReservation = MacRestrictionExchange.Schedule(
            windows: [.init(id: "hengshui.reserved.2026-12-09.1", start: now.addingTimeInterval(86400), end: now.addingTimeInterval(90000))],
            hardcoreDeadline: nil,
            sessionLock: nil
        )
        XCTAssertFalse(homeWithFutureReservation.isActive(at: now))
        XCTAssertFalse(homeWithFutureReservation.isConfigurationLocked(at: now))
        // Legacy schedule (without sessionLock) STILL locks during break between two class windows
        let legacyScheduleWithBreak = MacRestrictionExchange.Schedule(
            windows: [
                .init(id: "hengshui.class.1", start: now, end: now.addingTimeInterval(60)),
                .init(id: "hengshui.class.2", start: now.addingTimeInterval(120), end: now.addingTimeInterval(180))
            ],
            hardcoreDeadline: nil,
            sessionLock: nil
        )
        XCTAssertFalse(legacyScheduleWithBreak.isActive(at: now.addingTimeInterval(90)))
        XCTAssertTrue(legacyScheduleWithBreak.isConfigurationLocked(at: now.addingTimeInterval(90)))

        // Theme colors & desktop alarm schedule round-trip
        let theme = MacRestrictionExchange.ThemeColors(
            primaryHex: "#1F6E43",
            softAccentHex: "#DCEEE3",
            darkPrimaryHex: "#9BE0B8",
            darkSoftAccentHex: "#21382C",
            darkSurfaceHex: "#17201B",
            updatedAt: now
        )
        try exchange.publishThemeColors(theme)
        XCTAssertEqual(exchange.themeColors(), theme)

        let alarm = MacRestrictionExchange.AlarmEvent(
            id: "alarm.1",
            fireDate: now.addingTimeInterval(300),
            kind: .rest,
            title: "休息时间",
            modeLine: "作息模式 ｜ 严格",
            soundFileName: "hengshui-rest-start.caf",
            isSilent: false
        )
        try exchange.publishAlarmSchedule(.init(alarms: [alarm], updatedAt: now))
        XCTAssertEqual(exchange.alarmSchedule()?.alarms, [alarm])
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

    func testPerSlotBlockingProfileAndAgentExchangeRoundTrip() throws {
        let codingProfile = try XCTUnwrap(MacRestrictionExchange.BlockingProfile.builtInTemplates.first { $0.id == "coding" })
        let policy = MacApplicationRestrictionPolicy.from(profile: codingProfile)
        XCTAssertTrue(policy.isConfigured)
        XCTAssertFalse(policy.blocks("com.apple.dt.xcode", category: nil))
        XCTAssertTrue(policy.blocks("com.tencent.xinwechat", category: nil))
        XCTAssertEqual(policy.matchedBlockedDomain(for: "https://www.bilibili.com/video/1"), "bilibili.com")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let exchange = MacRestrictionExchange(directory: dir)

        let planReq = MacRestrictionExchange.IncomingPlanRequest(
            planTitle: "AI 定制冲刺",
            items: [
                .init(
                    title: "上午编程",
                    stage: "class",
                    startMinutes: 540,
                    endMinutes: 690,
                    isBlockingEnabled: true,
                    startSoundID: "internationalFocusStart",
                    endSoundID: "internationalBreak",
                    blockingProfileID: "coding",
                    taskNote: "完成核心模块与测试"
                )
            ]
        )
        try exchange.publishIncomingPlanRequest(planReq)
        XCTAssertEqual(exchange.incomingPlanRequest(), planReq)

        let profReq = MacRestrictionExchange.IncomingProfilesRequest(profiles: [codingProfile])
        try exchange.publishIncomingProfilesRequest(profReq)
        XCTAssertEqual(exchange.incomingProfilesRequest(), profReq)
    }
}
