import Foundation

/// Files exchanged between the original iPad app on Mac and the native Mac blocking companion.
struct MacRestrictionExchange: Sendable {
    static let groupIdentifier = "group.com.hengshuimode.simulator"
    static let originalBundleIdentifier = "com.hengshuimode.simulator"
    static let serviceBundleIdentifier = "com.hengshuimode.simulator.mac"
    static let darwinNotificationName = "com.hengshuimode.simulator.mac.restrictions.changed"

    struct ServiceStatus: Codable, Equatable, Sendable {
        let instanceID: UUID
        let updatedAt: Date
        let configured: Bool
        var scopeTitle: String? = nil
        var blockedCount: Int? = nil
        var allowedCount: Int? = nil
        var websiteRuleCount: Int? = nil
        var enforcementMode: String? = nil
        var alarmPopupMode: String? = nil
        var version: String? = nil

        func isCurrent(at date: Date) -> Bool {
            (-2...15).contains(date.timeIntervalSince(updatedAt))
        }

        var handlesDesktopAlarms: Bool {
            guard let alarmPopupMode else { return false }
            return alarmPopupMode == "popupAndSound" || alarmPopupMode == "popupOnly"
        }
    }

    struct ThemeColors: Codable, Equatable, Sendable {
        let primaryHex: String
        var softAccentHex: String? = nil
        var darkPrimaryHex: String? = nil
        var darkSoftAccentHex: String? = nil
        var darkSurfaceHex: String? = nil
        var updatedAt: Date = Date()

        static let `default` = ThemeColors(
            primaryHex: "#233A66",
            softAccentHex: "#DCE1EC",
            darkPrimaryHex: "#B8C7E6",
            darkSoftAccentHex: "#2F3A52",
            darkSurfaceHex: "#1E2430",
            updatedAt: .distantPast
        )
    }

    enum AlarmKind: String, Codable, Equatable, Sendable {
        case classStart
        case study
        case exam
        case rest
        case test

        var tagTitle: String {
            switch self {
            case .classStart: "上课"
            case .study: "自习"
            case .exam: "考试"
            case .rest: "休息"
            case .test: "测试"
            }
        }

        var isQuietStyle: Bool {
            self == .rest || self == .test
        }
    }

