import Foundation

enum MacEnforcementMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case terminate
    case forceTerminate
    case hide

    var id: String { rawValue }

    var title: String {
        switch self {
        case .terminate: "自动关闭（推荐）"
        case .forceTerminate: "硬核强退"
        case .hide: "仅隐藏窗口"
        }
    }

    var summary: String {
        switch self {
        case .terminate:
            "先礼貌退出应用以尽量保留文档，若未响应则自动隐藏并在短暂等待后强制结束。"
        case .forceTerminate:
            "立即强制结束受限进程，不弹窗确认，视频和声音瞬间停止。"
        case .hide:
            "仅将受限应用的窗口隐藏到后台，不会关闭应用进程。"
        }
    }
}

enum MacAlarmPopupMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case popupAndSound
    case popupOnly
    case off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .popupAndSound: "右下角浮窗 + 响铃（推荐）"
        case .popupOnly: "仅右下角浮窗（静音不响铃）"
        case .off: "关闭桌面闹铃浮窗"
        }
    }

    var summary: String {
        switch self {
        case .popupAndSound:
            "到点在屏幕右下角弹出跟随格律主题色的闹铃卡片，并循环播放铃声（30 秒后自动停铃），滑动即可关闭。"
        case .popupOnly:
            "到点仅在屏幕右下角弹出主题色提醒卡片，不播放声音，适合图书馆或静音办公。"
        case .off:
            "不接管桌面闹铃，仍由 macOS 原生通知中心处理。"
        }
    }
}

enum MacFocusRules {
    static let essential: Set<String> = [
        "com.apple.finder",
        "com.apple.dock",
        "com.apple.systempreferences",
        "com.apple.loginwindow",
        "com.apple.systemuiserver",
        "com.apple.controlcenter",
        "com.apple.accessibility.assistant",
        "com.apple.windowmanager",
        "com.apple.universalcontrol",
        "com.apple.notificationcenterui",
        "com.apple.screencaptureui",
        "com.apple.securityagent",
        "com.apple.coreservices.uiagent"
    ]

    /// Tools that can be used to kill the blocker during a strict session.
    /// Excluded from normal selection unless the user explicitly enables anti-bypass locking.
    static let bypassTools: Set<String> = [
        "com.apple.activitymonitor",
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "dev.warp.warp-stable",
        "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty",
        "org.alacritty"
    ]

    static func canSelect(_ identifier: String, owner: String?) -> Bool {
        let normalized = identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return false }
        if normalized == owner?.lowercased() { return false }
        if essential.contains(normalized) { return false }
        if normalized == "com.apple.activitymonitor" { return false }
        return true
    }

    static func isBypassTool(_ identifier: String) -> Bool {
        bypassTools.contains(identifier.lowercased())
    }
}

enum MacRestrictionScope: String, Codable, CaseIterable, Identifiable, Sendable {
    case allApplications
    case selectedApplications
    case selectedCategories

    var id: String { rawValue }

    var title: String {
        switch self {
        case .allApplications: "全部普通应用（白名单除外）"
        case .selectedApplications: "仅指定应用"
        case .selectedCategories: "按应用分类"
        }
    }

    var shortTitle: String {
        switch self {
        case .allApplications: "全部应用"
        case .selectedApplications: "指定应用"
        case .selectedCategories: "应用分类"
        }
    }
}

struct MacApplicationCategory: Identifiable, Sendable {
    let id: String
    let title: String

    static let available: [Self] = [
        .init(id: "games", title: "游戏"),
        .init(id: "entertainment", title: "娱乐"),
        .init(id: "video", title: "视频"),
        .init(id: "social-networking", title: "社交"),
        .init(id: "music", title: "音乐"),
        .init(id: "news", title: "新闻"),
        .init(id: "lifestyle", title: "生活"),
        .init(id: "productivity", title: "效率"),
        .init(id: "education", title: "教育"),
        .init(id: "developer-tools", title: "开发者工具"),
        .init(id: "graphics-design", title: "图形与设计"),
        .init(id: "business", title: "商务"),
        .init(id: "finance", title: "财务"),
        .init(id: "utilities", title: "工具"),
        .init(id: "photography", title: "摄影"),
        .init(id: "reference", title: "参考"),
        .init(id: "sports", title: "体育"),
        .init(id: "travel", title: "旅行"),
        .init(id: "healthcare-fitness", title: "健康与健身"),
        .init(id: "medical", title: "医疗"),
        .init(id: "weather", title: "天气")
    ]

