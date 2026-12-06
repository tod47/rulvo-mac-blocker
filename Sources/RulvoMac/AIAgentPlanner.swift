import Foundation
import Observation

enum AIAgentProviderPreset: String, CaseIterable, Identifiable, Sendable {
    case openai
    case deepseek
    case gemini
    case ollama
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openai: "OpenAI"
        case .deepseek: "DeepSeek"
        case .gemini: "Gemini"
        case .ollama: "本地 Ollama"
        case .custom: "自定义端点"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .openai: "https://api.openai.com/v1"
        case .deepseek: "https://api.deepseek.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"
        case .ollama: "http://127.0.0.1:11434/v1"
        case .custom: ""
        }
    }

    var defaultModel: String {
        switch self {
        case .openai: "gpt-4o-mini"
        case .deepseek: "deepseek-chat"
        case .gemini: "gemini-2.5-flash"
        case .ollama: "qwen2.5:7b"
        case .custom: ""
        }
    }

    var requiresAPIKey: Bool {
        self != .ollama
    }
}

struct AIAgentSettings: Codable, Equatable, Sendable {
    var provider: String = AIAgentProviderPreset.openai.rawValue
    var baseURL: String = AIAgentProviderPreset.openai.defaultBaseURL
    var apiKey: String = ""
    var model: String = AIAgentProviderPreset.openai.defaultModel
    var autoSelectImportedPlan: Bool = true
}

struct AIGeneratedScheduleProposal: Codable, Equatable, Sendable {
    var planTitle: String
    var reasoning: String
    var profiles: [MacRestrictionExchange.BlockingProfile]
    var items: [MacRestrictionExchange.IncomingScheduleItem]
}

enum AIAgentSoundCatalog {
    struct Entry: Identifiable, Sendable {
        let id: String
        let label: String
    }

    static let allSounds: [Entry] = [
        .init(id: "wake", label: "起床铃"),
        .init(id: "classStart", label: "上课铃（经典）"),
        .init(id: "classEnd", label: "下课铃"),
        .init(id: "breakStart", label: "课间休息铃"),
        .init(id: "studyStart", label: "自习开始铃"),
        .init(id: "restStart", label: "休息开始铃"),
        .init(id: "exercise", label: "早操/跑操音乐"),
        .init(id: "eyeExercise", label: "眼保健操"),
        .init(id: "breakfast", label: "早餐提示"),
        .init(id: "lunch", label: "午餐提示"),
        .init(id: "dinner", label: "晚餐提示"),
        .init(id: "napPreparation", label: "午休准备"),
        .init(id: "napStart", label: "午休开始"),
        .init(id: "napWake", label: "午休起床"),
        .init(id: "news", label: "新闻/播报"),
        .init(id: "prepareBed", label: "洗漱就寝提示"),
        .init(id: "lightsOut", label: "晚休熄灯铃"),
        .init(id: "internationalFocusStart", label: "轻柔专注开始（推荐静音/温和场景）"),
        .init(id: "internationalBreak", label: "轻柔休息提示"),
        .init(id: "internationalComplete", label: "轻柔阶段完成"),
        .init(id: "internationalDayComplete", label: "轻柔全天结束"),
        .init(id: "defaultSystem", label: "系统提示音")
    ]

    static let allStages: [Entry] = [
        .init(id: "wake", label: "起床（不屏蔽）"),
        .init(id: "exercise", label: "运动/早操（不屏蔽）"),
        .init(id: "reading", label: "早读/晨读（支持屏蔽）"),
        .init(id: "meal", label: "用餐（不屏蔽）"),
        .init(id: "preparation", label: "预备/过渡（支持屏蔽）"),
        .init(id: "class", label: "核心专注/上课（支持屏蔽）"),
        .init(id: "activityBreak", label: "大课间/放松（不屏蔽）"),
        .init(id: "nap", label: "午休（支持屏蔽）"),
        .init(id: "eyeExercise", label: "眼保健操/护眼（不屏蔽）"),
        .init(id: "eveningStudy", label: "晚自习/夜间深度专注（支持屏蔽）"),
        .init(id: "prepareForBed", label: "睡前准备（不屏蔽）"),
        .init(id: "lightsOut", label: "晚休熄灯（支持屏蔽）")
    ]