    struct AlarmEvent: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let fireDate: Date
        let kind: AlarmKind
        let title: String
        let modeLine: String
        var soundFileName: String? = nil
        var isSilent: Bool = false
    }

    struct AlarmSchedule: Codable, Equatable, Sendable {
        var alarms: [AlarmEvent]
        var updatedAt: Date = Date()
    }

    struct Window: Codable, Equatable, Sendable {
        let id: String
        let start: Date
        let end: Date
        var label: String? = nil
        var profileID: String? = nil
        var taskNote: String? = nil

        var isReservation: Bool { id.hasPrefix("hengshui.reserved.") }
        var isExam: Bool { id.hasPrefix("hengshui.exam.") }

        /// Extracts the YYYY-MM-DD date key for date-scoped reservation windows (`hengshui.reserved.<dateKey>.<id>`).
        var reservationDateKey: String? {
            let prefix = "hengshui.reserved."
            guard id.hasPrefix(prefix) else { return nil }
            let rest = id.dropFirst(prefix.count)
            guard let dot = rest.firstIndex(of: ".") else { return nil }
            let key = String(rest[..<dot])
            return key.count == 10 ? key : nil
        }

        func isActive(at date: Date) -> Bool {
            start <= date && date < end
        }
    }

    /// Reusable per-slot blocking policy (e.g. "coding", "reading", "exam") that
    /// RulvoMac switches to automatically when an active `Window.profileID` matches.
    struct BlockingProfile: Codable, Equatable, Identifiable, Sendable {
        var id: String
        var name: String
        var summary: String? = nil
        /// `"allApplications"`, `"selectedApplications"`, or `"selectedCategories"`
        var scope: String = "allApplications"
        var blockedIdentifiers: [String] = []
        var allowedIdentifiers: [String] = []
        var categories: [String] = []
        var blockSystemBypassTools: Bool = false
        var websiteBlockingEnabled: Bool = false
        var blockedDomains: [String] = []

        static let builtInTemplates: [BlockingProfile] = [
            BlockingProfile(
                id: "coding",
                name: "编程专注",
                summary: "放行开发工具与文档浏览器，屏蔽社交、视频与娱乐站点。",
                scope: "allApplications",
                blockedIdentifiers: [],
                allowedIdentifiers: [
                    "com.apple.dt.xcode",
                    "com.microsoft.vscode",
                    "com.todesktop.230313mzl4w4u92",
                    "dev.zed.zed",
                    "com.apple.terminal",
                    "com.googlecode.iterm2",
                    "com.apple.safari",
                    "com.google.chrome"
                ],
                categories: [],
                blockSystemBypassTools: false,
                websiteBlockingEnabled: true,
                blockedDomains: [
                    "bilibili.com", "youtube.com", "douyin.com", "xiaohongshu.com",
                    "weibo.com", "zhihu.com", "x.com", "twitter.com", "reddit.com"
                ]
            ),
            BlockingProfile(
                id: "reading",
                name: "阅读与笔记",
                summary: "仅放行 PDF、笔记与词典类软件，屏蔽社交视频与游戏。",
                scope: "allApplications",
                blockedIdentifiers: [],
                allowedIdentifiers: [
                    "com.apple.preview",
                    "com.apple.notes",
                    "com.apple.ibooksx",
                    "md.obsidian",
                    "notion.id",
                    "net.ankiweb.dtop",
                    "com.goodnotes.goodnotes"
                ],
                categories: [],
                blockSystemBypassTools: false,
                websiteBlockingEnabled: true,
                blockedDomains: [
                    "bilibili.com", "youtube.com", "douyin.com", "xiaohongshu.com",
                    "weibo.com", "taobao.com", "jd.com"
                ]
            ),
            BlockingProfile(
                id: "exam",
                name: "全屏蔽冲刺",
                summary: "屏蔽除系统必要进程外的所有普通应用，适合模拟考与深度刷题。",
                scope: "allApplications",
                blockedIdentifiers: [],
                allowedIdentifiers: [],
                categories: [],
                blockSystemBypassTools: true,
                websiteBlockingEnabled: true,
                blockedDomains: [
                    "bilibili.com", "youtube.com", "douyin.com", "xiaohongshu.com",
                    "weibo.com", "zhihu.com", "x.com"
                ]
            )
        ]
    }

    struct InstalledAppSummary: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let name: String
        var categoryID: String? = nil
        var categoryTitle: String? = nil
    }

    struct BlockEventSummary: Codable, Equatable, Sendable {
        let timestamp: Date
        let targetName: String
        let detail: String
        let isWebsite: Bool
    }

    struct CompanionContextSnapshot: Codable, Equatable, Sendable {
        let updatedAt: Date
        let version: String
        let configurationLocked: Bool
        let restrictionInEffect: Bool
        var activeWindowLabel: String? = nil
        var activeProfileID: String? = nil
        var activeTaskNote: String? = nil
        let defaultScope: String
        let defaultEnforcementMode: String
        let defaultAlarmPopupMode: String
        let defaultBlockedIdentifiers: [String]
        let defaultAllowedIdentifiers: [String]
        let defaultCategories: [String]
        let defaultWebsiteBlockingEnabled: Bool
        let defaultBlockedDomains: [String]
        let profiles: [BlockingProfile]
        let installedApps: [InstalledAppSummary]
        let recentBlockEvents: [BlockEventSummary]
    }

    struct RulvoPlanSummary: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let title: String
        let isSelected: Bool
        let isBuiltIn: Bool
        let stageCount: Int
        let blockingStageCount: Int
        var firstStartMinutes: Int? = nil
        var lastEndMinutes: Int? = nil
    }

    struct RulvoDailyFocusSummary: Codable, Equatable, Sendable {
        let dateKey: String
        let studyMinutes: Int
        let completedSessions: Int
    }

    struct RulvoContextSnapshot: Codable, Equatable, Sendable {
        let updatedAt: Date
        let canSelectSchedulePlan: Bool
        let activeSessionRunning: Bool
        var selectedPlanID: String? = nil
        var selectedPlanTitle: String? = nil
        let plans: [RulvoPlanSummary]
        let recentDailyFocus: [RulvoDailyFocusSummary]
        var upcomingExamTitle: String? = nil
        var upcomingExamDaysRemaining: Int? = nil
    }

    struct IncomingAudioCue: Codable, Equatable, Sendable {
        var title: String
        var fireMinutes: Int
        var soundID: String
    }

    struct IncomingScheduleItem: Codable, Equatable, Sendable {
        var title: String
        var stage: String
        var startMinutes: Int
        var endMinutes: Int
        var isEnabled: Bool = true
        var isBlockingEnabled: Bool = true
        var startSoundID: String? = nil
        var endSoundID: String? = nil
        var internalAudioCues: [IncomingAudioCue] = []
        var blockingProfileID: String? = nil
        var taskNote: String? = nil
    }

    struct IncomingPlanRequest: Codable, Equatable, Sendable {
        var requestID: UUID = UUID()
        var createdAt: Date = Date()
        var source: String = "ai"
        var planTitle: String
        var selectAfterSaving: Bool = true
        var replaceExistingByTitle: Bool = true
        var items: [IncomingScheduleItem]
    }

    struct IncomingPlanResult: Codable, Equatable, Sendable {
        let requestID: UUID
        let processedAt: Date
        let succeeded: Bool
        var savedPlanID: String? = nil
        var selected: Bool = false
        var deferredSelectionDueToLock: Bool = false
        let message: String
    }

    struct IncomingProfilesRequest: Codable, Equatable, Sendable {
        var requestID: UUID = UUID()
        var createdAt: Date = Date()
        var source: String = "ai"
        var replaceAll: Bool = false
        var profiles: [BlockingProfile]
    }

    struct IncomingProfilesResult: Codable, Equatable, Sendable {
        let requestID: UUID
        let processedAt: Date
        let succeeded: Bool
        var rejectedDueToLock: Bool = false
        let profileCount: Int
        let message: String
    }

    /// Locks configuration & quit/delete controls for the entire active study session
    /// (including breaks and non-blocking stages) until the user returns to the home screen.
    struct SessionLock: Codable, Equatable, Sendable {
        let locked: Bool
        let expiresAt: Date?
        let label: String?

        func isActive(at date: Date) -> Bool {
            guard locked else { return false }
            if let expiresAt { return date < expiresAt }
            return true
        }
    }

    /// Windows are owned by the shared app group and expire by wall-clock time.
    /// They survive either process restarting while a session or reservation is pending.
    struct Schedule: Codable, Equatable, Sendable {
        var windows: [Window]
        var hardcoreDeadline: Date?
        var sessionLock: SessionLock? = nil

        func isActive(at date: Date) -> Bool {
            activeWindow(at: date) != nil
        }

        func activeWindow(at date: Date) -> Window? {
            windows.first { window in
                window.isActive(at: date) && isWindowEffective(window, at: date)
            }
        }

        /// True whenever the user is inside a live study session (blocking stage OR break/non-blocking stage)
        /// and has not returned to the home screen. Future-day reservations do not lock settings while idle on Home.
        func isConfigurationLocked(at date: Date) -> Bool {
            if activeWindow(at: date) != nil { return true }
            if sessionLock?.isActive(at: date) == true {
                if let hardcoreDeadline, date >= hardcoreDeadline {
                    let hasExamOrReservation = windows.contains {
                        ($0.isExam && $0.end > date) || ($0.isReservation && $0.isActive(at: date))
                    }
                    if !hasExamOrReservation { return false }
                }
                return true
            }

            let hasLiveSessionWindow = windows.contains { window in
                !window.isReservation
                    && window.end > date
                    && isWindowEffective(window, at: date)
            }
            if hasLiveSessionWindow { return true }

            var boundsByDay: [String: (start: Date, end: Date)] = [:]
            for window in windows where window.isReservation && window.end > window.start {
                guard let key = window.reservationDateKey else { continue }
                if let existing = boundsByDay[key] {
                    boundsByDay[key] = (min(existing.start, window.start), max(existing.end, window.end))
                } else {
                    boundsByDay[key] = (window.start, window.end)
                }
            }
            return boundsByDay.values.contains { $0.start <= date && date < $0.end }
        }

        func nextWindow(after date: Date) -> Window? {
            windows
                .filter { $0.start > date && $0.end > $0.start && isWindowEffective($0, at: $0.start) }
                .min { $0.start < $1.start }
        }

        func settingHardcoreDeadline(_ deadline: Date?, at date: Date) -> Self {
            var updated = self
            if deadline == nil, let hardcoreDeadline, date >= hardcoreDeadline {
                updated.windows.removeAll { !$0.isReservation && !$0.isExam }
                if !updated.windows.contains(where: { !$0.isReservation }) {
                    updated.sessionLock = nil
                }
            }
            updated.hardcoreDeadline = deadline
            return updated
        }

        private func isWindowEffective(_ window: Window, at date: Date) -> Bool {
            window.isReservation || window.isExam || hardcoreDeadline.map { date < $0 } != false
        }
    }

    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    static func production() -> Self? {
        if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupIdentifier) {
            return Self(directory: container.appendingPathComponent("MacRestrictions/v2", isDirectory: true))
        }
        #if os(macOS)
        let fallback = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers", isDirectory: true)
            .appendingPathComponent(groupIdentifier, isDirectory: true)
            .appendingPathComponent("MacRestrictions/v2", isDirectory: true)
        return Self(directory: fallback)
        #else
        return nil
        #endif
    }

    func serviceStatus() -> ServiceStatus? {
        read(ServiceStatus.self, name: "service.json")
    }

    func schedule() -> Schedule? {
        read(Schedule.self, name: "schedule.json")
    }

    func themeColors() -> ThemeColors? {
        read(ThemeColors.self, name: "theme.json")
    }

    func alarmSchedule() -> AlarmSchedule? {
        read(AlarmSchedule.self, name: "alarms.json")
    }

    func companionContext() -> CompanionContextSnapshot? {
        read(CompanionContextSnapshot.self, name: "companion-context.json")
    }

    func rulvoContext() -> RulvoContextSnapshot? {
        read(RulvoContextSnapshot.self, name: "rulvo-context.json")
    }

    func incomingPlanRequest() -> IncomingPlanRequest? {
        read(IncomingPlanRequest.self, name: "incoming-plan.json")
    }

    func incomingPlanResult() -> IncomingPlanResult? {
        read(IncomingPlanResult.self, name: "incoming-plan-result.json")
    }

    func incomingProfilesRequest() -> IncomingProfilesRequest? {
        read(IncomingProfilesRequest.self, name: "incoming-profiles.json")
    }

    func incomingProfilesResult() -> IncomingProfilesResult? {
        read(IncomingProfilesResult.self, name: "incoming-profiles-result.json")
    }

    func publishServiceStatus(_ status: ServiceStatus) throws {
        try write(status, name: "service.json")
    }

    func publishSchedule(_ schedule: Schedule) throws {
        try write(schedule, name: "schedule.json")
        Self.postChangeNotification()
    }

    func publishThemeColors(_ colors: ThemeColors) throws {
        try write(colors, name: "theme.json")
        Self.postChangeNotification()
    }

    func publishAlarmSchedule(_ alarms: AlarmSchedule) throws {
        try write(alarms, name: "alarms.json")
        Self.postChangeNotification()
    }

    func publishCompanionContext(_ snapshot: CompanionContextSnapshot) throws {
        try write(snapshot, name: "companion-context.json")
    }

    func publishRulvoContext(_ snapshot: RulvoContextSnapshot) throws {
        try write(snapshot, name: "rulvo-context.json")
    }

    func publishIncomingPlanRequest(_ request: IncomingPlanRequest) throws {
        try write(request, name: "incoming-plan.json")
        Self.postChangeNotification()
    }

    func clearIncomingPlanRequest() {
        removeFile(named: "incoming-plan.json")
    }

    func publishIncomingPlanResult(_ result: IncomingPlanResult) throws {
        try write(result, name: "incoming-plan-result.json")
        Self.postChangeNotification()
    }

    func publishIncomingProfilesRequest(_ request: IncomingProfilesRequest) throws {
        try write(request, name: "incoming-profiles.json")
        Self.postChangeNotification()
    }

    func clearIncomingProfilesRequest() {
        removeFile(named: "incoming-profiles.json")
    }

    func publishIncomingProfilesResult(_ result: IncomingProfilesResult) throws {
        try write(result, name: "incoming-profiles-result.json")
        Self.postChangeNotification()
    }

    static func postChangeNotification() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(
            center,
            CFNotificationName(darwinNotificationName as CFString),
            nil,
            nil,
            true
        )
    }

    private func read<T: Decodable>(_ type: T.Type, name: String) -> T? {
        let url = directory.appendingPathComponent(name, isDirectory: false)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func write<T: Encodable>(_ value: T, name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name, isDirectory: false)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }

    private func removeFile(named name: String) {
        let url = directory.appendingPathComponent(name, isDirectory: false)
        try? FileManager.default.removeItem(at: url)
    }
}
