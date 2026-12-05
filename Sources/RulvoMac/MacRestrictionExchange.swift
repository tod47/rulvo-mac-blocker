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
}