    /// Curated fallback categories for popular Mac apps that omit LSApplicationCategoryType.
    private static let curatedBundleCategories: [String: String] = [
        // Social & Messaging
        "com.tencent.xinwechat": "social-networking",
        "com.tencent.qq": "social-networking",
        "com.hnc.discord": "social-networking",
        "ru.keepcoder.telegram": "social-networking",
        "org.telegram.desktop": "social-networking",
        "net.whatsapp.whatsapp": "social-networking",
        "com.tinyspeck.slackmacgap": "social-networking",
        "com.electron.lark": "business",
        "com.alibaba.dingtalkmac": "business",
        "com.tencent.weworkmac": "business",
        "com.apple.mobilesms": "social-networking",
        "com.apple.facetime": "social-networking",
        // Games & Launchers
        "com.valvesoftware.steam": "games",
        "com.valvesoftware.steam.helper": "games",
        "com.epicgames.epicgameslauncher": "games",
        "net.battle.app": "games",
        "com.riotgames.riotgames.riotclient": "games",
        "com.mojang.minecraftlauncher": "games",
        "com.roblox.robloxplayer": "games",
        "com.apple.games": "games",
        // Video & Entertainment
        "tv.danmaku.bili": "video",
        "com.bilibili.bilibili": "video",
        "com.ss.iphone.ugc.aweme": "entertainment",
        "com.bytedance.douyin": "entertainment",
        "com.youku.mac": "video",
        "com.tencent.tenvideo": "video",
        "com.iqiyi.player": "video",
        "com.colliderli.iina": "video",
        "org.videolan.vlc": "video",
        "com.apple.tv": "entertainment",
        // Music
        "com.netease.163music": "music",
        "com.tencent.qqmusicmac": "music",
        "com.spotify.client": "music",
        "com.apple.music": "music",
        // Productivity & Education
        "notion.id": "productivity",
        "md.obsidian": "productivity",
        "net.ankiweb.dtop": "education",
        "com.apple.notes": "productivity",
        "com.apple.iwork.pages": "productivity",
        "com.apple.iwork.numbers": "productivity",
        "com.apple.iwork.keynote": "productivity",
        "com.microsoft.word": "productivity",
        "com.microsoft.excel": "productivity",
        "com.microsoft.powerpoint": "productivity",
        "com.goodnotes.goodnotes": "education",
        // Developer Tools
        "com.apple.dt.xcode": "developer-tools",
        "com.microsoft.vscode": "developer-tools",
        "com.todesktop.230313mzl4w4u92": "developer-tools", // Cursor
        "dev.zed.zed": "developer-tools"
    ]

    static func identifier(for metadata: String?, bundleIdentifier: String? = nil) -> String? {
        let prefix = "public.app-category."
        if let metadata, metadata.hasPrefix(prefix) {
            let identifier = String(metadata.dropFirst(prefix.count))
            return identifier.hasSuffix("-games") ? "games" : identifier
        }
        if let bundleIdentifier {
            let key = bundleIdentifier.lowercased()
            if let mapped = curatedBundleCategories[key] {
                return mapped
            }
            if key.contains(".game") || key.hasPrefix("com.valvesoftware.") || key.hasPrefix("com.riotgames.") {
                return "games"
            }
        }
        return nil
    }

    static func title(for categoryID: String?) -> String? {
        guard let categoryID else { return nil }
        return available.first { $0.id == categoryID }?.title
    }
}

enum MacDomainMatcher {
    /// Normalizes a domain or URL string into a lowercase bare host (e.g. "https://www.bilibili.com/v" -> "bilibili.com").
    static func normalize(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        let host: String
        if let url = URL(string: trimmed.contains("://") ? trimmed : "https://\(trimmed)"),
           let parsedHost = url.host, !parsedHost.isEmpty {
            host = parsedHost
        } else {
            host = trimmed
                .components(separatedBy: "/").first?
                .components(separatedBy: ":").first ?? ""
        }
        let cleaned = host
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .replacingOccurrences(of: #"^www\."#, with: "", options: .regularExpression)
        guard !cleaned.isEmpty, cleaned.contains("."), !cleaned.contains(" ") else { return nil }
        return cleaned
    }

    static func host(from urlString: String) -> String? {
        normalize(urlString)
    }

    /// Returns true if `host` equals `rule` or is a subdomain of `rule`.
    static func matches(host: String, rule: String) -> Bool {
        guard let normalizedHost = normalize(host),
              let normalizedRule = normalize(rule) else {
            return false
        }
        return normalizedHost == normalizedRule || normalizedHost.hasSuffix(".\(normalizedRule)")
    }
}

struct MacWebsitePreset: Identifiable, Sendable {
    let id: String
    let title: String
    let domains: [String]