    static func soundLabel(for id: String?) -> String {
        guard let id, !id.isEmpty else { return "无铃声" }
        return allSounds.first(where: { $0.id == id })?.label ?? id
    }
}

enum AIAgentPlannerError: LocalizedError {
    case missingBaseURL
    case missingModel
    case missingAPIKey
    case invalidEndpointURL(String)
    case httpError(Int, String)
    case emptyModelResponse
    case invalidProposalJSON(String)

    var errorDescription: String? {
        switch self {
        case .missingBaseURL:
            "请先填写 API Base URL。"
        case .missingModel:
            "请先填写模型名称（例如 gpt-4o-mini / deepseek-chat / gemini-2.5-flash）。"
        case .missingAPIKey:
            "请先填写 API Key（本地 Ollama 除外）。"
        case .invalidEndpointURL(let raw):
            "API 地址格式无效：\(raw)"
        case .httpError(let code, let detail):
            "AI 接口返回错误（HTTP \(code)）：\(detail)"
        case .emptyModelResponse:
            "AI 返回内容为空，请重试。"
        case .invalidProposalJSON(let detail):
            "无法解析 AI 生成的课表 JSON：\(detail)"
        }
    }
}

/// Pure OpenAI-compatible Chat Completions client & deterministic schedule validator.
enum AIAgentPlannerClient {
    static func generateProposal(
        prompt: String,
        settings: AIAgentSettings,
        installedApps: [DiscoveredMacApp],
        existingProfiles: [MacRestrictionExchange.BlockingProfile],
        rulvoContext: MacRestrictionExchange.RulvoContextSnapshot?,
        recentEvents: [MacBlockEvent]
    ) async throws -> AIGeneratedScheduleProposal {
        let trimmedBase = settings.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = settings.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedBase.isEmpty else { throw AIAgentPlannerError.missingBaseURL }
        guard !trimmedModel.isEmpty else { throw AIAgentPlannerError.missingModel }
        let preset = AIAgentProviderPreset(rawValue: settings.provider) ?? .custom
        if preset.requiresAPIKey && trimmedKey.isEmpty {
            throw AIAgentPlannerError.missingAPIKey
        }

        let endpointString: String
        if trimmedBase.hasSuffix("/chat/completions") {
            endpointString = trimmedBase
        } else if trimmedBase.hasSuffix("/") {
            endpointString = trimmedBase + "chat/completions"
        } else {
            endpointString = trimmedBase + "/chat/completions"
        }
        guard let url = URL(string: endpointString) else {
            throw AIAgentPlannerError.invalidEndpointURL(endpointString)
        }

        let systemPrompt = buildSystemPrompt(
            installedApps: installedApps,
            existingProfiles: existingProfiles,
            rulvoContext: rulvoContext,
            recentEvents: recentEvents
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !trimmedKey.isEmpty {
            request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }

        let body: [String: Any] = [
            "model": trimmedModel,
            "temperature": 0.4,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": prompt]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AIAgentPlannerError.emptyModelResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8)?.prefix(300) ?? ""
            throw AIAgentPlannerError.httpError(http.statusCode, String(text))
        }

        let content = try extractMessageContent(from: data)
        return try parseAndSanitizeProposal(
            from: content,
            installedApps: installedApps
        )
    }

    static func buildSystemPrompt(
        installedApps: [DiscoveredMacApp],
        existingProfiles: [MacRestrictionExchange.BlockingProfile],
        rulvoContext: MacRestrictionExchange.RulvoContextSnapshot?,
        recentEvents: [MacBlockEvent]
    ) -> String {
        let appLines = installedApps.prefix(90).map { app in
            "- \(app.name) (`\(app.id)`)\(MacApplicationCategory.title(for: app.categoryID).map { " [\($0)]" } ?? "")"
        }.joined(separator: "\n")

        let soundLines = AIAgentSoundCatalog.allSounds.map { "- `\($0.id)`: \($0.label)" }.joined(separator: "\n")
        let stageLines = AIAgentSoundCatalog.allStages.map { "- `\($0.id)`: \($0.label)" }.joined(separator: "\n")

        let profileLines = existingProfiles.map { p in
            "- `\(p.id)` (\(p.name)): scope=\(p.scope), allowed=\(p.allowedIdentifiers.prefix(8).joined(separator: ",")), domains=\(p.blockedDomains.prefix(6).joined(separator: ","))"
        }.joined(separator: "\n")

        var historySection = "暂无近期专注记录。"
        if let ctx = rulvoContext, !ctx.recentDailyFocus.isEmpty {
            historySection = ctx.recentDailyFocus.map { "\($0.dateKey): \($0.studyMinutes)分钟（\($0.completedSessions)次会话）" }.joined(separator: "；")
        }

        var blockLogSection = "暂无近期分心拦截记录。"
        if !recentEvents.isEmpty {
            let uniqueTargets = Array(Set(recentEvents.prefix(15).map(\.targetName))).sorted()
            blockLogSection = "最近经常触发分心拦截的对象：" + uniqueTargets.joined(separator: "、")
        }

        return """
        你是「格律（Rulvo）」的个人自律日程与专注策略管家（Personal Focus Agent）。
        你的职责是根据用户的自然语言目标，规划一份可直接导入格律执行的完整课表（时间段名称、起止时间、该时段具体做什么、开始/结束铃声），并为不同任务时段配置差异化的 Mac 软件与网站屏蔽预设（Blocking Profiles）。

        ### 本机已安装的真实 Mac 应用（只能从下面的 bundleID 中选取，严禁编造不存在的 bundleID）：
        \(appLines.isEmpty ? "（未扫描到应用列表）" : appLines)

        ### 格律内置可用铃声 ID（startSoundID / endSoundID）：
        \(soundLines)

        ### 格律可用阶段类型（stage）：
        \(stageLines)

        ### 当前已有屏蔽预设（可以直接复用其 id，也可以创建新预设或微调）：
        \(profileLines.isEmpty ? "（暂无）" : profileLines)

        ### 用户近期专注背景：
        - 近期专注：\(historySection)
        - 拦截反馈：\(blockLogSection)

        ### 严格输出格式要求：
        只输出一个合法的 JSON 对象（不要任何多余说明文字，可用 ```json 包裹），字段如下：
        ```json
        {
          "planTitle": "简短课表名称（例如：AI · 周六代码与数一冲刺）",
          "reasoning": "2-3 句话说明你的排班节奏、铃声选择和分时段屏蔽思路",
          "profiles": [
            {
              "id": "coding",
              "name": "编程专注",
              "summary": "放行 IDE 与终端，屏蔽社交与视频网站",
              "scope": "allApplications",
              "blockedIdentifiers": [],
              "allowedIdentifiers": ["com.apple.dt.xcode", "com.apple.terminal"],
              "categories": [],
              "blockSystemBypassTools": false,
              "websiteBlockingEnabled": true,
              "blockedDomains": ["bilibili.com", "youtube.com", "xiaohongshu.com", "weibo.com"]
            }
          ],
          "items": [
            {
              "title": "上午编程核心时段",
              "stage": "class",
              "startTime": "09:00",
              "endTime": "11:30",
              "isBlockingEnabled": true,
              "startSoundID": "internationalFocusStart",
              "endSoundID": "internationalBreak",
              "blockingProfileID": "coding",
              "taskNote": "完成模块开发与单元测试，不刷社交软件"
            }
          ]
        }
        ```

        ### 必须遵守的硬约束：
        1. `items` 中的每个时段持续时间至少 5 分钟，且按时间先后顺序排列，**绝不允许任何时间重叠**（例如 09:00-10:30 下一段最早从 10:30 或 10:45 开始）。
        2. 休息/用餐/起床等非学习时段应设 `"isBlockingEnabled": false`、`stage` 用 `activityBreak` / `meal` / `wake` / `prepareForBed`；核心学习/编程/阅读/刷题/考试时段应设 `"isBlockingEnabled": true`、`stage` 用 `class` / `reading` / `eveningStudy`，并绑定合适的 `blockingProfileID`。
        3. `scope` 只能是 `"allApplications"`（推荐，搭配 `allowedIdentifiers` 白名单最严密）、`"selectedApplications"`（搭配 `blockedIdentifiers`）或 `"selectedCategories"`。
        4. `startTime` 和 `endTime` 统一使用 24 小时制 `"HH:mm"`（范围 `00:00` 到 `23:55`）。
        5. 所有中文文案自然简洁，适合日常高效执行。
        """
    }

    private static func extractMessageContent(from data: Data) throws -> String {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any] else {
            throw AIAgentPlannerError.emptyModelResponse
        }
        if let text = message["content"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        if let parts = message["content"] as? [[String: Any]] {
            let joined = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
            if !joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return joined
            }
        }
        throw AIAgentPlannerError.emptyModelResponse
    }

