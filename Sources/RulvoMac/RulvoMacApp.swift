import AppKit
import SwiftUI

@MainActor
final class RulvoMacAppDelegate: NSObject, NSApplicationDelegate {
    weak var model: MacFocusModel?
    private var allowSystemShutdown = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.allowSystemShutdown = true }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if allowSystemShutdown { return .terminateNow }
        if model?.isLockedByActiveSession == true {
            return .terminateCancel
        }
        return .terminateNow
    }
}

@main
struct RulvoMacApp: App {
    @NSApplicationDelegateAdaptor(RulvoMacAppDelegate.self) private var appDelegate
    @State private var model = MacFocusModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("格律应用屏蔽", id: "restrictions") {
            RulvoMacDashboardView(model: model)
                .onAppear {
                    appDelegate.model = model
                    model.refreshSystemServiceStates()
                }
                .onOpenURL { _ in showSettings() }
        }
        .defaultSize(width: 680, height: 540)
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            menuBarContent
        } label: {
            menuBarLabel
        }
    }

    @ViewBuilder
    private var menuBarLabel: some View {
        if model.restrictionInEffect, let countdown = model.remainingCountdownText {
            Label(countdown, systemImage: "lock.shield.fill")
        } else if model.isInSessionBreak {
            Label("课间已锁", systemImage: "lock.shield")
        } else {
            Label("格律应用屏蔽", systemImage: model.restrictionInEffect ? "lock.shield.fill" : "shield")
        }
    }

    @ViewBuilder
    private var menuBarContent: some View {
        Text(menuBarStatusLine)
            .font(.headline)
        if let countdown = model.remainingCountdownText {
            Text("\(model.activeSessionTitle) · \(countdown)")
        } else if model.isInSessionBreak, let next = model.nextWindow {
            Text("下节屏蔽：\(next.start.formatted(date: .omitted, time: .shortened))")
        }
        Divider()
        Button("打开设置", action: showSettings)
        Button("打开格律") { model.openRulvoApp() }
        Button(model.isRulvoHidden ? "显示格律" : "隐藏格律") { model.toggleRulvoVisibility() }
        Button("试看闹铃浮窗") { model.previewAlarmPopup(kind: .rest) }
        if model.isQuickTestActive {
            Button("结束测试") { model.stopQuickTest() }
        } else if !model.configurationLocked && model.configuration.policy.isConfigured {
            Button("测试屏蔽 15 秒") { model.startQuickTest() }
        }
        Divider()
        Button(model.isLockedByActiveSession ? "专注期间不可退出" : "退出") {
            NSApp.terminate(nil)
        }
        .disabled(model.isLockedByActiveSession)
    }

    private var menuBarStatusLine: String {
        if !model.connected { return "连接异常" }
        if model.restrictionInEffect { return "严格屏蔽中" }
        if model.isInSessionBreak { return "课间 · 规则已锁定" }
        if !model.isRulvoAppRunning { return "格律未运行" }
        if !model.configuration.policy.isConfigured { return "尚未配置屏蔽规则" }
        return "已连接 · 等待开始"
    }

    private func showSettings() {
        appDelegate.model = model
        openWindow(id: "restrictions")
        NSApp.activate(ignoringOtherApps: true)
    }
}

private enum DashboardTab: String, CaseIterable, Identifiable {
    case overview
    case applications
    case websites
    case alarms
    case aiAgent
    case protection

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "概览"
        case .applications: "应用"
        case .websites: "网站"
        case .alarms: "闹铃"
        case .aiAgent: "AI 排课"
        case .protection: "守护"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: "gauge.with.dots.needle.33percent"
        case .applications: "square.grid.2x2"
        case .websites: "globe"
        case .alarms: "bell.badge"
        case .aiAgent: "sparkles"
        case .protection: "lock.shield"
        }
    }
}

private struct AppPickerSheetState: Identifiable {
    let allowed: Bool
    var id: Bool { allowed }
}