    static let presets: [Self] = [
        .init(
            id: "video",
            title: "视频娱乐",
            domains: ["bilibili.com", "youtube.com", "douyin.com", "tiktok.com", "iqiyi.com", "v.qq.com", "youku.com", "netflix.com", "twitch.tv"]
        ),
        .init(
            id: "social",
            title: "社交社区",
            domains: ["xiaohongshu.com", "weibo.com", "zhihu.com", "douban.com", "tieba.baidu.com", "x.com", "twitter.com", "instagram.com", "reddit.com"]
        ),
        .init(
            id: "games",
            title: "游戏直播",
            domains: ["store.steampowered.com", "huya.com", "douyu.com", "nga.cn", "4399.com"]
        ),
        .init(
            id: "shopping",
            title: "购物资讯",
            domains: ["taobao.com", "tmall.com", "jd.com", "pinduoduo.com", "smzdm.com", "toutiao.com"]
        )
    ]
}

struct MacApplicationRestrictionPolicy: Codable, Equatable, Sendable {
    var scope: MacRestrictionScope = .allApplications
    var blockedIdentifiers: Set<String> = []
    var allowedIdentifiers: Set<String> = []
    var categories: Set<String> = []
    var blockSystemBypassTools: Bool = false
    var websiteBlockingEnabled: Bool = false
    var blockedDomains: Set<String> = []

    var isAppBlockingConfigured: Bool {
        switch scope {
        case .selectedApplications: !blockedIdentifiers.isEmpty
        case .selectedCategories: !categories.isEmpty
        case .allApplications: true
        }
    }

    var isWebsiteBlockingConfigured: Bool {
        websiteBlockingEnabled && !blockedDomains.isEmpty
    }

    var isConfigured: Bool {
        isAppBlockingConfigured || isWebsiteBlockingConfigured
    }

    func blocks(_ identifier: String, category: String?) -> Bool {
        let normalized = identifier.lowercased()
        if blockSystemBypassTools && MacFocusRules.isBypassTool(normalized) {
            return true
        }
        guard !allowedIdentifiers.contains(normalized) else { return false }
        switch scope {
        case .selectedApplications:
            return blockedIdentifiers.contains(normalized)
        case .selectedCategories:
            return MacApplicationCategory.identifier(for: category, bundleIdentifier: normalized)
                .map(categories.contains) ?? false
        case .allApplications:
            return true
        }
    }

    func matchedBlockedDomain(for urlOrHost: String) -> String? {
        guard websiteBlockingEnabled, !blockedDomains.isEmpty else { return nil }
        guard let host = MacDomainMatcher.host(from: urlOrHost) else { return nil }
        return blockedDomains.first { MacDomainMatcher.matches(host: host, rule: $0) }
    }

    static func from(profile: MacRestrictionExchange.BlockingProfile) -> MacApplicationRestrictionPolicy {
        let parsedScope = MacRestrictionScope(rawValue: profile.scope) ?? .allApplications
        let owner = MacRestrictionExchange.serviceBundleIdentifier
        let original = MacRestrictionExchange.originalBundleIdentifier

        let cleanBlocked = Set(
            profile.blockedIdentifiers
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { $0 != original && MacFocusRules.canSelect($0, owner: owner) }
        )
        let cleanAllowed = Set(
            profile.allowedIdentifiers
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { $0 != original && MacFocusRules.canSelect($0, owner: owner) }
        )
        let validCategoryIDs = Set(MacApplicationCategory.available.map(\.id))
        let cleanCategories = Set(
            profile.categories
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { validCategoryIDs.contains($0) }
        )
        let cleanDomains = Set(profile.blockedDomains.compactMap { MacDomainMatcher.normalize($0) })

        return MacApplicationRestrictionPolicy(
            scope: parsedScope,
            blockedIdentifiers: cleanBlocked,
            allowedIdentifiers: cleanAllowed,
            categories: cleanCategories,
            blockSystemBypassTools: profile.blockSystemBypassTools,
            websiteBlockingEnabled: profile.websiteBlockingEnabled,
            blockedDomains: cleanDomains
        )
    }
}
