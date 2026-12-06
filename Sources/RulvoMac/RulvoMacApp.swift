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
        Window("格律 · Mac 应用屏蔽伴侣", id: "restrictions") {
            RulvoMacDashboardView(model: model)
                .onAppear {
                    appDelegate.model = model
                    model.refreshSystemServiceStates()
                }
                .onOpenURL { _ in showSettings() }
        }
        .defaultSize(width: 720, height: 580)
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
        Button("打开屏蔽设置", action: showSettings)
        Button("打开格律 App") { model.openRulvoApp() }
        Button(model.isRulvoHidden ? "显示格律窗口" : "隐藏格律到后台") { model.toggleRulvoVisibility() }
        Button("预览右下角闹铃浮窗") { model.previewAlarmPopup(kind: .rest) }
        if model.isQuickTestActive {
            Button("立即结束测试") { model.stopQuickTest() }
        } else if !model.configurationLocked && model.configuration.policy.isConfigured {
            Button("测试屏蔽 15 秒") { model.startQuickTest() }
        }
        Divider()
        Button(model.isLockedByActiveSession ? "会话进行中，返回格律首页前不可退出" : "退出屏蔽服务") {
            NSApp.terminate(nil)
        }
        .disabled(model.isLockedByActiveSession)
    }

    private var menuBarStatusLine: String {
        if !model.connected { return "未连接到格律共享容器" }
        if model.restrictionInEffect { return "正在执行严格屏蔽" }
        if model.isInSessionBreak { return "课间休息 · 规则与退出已锁定" }
        if !model.isRulvoAppRunning { return "格律未运行（已断开）" }
        if !model.configuration.policy.isConfigured { return "尚未配置屏蔽规则" }
        return "已连接 · 等待格律开始学习"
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
        case .overview: "状态概览"
        case .applications: "应用屏蔽"
        case .websites: "网站屏蔽"
        case .alarms: "闹铃浮窗"
        case .aiAgent: "AI 管家"
        case .protection: "守护与高级"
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
    @State private var copiedMCPNotice: String?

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
            .padding(16)
        }
        .frame(minWidth: 700, minHeight: 540)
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
                    .frame(width: 44, height: 44)
                Circle()
                    .fill(statusColor)
                    .frame(width: 12, height: 12)
                    .overlay(Circle().strokeBorder(.background, lineWidth: 2))
                    .offset(x: 2, y: 2)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("格律 Mac 屏蔽伴侣")
                        .font(.headline)
                    Text("v\(MacFocusModel.companionVersion)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
                Text(headerSubtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let countdown = model.remainingCountdownText {
                Text(countdown)
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.orange.opacity(0.16)))
                    .foregroundStyle(.orange)
            } else if model.isInSessionBreak {
                Text(model.nextWindow.map { "下节屏蔽 \($0.start.formatted(date: .omitted, time: .shortened))" } ?? "会话锁定中")
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.blue.opacity(0.15)))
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
        if !model.connected { return "无法写入共享容器，请检查格律 App 是否已安装并允许访问共享数据。" }
        if model.restrictionInEffect { return "\(model.activeSessionTitle) · 配置已锁定" }
        if model.isInSessionBreak { return "课间/非屏蔽阶段（会话进行中）· 规则已锁定，结束会话返回格律首页后方可修改" }
        if !model.isRulvoAppRunning { return "格律 App 未运行（已断开）· 打开格律后自动建立实时联动" }
        if !model.configuration.policy.isConfigured { return "请先在「应用屏蔽」或「网站屏蔽」中设置规则" }
        return "已与格律建立连接 · 生效方式：\(model.configuration.enforcementMode.title)"
    }

    // MARK: - Tab 1: Overview

    private var overviewTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("当前状态") {
                    VStack(alignment: .leading, spacing: 10) {
                        statusRow(
                            title: "格律联动状态",
                            value: !model.connected
                                ? "共享容器不可用"
                                : (model.isRulvoAppRunning ? "已连接（格律运行中）" : "未连接（格律未运行）"),
                            color: !model.connected
                                ? .red
                                : (model.isRulvoAppRunning ? .green : .secondary)
                        )
                        statusRow(
                            title: "应用屏蔽策略",
                            value: "\(model.configuration.scope.shortTitle) · 白名单 \(model.configuration.allowed.count) 个 · \(model.configuration.enforcementMode.title)",
                            color: .primary
                        )
                        statusRow(
                            title: "网站屏蔽策略",
                            value: model.configuration.websiteBlockingEnabled
                                ? "已开启（\(model.configuration.blockedDomains.count) 个域名）"
                                : "未开启",
                            color: model.configuration.websiteBlockingEnabled ? .primary : .secondary
                        )
                        statusRow(
                            title: "分时段屏蔽预设",
                            value: model.activeProfile.map { "当前生效：\($0.name)（共 \(model.configuration.profiles.count) 套）" }
                                ?? "已就绪 \(model.configuration.profiles.count) 套（按课表时段自动切换）",
                            color: model.activeProfile != nil ? .orange : .primary
                        )
                        statusRow(
                            title: "桌面闹铃浮窗",
                            value: model.configuration.alarmPopupMode.title,
                            color: model.configuration.alarmPopupMode == .off ? .secondary : .primary
                        )
                        if let next = model.nextWindow {
                            statusRow(
                                title: "下一个预约时段",
                                value: "\(next.label ?? "屏蔽时段") · \(next.start.formatted(date: .omitted, time: .shortened)) - \(next.end.formatted(date: .omitted, time: .shortened))",
                                color: .orange
                            )
                        }

                        Divider()

                        HStack(spacing: 10) {
                            if model.isQuickTestActive {
                                Button("立即结束测试", role: .destructive) {
                                    model.stopQuickTest()
                                }
                                .buttonStyle(.borderedProminent)
                            } else {
                                Button("测试当前规则（15 秒）", systemImage: "play.circle") {
                                    model.startQuickTest()
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(model.configurationLocked || !model.configuration.policy.isConfigured)
                            }

                            Button("刷新应用列表", systemImage: "arrow.clockwise") {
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
                            Text("最近拦截记录")
                                .font(.headline)
                            Spacer()
                            if !model.recentEvents.isEmpty {
                                Button("清空") { model.clearRecentEvents() }
                                    .buttonStyle(.borderless)
                                    .font(.caption)
                            }
                        }

                        if model.recentEvents.isEmpty {
                            Text("暂无拦截记录。开始格律严格模式或点击上方“测试当前规则”即可验证效果。")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 8)
                        } else {
                            ForEach(model.recentEvents.prefix(12)) { event in
                                HStack(spacing: 10) {
                                    Image(systemName: event.isWebsite ? "globe" : "app.badge.checkmark")
                                        .foregroundStyle(.orange)
                                        .frame(width: 18)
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
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("屏蔽范围与执行方式") {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("屏蔽范围", selection: Binding(
                            get: { model.configuration.scope },
                            set: { model.setScope($0) }
                        )) {
                            ForEach(MacRestrictionScope.allCases) { scope in
                                Text(scope.title).tag(scope)
                            }
                        }
                        .disabled(model.configurationLocked)

                        Picker("拦截动作", selection: Binding(
                            get: { model.configuration.enforcementMode },
                            set: { model.setEnforcementMode($0) }
                        )) {
                            ForEach(MacEnforcementMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .disabled(model.configurationLocked)

                        Text(model.configuration.enforcementMode.summary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(6)
                }

                switch model.configuration.scope {
                case .allApplications:
                    GroupBox("全部应用模式说明") {
                        Text("学习时段会自动拦截所有普通桌面应用（包括副屏和后台运行中的软件）。格律、访达、系统设置等核心组件自动豁免，可在下方添加「始终允许」的白名单学习软件。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(6)
                    }

                case .selectedApplications:
                    applicationListSection(
                        title: "屏蔽名单（黑名单）",
                        emptyHint: "尚未选择要屏蔽的应用，点击下方从已安装应用列表中勾选。",
                        targets: model.configuration.blocked,
                        allowed: false
                    )

                case .selectedCategories:
                    GroupBox("按应用分类屏蔽") {
                        VStack(alignment: .leading, spacing: 8) {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))], alignment: .leading, spacing: 6) {
                                ForEach(MacApplicationCategory.available) { category in
                                    Toggle(category.title, isOn: Binding(
                                        get: { model.configuration.categories.contains(category.id) },
                                        set: { model.setCategory(category.id, enabled: $0) }
                                    ))
                                    .disabled(model.configurationLocked)
                                }
                            }
                            Text("已内置微信、QQ、Steam、Discord、B站、Spotify 等常见非商店软件分类映射；如需精确放行，可加入下方白名单。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(6)
                    }
                }

                applicationListSection(
                    title: "始终允许（白名单）",
                    emptyHint: "未添加白名单。建议将笔记软件、PDF 阅读器或学习工具加入始终允许。",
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
                    Text("(\(targets.count))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("从列表选择", systemImage: "plus.app") {
                        pickerSheet = AppPickerSheetState(allowed: allowed)
                    }
                    .disabled(model.configurationLocked)

                    Button("访达添加…", systemImage: "folder") {
                        model.chooseApplicationsViaFinder(allowed: allowed)
                    }
                    .disabled(model.configurationLocked)
                }

                if targets.isEmpty {
                    Text(emptyHint)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    LazyVStack(spacing: 6) {
                        ForEach(targets) { target in
                            HStack(spacing: 10) {
                                Image(nsImage: model.icon(for: target))
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 22, height: 22)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(target.name)
                                    Text(target.id)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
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
                            .padding(.vertical, 2)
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
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("浏览器网站屏蔽") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("严格时段自动关闭黑名单网站标签页", isOn: Binding(
                            get: { model.configuration.websiteBlockingEnabled },
                            set: { model.setWebsiteBlockingEnabled($0) }
                        ))
                        .disabled(model.configurationLocked)

                        Text("支持 Safari、Google Chrome、Microsoft Edge、Arc、Brave、Vivaldi。允许继续用浏览器查学习资料，同时自动关闭娱乐/摸鱼网站的标签页。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)

                        if !model.automationDeniedBrowsers.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                Text("需要授予对 \(model.automationDeniedBrowsers.joined(separator: "、")) 的「自动化」控制权限。")
                                    .font(.footnote)
                                Spacer()
                                Button("前往系统设置") {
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

                GroupBox("快捷预设包") {
                    HStack(spacing: 8) {
                        ForEach(MacWebsitePreset.presets) { preset in
                            Button("+ \(preset.title)") {
                                model.applyWebsitePreset(preset)
                            }
                            .buttonStyle(.bordered)
                            .disabled(model.configurationLocked)
                        }
                        Spacer()
                    }
                    .padding(6)
                }

                GroupBox("黑名单域名（\(model.configuration.blockedDomains.count)）") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            TextField("输入域名或网址，如 bilibili.com, youtube.com", text: $newDomainInput)
                                .textFieldStyle(.roundedBorder)
                                .disabled(model.configurationLocked)
                                .onSubmit(addDomain)

                            Button("添加", action: addDomain)
                                .buttonStyle(.borderedProminent)
                                .disabled(model.configurationLocked || newDomainInput.trimmingCharacters(in: .whitespaces).isEmpty)

                            if !model.configuration.blockedDomains.isEmpty {
                                Button("清空", role: .destructive) {
                                    model.clearWebsiteDomains()
                                }
                                .disabled(model.configurationLocked)
                            }
                        }

                        if let message = model.selectionMessage {
                            Text(message)
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }

                        if model.configuration.blockedDomains.isEmpty {
                            Text("暂未添加网站规则。可以点上方快捷预设包一键加入常见娱乐网站。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 6)
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170))], alignment: .leading, spacing: 6) {
                                ForEach(model.configuration.blockedDomains, id: \.self) { domain in
                                    HStack(spacing: 6) {
                                        Image(systemName: "globe")
                                            .foregroundStyle(.secondary)
                                            .font(.caption)
                                        Text(domain)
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
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("右下角悬浮闹铃卡片") {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("提醒方式", selection: Binding(
                            get: { model.configuration.alarmPopupMode },
                            set: { model.setAlarmPopupMode($0) }
                        )) {
                            ForEach(MacAlarmPopupMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }

                        Text(model.configuration.alarmPopupMode.summary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)

                        Divider()

                        HStack(spacing: 10) {
                            let themeColor = MacThemeColorParser.color(
                                from: model.syncedThemeColors.primaryHex,
                                fallback: Color(red: 0.14, green: 0.23, blue: 0.40)
                            )
                            Circle()
                                .fill(themeColor)
                                .frame(width: 18, height: 18)
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.hasSyncedThemeFromApp ? "已自动跟随格律 App 主题色" : "默认格律主题色（打开新版格律后自动同步）")
                                    .font(.callout.weight(.medium))
                                Text("当前主色：\(model.syncedThemeColors.primaryHex)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }

                        Divider()

                        HStack(spacing: 10) {
                            Button("预览：休息时间", systemImage: "bell.badge") {
                                model.previewAlarmPopup(kind: .rest)
                            }
                            .buttonStyle(.borderedProminent)

                            Button("预览：上课铃", systemImage: "bell.fill") {
                                model.previewAlarmPopup(kind: .classStart)
                            }
                            .buttonStyle(.bordered)

                            Button("关闭当前预览") {
                                model.dismissActiveAlarmPopup()
                            }
                            .buttonStyle(.borderless)
                            Spacer()
                        }
                    }
                    .padding(6)
                }

                GroupBox("已同步的待触发闹铃（\(model.upcomingAlarms.count)）") {
                    VStack(alignment: .leading, spacing: 8) {
                        if model.upcomingAlarms.isEmpty {
                            Text("当前没有待触发的同步闹铃。在格律 App 开始作息、自习或考试后，所有到点铃声都会自动出现在这里（旧版格律也会按屏蔽时间窗边界自动触发提醒）。")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(model.upcomingAlarms.prefix(15)) { alarm in
                                HStack(spacing: 10) {
                                    Text(alarm.kind.tagTitle)
                                        .font(.caption.weight(.bold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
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
                                        .font(.callout.monospacedDigit().weight(.medium))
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

    // MARK: - Tab 5: AI Personal Focus Agent & MCP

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

    private var aiAgentTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if model.configurationLocked {
                    HStack(spacing: 8) {
                        Image(systemName: "lock.shield.fill")
                            .foregroundStyle(.orange)
                        Text("严格会话锁定期（防绕过保护）：AI 仍可生成并保存待选课表，但禁止修改/放宽当前屏蔽预设，返回格律首页后解锁。")
                            .font(.caption)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
                }

                // 1. Natural Language Planner Card
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("AI 日程与屏蔽管家（BYOK）", systemImage: "sparkles")
                                .font(.headline)
                            Spacer()
                            Button(showAPISettings ? "收起模型配置" : "模型 / API 配置") {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    showAPISettings.toggle()
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        Text("用一句话告诉 AI 你今天或明天要做什么，AI 会结合本机已装软件（\(model.installedApps.count) 个）、格律铃声库与近期专注记录，自动生成带时间段任务说明与分时段屏蔽策略的课表。")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if showAPISettings || (aiStore.settings.apiKey.isEmpty && aiStore.settings.provider != AIAgentProviderPreset.ollama.rawValue) {
                            aiSettingsEditor
                        }

                        // Quick prompt inspiration chips
                        HStack(spacing: 6) {
                            quickPromptChip("编程 + 刷题全天", prompt: "帮我排一份 09:00-22:00 的作息表：上午写 Swift/Python 代码，放行开发工具和终端但屏蔽社交视频网站；下午做 2 套数学真题全屏蔽；晚上复盘错题并阅读文档；每段 50-90 分钟并配轻柔铃声。")
                            quickPromptChip("周末论文冲刺", prompt: "排一份周末论文写作日（09:30-21:30）：上午读文献做笔记，只放行 PDF 和笔记软件；下午专注写作；晚上整理参考文献；全部使用轻柔提示音，屏蔽视频和社交网站。")
                            quickPromptChip("考前全屏蔽模拟", prompt: "安排一天考前全真模拟（08:30-21:30），严格按上下课铃声走，上午和下午各一场全屏蔽模拟考，晚上错题复盘。")
                            Spacer()
                        }

                        TextEditor(text: $aiStore.promptText)
                            .font(.body)
                            .frame(height: 76)
                            .padding(6)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(Color.primary.opacity(0.04))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                            )
                            .overlay(alignment: .topLeading) {
                                if aiStore.promptText.isEmpty {
                                    Text("例如：明天上午写代码放行 Xcode/Cursor 和终端，下午刷数一真题全屏蔽，晚上复盘英语作文，铃声轻柔一点...")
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
                                        ProgressView()
                                            .controlSize(.small)
                                        Text("AI 正在排班与配置屏蔽...")
                                    }
                                } else {
                                    Label("生成定制课表与屏蔽策略", systemImage: "wand.and.stars")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(aiStore.isGenerating)

                            Toggle("导入后切换为今日课表", isOn: $aiStore.settings.autoSelectImportedPlan)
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
                                .foregroundStyle(.blue)
                        }
                        if let result = model.lastIncomingPlanResult {
                            HStack(spacing: 6) {
                                Image(systemName: result.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(result.succeeded ? .green : .orange)
                                Text("格律反馈：\(result.message)")
                                    .font(.caption)
                                    .foregroundStyle(result.succeeded ? .green : .orange)
                            }
                        }
                    }
                    .padding(6)
                }

                // 2. Generated Proposal Preview Card
                if let proposal = aiStore.proposal {
                    aiProposalPreviewCard(proposal)
                }

                // 3. Per-Slot Blocking Profiles Management
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("分时段屏蔽预设（\(model.configuration.profiles.count) 套）", systemImage: "slider.horizontal.3")
                                .font(.headline)
                            Spacer()
                            Button("恢复默认模板") {
                                model.resetDefaultProfiles()
                            }
                            .controlSize(.small)
                            .disabled(model.configurationLocked)
                        }

                        Text("课表中的每个时段可绑定不同的屏蔽预设（例如上午用「编程专注」、下午用「全屏蔽冲刺」），到点自动切换。")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        ForEach(model.configuration.profiles) { profile in
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(profile.name)
                                            .font(.callout.weight(.semibold))
                                        Text(profile.id)
                                            .font(.caption2.monospaced())
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                                        if model.activeProfile?.id == profile.id {
                                            Text("生效中")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(.orange)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1)
                                                .background(Capsule().fill(Color.orange.opacity(0.15)))
                                        }
                                    }
                                    if let summary = profile.summary, !summary.isEmpty {
                                        Text(summary)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(profileDetailLine(profile))
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    model.deleteProfile(id: profile.id)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .disabled(model.configurationLocked)
                            }
                            .padding(.vertical, 4)
                            if profile.id != model.configuration.profiles.last?.id {
                                Divider()
                            }
                        }
                    }
                    .padding(6)
                }

                // 4. External Agent (Codex / Claude Code / MCP) Card
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("接入外部 Agent（Codex / Claude Code / MCP）", systemImage: "terminal")
                                .font(.headline)
                            Spacer()
                            if let copiedMCPNotice {
                                Text(copiedMCPNotice)
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            }
                        }

                        Text("RulvoMac 内置零依赖原生 MCP 服务 `rulvo-mcp`，支持 Codex、Claude Code、Cursor 等 Agent 直接读取本机软件列表、近期专注数据，并一键布置格律课表与分时段屏蔽（严格会话锁定期自动开启防绕过保护）。")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            Button("复制 Codex config.toml 配置", systemImage: "doc.on.doc") {
                                copyToPasteboard(codexMCPConfigSnippet, notice: "已复制 Codex MCP 配置")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("复制 Claude / MCP JSON 配置", systemImage: "doc.on.doc") {
                                copyToPasteboard(claudeMCPConfigSnippet, notice: "已复制 MCP JSON 配置")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("复制 CLI 路径", systemImage: "folder") {
                                copyToPasteboard(mcpBinaryPath, notice: "已复制 rulvo-mcp 路径")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Spacer()
                        }

                        Text(codexMCPConfigSnippet)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                    }
                    .padding(6)
                }
            }
        }
    }

    private var aiSettingsEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("模型预设：")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                TextField("Base URL（OpenAI 兼容，如 https://api.openai.com/v1）", text: $aiStore.settings.baseURL)
                    .textFieldStyle(.roundedBorder)
                TextField("模型名（如 gpt-4o-mini）", text: $aiStore.settings.model)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 170)
            }

            SecureField(
                aiStore.settings.provider == AIAgentProviderPreset.ollama.rawValue
                    ? "本地 Ollama 无需 API Key（可留空）"
                    : "API Key（仅保存在本机，直接请求所填接口）",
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
        .controlSize(.mini)
    }

    private func aiProposalPreviewCard(_ proposal: AIGeneratedScheduleProposal) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AI 方案预览：\(proposal.planTitle)")
                            .font(.headline)
                        Text(proposal.reasoning)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("一键应用到格律 & RulvoMac", systemImage: "checkmark.circle.fill") {
                        aiStore.applyCurrentProposal(to: model)
                    }
                    .buttonStyle(.borderedProminent)
                }

                if !proposal.profiles.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("配套屏蔽预设（\(proposal.profiles.count) 套）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            ForEach(proposal.profiles) { p in
                                Text("\(p.name)（放行 \(p.allowedIdentifiers.count) · 站点 \(p.blockedDomains.count)）")
                                    .font(.caption2)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                            }
                        }
                    }
                }

                Divider()

                ForEach(Array(proposal.items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(AIAgentPlannerClient.formatMinutes(item.startMinutes)) - \(AIAgentPlannerClient.formatMinutes(item.endMinutes))")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 90, alignment: .leading)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(item.title)
                                    .font(.callout.weight(.medium))
                                if item.isBlockingEnabled {
                                    Text(item.blockingProfileID.map { "屏蔽:\($0)" } ?? "默认屏蔽")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.orange.opacity(0.14)))
                                } else {
                                    Text("休息/不屏蔽")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                                }
                            }
                            if let note = item.taskNote, !note.isEmpty {
                                Text(note)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text("铃声：\(AIAgentSoundCatalog.soundLabel(for: item.startSoundID)) → \(AIAgentSoundCatalog.soundLabel(for: item.endSoundID))")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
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
            parts.append("分类 \(profile.categories.count) 个")
        }
        if profile.websiteBlockingEnabled && !profile.blockedDomains.isEmpty {
            parts.append("屏蔽 \(profile.blockedDomains.count) 个网站")
        }
        return parts.joined(separator: " · ")
    }

    private func copyToPasteboard(_ text: String, notice: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedMCPNotice = notice
    }

    // MARK: - Tab 6: Protection & Advanced

    private var protectionTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("后台常驻与防删防退守护") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("推荐防绕过组合")
                                    .font(.callout.weight(.semibold))
                                Text("关闭设置窗口后服务始终常驻顶部菜单栏；开启下方三项可防止强杀进程或直接拖进废纸篓删除。")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("一键开启守护", systemImage: "checkmark.shield") {
                                model.enableRecommendedAntiBypassSuite()
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(model.isLockedByActiveSession)
                        }

                        Divider()

                        Toggle("登录 Mac 时自动启动屏蔽服务", isOn: Binding(
                            get: { model.loginItemEnabled },
                            set: { model.setLoginItemEnabled($0) }
                        ))
                        .disabled(model.isLockedByActiveSession)

                        Text("当前登录项状态：\(model.loginItemStatus)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)

                        Divider()

                        Toggle("开启后台防强退守护（LaunchAgent 自动重启）", isOn: Binding(
                            get: { model.watchdogInstalled },
                            set: { model.setWatchdogInstalled($0) }
                        ))
                        .disabled(model.isLockedByActiveSession)

                        Text("开启后，若在严格时段内被强行结束进程（如活动监视器强杀），系统会在约 2 秒内自动重新拉起并继续执行剩余时间窗。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)

                        Divider()

                        HStack {
                            Toggle("严格时段防删除锁（锁定应用与守护文件）", isOn: Binding(
                                get: { model.configuration.antiDeleteProtectionEnabled },
                                set: { model.setAntiDeleteProtectionEnabled($0) }
                            ))
                            .disabled(model.isLockedByActiveSession)

                            Spacer()

                            Text(model.appBundleLocked ? "已上锁" : "待机中")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Capsule().fill((model.appBundleLocked ? Color.orange : Color.secondary).opacity(0.15)))
                                .foregroundStyle(model.appBundleLocked ? .orange : .secondary)
                        }

                        Text("进入严格屏蔽时段时自动为 RulvoMac.app 和守护配置加上 macOS 不可变标志（UF_IMMUTABLE），访达无法拖进废纸篓或改名，普通删除命令会被拒绝；屏蔽结束自动解锁，不影响正常更新和卸载。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)

                        Divider()

                        Toggle("会话进行中防止关闭格律 App（关闭后自动重新拉起）", isOn: Binding(
                            get: { model.configuration.keepRulvoAliveDuringSession },
                            set: { model.setKeepRulvoAliveDuringSession($0) }
                        ))
                        .disabled(model.isLockedByActiveSession)

                        Text("开启后，只要严格会话尚未结束回到格律首页，若通过 Cmd+Q、关闭窗口或活动监视器杀掉格律进程，RulvoMac 会在约 1 秒内自动将其重新拉起以保持状态同步。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)

                        Divider()

                        Toggle("严格时段内同时拦截「活动监视器」与终端", isOn: Binding(
                            get: { model.configuration.blockSystemBypassTools },
                            set: { model.setBlockSystemBypassTools($0) }
                        ))
                        .disabled(model.configurationLocked)

                        Text("硬核防自杀选项：开启后在学习时段无法打开活动监视器、Terminal、iTerm2、Warp 等终端工具。配合防删除锁与后台守护可大幅提升绕过门槛。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(6)
                }

                GroupBox("界面提示与诊断") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("拦截应用或网站时弹出格律 Shield 遮罩提示", isOn: Binding(
                            get: { model.configuration.showShieldOverlay },
                            set: { model.setShowShieldOverlay($0) }
                        ))

                        Divider()

                        VStack(alignment: .leading, spacing: 4) {
                            Text("共享通信目录（App Group）")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text(model.exchangeDirectoryPath)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .foregroundStyle(.secondary)
                        }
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
                VStack(alignment: .leading, spacing: 2) {
                    Text(allowed ? "选择始终允许的应用（白名单）" : "选择学习时要屏蔽的应用")
                        .font(.headline)
                    Text("已自动扫描应用程序目录与当前运行中的软件")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("访达添加…") {
                    model.chooseApplicationsViaFinder(allowed: allowed)
                }
                Button("完成") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(16)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索应用名称或 Bundle ID…", text: $searchText)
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
                    Text("正在扫描已安装的 Mac 应用…")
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

                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(app.name)
                                    .fontWeight(.medium)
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
                            }
                            Text(app.id)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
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
        .frame(width: 520, height: 460)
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