private struct RulvoMacDashboardView: View {
    let model: MacFocusModel
    @State private var selectedTab: DashboardTab = .overview
    @State private var pickerSheet: AppPickerSheetState?
    @State private var newDomainInput = ""
    @State private var aiStore = AIAgentStore()
    @State private var showAPISettings = false
    @State private var showExternalAgentSection = false
    @State private var showDiagnostics = false
    @State private var copiedNotice: String?

    var body: some View {
        VStack(spacing: 0) {
            headerBanner
            Divider()
            TabView(selection: $selectedTab) {
                overviewTab
                    .tabItem { Label(DashboardTab.overview.title, systemImage: DashboardTab.overview.systemImage) }
                    .tag(DashboardTab.overview)

                applicationsTab
                    .tabItem { Label(DashboardTab.applications.title, systemImage: DashboardTab.applications.systemImage) }
                    .tag(DashboardTab.applications)

                websitesTab
                    .tabItem { Label(DashboardTab.websites.title, systemImage: DashboardTab.websites.systemImage) }
                    .tag(DashboardTab.websites)

                alarmsTab
                    .tabItem { Label(DashboardTab.alarms.title, systemImage: DashboardTab.alarms.systemImage) }
                    .tag(DashboardTab.alarms)

                aiAgentTab
                    .tabItem { Label(DashboardTab.aiAgent.title, systemImage: DashboardTab.aiAgent.systemImage) }
                    .tag(DashboardTab.aiAgent)

                protectionTab
                    .tabItem { Label(DashboardTab.protection.title, systemImage: DashboardTab.protection.systemImage) }
                    .tag(DashboardTab.protection)
            }
            .padding(14)
        }
        .frame(minWidth: 660, minHeight: 500)
        .sheet(item: $pickerSheet) { state in
            InstalledAppPickerSheet(model: model, allowed: state.allowed)
        }
    }