    static func parseAndSanitizeProposal(
        from rawContent: String,
        installedApps: [DiscoveredMacApp]
    ) throws -> AIGeneratedScheduleProposal {
        let jsonString = extractJSONObjectString(from: rawContent)
        guard let jsonData = jsonString.data(using: .utf8),
              let dict = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw AIAgentPlannerError.invalidProposalJSON("返回内容中未找到合法 JSON 对象")
        }

        let planTitle = (dict["planTitle"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = (planTitle?.isEmpty == false) ? planTitle! : "AI 定制作息表"
        let reasoning = (dict["reasoning"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "已按你的目标生成分时段专注计划与软件屏蔽策略。"

        let validSounds = Set(AIAgentSoundCatalog.allSounds.map(\.id))
        let validStages = Set(AIAgentSoundCatalog.allStages.map(\.id))
        let knownBundleIDs = Set(installedApps.map(\.id))

        var profiles: [MacRestrictionExchange.BlockingProfile] = []
        if let rawProfiles = dict["profiles"] as? [[String: Any]] {
            for raw in rawProfiles {
                let rawID = (raw["id"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                    .replacingOccurrences(of: " ", with: "-")
                let name = (raw["name"] as? String ?? rawID).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawID.isEmpty, !name.isEmpty else { continue }
                let scope = MacRestrictionScope(rawValue: raw["scope"] as? String ?? "")?.rawValue ?? "allApplications"
                let filterApps: ([String]) -> [String] = { list in
                    Array(Set(list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { id in
                        guard id != MacRestrictionExchange.originalBundleIdentifier,
                              MacFocusRules.canSelect(id, owner: MacRestrictionExchange.serviceBundleIdentifier) else {
                            return false
                        }
                        return knownBundleIDs.isEmpty || knownBundleIDs.contains(id)
                    })).sorted()
                }
                let blocked = filterApps(raw["blockedIdentifiers"] as? [String] ?? [])
                let allowed = filterApps(raw["allowedIdentifiers"] as? [String] ?? [])
                let validCategories = Set(MacApplicationCategory.available.map(\.id))
                let categories = Array(Set((raw["categories"] as? [String] ?? [])
                    .map { $0.lowercased() }
                    .filter { validCategories.contains($0) })).sorted()
                let domains = Array(Set((raw["blockedDomains"] as? [String] ?? [])
                    .compactMap { MacDomainMatcher.normalize($0) })).sorted()
                let websiteEnabled = (raw["websiteBlockingEnabled"] as? Bool ?? !domains.isEmpty) && !domains.isEmpty

                profiles.append(MacRestrictionExchange.BlockingProfile(
                    id: rawID,
                    name: name,
                    summary: (raw["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                    scope: scope,
                    blockedIdentifiers: blocked,
                    allowedIdentifiers: allowed,
                    categories: categories,
                    blockSystemBypassTools: raw["blockSystemBypassTools"] as? Bool ?? false,
                    websiteBlockingEnabled: websiteEnabled,
                    blockedDomains: domains
                ))
            }
        }

        guard let rawItems = dict["items"] as? [[String: Any]], !rawItems.isEmpty else {
            throw AIAgentPlannerError.invalidProposalJSON("items 为空，未生成任何时间段")
        }

        var parsedItems: [MacRestrictionExchange.IncomingScheduleItem] = []
        for raw in rawItems {
            let title = (raw["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            guard let start = parseMinutes(raw["startMinutes"] ?? raw["startTime"]),
                  let end = parseMinutes(raw["endMinutes"] ?? raw["endTime"]),
                  start >= 0, start < 24 * 60, end > start, end <= 24 * 60 else {
                continue
            }
            let adjustedEnd = max(end, min(start + 5, 24 * 60))
            guard adjustedEnd - start >= 5 else { continue }

            let rawStage = (raw["stage"] as? String ?? "class").trimmingCharacters(in: .whitespacesAndNewlines)
            let stage = validStages.contains(rawStage) ? rawStage : "class"
            let rawStartSound = (raw["startSoundID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawEndSound = (raw["endSoundID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let startSound = rawStartSound.flatMap { validSounds.contains($0) ? $0 : nil }
            let endSound = rawEndSound.flatMap { validSounds.contains($0) ? $0 : nil }

            let profileID = (raw["blockingProfileID"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let taskNote = (raw["taskNote"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let blocking = raw["isBlockingEnabled"] as? Bool ?? (stage == "class" || stage == "reading" || stage == "eveningStudy")

            var cues: [MacRestrictionExchange.IncomingAudioCue] = []
            if let rawCues = raw["internalAudioCues"] as? [[String: Any]] {
                var usedMinutes: Set<Int> = []
                for rawCue in rawCues {
                    let cueTitle = (rawCue["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cueTitle.isEmpty,
                          let fire = parseMinutes(rawCue["fireMinutes"] ?? rawCue["time"]),
                          fire > start, fire < adjustedEnd,
                          usedMinutes.insert(fire).inserted else {
                        continue
                    }
                    let cueSoundRaw = (rawCue["soundID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "defaultSystem"
                    let cueSound = validSounds.contains(cueSoundRaw) ? cueSoundRaw : "defaultSystem"
                    cues.append(.init(title: cueTitle, fireMinutes: fire, soundID: cueSound))
                }
            }

            parsedItems.append(MacRestrictionExchange.IncomingScheduleItem(
                title: title,
                stage: stage,
                startMinutes: start,
                endMinutes: adjustedEnd,
                isEnabled: true,
                isBlockingEnabled: blocking,
                startSoundID: startSound,
                endSoundID: endSound,
                internalAudioCues: cues,
                blockingProfileID: (profileID?.isEmpty == false) ? profileID : nil,
                taskNote: (taskNote?.isEmpty == false) ? taskNote : nil
            ))
        }

        // Sort chronologically and repair any accidental overlaps deterministically so Rulvo validation always succeeds.
        parsedItems.sort { ($0.startMinutes, $0.endMinutes) < ($1.startMinutes, $1.endMinutes) }
        var nonOverlapping: [MacRestrictionExchange.IncomingScheduleItem] = []
        for var item in parsedItems {
            if let last = nonOverlapping.last, item.startMinutes < last.endMinutes {
                item.startMinutes = last.endMinutes
                if item.endMinutes - item.startMinutes < 5 {
                    continue
                }
                item.internalAudioCues = item.internalAudioCues.filter {
                    $0.fireMinutes > item.startMinutes && $0.fireMinutes < item.endMinutes
                }
            }
            nonOverlapping.append(item)
        }

        guard !nonOverlapping.isEmpty else {
            throw AIAgentPlannerError.invalidProposalJSON("校验后没有剩余有效的时间段")
        }

        return AIGeneratedScheduleProposal(
            planTitle: finalTitle,
            reasoning: reasoning,
            profiles: profiles,
            items: nonOverlapping
        )
    }

    static func parseMinutes(_ value: Any?) -> Int? {
        if let intVal = value as? Int {
            return intVal
        }
        if let doubleVal = value as? Double {
            return Int(round(doubleVal))
        }
        if let str = value as? String {
            let clean = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if let intVal = Int(clean) { return intVal }
            let parts = clean.split(separator: ":")
            if parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
               (0...23).contains(h), (0...59).contains(m) {
                return h * 60 + m
            }
            if clean == "24:00" { return 24 * 60 }
        }
        return nil
    }

    static func formatMinutes(_ minutes: Int) -> String {
        let clamped = max(0, min(24 * 60, minutes))
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }

    private static func extractJSONObjectString(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = trimmed.firstIndex(of: "{"),
           let end = trimmed.lastIndex(of: "}") {
            return String(trimmed[start...end])
        }
        return trimmed
    }
}

@MainActor
@Observable
final class AIAgentStore {
    private static let settingsKey = "rulvo.mac.ai.agent.settings.v1"

    var settings: AIAgentSettings {
        didSet { persistSettings() }
    }
    var promptText: String = ""
    private(set) var isGenerating = false
    private(set) var proposal: AIGeneratedScheduleProposal?
    private(set) var errorMessage: String?
    private(set) var applyFeedback: String?

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.settingsKey),
           let decoded = try? JSONDecoder().decode(AIAgentSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = AIAgentSettings()
        }
    }

    func applyProviderPreset(_ preset: AIAgentProviderPreset) {
        settings.provider = preset.rawValue
        if preset != .custom {
            settings.baseURL = preset.defaultBaseURL
            settings.model = preset.defaultModel
        }
    }

    func generate(using model: MacFocusModel) {
        let trimmed = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "请先描述你的日程目标，例如“上午写代码放行 Xcode，下午刷数学真题全屏蔽”。"
            return
        }
        isGenerating = true
        errorMessage = nil
        applyFeedback = nil

        let currentSettings = settings
        let apps = model.installedApps
        let profiles = model.configuration.profiles
        let rulvoContext = model.rulvoContext
        let recentEvents = model.recentEvents

        Task {
            do {
                let result = try await AIAgentPlannerClient.generateProposal(
                    prompt: trimmed,
                    settings: currentSettings,
                    installedApps: apps,
                    existingProfiles: profiles,
                    rulvoContext: rulvoContext,
                    recentEvents: recentEvents
                )
                self.proposal = result
                self.isGenerating = false
            } catch {
                self.errorMessage = error.localizedDescription
                self.isGenerating = false
            }
        }
    }

    func applyCurrentProposal(to model: MacFocusModel) {
        guard let proposal else { return }
        let request = MacRestrictionExchange.IncomingPlanRequest(
            requestID: UUID(),
            createdAt: Date(),
            source: "ai-planner",
            planTitle: proposal.planTitle,
            selectAfterSaving: settings.autoSelectImportedPlan,
            replaceExistingByTitle: true,
            items: proposal.items
        )
        let outcome = model.applyAIGeneratedPlan(request: request, profiles: proposal.profiles)
        if let err = outcome.errorMessage {
            applyFeedback = "\(outcome.profileStatus)；\(err)"
        } else {
            applyFeedback = "\(outcome.profileStatus)；已向格律下发课表「\(proposal.planTitle)」，等待格律确认..."
        }
    }

    private func persistSettings() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: Self.settingsKey)
    }
}
