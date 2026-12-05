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
        var version: String? = nil

        func isCurrent(at date: Date) -> Bool {
            (-2...15).contains(date.timeIntervalSince(updatedAt))
        }
    }

    struct Window: Codable, Equatable, Sendable {
        let id: String
        let start: Date
        let end: Date
        var label: String? = nil

        var isReservation: Bool { id.hasPrefix("hengshui.reserved.") }
        var isExam: Bool { id.hasPrefix("hengshui.exam.") }

        func isActive(at date: Date) -> Bool {
            start <= date && date < end
        }
    }

    /// Windows are owned by the shared app group and expire by wall-clock time.
    /// They survive either process restarting while a session or reservation is pending.
    struct Schedule: Codable, Equatable, Sendable {
        var windows: [Window]
        var hardcoreDeadline: Date?

        func isActive(at date: Date) -> Bool {
            activeWindow(at: date) != nil
        }

        func activeWindow(at date: Date) -> Window? {
            windows.first { window in
                window.isActive(at: date)
                    && (window.isReservation || window.isExam || hardcoreDeadline.map { date < $0 } != false)
            }
        }

        func nextWindow(after date: Date) -> Window? {
            windows
                .filter { $0.start > date && $0.end > $0.start }
                .min { $0.start < $1.start }
        }

        func settingHardcoreDeadline(_ deadline: Date?, at date: Date) -> Self {
            var updated = self
            if deadline == nil, let hardcoreDeadline, date >= hardcoreDeadline {
                updated.windows.removeAll { !$0.isReservation && !$0.isExam }
            }
            updated.hardcoreDeadline = deadline
            return updated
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
        // Unsandboxed open-source builds without team App Group provisioning
        // still share the standard macOS Group Containers location.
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

    func publishServiceStatus(_ status: ServiceStatus) throws {
        try write(status, name: "service.json")
    }

    func publishSchedule(_ schedule: Schedule) throws {
        try write(schedule, name: "schedule.json")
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