    private var headerBanner: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 40, height: 40)
                Circle()
                    .fill(statusColor)
                    .frame(width: 11, height: 11)
                    .overlay(Circle().strokeBorder(.background, lineWidth: 2))
                    .offset(x: 2, y: 2)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("格律 Mac 屏蔽伴侣")
                        .font(.headline)
                    Text("v\(MacFocusModel.companionVersion)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(headerSubtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if let countdown = model.remainingCountdownText {
                Text(countdown)
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.orange.opacity(0.16)))
                    .foregroundStyle(.orange)
            } else if model.isInSessionBreak {
                Text(model.nextWindow.map { "下节 \($0.start.formatted(date: .omitted, time: .shortened))" } ?? "课间锁定")
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.blue.opacity(0.14)))
                    .foregroundStyle(.blue)
            }

            Button("打开格律") {
                model.openRulvoApp()
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private var statusColor: Color {
        if !model.connected { return .red }
        if model.restrictionInEffect { return .orange }
        if model.isInSessionBreak { return .blue }
        if !model.isRulvoAppRunning { return .secondary }
        if model.configuration.policy.isConfigured { return .green }
        return .secondary
    }

    private var headerSubtitle: String {
        if !model.connected { return "无法连接格律，请确认已安装格律并允许数据访问" }
        if model.restrictionInEffect { return "\(model.activeSessionTitle) · 规则已锁定" }
        if model.isInSessionBreak { return "课间休息 · 返回格律首页后可修改规则" }
        if !model.isRulvoAppRunning { return "格律未运行" }
        if !model.configuration.policy.isConfigured { return "请先设置应用或网站屏蔽规则" }
        return "已连接 · \(model.configuration.enforcementMode.title)"
    }

    // MARK: - Tab 1: Overview

    private var overviewTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox("状态") {
                    VStack(alignment: .leading, spacing: 10) {
                        statusRow(
                            title: "格律连接",
                            value: !model.connected
                                ? "连接异常"
                                : (model.isRulvoAppRunning ? "已连接" : "未连接"),
                            color: !model.connected
                                ? .red
                                : (model.isRulvoAppRunning ? .green : .secondary)
                        )
                        statusRow(
                            title: "应用屏蔽",
                            value: "\(model.configuration.scope.shortTitle) · 白名单 \(model.configuration.allowed.count) 个",
                            color: .primary
                        )
                        statusRow(
                            title: "网站屏蔽",
                            value: model.configuration.websiteBlockingEnabled
                                ? "\(model.configuration.blockedDomains.count) 个域名"
                                : "已关闭",
                            color: model.configuration.websiteBlockingEnabled ? .primary : .secondary
                        )
                        statusRow(
                            title: "分时段预设",
                            value: model.activeProfile.map { "当前：\($0.name)" }
                                ?? "\(model.configuration.profiles.count) 套预设",
                            color: model.activeProfile != nil ? .orange : .primary
                        )
                        statusRow(
                            title: "闹铃浮窗",
                            value: model.configuration.alarmPopupMode.title,
                            color: model.configuration.alarmPopupMode == .off ? .secondary : .primary
                        )
                        if let next = model.nextWindow {
                            statusRow(
                                title: "下一时段",
                                value: "\(next.label ?? "屏蔽") · \(next.start.formatted(date: .omitted, time: .shortened))–\(next.end.formatted(date: .omitted, time: .shortened))",
                                color: .orange
                            )
                        }

                        Divider()

                        HStack(spacing: 10) {
                            if model.isQuickTestActive {
                                Button("结束测试", role: .destructive) {
                                    model.stopQuickTest()
                                }
                                .buttonStyle(.borderedProminent)
                            } else {
                                Button("测试 15 秒", systemImage: "play.circle") {
                                    model.startQuickTest()
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(model.configurationLocked || !model.configuration.policy.isConfigured)
                            }

                            Button("刷新应用", systemImage: "arrow.clockwise") {
                                Task { await model.rescanInstalledApps() }
                            }
                            .disabled(model.isScanningApps)

                            Spacer()
                        }

                        if let msg = model.systemMessage {
                            Text(msg)
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(6)
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("最近拦截")
                                .font(.headline)
                            Spacer()
                            if !model.recentEvents.isEmpty {
                                Button("清空") { model.clearRecentEvents() }
                                    .buttonStyle(.borderless)
                                    .font(.caption)
                            }
                        }

                        if model.recentEvents.isEmpty {
                            Text("暂无拦截记录")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(model.recentEvents.prefix(12)) { event in
                                HStack(spacing: 10) {
                                    Image(systemName: event.isWebsite ? "globe" : "app.badge.checkmark")
                                        .foregroundStyle(.orange)
                                        .frame(width: 16)
                                    Text(event.targetName)
                                        .fontWeight(.medium)
                                    Text(event.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text(event.timestamp.formatted(date: .omitted, time: .standard))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                    .padding(6)
                }
            }
        }
    }

    private func statusRow(title: String, value: String, color: Color) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .foregroundStyle(color)
                .fontWeight(.medium)
        }
        .font(.callout)
    }

    // MARK: - Tab 2: Applications

    private var applicationsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox("规则") {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("屏蔽范围", selection: Binding(
                            get: { model.configuration.scope },
                            set: { model.setScope($0) }
                        )) {
                            ForEach(MacRestrictionScope.allCases) { scope in
                                Text(scope.title).tag(scope)
                            }
                        }
                        .disabled(model.configurationLocked)

                        Picker("拦截方式", selection: Binding(
                            get: { model.configuration.enforcementMode },
                            set: { model.setEnforcementMode($0) }
                        )) {
                            ForEach(MacEnforcementMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .disabled(model.configurationLocked)

                        Text(model.configuration.enforcementMode.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(6)
                }

                switch model.configuration.scope {
                case .allApplications:
                    EmptyView()

                case .selectedApplications:
                    applicationListSection(
                        title: "屏蔽名单",
                        emptyHint: "尚未添加屏蔽应用",
                        targets: model.configuration.blocked,
                        allowed: false
                    )

                case .selectedCategories:
                    GroupBox("屏蔽分类") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 115))], alignment: .leading, spacing: 6) {
                            ForEach(MacApplicationCategory.available) { category in
                                Toggle(category.title, isOn: Binding(
                                    get: { model.configuration.categories.contains(category.id) },
                                    set: { model.setCategory(category.id, enabled: $0) }
                                ))
                                .disabled(model.configurationLocked)
                            }
                        }
                        .padding(6)
                    }
                }

                applicationListSection(
                    title: "白名单（始终允许）",
                    emptyHint: "暂无白名单应用",
                    targets: model.configuration.allowed,
                    allowed: true
                )

                if let message = model.selectionMessage {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private func applicationListSection(
        title: String,
        emptyHint: String,
        targets: [MacFocusTarget],
        allowed: Bool
    ) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title)
                        .font(.headline)
                    Text("\(targets.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                    Spacer()
                    Button("添加应用", systemImage: "plus") {
                        pickerSheet = AppPickerSheetState(allowed: allowed)
                    }
                    .disabled(model.configurationLocked)

                    Button("从访达选择…") {
                        model.chooseApplicationsViaFinder(allowed: allowed)
                    }
                    .disabled(model.configurationLocked)
                }

                if targets.isEmpty {
                    Text(emptyHint)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } else {
                    LazyVStack(spacing: 4) {
                        ForEach(targets) { target in
                            HStack(spacing: 10) {
                                Image(nsImage: model.icon(for: target))
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 22, height: 22)
                                Text(target.name)
                                    .help(target.id)
                                Spacer()
                                Button {
                                    model.removeApplication(target, allowed: allowed)
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                                .disabled(model.configurationLocked)
                                .accessibilityLabel("移除 \(target.name)")
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            }
            .padding(6)
        }
    }

    // MARK: - Tab 3: Websites

    private var websitesTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox("浏览器网页屏蔽") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("专注时自动关闭黑名单网页", isOn: Binding(
                            get: { model.configuration.websiteBlockingEnabled },
                            set: { model.setWebsiteBlockingEnabled($0) }
                        ))
                        .disabled(model.configurationLocked)

                        Text("支持 Safari、Chrome、Edge、Arc、Brave、Vivaldi")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if !model.automationDeniedBrowsers.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                Text("需要允许控制 \(model.automationDeniedBrowsers.joined(separator: "、"))")
                                    .font(.caption)
                                Spacer()
                                Button("打开权限设置") {
                                    model.openAutomationPrivacySettings()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
                        }
                    }
                    .padding(6)
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("黑名单域名")
                                .font(.headline)
                            Text("\(model.configuration.blockedDomains.count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.primary.opacity(0.07)))
                            Spacer()
                            if !model.configuration.blockedDomains.isEmpty {
                                Button("清空", role: .destructive) {
                                    model.clearWebsiteDomains()
                                }
                                .buttonStyle(.borderless)
                                .font(.caption)
                                .disabled(model.configurationLocked)
                            }
                        }

                        HStack(spacing: 8) {
                            TextField("输入域名，如 bilibili.com", text: $newDomainInput)
                                .textFieldStyle(.roundedBorder)
                                .disabled(model.configurationLocked)
                                .onSubmit(addDomain)

                            Button("添加", action: addDomain)
                                .buttonStyle(.borderedProminent)
                                .disabled(model.configurationLocked || newDomainInput.trimmingCharacters(in: .whitespaces).isEmpty)
                        }

                        HStack(spacing: 6) {
                            Text("一键加入：")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach(MacWebsitePreset.presets) { preset in
                                Button("+ \(preset.title)") {
                                    model.applyWebsitePreset(preset)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(model.configurationLocked)
                            }
                            Spacer()
                        }

                        if let message = model.selectionMessage {
                            Text(message)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }

                        if model.configuration.blockedDomains.isEmpty {
                            Text("暂无黑名单域名")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 4)
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 165))], alignment: .leading, spacing: 6) {
                                ForEach(model.configuration.blockedDomains, id: \.self) { domain in
                                    HStack(spacing: 6) {
                                        Text(domain)
                                            .font(.callout)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer()
                                        Button {
                                            model.removeWebsiteDomain(domain)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.borderless)
                                        .disabled(model.configurationLocked)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                                }
                            }
                        }
                    }
                    .padding(6)
                }
            }
        }
    }

    private func addDomain() {
        if model.addWebsiteDomain(newDomainInput) {
            newDomainInput = ""
        }
    }

    // MARK: - Tab 4: Desktop Alarm Popup

    private var alarmsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox("桌面闹铃") {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("提醒方式", selection: Binding(
                            get: { model.configuration.alarmPopupMode },
                            set: { model.setAlarmPopupMode($0) }
                        )) {
                            ForEach(MacAlarmPopupMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }

                        Text(model.configuration.alarmPopupMode.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Divider()

                        HStack(spacing: 10) {
                            let themeColor = MacThemeColorParser.color(
                                from: model.syncedThemeColors.primaryHex,
                                fallback: Color(red: 0.14, green: 0.23, blue: 0.40)
                            )
                            Circle()
                                .fill(themeColor)
                                .frame(width: 14, height: 14)
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
                            Text(model.hasSyncedThemeFromApp ? "配色已跟随格律主题" : "默认主题配色")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Spacer()

                            Button("试看休息") {
                                model.previewAlarmPopup(kind: .rest)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("试看上课") {
                                model.previewAlarmPopup(kind: .classStart)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("关闭预览") {
                                model.dismissActiveAlarmPopup()
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                        }
                    }
                    .padding(6)
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("待触发闹铃")
                                .font(.headline)
                            Text("\(model.upcomingAlarms.count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.primary.opacity(0.07)))
                            Spacer()
                        }

                        if model.upcomingAlarms.isEmpty {
                            Text("暂无待触发闹铃")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(model.upcomingAlarms.prefix(15)) { alarm in
                                HStack(spacing: 10) {
                                    Text(alarm.kind.tagTitle)
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                        .foregroundStyle(Color.accentColor)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(alarm.title)
                                            .fontWeight(.medium)
                                        Text(alarm.modeLine)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(alarm.fireDate.formatted(date: .omitted, time: .shortened))
                                        .font(.callout.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                    .padding(6)
                }
            }
        }
    }

    // MARK: - Tab 5: AI Schedule & Per-Slot Profiles

    private var mcpBinaryPath: String {
        Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/rulvo-mcp", isDirectory: false)
            .path
    }

    private var codexMCPConfigSnippet: String {
        """
        [mcp_servers.rulvo]
        command = "\(mcpBinaryPath)"
        args = ["serve"]
        """
    }

    private var claudeMCPConfigSnippet: String {
        """
        {
          "mcpServers": {
            "rulvo": {
              "command": "\(mcpBinaryPath)",
              "args": ["serve"]
            }
          }
        }
        """
    }

    private var needsAPIKeySetup: Bool {
        aiStore.settings.apiKey.isEmpty
            && aiStore.settings.provider != AIAgentProviderPreset.ollama.rawValue
    }

    private var aiAgentTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if model.configurationLocked {
                    HStack(spacing: 8) {
                        Image(systemName: "lock.shield.fill")
                            .foregroundStyle(.orange)
                        Text("专注锁定中：可生成新课表保存备用，但无法修改当前屏蔽规则。")
                            .font(.caption)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
                }

                // 1. Main AI Planner Card
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("AI 生成课表")
                                .font(.headline)
                            Spacer()
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    showAPISettings.toggle()
                                }
                            } label: {
                                Label(showAPISettings ? "收起设置" : "API 设置", systemImage: "gearshape")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        if showAPISettings || needsAPIKeySetup {
                            aiSettingsEditor
                        }

                        HStack(spacing: 6) {
                            quickPromptChip("编程 + 刷题", prompt: "帮我排一份 09:00-22:00 的作息表：上午写代码，放行开发工具和终端但屏蔽社交视频网站；下午做数学真题全屏蔽；晚上复盘错题并阅读文档；每段 50-90 分钟，配轻柔铃声。")
                            quickPromptChip("论文写作", prompt: "排一份周末论文写作日（09:30-21:30）：上午读文献做笔记，只放行 PDF 和笔记软件；下午专注写作；晚上整理参考文献；全部使用轻柔提示音，屏蔽视频和社交网站。")
                            quickPromptChip("考前模拟", prompt: "安排一天考前模拟（08:30-21:30），用标准上下课铃声，上午和下午各一场全屏蔽模拟考，晚上错题复盘。")
                            Spacer()
                        }

                        TextEditor(text: $aiStore.promptText)
                            .font(.body)
                            .frame(height: 68)
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                            .overlay(alignment: .topLeading) {
                                if aiStore.promptText.isEmpty {
                                    Text("说说今天或明天想怎么安排，比如：上午写代码放行 Xcode，下午刷卷子全屏蔽…")
                                        .font(.callout)
                                        .foregroundStyle(.tertiary)
                                        .padding(11)
                                        .allowsHitTesting(false)
                                }
                            }

                        HStack(spacing: 10) {
                            Button {
                                aiStore.generate(using: model)
                            } label: {
                                if aiStore.isGenerating {
                                    HStack(spacing: 6) {
                                        ProgressView().controlSize(.small)
                                        Text("生成中…")
                                    }
                                } else {
                                    Label("生成课表", systemImage: "sparkles")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(aiStore.isGenerating)

                            Toggle("导入后设为今日课表", isOn: $aiStore.settings.autoSelectImportedPlan)
                                .toggleStyle(.checkbox)
                                .font(.caption)

                            Spacer()
                        }

                        if let err = aiStore.errorMessage {
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                        if let feedback = aiStore.applyFeedback {
                            Text(feedback)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let result = model.lastIncomingPlanResult {
                            HStack(spacing: 6) {
                                Image(systemName: result.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(result.succeeded ? .green : .orange)
                                Text(result.message)
                                    .font(.caption)
                                    .foregroundStyle(result.succeeded ? .green : .orange)
                            }
                        }
                    }
                    .padding(6)
                }

                // 2. Preview Card
                if let proposal = aiStore.proposal {
                    aiProposalPreviewCard(proposal)
                }

                // 3. Per-Slot Blocking Profiles
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("分时段屏蔽预设")
                                .font(.headline)
                            Text("\(model.configuration.profiles.count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.primary.opacity(0.07)))
                            Spacer()
                            Button("恢复默认") {
                                model.resetDefaultProfiles()
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                            .disabled(model.configurationLocked)
                        }

                        ForEach(model.configuration.profiles) { profile in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(profile.name)
                                            .font(.callout.weight(.medium))
                                        if model.activeProfile?.id == profile.id {
                                            Text("生效中")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(.orange)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1)
                                                .background(Capsule().fill(Color.orange.opacity(0.15)))
                                        }
                                    }
                                    Text(profileDetailLine(profile))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    model.deleteProfile(id: profile.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                                .disabled(model.configurationLocked)
                            }
                            .padding(.vertical, 3)
                            if profile.id != model.configuration.profiles.last?.id {
                                Divider()
                            }
                        }
                    }
                    .padding(6)
                }

                // 4. Collapsible External Agent Setup (Codex / Claude Code)
                GroupBox {
                    DisclosureGroup("连接外部 AI 工具（Codex / Claude Code）", isExpanded: $showExternalAgentSection) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Button("复制 Codex 配置", systemImage: "doc.on.doc") {
                                    copyToPasteboard(codexMCPConfigSnippet, notice: "已复制 Codex 配置")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button("复制 Claude / MCP 配置", systemImage: "doc.on.doc") {
                                    copyToPasteboard(claudeMCPConfigSnippet, notice: "已复制 MCP 配置")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button("复制工具路径") {
                                    copyToPasteboard(mcpBinaryPath, notice: "已复制路径")
                                }
                                .buttonStyle(.borderless)
                                .controlSize(.small)

                                Spacer()

                                if let copiedNotice {
                                    Text(copiedNotice)
                                        .font(.caption)
                                        .foregroundStyle(.green)
                                }
                            }

                            Text(codexMCPConfigSnippet)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                        }
                        .padding(.top, 8)
                    }
                    .font(.callout.weight(.medium))
                    .padding(6)
                }
            }
        }
    }

    private var aiSettingsEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(AIAgentProviderPreset.allCases) { preset in
                    Button(preset.title) {
                        aiStore.applyProviderPreset(preset)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .tint(aiStore.settings.provider == preset.rawValue ? .accentColor : .secondary)
                }
                Spacer()
            }

            HStack(spacing: 8) {
                TextField("接口地址", text: $aiStore.settings.baseURL)
                    .textFieldStyle(.roundedBorder)
                TextField("模型名称", text: $aiStore.settings.model)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 165)
            }

            SecureField(
                aiStore.settings.provider == AIAgentProviderPreset.ollama.rawValue
                    ? "本地 Ollama 无需填写 API Key"
                    : "输入 API Key（仅保存在本机）",
                text: $aiStore.settings.apiKey
            )
            .textFieldStyle(.roundedBorder)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
    }

    private func quickPromptChip(_ title: String, prompt: String) -> some View {
        Button(title) {
            aiStore.promptText = prompt
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func profileDisplayName(for id: String?, in proposal: AIGeneratedScheduleProposal) -> String {
        guard let id, !id.isEmpty else { return "默认屏蔽" }
        if let found = proposal.profiles.first(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) {
            return found.name
        }
        if let existing = model.configuration.profiles.first(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) {
            return existing.name
        }
        return id
    }

    private func aiProposalPreviewCard(_ proposal: AIGeneratedScheduleProposal) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(proposal.planTitle)
                            .font(.headline)
                        Text(proposal.reasoning)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("应用到格律", systemImage: "checkmark.circle.fill") {
                        aiStore.applyCurrentProposal(to: model)
                    }
                    .buttonStyle(.borderedProminent)
                }

                Divider()

                ForEach(Array(proposal.items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(AIAgentPlannerClient.formatMinutes(item.startMinutes))–\(AIAgentPlannerClient.formatMinutes(item.endMinutes))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 82, alignment: .leading)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(item.title)
                                    .font(.callout.weight(.medium))
                                if item.isBlockingEnabled {
                                    Text(profileDisplayName(for: item.blockingProfileID, in: proposal))
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.orange.opacity(0.14)))
                                } else {
                                    Text("休息")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                                }
                            }
                            if let note = item.taskNote, !note.isEmpty {
                                Text(note)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                    .padding(.vertical, 2)
                }
            }
            .padding(6)
        }
    }

    private func profileDetailLine(_ profile: MacRestrictionExchange.BlockingProfile) -> String {
        let scopeText = MacRestrictionScope(rawValue: profile.scope)?.shortTitle ?? profile.scope
        var parts = [scopeText]
        if !profile.allowedIdentifiers.isEmpty {
            parts.append("放行 \(profile.allowedIdentifiers.count) 个应用")
        }
        if !profile.blockedIdentifiers.isEmpty {
            parts.append("屏蔽 \(profile.blockedIdentifiers.count) 个应用")
        }
        if !profile.categories.isEmpty {
            parts.append("屏蔽 \(profile.categories.count) 个分类")
        }
        if profile.websiteBlockingEnabled && !profile.blockedDomains.isEmpty {
            parts.append("屏蔽 \(profile.blockedDomains.count) 个网站")
        }
        return parts.joined(separator: " · ")
    }

    private func copyToPasteboard(_ text: String, notice: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedNotice = notice
    }

    // MARK: - Tab 6: Protection & Advanced

    private var protectionTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox("防绕过守护") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("一键开启推荐守护（开机自启、防强退、防删除、防关格律）")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("一键开启", systemImage: "checkmark.shield") {
                                model.enableRecommendedAntiBypassSuite()
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(model.isLockedByActiveSession)
                        }

                        Divider()

                        protectionToggleRow(
                            title: "开机自动启动",
                            subtitle: model.loginItemStatus,
                            isOn: Binding(
                                get: { model.loginItemEnabled },
                                set: { model.setLoginItemEnabled($0) }
                            ),
                            disabled: model.isLockedByActiveSession
                        )

                        Divider()

                        protectionToggleRow(
                            title: "防强退守护",
                            subtitle: "被强制退出后约 2 秒自动重启",
                            isOn: Binding(
                                get: { model.watchdogInstalled },
                                set: { model.setWatchdogInstalled($0) }
                            ),
                            disabled: model.isLockedByActiveSession
                        )

                        Divider()

                        HStack(alignment: .top) {
                            protectionToggleRow(
                                title: "专注期防删除",
                                subtitle: "专注期间锁定应用防误删，结束后自动解锁",
                                isOn: Binding(
                                    get: { model.configuration.antiDeleteProtectionEnabled },
                                    set: { model.setAntiDeleteProtectionEnabled($0) }
                                ),
                                disabled: model.isLockedByActiveSession
                            )
                            if model.appBundleLocked {
                                Text("已锁定")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.orange.opacity(0.15)))
                                    .foregroundStyle(.orange)
                            }
                        }

                        Divider()

                        protectionToggleRow(
                            title: "专注期防关闭格律",
                            subtitle: "专注未结束时若误关格律，自动重新打开",
                            isOn: Binding(
                                get: { model.configuration.keepRulvoAliveDuringSession },
                                set: { model.setKeepRulvoAliveDuringSession($0) }
                            ),
                            disabled: model.isLockedByActiveSession
                        )

                        Divider()

                        protectionToggleRow(
                            title: "拦截活动监视器与终端",
                            subtitle: "专注期间禁止打开活动监视器与常见终端工具",
                            isOn: Binding(
                                get: { model.configuration.blockSystemBypassTools },
                                set: { model.setBlockSystemBypassTools($0) }
                            ),
                            disabled: model.configurationLocked
                        )
                    }
                    .padding(6)
                }

                GroupBox("其他") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("拦截时显示提示窗", isOn: Binding(
                            get: { model.configuration.showShieldOverlay },
                            set: { model.setShowShieldOverlay($0) }
                        ))

                        Divider()

                        DisclosureGroup("诊断信息", isExpanded: $showDiagnostics) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("数据同步目录")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(model.exchangeDirectoryPath)
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.top, 6)
                        }
                        .font(.callout)
                    }
                    .padding(6)
                }

                if let msg = model.systemMessage {
                    Text(msg)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private func protectionToggleRow(
        title: String,
        subtitle: String,
        isOn: Binding<Bool>,
        disabled: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(title, isOn: isOn)
                .disabled(disabled)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.leading, 20)
        }
    }
}

