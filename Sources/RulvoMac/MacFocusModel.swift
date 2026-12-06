import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

struct MacFocusTarget: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
    var bundlePath: String? = nil
}

struct MacBlockEvent: Identifiable, Equatable, Sendable {
    let id = UUID()
    let timestamp: Date
    let targetName: String
    let detail: String
    let isWebsite: Bool
}

extension Notification.Name {
    static let rulvoMacExchangeDidChange = Notification.Name("com.hengshuimode.simulator.mac.exchangeDidChange")
}

private let darwinChangeCallback: CFNotificationCallback = { _, _, _, _, _ in
    NotificationCenter.default.post(name: .rulvoMacExchangeDidChange, object: nil)
}

@MainActor
@Observable
final class MacFocusModel {
    static let companionVersion = "1.3.0"

    struct Configuration: Codable, Equatable {
        var scope: MacRestrictionScope = .allApplications
        var blocked: [MacFocusTarget] = []
        var allowed: [MacFocusTarget] = []
        var categories: Set<String> = []
        var enforcementMode: MacEnforcementMode = .terminate
        var alarmPopupMode: MacAlarmPopupMode = .popupAndSound
        var blockSystemBypassTools: Bool = false
        var antiDeleteProtectionEnabled: Bool = true
        var keepRulvoAliveDuringSession: Bool = true
        var websiteBlockingEnabled: Bool = false
        var blockedDomains: [String] = []
        var showShieldOverlay: Bool = true
        var profiles: [MacRestrictionExchange.BlockingProfile] = MacRestrictionExchange.BlockingProfile.builtInTemplates

        init() {}

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            scope = try container.decodeIfPresent(MacRestrictionScope.self, forKey: .scope) ?? .allApplications
            blocked = try container.decodeIfPresent([MacFocusTarget].self, forKey: .blocked) ?? []
            allowed = try container.decodeIfPresent([MacFocusTarget].self, forKey: .allowed) ?? []
            categories = try container.decodeIfPresent(Set<String>.self, forKey: .categories) ?? []
            enforcementMode = try container.decodeIfPresent(MacEnforcementMode.self, forKey: .enforcementMode) ?? .terminate
            alarmPopupMode = try container.decodeIfPresent(MacAlarmPopupMode.self, forKey: .alarmPopupMode) ?? .popupAndSound
            blockSystemBypassTools = try container.decodeIfPresent(Bool.self, forKey: .blockSystemBypassTools) ?? false
            antiDeleteProtectionEnabled = try container.decodeIfPresent(Bool.self, forKey: .antiDeleteProtectionEnabled) ?? true
            keepRulvoAliveDuringSession = try container.decodeIfPresent(Bool.self, forKey: .keepRulvoAliveDuringSession) ?? true
            websiteBlockingEnabled = try container.decodeIfPresent(Bool.self, forKey: .websiteBlockingEnabled) ?? false
            blockedDomains = try container.decodeIfPresent([String].self, forKey: .blockedDomains) ?? []
            showShieldOverlay = try container.decodeIfPresent(Bool.self, forKey: .showShieldOverlay) ?? true
            profiles = try container.decodeIfPresent([MacRestrictionExchange.BlockingProfile].self, forKey: .profiles)
                ?? MacRestrictionExchange.BlockingProfile.builtInTemplates
        }

        var policy: MacApplicationRestrictionPolicy {
            MacApplicationRestrictionPolicy(
                scope: scope,
                blockedIdentifiers: Set(blocked.map(\.id)),
                allowedIdentifiers: Set(allowed.map(\.id)),
                categories: categories,
                blockSystemBypassTools: blockSystemBypassTools,
                websiteBlockingEnabled: websiteBlockingEnabled,
                blockedDomains: Set(blockedDomains)
            )
        }