// MARK: - Installed App Picker Sheet

private struct InstalledAppPickerSheet: View {
    let model: MacFocusModel
    let allowed: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var selectedIDs: Set<String> {
        Set((allowed ? model.configuration.allowed : model.configuration.blocked).map(\.id))
    }

    private var filteredApps: [DiscoveredMacApp] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return model.installedApps }
        return model.installedApps.filter {
            $0.name.lowercased().contains(query) || $0.id.contains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(allowed ? "添加白名单应用" : "添加屏蔽应用")
                    .font(.headline)
                Spacer()
                Button("从访达选择…") {
                    model.chooseApplicationsViaFinder(allowed: allowed)
                }
                Button("完成") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(16)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索应用", text: $searchText)
                    .textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            Divider()

            if model.isScanningApps && model.installedApps.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("正在扫描应用…")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredApps) { app in
                    let isSelected = selectedIDs.contains(app.id)
                    HStack(spacing: 10) {
                        Toggle("", isOn: Binding(
                            get: { isSelected },
                            set: { _ in model.toggleApplication(app, allowed: allowed) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.checkbox)

                        Image(nsImage: model.icon(for: app))
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 24, height: 24)

                        Text(app.name)
                            .fontWeight(.medium)
                            .help(app.id)

                        if app.isRunning {
                            Text("运行中")
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.green.opacity(0.15)))
                                .foregroundStyle(.green)
                        }

                        if let category = MacApplicationCategory.title(for: app.categoryID) {
                            Text(category)
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.secondary.opacity(0.12)))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        model.toggleApplication(app, allowed: allowed)
                    }
                }
                .listStyle(.inset)
            }
        }
        .frame(width: 500, height: 440)
        .onChange(of: model.configurationLocked) { _, locked in
            if locked { dismiss() }
        }
        .task {
            if model.installedApps.isEmpty {
                await model.rescanInstalledApps()
            }
        }
    }
}