        func resolvePolicy(for profileID: String?) -> (policy: MacApplicationRestrictionPolicy, profile: MacRestrictionExchange.BlockingProfile?) {
            guard let rawID = profileID?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawID.isEmpty,
                  let matched = profiles.first(where: { $0.id.caseInsensitiveCompare(rawID) == .orderedSame }) else {
                return (policy, nil)
            }
            let profilePolicy = MacApplicationRestrictionPolicy.from(profile: matched)
            return profilePolicy.isConfigured ? (profilePolicy, matched) : (policy, nil)
        }
    }

    private(set) var configuration = Configuration()
    /// True when the shared App Group directory is writable.
    private(set) var connected = false
    /// True only while the Rulvo (`com.hengshuimode.simulator`) app process is currently running.
    private(set) var isRulvoAppRunning = false
    /// True only during active blocking stages (classes / study / exam / 15s test) when apps & websites are actively blocked.
    private(set) var restrictionInEffect = false
    /// True throughout an entire active session (including breaks and non-blocking stages) until the user returns to Home.
    private(set) var configurationLocked = false
    private(set) var sessionLockLabel: String?
    private(set) var activeWindow: MacRestrictionExchange.Window?
    private(set) var activeProfile: MacRestrictionExchange.BlockingProfile?
    private(set) var nextWindow: MacRestrictionExchange.Window?
    private(set) var rulvoContext: MacRestrictionExchange.RulvoContextSnapshot?
    private(set) var lastIncomingPlanResult: MacRestrictionExchange.IncomingPlanResult?
    private(set) var syncedThemeColors: MacRestrictionExchange.ThemeColors = .default
    private(set) var hasSyncedThemeFromApp = false
    private(set) var upcomingAlarms: [MacRestrictionExchange.AlarmEvent] = []
    private(set) var quickTestEndsAt: Date?
    private(set) var selectionMessage: String?
    private(set) var systemMessage: String?
    private(set) var installedApps: [DiscoveredMacApp] = []
    private(set) var isScanningApps = false
    private(set) var recentEvents: [MacBlockEvent] = []
    private(set) var automationDeniedBrowsers: [String] = []
    private(set) var loginItemEnabled = LoginItemManager.isEnabled
    private(set) var loginItemStatus = LoginItemManager.statusDescription
    private(set) var watchdogInstalled = WatchdogLaunchAgent.isInstalled
    private(set) var appBundleLocked = AppDeleteProtection.isImmutable(at: Bundle.main.bundleURL)
    private(set) var now = Date()

    var isQuickTestActive: Bool {
        guard let quickTestEndsAt else { return false }
        return quickTestEndsAt > now
    }

    var isLockedByActiveSession: Bool {
        configurationLocked && !isQuickTestActive
    }

    var isInSessionBreak: Bool {
        isLockedByActiveSession && !restrictionInEffect
    }

    var exchangeDirectoryPath: String {
        exchange?.directory.path ?? "未找到共享容器"
    }

    var activeSessionTitle: String {
        if isQuickTestActive { return "15 秒规则测试中" }
        if let window = activeWindow {
            let base = (window.label?.isEmpty == false) ? window.label! : "严格模式屏蔽中"
            if let note = window.taskNote, !note.isEmpty {
                return "\(base) · \(note)"
            }
            return base
        }
        if isInSessionBreak { return sessionLockLabel ?? "课间休息（会话进行中）" }
        return "严格模式屏蔽中"
    }

    var remainingCountdownText: String? {
        let endDate = isQuickTestActive ? quickTestEndsAt : activeWindow?.end
        guard let endDate else { return nil }
        let seconds = max(0, Int(ceil(endDate.timeIntervalSince(now))))
        guard seconds > 0 else { return nil }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if hours > 0 {
            return String(format: "剩余 %d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "剩余 %02d:%02d", minutes, secs)
    }

    private let workspace = NSWorkspace.shared
    private let exchange = MacRestrictionExchange.production()
    private let shieldOverlay = ShieldOverlayController()
    private let alarmPopup = AlarmPopupController()
    private let instanceID = UUID()
    private var lastHeartbeat: Date?
    private var pendingTerminations: [pid_t: Date] = [:]
    private var lastHideAttempts: [pid_t: Date] = [:]
    private var lastBrowserCheckAt: Date?
    private var isCheckingBrowsers = false
    private var categoryCache: [String: String] = [:]
    private var firedAlarmIDs: Set<String> = []
    private var lastObservedSyncedWindow: MacRestrictionExchange.Window?
    private var hasInitializedBoundaryObserver = false
    private var lastObservedRulvoAppURL: URL?
    private var lastRulvoRelaunchAt: Date?
    private var recentRulvoRelaunchTimestamps: [Date] = []
    private var rulvoMissingSince: Date?
    private var isSystemPoweringOff = false
    private var lastSelfHeartbeatWriteAt: Date?
    private var cachedScheduleMtime: Date?
    private var cachedSchedule: MacRestrictionExchange.Schedule?
    private var cachedThemeMtime: Date?
    private var cachedAlarmsMtime: Date?
    private var cachedAlarmSchedule: MacRestrictionExchange.AlarmSchedule?
    private var cachedRulvoContextMtime: Date?
    private var cachedIncomingProfilesMtime: Date?
    private var cachedIncomingPlanResultMtime: Date?
    private var lastProcessedProfilesRequestID: UUID?
    private var lastContextPublishAt: Date?
    private var lastObservedSecond: Int64 = 0

    @ObservationIgnored private var refreshTimer: Timer?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var directoryWatcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var directoryFileDescriptor: Int32 = -1
    private static let configurationKey = "rulvo.mac.restriction.configuration.v1"

    init() {
        loadConfiguration()
        setupObservers()
        startDirectoryWatcher()
        startTimer()
        refresh()
        Task { await rescanInstalledApps() }
    }

    // MARK: - Configuration Mutations

    func setScope(_ scope: MacRestrictionScope) {
        guard !configurationLocked else { return }
        configuration.scope = scope
        saveConfiguration()
    }

    func setEnforcementMode(_ mode: MacEnforcementMode) {
        guard !configurationLocked else { return }
        configuration.enforcementMode = mode
        saveConfiguration()
    }

    func setCategory(_ id: String, enabled: Bool) {
        guard !configurationLocked else { return }
        if enabled { configuration.categories.insert(id) }
        else { configuration.categories.remove(id) }
        saveConfiguration()
    }

    func setBlockSystemBypassTools(_ enabled: Bool) {
        guard !configurationLocked else { return }
        configuration.blockSystemBypassTools = enabled
        saveConfiguration()
    }

    func setAntiDeleteProtectionEnabled(_ enabled: Bool) {
        guard !isLockedByActiveSession else { return }
        configuration.antiDeleteProtectionEnabled = enabled
        if !enabled {
            AppDeleteProtection.setProtectionActive(false)
            appBundleLocked = AppDeleteProtection.isImmutable(at: Bundle.main.bundleURL)
        }
        saveConfiguration()
    }

    func setKeepRulvoAliveDuringSession(_ enabled: Bool) {
        guard !isLockedByActiveSession else { return }
        configuration.keepRulvoAliveDuringSession = enabled
        saveConfiguration()
    }

    func enableRecommendedAntiBypassSuite() {
        guard !isLockedByActiveSession else { return }
        var errors: [String] = []
        do { try LoginItemManager.setEnabled(true) } catch { errors.append("登录自启：\(error.localizedDescription)") }
        do { try WatchdogLaunchAgent.installCurrentBundle() } catch { errors.append("防强退守护：\(error.localizedDescription)") }
        configuration.antiDeleteProtectionEnabled = true
        configuration.keepRulvoAliveDuringSession = true
        saveConfiguration()
        refreshSystemServiceStates()
        if errors.isEmpty {
            systemMessage = "已一键开启：登录自启 + 后台防强退守护 + 严格时段防删除锁 + 会话期防关闭格律。"
        } else {
            systemMessage = "部分项需手动允许：" + errors.joined(separator: "；")
        }
    }

    func setWebsiteBlockingEnabled(_ enabled: Bool) {
        guard !configurationLocked else { return }
        configuration.websiteBlockingEnabled = enabled
        if !enabled { automationDeniedBrowsers = [] }
        saveConfiguration()
    }

    func setShowShieldOverlay(_ enabled: Bool) {
        configuration.showShieldOverlay = enabled
        saveConfiguration()
    }

    func setAlarmPopupMode(_ mode: MacAlarmPopupMode) {
        configuration.alarmPopupMode = mode
        if mode == .off {
            alarmPopup.dismiss()
        }
        saveConfiguration()
    }

    func previewAlarmPopup(kind: MacRestrictionExchange.AlarmKind) {
        let now = Date()
        let event: MacRestrictionExchange.AlarmEvent
        switch kind {
        case .rest:
            event = MacRestrictionExchange.AlarmEvent(
                id: "preview.rest.\(UUID().uuidString)",
                fireDate: now,
                kind: .rest,
                title: "休息时间",
                modeLine: "作息模式 ｜ 严格",
                soundFileName: "hengshui-rest-start.caf",
                isSilent: false
            )
        case .study:
            event = MacRestrictionExchange.AlarmEvent(
                id: "preview.study.\(UUID().uuidString)",
                fireDate: now,
                kind: .study,
                title: "自习开始",
                modeLine: "自习模式 ｜ 严格",
                soundFileName: "hengshui-study-start-zh.caf",
                isSilent: false
            )
        case .exam:
            event = MacRestrictionExchange.AlarmEvent(
                id: "preview.exam.\(UUID().uuidString)",
                fireDate: now,
                kind: .exam,
                title: "开始答题",
                modeLine: "考试模式 ｜ 严格",
                soundFileName: "hengshui-class-start.caf",
                isSilent: false
            )
        case .classStart, .test:
            event = MacRestrictionExchange.AlarmEvent(
                id: "preview.class.\(UUID().uuidString)",
                fireDate: now,
                kind: .classStart,
                title: "上课时间",
                modeLine: "作息模式 ｜ 严格",
                soundFileName: "hengshui-class-start.caf",
                isSilent: false
            )
        }
        let shouldPlaySound = configuration.alarmPopupMode != .popupOnly
        alarmPopup.present(event: event, theme: syncedThemeColors, playSound: shouldPlaySound)
    }

    func dismissActiveAlarmPopup() {
        alarmPopup.dismiss()
    }

    func toggleApplication(_ app: DiscoveredMacApp, allowed: Bool) {
        guard !configurationLocked else { return }
        let target = MacFocusTarget(id: app.id, name: app.name, bundlePath: app.bundleURL.path)
        if allowed {
            if configuration.allowed.contains(where: { $0.id == target.id }) {
                configuration.allowed.removeAll { $0.id == target.id }
            } else {
                configuration.allowed.append(target)
                configuration.blocked.removeAll { $0.id == target.id }
            }
        } else {
            if configuration.blocked.contains(where: { $0.id == target.id }) {
                configuration.blocked.removeAll { $0.id == target.id }
            } else {
                configuration.blocked.append(target)
                configuration.allowed.removeAll { $0.id == target.id }
            }
        }
        saveConfiguration()
    }

    func chooseApplicationsViaFinder(allowed: Bool) {
        guard !configurationLocked else { return }
        let panel = NSOpenPanel()
        panel.title = allowed ? "选择始终允许的 Mac 应用" : "选择学习时屏蔽的 Mac 应用"
        panel.prompt = "加入名单"
        panel.directoryURL = URL(filePath: "/Applications", directoryHint: .isDirectory)
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            self?.addApplications(at: panel.urls, allowed: allowed)
        }
    }

    func removeApplication(_ target: MacFocusTarget, allowed: Bool) {
        guard !configurationLocked else { return }
        if allowed { configuration.allowed.removeAll { $0.id == target.id } }
        else { configuration.blocked.removeAll { $0.id == target.id } }
        saveConfiguration()
    }

    func addWebsiteDomain(_ rawInput: String) -> Bool {
        guard !configurationLocked else { return false }
        let entries = rawInput
            .components(separatedBy: CharacterSet(charactersIn: ",，\n "))
            .compactMap(MacDomainMatcher.normalize)
        guard !entries.isEmpty else {
            selectionMessage = "请输入有效域名，例如 bilibili.com 或 youtube.com。"
            return false
        }
        var changed = false
        for domain in entries where !configuration.blockedDomains.contains(domain) {
            configuration.blockedDomains.append(domain)
            changed = true
        }
        if changed {
            configuration.blockedDomains.sort()
            saveConfiguration()
        }
        selectionMessage = nil
        return true
    }

    func applyWebsitePreset(_ preset: MacWebsitePreset) {
        guard !configurationLocked else { return }
        var changed = false
        for domain in preset.domains where !configuration.blockedDomains.contains(domain) {
            configuration.blockedDomains.append(domain)
            changed = true
        }
        if changed {
            configuration.blockedDomains.sort()
            configuration.websiteBlockingEnabled = true
            saveConfiguration()
        }
    }

    func removeWebsiteDomain(_ domain: String) {
        guard !configurationLocked else { return }
        configuration.blockedDomains.removeAll { $0 == domain }
        saveConfiguration()
    }

    func clearWebsiteDomains() {
        guard !configurationLocked else { return }
        configuration.blockedDomains.removeAll()
        saveConfiguration()
    }

    // MARK: - System Integration & Test Mode

    func rescanInstalledApps() async {
        guard !isScanningApps else { return }
        isScanningApps = true
        defer { isScanningApps = false }
        let excluded: Set<String> = [
            MacRestrictionExchange.originalBundleIdentifier,
            MacRestrictionExchange.serviceBundleIdentifier
        ]
        installedApps = await InstalledAppScanner.scan(excludingIdentifiers: excluded)
        lastContextPublishAt = nil
        publishCompanionContextIfNeeded(now: Date())
    }

    func setLoginItemEnabled(_ enabled: Bool) {
        guard !isLockedByActiveSession else { return }
        do {
            try LoginItemManager.setEnabled(enabled)
            systemMessage = nil
        } catch {
            systemMessage = "更新登录启动项失败：\(error.localizedDescription)"
        }
        refreshSystemServiceStates()
    }

    func setWatchdogInstalled(_ enabled: Bool) {
        guard !isLockedByActiveSession else { return }
        do {
            if enabled {
                try WatchdogLaunchAgent.installCurrentBundle()
                systemMessage = "已开启防强退守护：严格时段内被强行结束时将自动拉起。"
            } else {
                try WatchdogLaunchAgent.uninstall()
                systemMessage = "已关闭防强退守护。"
            }
        } catch {
            systemMessage = "更新守护服务失败：\(error.localizedDescription)"
        }
        refreshSystemServiceStates()
    }

    func refreshSystemServiceStates() {
        loginItemEnabled = LoginItemManager.isEnabled
        loginItemStatus = LoginItemManager.statusDescription
        watchdogInstalled = WatchdogLaunchAgent.isInstalled
        appBundleLocked = AppDeleteProtection.isImmutable(at: Bundle.main.bundleURL)
    }

    func startQuickTest() {
        guard !configurationLocked else { return }
        guard configuration.policy.isConfigured else {
            systemMessage = "请先配置要屏蔽的应用或网站规则。"
            return
        }
        quickTestEndsAt = Date().addingTimeInterval(15)
        systemMessage = nil
        refresh()
    }

    func stopQuickTest() {
        quickTestEndsAt = nil
        shieldOverlay.dismiss()
        refresh()
    }

    func clearRecentEvents() {
        recentEvents.removeAll()
    }

    func openRulvoApp() {
        if let running = workspace.runningApplications.first(where: {
            $0.bundleIdentifier?.lowercased() == MacRestrictionExchange.originalBundleIdentifier
        }) {
            if let url = running.bundleURL {
                lastObservedRulvoAppURL = launchableRulvoURL(from: url)
            }
            running.unhide()
            running.activate(options: [.activateAllWindows])
            return
        }
        if let targetURL = preferredRulvoLaunchURL() {
            workspace.openApplication(at: targetURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            systemMessage = "未检测到已安装的格律 App，请先打开格律（iPad 版）。"
        }
    }

    func toggleRulvoVisibility() {
        if let running = workspace.runningApplications.first(where: {
            $0.bundleIdentifier?.lowercased() == MacRestrictionExchange.originalBundleIdentifier
        }) {
            if let url = running.bundleURL {
                lastObservedRulvoAppURL = launchableRulvoURL(from: url)
            }
            if running.isHidden {
                running.unhide()
                running.activate(options: [.activateAllWindows])
            } else {
                running.hide()
            }
            return
        }
        openRulvoApp()
    }

    var isRulvoHidden: Bool {
        workspace.runningApplications.first(where: {
            $0.bundleIdentifier?.lowercased() == MacRestrictionExchange.originalBundleIdentifier
        })?.isHidden ?? false
    }

    private func preferredRulvoLaunchURL() -> URL? {
        if let observed = lastObservedRulvoAppURL,
           FileManager.default.fileExists(atPath: observed.path) {
            return observed
        }
        let homeApps = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        let candidatePaths: [URL] = [
            homeApps.appendingPathComponent("格律.app"),
            URL(fileURLWithPath: "/Applications/格律.app"),
            homeApps.appendingPathComponent("Rulvo.app"),
            URL(fileURLWithPath: "/Applications/Rulvo.app")
        ]
        if let candidate = candidatePaths.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            return candidate
        }
        return workspace.urlForApplication(withBundleIdentifier: MacRestrictionExchange.originalBundleIdentifier)
    }

    private func launchableRulvoURL(from runningURL: URL) -> URL {
        let parent = runningURL.deletingLastPathComponent()
        if parent.lastPathComponent == "Wrapper" {
            let outer = parent.deletingLastPathComponent()
            if outer.pathExtension.lowercased() == "app",
               FileManager.default.fileExists(atPath: outer.path) {
                return outer
            }
        }
        return runningURL
    }

    private func recordRunningRulvoLocationIfPresent() {
        if let running = workspace.runningApplications.first(where: {
            !$0.isTerminated && $0.bundleIdentifier?.lowercased() == MacRestrictionExchange.originalBundleIdentifier
        }) {
            if !isRulvoAppRunning {
                isRulvoAppRunning = true
            }
            if let url = running.bundleURL {
                lastObservedRulvoAppURL = launchableRulvoURL(from: url)
            }
            rulvoMissingSince = nil
        } else {
            if isRulvoAppRunning {
                isRulvoAppRunning = false
            }
        }
    }

    private func handleWorkspaceAppTerminated(bundleIdentifier: String?, bundleURL: URL?) {
        guard bundleIdentifier == MacRestrictionExchange.originalBundleIdentifier else {
            return
        }
        if isRulvoAppRunning {
            isRulvoAppRunning = false
        }
        guard !isSystemPoweringOff else { return }
        if let bundleURL {
            lastObservedRulvoAppURL = launchableRulvoURL(from: bundleURL)
        }
        guard configuration.keepRulvoAliveDuringSession else { return }

        // Wait briefly so a legitimate return-to-Home exit can clear schedule.json first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.relaunchRulvoIfSessionStillLocked()
        }
    }

    private func relaunchRulvoIfSessionStillLocked(silentBackground: Bool = true) {
        guard !isSystemPoweringOff, configuration.keepRulvoAliveDuringSession else { return }
        // Force fresh schedule read before deciding whether to relaunch.
        cachedScheduleMtime = nil
        refresh()
        guard isLockedByActiveSession else { return }
        attemptBackgroundRelaunchOfRulvo(now: Date(), silentBackground: silentBackground)
    }

    private func ensureRulvoRunningInBackgroundIfNeeded(now current: Date) {
        guard !isSystemPoweringOff,
              configuration.keepRulvoAliveDuringSession,
              isLockedByActiveSession else {
            rulvoMissingSince = nil
            return
        }
        let alreadyRunning = workspace.runningApplications.contains {
            !$0.isTerminated && $0.bundleIdentifier?.lowercased() == MacRestrictionExchange.originalBundleIdentifier
        }
        if alreadyRunning {
            rulvoMissingSince = nil
            return
        }
        if rulvoMissingSince == nil {
            rulvoMissingSince = current
            return
        }
        // Grace period so a legitimate exit can clear schedule.json before watchdog relaunches.
        guard let missingSince = rulvoMissingSince, current.timeIntervalSince(missingSince) >= 2.0 else {
            return
        }
        attemptBackgroundRelaunchOfRulvo(now: current, silentBackground: true)
    }

    private func attemptBackgroundRelaunchOfRulvo(now current: Date, silentBackground: Bool) {
        let alreadyRunning = workspace.runningApplications.contains {
            !$0.isTerminated && $0.bundleIdentifier?.lowercased() == MacRestrictionExchange.originalBundleIdentifier
        }
        guard !alreadyRunning else { return }

        if let last = lastRulvoRelaunchAt, current.timeIntervalSince(last) < 3.0 {
            return
        }
        // Sliding 60-second rate limit (max 8 relaunches/min) avoids crash loops without permanently giving up.
        recentRulvoRelaunchTimestamps.removeAll { current.timeIntervalSince($0) > 60 }
        guard recentRulvoRelaunchTimestamps.count < 8 else { return }
        guard let launchURL = preferredRulvoLaunchURL() else { return }

        lastRulvoRelaunchAt = current
        recentRulvoRelaunchTimestamps.append(current)
        let openConfig = NSWorkspace.OpenConfiguration()
        openConfig.activates = false
        openConfig.hides = silentBackground
        workspace.openApplication(at: launchURL, configuration: openConfig) { _, _ in }

        recentEvents.insert(
            MacBlockEvent(
                timestamp: current,
                targetName: "格律",
                detail: silentBackground ? "会话进行中已自动转入后台守护运行" : "会话进行中禁止关闭，已自动重新拉起",
                isWebsite: false
            ),
            at: 0
        )
        if recentEvents.count > 30 {
            recentEvents.removeLast(recentEvents.count - 30)
        }
    }

    func openAutomationPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        workspace.open(url)
    }

    func icon(for target: MacFocusTarget) -> NSImage {
        if let path = target.bundlePath, FileManager.default.fileExists(atPath: path) {
            return workspace.icon(forFile: path)
        }
        if let url = workspace.urlForApplication(withBundleIdentifier: target.id) {
            return workspace.icon(forFile: url.path)
        }
        return NSImage(systemSymbolName: "app.fill", accessibilityDescription: target.name) ?? NSImage()
    }

    func icon(for app: DiscoveredMacApp) -> NSImage {
        workspace.icon(forFile: app.bundleURL.path)
    }

    // MARK: - Private Setup

    private func loadConfiguration() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Self.configurationKey),
           let stored = try? JSONDecoder().decode(Configuration.self, from: data) {
            configuration = stored
        } else if let data = defaults.data(forKey: "rulvo.mac.restriction.targets.v1"),
                  let stored = try? JSONDecoder().decode([MacFocusTarget].self, from: data) {
            configuration.scope = .selectedApplications
            configuration.blocked = stored.filter { Self.canSelect($0.id) }
        }
    }

    private func setupObservers() {
        let center = workspace.notificationCenter
        let workspaceNotifications: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didWakeNotification
        ]
        observers = workspaceNotifications.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        observers.append(center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier?.lowercased()
            let bundleURL = app?.bundleURL
            MainActor.assumeIsolated {
                self?.handleWorkspaceAppTerminated(bundleIdentifier: bundleID, bundleURL: bundleURL)
            }
        })
        observers.append(center.addObserver(
            forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.isSystemPoweringOff = true }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: .rulvoMacExchangeDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.invalidateExchangeCaches()
                self?.refresh()
            }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.publishDisconnected() }
        })

        let darwinCenter = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(
            darwinCenter,
            nil,
            darwinChangeCallback,
            MacRestrictionExchange.darwinNotificationName as CFString,
            nil,
            .deliverImmediately
        )
    }

    private func startDirectoryWatcher() {
        guard let directory = exchange?.directory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        directoryFileDescriptor = fd
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Ignore directory change events caused by our own heartbeat write to service.json.
                if let lastWrite = self.lastSelfHeartbeatWriteAt,
                   Date().timeIntervalSince(lastWrite) < 0.3 {
                    return
                }
                self.refresh()
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        directoryWatcher = source
    }

    private func startTimer() {
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 0.08
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private static func canSelect(_ identifier: String) -> Bool {
        let normalized = identifier.lowercased()
        return normalized != MacRestrictionExchange.originalBundleIdentifier
            && MacFocusRules.canSelect(normalized, owner: MacRestrictionExchange.serviceBundleIdentifier)
    }

    private func addApplications(at urls: [URL], allowed: Bool) {
        guard !configurationLocked else { return }
        var added = allowed ? configuration.allowed : configuration.blocked
        var rejected = false
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let app = InstalledAppScanner.inspectAppBundle(
                at: url,
                excluding: [
                    MacRestrictionExchange.originalBundleIdentifier,
                    MacRestrictionExchange.serviceBundleIdentifier
                ]
            ) else {
                rejected = true
                continue
            }
            if !added.contains(where: { $0.id == app.id }) {
                added.append(MacFocusTarget(id: app.id, name: app.name, bundlePath: app.bundleURL.path))
            }
            if allowed {
                configuration.blocked.removeAll { $0.id == app.id }
            } else {
                configuration.allowed.removeAll { $0.id == app.id }
            }
        }
        if allowed { configuration.allowed = added }
        else { configuration.blocked = added }
        saveConfiguration()
        selectionMessage = rejected ? "部分项目无法加入（系统核心组件或后台进程除外）。" : nil
    }

    private func saveConfiguration() {
        guard let data = try? JSONEncoder().encode(configuration) else { return }
        UserDefaults.standard.set(data, forKey: Self.configurationKey)
        lastHeartbeat = nil
        lastContextPublishAt = nil
        refresh()
    }

    // MARK: - Per-Slot Blocking Profiles & AI Agent Bridge

    func upsertProfile(_ profile: MacRestrictionExchange.BlockingProfile) {
        guard !configurationLocked else { return }
        let normalized = sanitizeProfile(profile)
        guard !normalized.id.isEmpty, !normalized.name.isEmpty else { return }
        if let index = configuration.profiles.firstIndex(where: { $0.id.caseInsensitiveCompare(normalized.id) == .orderedSame }) {
            configuration.profiles[index] = normalized
        } else {
            configuration.profiles.append(normalized)
        }
        saveConfiguration()
    }

    func deleteProfile(id: String) {
        guard !configurationLocked else { return }
        configuration.profiles.removeAll { $0.id.caseInsensitiveCompare(id) == .orderedSame }
        saveConfiguration()
    }

    func resetDefaultProfiles() {
        guard !configurationLocked else { return }
        configuration.profiles = MacRestrictionExchange.BlockingProfile.builtInTemplates
        saveConfiguration()
    }

    /// Applies an AI-generated schedule plan (forwarded to Rulvo) and any custom per-slot profiles.
    /// Enforces the anti-bypass session lock: profiles cannot be weakened during an active session.
    func applyAIGeneratedPlan(
        request: MacRestrictionExchange.IncomingPlanRequest,
        profiles: [MacRestrictionExchange.BlockingProfile]
    ) -> (profileStatus: String, planQueued: Bool, errorMessage: String?) {
        let profileStatus: String
        if profiles.isEmpty {
            profileStatus = "未修改屏蔽预设（沿用现有规则）"
        } else if configurationLocked {
            profileStatus = "当前处于严格会话锁定期，已拦截对屏蔽预设的修改（防绕过保护）"
        } else {
            let cleaned = profiles.map(sanitizeProfile).filter { !$0.id.isEmpty && !$0.name.isEmpty }
            for profile in cleaned {
                if let index = configuration.profiles.firstIndex(where: { $0.id.caseInsensitiveCompare(profile.id) == .orderedSame }) {
                    configuration.profiles[index] = profile
                } else {
                    configuration.profiles.append(profile)
                }
            }
            saveConfiguration()
            profileStatus = "已同步 \(cleaned.count) 套分时段屏蔽预设"
        }

        guard let exchange else {
            return (profileStatus, false, "未找到共享容器，无法同步到格律。")
        }
        do {
            lastSelfHeartbeatWriteAt = Date()
            try exchange.publishIncomingPlanRequest(request)
            if !isRulvoAppRunning {
                return (
                    profileStatus,
                    true,
                    "课表请求已写入队列，但格律当前未运行；请点右上角「打开格律」自动导入。"
                )
            }
            return (profileStatus, true, nil)
        } catch {
            return (profileStatus, false, "写入课表同步请求失败：\(error.localizedDescription)")
        }
    }

    private func sanitizeProfile(_ raw: MacRestrictionExchange.BlockingProfile) -> MacRestrictionExchange.BlockingProfile {
        let id = raw.id
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
        let name = raw.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let validScope = MacRestrictionScope(rawValue: raw.scope)?.rawValue ?? MacRestrictionScope.allApplications.rawValue
        let blocked = Array(Set(raw.blockedIdentifiers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter(Self.canSelect))).sorted()
        let allowed = Array(Set(raw.allowedIdentifiers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter(Self.canSelect))).sorted()
        let validCategories = Set(MacApplicationCategory.available.map(\.id))
        let categories = Array(Set(raw.categories.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { validCategories.contains($0) })).sorted()
        let domains = Array(Set(raw.blockedDomains.compactMap { MacDomainMatcher.normalize($0) })).sorted()
        return MacRestrictionExchange.BlockingProfile(
            id: id,
            name: name.isEmpty ? id : name,
            summary: raw.summary?.trimmingCharacters(in: .whitespacesAndNewlines),
            scope: validScope,
            blockedIdentifiers: blocked,
            allowedIdentifiers: allowed,
            categories: categories,
            blockSystemBypassTools: raw.blockSystemBypassTools,
            websiteBlockingEnabled: raw.websiteBlockingEnabled && !domains.isEmpty,
            blockedDomains: domains
        )
    }

    private func publishDisconnected() {
        // Ensure clean termination outside strict sessions never leaves an immutable lock behind.
        if !isLockedByActiveSession {
            AppDeleteProtection.setProtectionActive(false)
        }
        try? exchange?.publishServiceStatus(.init(
            instanceID: instanceID,
            updatedAt: .distantPast,
            configured: false,
            version: Self.companionVersion
        ))
    }

    // MARK: - Core Enforcement Loop

    private func invalidateExchangeCaches() {
        cachedScheduleMtime = nil
        cachedThemeMtime = nil
        cachedAlarmsMtime = nil
        cachedRulvoContextMtime = nil
        cachedIncomingProfilesMtime = nil
        cachedIncomingPlanResultMtime = nil
    }

    private func fileMtime(named fileName: String) -> Date? {
        guard let url = exchange?.directory.appendingPathComponent(fileName) else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    }

    private func readCachedSchedule() -> MacRestrictionExchange.Schedule? {
        guard let exchange else { return nil }
        let mtime = fileMtime(named: "schedule.json")
        if mtime != cachedScheduleMtime {
            cachedScheduleMtime = mtime
            cachedSchedule = mtime == nil ? nil : exchange.schedule()
        }
        return cachedSchedule
    }

    private func readCachedAlarmSchedule() -> MacRestrictionExchange.AlarmSchedule? {
        guard let exchange else { return nil }
        let mtime = fileMtime(named: "alarms.json")
        if mtime != cachedAlarmsMtime {
            cachedAlarmsMtime = mtime
            cachedAlarmSchedule = mtime == nil ? nil : exchange.alarmSchedule()
        }
        return cachedAlarmSchedule
    }

    func refresh() {
        let current = Date()
        let second = Int64(floor(current.timeIntervalSinceReferenceDate))
        if restrictionInEffect || isQuickTestActive || isInSessionBreak || second != lastObservedSecond {
            lastObservedSecond = second
            now = current
        }
        if let testEnd = quickTestEndsAt, current >= testEnd {
            quickTestEndsAt = nil
        }

        recordRunningRulvoLocationIfPresent()

        let basePolicy = configuration.policy
        publishHeartbeatIfNeeded(now: current, policy: basePolicy)
        syncThemeColorsFromExchange()
        syncRulvoContextFromExchange()
        syncIncomingPlanResultFromExchange()

        let schedule = readCachedSchedule()
        let syncedWindow = connected ? schedule?.activeWindow(at: current) : nil
        let syncedSessionLocked = connected && schedule?.isConfigurationLocked(at: current) == true
        if activeWindow != syncedWindow { activeWindow = syncedWindow }
        let upcomingWindow = connected ? schedule?.nextWindow(after: current) : nil
        if nextWindow != upcomingWindow { nextWindow = upcomingWindow }
        let lockLabel = syncedSessionLocked ? schedule?.sessionLock?.label : nil
        if sessionLockLabel != lockLabel { sessionLockLabel = lockLabel }

        let resolved = configuration.resolvePolicy(for: syncedWindow?.profileID)
        let effectivePolicy = isQuickTestActive ? basePolicy : resolved.policy
        let resolvedProfile = isQuickTestActive ? nil : resolved.profile
        if activeProfile != resolvedProfile { activeProfile = resolvedProfile }

        checkDueDesktopAlarms(now: current, syncedWindow: syncedWindow)

        let applies = effectivePolicy.isConfigured && (syncedWindow != nil || isQuickTestActive)
        let configLocked = applies || (basePolicy.isConfigured && syncedSessionLocked)
        let shouldLockFiles = configuration.antiDeleteProtectionEnabled && basePolicy.isConfigured && syncedSessionLocked
        if restrictionInEffect != applies {
            restrictionInEffect = applies
            if !applies {
                pendingTerminations.removeAll()
                lastHideAttempts.removeAll()
                shieldOverlay.dismiss()
            }
        }
        if configurationLocked != configLocked {
            configurationLocked = configLocked
        }
        if appBundleLocked != shouldLockFiles {
            AppDeleteProtection.setProtectionActive(shouldLockFiles)
            appBundleLocked = AppDeleteProtection.isImmutable(at: Bundle.main.bundleURL)
        }

        processIncomingProfilesRequestIfNeeded(now: current, isLocked: configLocked)
        publishCompanionContextIfNeeded(now: current)

        ensureRulvoRunningInBackgroundIfNeeded(now: current)

        guard applies else { return }

        enforceApplications(policy: effectivePolicy, now: current)
        enforceWebsitesIfNeeded(policy: effectivePolicy, now: current)
    }

    private func syncRulvoContextFromExchange() {
        let mtime = fileMtime(named: "rulvo-context.json")
        guard mtime != cachedRulvoContextMtime else { return }
        cachedRulvoContextMtime = mtime
        rulvoContext = mtime == nil ? nil : exchange?.rulvoContext()
    }

    private func syncIncomingPlanResultFromExchange() {
        let mtime = fileMtime(named: "incoming-plan-result.json")
        guard mtime != cachedIncomingPlanResultMtime else { return }
        cachedIncomingPlanResultMtime = mtime
        lastIncomingPlanResult = mtime == nil ? nil : exchange?.incomingPlanResult()
    }

    private func processIncomingProfilesRequestIfNeeded(now current: Date, isLocked: Bool) {
        guard let exchange else { return }
        let mtime = fileMtime(named: "incoming-profiles.json")
        guard mtime != nil, mtime != cachedIncomingProfilesMtime else { return }
        cachedIncomingProfilesMtime = mtime
        guard let request = exchange.incomingProfilesRequest(),
              request.requestID != lastProcessedProfilesRequestID else {
            return
        }
        lastProcessedProfilesRequestID = request.requestID
        exchange.clearIncomingProfilesRequest()
        cachedIncomingProfilesMtime = nil

        if isLocked {
            let result = MacRestrictionExchange.IncomingProfilesResult(
                requestID: request.requestID,
                processedAt: current,
                succeeded: false,
                rejectedDueToLock: true,
                profileCount: configuration.profiles.count,
                message: "当前处于严格会话锁定期，拒绝通过外部 Agent/MCP 修改屏蔽预设（请返回格律首页解锁后再修改）。"
            )
            lastSelfHeartbeatWriteAt = current
            try? exchange.publishIncomingProfilesResult(result)
            return
        }

        let cleaned = request.profiles.map(sanitizeProfile).filter { !$0.id.isEmpty && !$0.name.isEmpty }
        if request.replaceAll {
            configuration.profiles = cleaned
        } else {
            for profile in cleaned {
                if let index = configuration.profiles.firstIndex(where: { $0.id.caseInsensitiveCompare(profile.id) == .orderedSame }) {
                    configuration.profiles[index] = profile
                } else {
                    configuration.profiles.append(profile)
                }
            }
        }
        if let data = try? JSONEncoder().encode(configuration) {
            UserDefaults.standard.set(data, forKey: Self.configurationKey)
        }
        lastContextPublishAt = nil

        let result = MacRestrictionExchange.IncomingProfilesResult(
            requestID: request.requestID,
            processedAt: current,
            succeeded: true,
            rejectedDueToLock: false,
            profileCount: configuration.profiles.count,
            message: "已同步 \(cleaned.count) 套屏蔽预设，当前共有 \(configuration.profiles.count) 套可用预设。"
        )
        lastSelfHeartbeatWriteAt = current
        try? exchange.publishIncomingProfilesResult(result)
    }

    private func publishCompanionContextIfNeeded(now current: Date) {
        guard let exchange, connected else { return }
        if let last = lastContextPublishAt, current.timeIntervalSince(last) < 12 {
            return
        }
        let appSummaries = installedApps.map { app in
            MacRestrictionExchange.InstalledAppSummary(
                id: app.id,
                name: app.name,
                categoryID: app.categoryID,
                categoryTitle: MacApplicationCategory.title(for: app.categoryID)
            )
        }
        let blockSummaries = recentEvents.prefix(20).map { event in
            MacRestrictionExchange.BlockEventSummary(
                timestamp: event.timestamp,
                targetName: event.targetName,
                detail: event.detail,
                isWebsite: event.isWebsite
            )
        }
        let snapshot = MacRestrictionExchange.CompanionContextSnapshot(
            updatedAt: current,
            version: Self.companionVersion,
            configurationLocked: configurationLocked,
            restrictionInEffect: restrictionInEffect,
            activeWindowLabel: activeWindow?.label,
            activeProfileID: activeProfile?.id ?? activeWindow?.profileID,
            activeTaskNote: activeWindow?.taskNote,
            defaultScope: configuration.scope.rawValue,
            defaultEnforcementMode: configuration.enforcementMode.rawValue,
            defaultAlarmPopupMode: configuration.alarmPopupMode.rawValue,
            defaultBlockedIdentifiers: configuration.blocked.map(\.id),
            defaultAllowedIdentifiers: configuration.allowed.map(\.id),
            defaultCategories: Array(configuration.categories).sorted(),
            defaultWebsiteBlockingEnabled: configuration.websiteBlockingEnabled,
            defaultBlockedDomains: configuration.blockedDomains,
            profiles: configuration.profiles,
            installedApps: appSummaries,
            recentBlockEvents: blockSummaries
        )
        lastContextPublishAt = current
        lastSelfHeartbeatWriteAt = current
        try? exchange.publishCompanionContext(snapshot)
    }

    private func syncThemeColorsFromExchange() {
        let mtime = fileMtime(named: "theme.json")
        guard mtime != cachedThemeMtime else { return }
        cachedThemeMtime = mtime
        guard let theme = exchange?.themeColors() else { return }
        hasSyncedThemeFromApp = true
        if syncedThemeColors != theme {
            syncedThemeColors = theme
            alarmPopup.updateTheme(theme)
        }
    }

    private func checkDueDesktopAlarms(now current: Date, syncedWindow: MacRestrictionExchange.Window?) {
        let alarmSchedule = connected ? readCachedAlarmSchedule() : nil
        let allSyncedAlarms = alarmSchedule?.alarms ?? []
        let filteredUpcoming = allSyncedAlarms.filter { $0.fireDate > current }.sorted { $0.fireDate < $1.fireDate }
        if upcomingAlarms != filteredUpcoming {
            upcomingAlarms = filteredUpcoming
        }

        // Keep firedAlarmIDs bounded by discarding IDs no longer in the schedule.
        let knownIDs = Set(allSyncedAlarms.map(\.id))
        if firedAlarmIDs.count > 100 {
            firedAlarmIDs = firedAlarmIDs.intersection(knownIDs)
        }

        let previousWindow = lastObservedSyncedWindow
        lastObservedSyncedWindow = syncedWindow
        let wasInitialized = hasInitializedBoundaryObserver
        hasInitializedBoundaryObserver = true

        guard configuration.alarmPopupMode != .off else { return }
        let shouldPlaySound = configuration.alarmPopupMode == .popupAndSound

        // 1. Primary path: explicit alarm events published by Rulvo (`alarms.json`).
        let dueAlarms = allSyncedAlarms
            .filter { event in
                let elapsed = current.timeIntervalSince(event.fireDate)
                return elapsed >= 0 && elapsed <= 15 && !firedAlarmIDs.contains(event.id)
            }
            .sorted { $0.fireDate < $1.fireDate }

        if let nextDue = dueAlarms.last {
            for event in dueAlarms { firedAlarmIDs.insert(event.id) }
            alarmPopup.present(event: nextDue, theme: syncedThemeColors, playSound: shouldPlaySound)
            return
        }

        // 2. Fallback path for older Rulvo builds without `alarms.json`:
        // Fire floating alarm cards on schedule window start/end transitions.
        guard wasInitialized, alarmSchedule == nil else { return }
        if previousWindow?.id != syncedWindow?.id {
            if let started = syncedWindow {
                let isStudy = started.label?.contains("自习") == true
                let isExam = started.isExam || started.label?.contains("考试") == true
                let kind: MacRestrictionExchange.AlarmKind = isExam ? .exam : (isStudy ? .study : .classStart)
                let title = isExam ? "开始答题" : (isStudy ? "自习开始" : "上课时间")
                let modeLine = isExam ? "考试模式 ｜ 严格" : (isStudy ? "自习模式 ｜ 严格" : "作息模式 ｜ 严格")
                let fallbackEvent = MacRestrictionExchange.AlarmEvent(
                    id: "window.start.\(started.id)",
                    fireDate: current,
                    kind: kind,
                    title: title,
                    modeLine: modeLine,
                    soundFileName: nil,
                    isSilent: false
                )
                alarmPopup.present(event: fallbackEvent, theme: syncedThemeColors, playSound: shouldPlaySound)
            } else if let ended = previousWindow, abs(current.timeIntervalSince(ended.end)) <= 5 {
                let fallbackEvent = MacRestrictionExchange.AlarmEvent(
                    id: "window.end.\(ended.id)",
                    fireDate: current,
                    kind: .rest,
                    title: "休息时间",
                    modeLine: "作息模式 ｜ 严格",
                    soundFileName: "hengshui-rest-start.caf",
                    isSilent: false
                )
                alarmPopup.present(event: fallbackEvent, theme: syncedThemeColors, playSound: shouldPlaySound)
            }
        }
    }

    private func publishHeartbeatIfNeeded(now current: Date, policy: MacApplicationRestrictionPolicy) {
        guard let exchange else {
            connected = false
            return
        }
        guard lastHeartbeat.map({ current.timeIntervalSince($0) >= 3 || $0 > current }) != false else {
            return
        }
        let status = MacRestrictionExchange.ServiceStatus(
            instanceID: instanceID,
            updatedAt: current,
            configured: policy.isConfigured,
            scopeTitle: configuration.scope.shortTitle,
            blockedCount: configuration.blocked.count,
            allowedCount: configuration.allowed.count,
            websiteRuleCount: configuration.websiteBlockingEnabled ? configuration.blockedDomains.count : 0,
            enforcementMode: configuration.enforcementMode.rawValue,
            alarmPopupMode: configuration.alarmPopupMode.rawValue,
            version: Self.companionVersion
        )
        do {
            lastSelfHeartbeatWriteAt = current
            try exchange.publishServiceStatus(status)
            connected = true
        } catch {
            connected = false
        }
        lastHeartbeat = current
    }

    private func enforceApplications(policy: MacApplicationRestrictionPolicy, now current: Date) {
        let running = workspace.runningApplications
        let activePIDs = Set(running.map(\.processIdentifier))
        pendingTerminations = pendingTerminations.filter { activePIDs.contains($0.key) }
        lastHideAttempts = lastHideAttempts.filter { activePIDs.contains($0.key) }

        let frontmostPID = workspace.frontmostApplication?.processIdentifier

        for app in running {
            guard app.activationPolicy == .regular,
                  !app.isTerminated,
                  let identifier = app.bundleIdentifier?.lowercased(),
                  identifier != MacRestrictionExchange.originalBundleIdentifier,
                  identifier != MacRestrictionExchange.serviceBundleIdentifier,
                  !MacFocusRules.essential.contains(identifier) else {
                continue
            }

            let category = applicationCategory(for: app, identifier: identifier, policy: policy)
            guard policy.blocks(identifier, category: category) else { continue }

            let pid = app.processIdentifier
            let appName = app.localizedName ?? identifier
            let isFrontmost = (pid == frontmostPID)

            switch configuration.enforcementMode {
            case .forceTerminate:
                let terminated = app.forceTerminate()
                if !terminated { _ = app.hide() }
                recordAndNotifyBlock(
                    name: appName,
                    detail: "已强力结束",
                    icon: app.icon,
                    isWebsite: false,
                    showOverlay: isFrontmost || !app.isHidden
                )

            case .terminate:
                if let firstRequested = pendingTerminations[pid] {
                    if !app.isHidden { _ = app.hide() }
                    if current.timeIntervalSince(firstRequested) >= 1.8 {
                        _ = app.forceTerminate()
                        pendingTerminations.removeValue(forKey: pid)
                        recordAndNotifyBlock(
                            name: appName,
                            detail: "未响应关闭，已强力结束",
                            icon: app.icon,
                            isWebsite: false,
                            showOverlay: true
                        )
                    }
                } else {
                    pendingTerminations[pid] = current
                    let sent = app.terminate()
                    _ = app.hide()
                    if !sent {
                        _ = app.forceTerminate()
                        pendingTerminations.removeValue(forKey: pid)
                    }
                    recordAndNotifyBlock(
                        name: appName,
                        detail: sent ? "已自动关闭" : "已结束进程",
                        icon: app.icon,
                        isWebsite: false,
                        showOverlay: isFrontmost || !app.isHidden
                    )
                }

            case .hide:
                guard !app.isHidden else { continue }
                if let last = lastHideAttempts[pid], current.timeIntervalSince(last) < 0.4 {
                    continue
                }
                lastHideAttempts[pid] = current
                _ = app.hide()
                recordAndNotifyBlock(
                    name: appName,
                    detail: "已隐藏窗口",
                    icon: app.icon,
                    isWebsite: false,
                    showOverlay: isFrontmost
                )
            }
        }
    }

    private func enforceWebsitesIfNeeded(policy: MacApplicationRestrictionPolicy, now current: Date) {
        guard policy.isWebsiteBlockingConfigured else { return }
        guard !isCheckingBrowsers else { return }
        if let lastBrowserCheckAt, current.timeIntervalSince(lastBrowserCheckAt) < 1.0 {
            return
        }
        let runningBrowserIDs = Set(
            workspace.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() }
        )
        let hasSupportedBrowser = SupportedMacBrowser.allCases.contains {
            runningBrowserIDs.contains($0.rawValue)
        }
        guard hasSupportedBrowser else { return }

        lastBrowserCheckAt = current
        isCheckingBrowsers = true
        Task { [weak self] in
            let report = await BrowserTabBlocker.enforce(policy: policy, runningBrowserIDs: runningBrowserIDs)
            guard let self else { return }
            self.isCheckingBrowsers = false
            self.automationDeniedBrowsers = report.automationPermissionDeniedBrowsers
            guard self.restrictionInEffect else { return }
            for hit in report.hits {
                self.recordAndNotifyBlock(
                    name: hit.matchedDomain,
                    detail: "已关闭 \(hit.browserName) 标签页",
                    icon: nil,
                    isWebsite: true,
                    showOverlay: true
                )
            }
        }
    }

    private func recordAndNotifyBlock(
        name: String,
        detail: String,
        icon: NSImage?,
        isWebsite: Bool,
        showOverlay: Bool
    ) {
        let current = Date()
        if let latest = recentEvents.first,
           latest.targetName == name,
           latest.isWebsite == isWebsite,
           current.timeIntervalSince(latest.timestamp) < 2.0 {
            // Avoid flooding the log with duplicate entries from rapid retry ticks.
        } else {
            recentEvents.insert(
                MacBlockEvent(timestamp: current, targetName: name, detail: detail, isWebsite: isWebsite),
                at: 0
            )
            if recentEvents.count > 30 {
                recentEvents.removeLast(recentEvents.count - 30)
            }
        }

        guard showOverlay && configuration.showShieldOverlay else { return }
        shieldOverlay.show(
            ShieldNoticeContent(
                targetName: name,
                subtitle: activeSessionTitle,
                remainingText: remainingCountdownText,
                icon: icon,
                isWebsite: isWebsite,
                enforcementText: detail
            ),
            onReturnToRulvo: { [weak self] in
                self?.openRulvoApp()
            }
        )
    }

    private func applicationCategory(
        for application: NSRunningApplication,
        identifier: String,
        policy: MacApplicationRestrictionPolicy
    ) -> String? {
        guard policy.scope == .selectedCategories else { return nil }
        if let cached = categoryCache[identifier] {
            return cached.isEmpty ? nil : cached
        }
        let raw = application.bundleURL
            .flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String }
        categoryCache[identifier] = raw ?? ""
        return raw
    }
}
