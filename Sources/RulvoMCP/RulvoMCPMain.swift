import Foundation

// MARK: - CLI & MCP Entrypoint

@main
struct RulvoMCPCLI {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        let command = args.first ?? "help"

        switch command {
        case "serve", "mcp":
            MCPStdioServer().run()
        case "status":
            printJSON(RulvoToolEngine.getStatus())
        case "apps":
            let query = args.dropFirst().first
            printJSON(RulvoToolEngine.listInstalledApps(query: query, category: nil, limit: 120))
        case "sounds":
            printJSON(RulvoToolEngine.listSoundsAndStages())
        case "profiles":
            printJSON(RulvoToolEngine.listProfiles())
        case "apply":
            guard let path = args.dropFirst().first else {
                fputs("Usage: rulvo-mcp apply <plan.json>\n", stderr)
                exit(1)
            }
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                fputs("Failed to read JSON object from \(path)\n", stderr)
                exit(1)
            }
            printJSON(RulvoToolEngine.applySchedulePlan(arguments: obj))
        default:
            let usage = """
            rulvo-mcp — Native MCP Server & CLI for 格律 (Rulvo) + RulvoMac

            Usage:
              rulvo-mcp serve              Start MCP stdio JSON-RPC server (for Codex / Claude Code / Cursor)
              rulvo-mcp status             Print live status, lock state, and recent 7-day focus stats
              rulvo-mcp apps [query]       List installed Mac apps with real bundle IDs
              rulvo-mcp sounds             List supported Rulvo alarm sound IDs and schedule stages
              rulvo-mcp profiles           List configured per-slot blocking profiles
              rulvo-mcp apply <plan.json>  Import a schedule plan & optional blocking profiles into Rulvo
            """
            print(usage)
        }
    }

    private static func printJSON(_ object: Any) {
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            print(text)
        }
    }
}

// MARK: - MCP JSON-RPC 2.0 Stdio Server

final class MCPStdioServer {
    private let stdoutHandle = FileHandle.standardOutput

    func run() {
        // Line-delimited JSON-RPC over stdin/stdout (MCP stdio transport specification).
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  let data = trimmed.data(using: .utf8),
                  let req = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            handleRequest(req)
        }
    }

    private func handleRequest(_ req: [String: Any]) {
        let method = req["method"] as? String ?? ""
        let id = req["id"]

        // Notifications have no `id` and expect no response.
        if id == nil {
            return
        }

        switch method {
        case "initialize":
            let params = req["params"] as? [String: Any]
            let clientVersion = params?["protocolVersion"] as? String ?? "2024-11-05"
            let result: [String: Any] = [
                "protocolVersion": clientVersion,
                "capabilities": [
                    "tools": ["listChanged": false]
                ],
                "serverInfo": [
                    "name": "rulvo-mcp",
                    "version": "1.3.0"
                ]
            ]
            sendResult(id: id!, result: result)

        case "ping":
            sendResult(id: id!, result: [:])

        case "tools/list":
            sendResult(id: id!, result: ["tools": Self.makeToolDefinitions()])

        case "tools/call":
            guard let params = req["params"] as? [String: Any],
                  let name = params["name"] as? String else {
                sendError(id: id!, code: -32602, message: "Missing tool name")
                return
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            let payload: [String: Any]
            switch name {
            case "rulvo_get_status":
                payload = RulvoToolEngine.getStatus()
            case "rulvo_list_installed_apps":
                payload = RulvoToolEngine.listInstalledApps(
                    query: args["query"] as? String,
                    category: args["category"] as? String,
                    limit: args["limit"] as? Int ?? 100
                )
            case "rulvo_list_sounds":
                payload = RulvoToolEngine.listSoundsAndStages()
            case "rulvo_list_profiles":
                payload = RulvoToolEngine.listProfiles()
            case "rulvo_upsert_profiles":
                payload = RulvoToolEngine.upsertProfiles(arguments: args)
            case "rulvo_apply_schedule_plan":
                payload = RulvoToolEngine.applySchedulePlan(arguments: args)
            default:
                sendError(id: id!, code: -32601, message: "Unknown tool: \(name)")
                return
            }

            let isError = (payload["ok"] as? Bool) == false
            let jsonText: String
            if let encoded = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
               let str = String(data: encoded, encoding: .utf8) {
                jsonText = str
            } else {
                jsonText = "{\"ok\":false,\"message\":\"Serialization failed\"}"
            }

            sendResult(id: id!, result: [
                "content": [
                    ["type": "text", "text": jsonText]
                ],
                "isError": isError
            ])

        default:
            sendError(id: id!, code: -32601, message: "Method not supported: \(method)")
        }
    }

    private func sendResult(id: Any, result: [String: Any]) {
        writeLine([
            "jsonrpc": "2.0",
            "id": id,
            "result": result
        ])
    }

    private func sendError(id: Any, code: Int, message: String) {
        writeLine([
            "jsonrpc": "2.0",
            "id": id,
            "error": [
                "code": code,
                "message": message
            ]
        ])
    }

    private func writeLine(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: []) else { return }
        var output = data
        output.append(0x0A) // newline
        stdoutHandle.write(output)
    }

    static func makeToolDefinitions() -> [[String: Any]] {
        [
        [
            "name": "rulvo_get_status",
            "description": "Get live status of Rulvo (格律) and RulvoMac: lock state, active schedule window/profile/taskNote, existing schedule plans, recent 7-day focus stats, and recent block events.",
            "inputSchema": [
                "type": "object",
                "properties": [:]
            ]
        ],
        [
            "name": "rulvo_list_installed_apps",
            "description": "List real installed macOS applications with their exact bundle identifiers and categories so blocking/whitelist rules never invent bundle IDs.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "query": ["type": "string", "description": "Optional case-insensitive filter matching app name or bundle ID"],
                    "category": ["type": "string", "description": "Optional category ID filter (e.g. developer-tools, productivity, video, games, social-networking)"],
                    "limit": ["type": "integer", "description": "Max apps to return (default 100)"]
                ]
            ]
        ],
        [
            "name": "rulvo_list_sounds",
            "description": "List all built-in Rulvo alarm sound IDs and schedule stage types with human-readable descriptions.",
            "inputSchema": [
                "type": "object",
                "properties": [:]
            ]
        ],
        [
            "name": "rulvo_list_profiles",
            "description": "List all configured per-slot Mac blocking profiles (e.g. coding, reading, exam) and default global rules.",
            "inputSchema": [
                "type": "object",
                "properties": [:]
            ]
        ],
        [
            "name": "rulvo_upsert_profiles",
            "description": "Create or update per-slot Mac blocking profiles (apps + websites). Automatically rejected when a strict study session lock is active (anti-bypass safeguard).",
            "inputSchema": [
                "type": "object",
                "required": ["profiles"],
                "properties": [
                    "replaceAll": ["type": "boolean", "description": "If true, replaces all existing profiles instead of upserting by id (default false)"],
                    "profiles": [
                        "type": "array",
                        "description": "List of blocking profiles",
                        "items": [
                            "type": "object",
                            "required": ["id", "name"],
                            "properties": [
                                "id": ["type": "string", "description": "Short lowercase slug (e.g. coding, writing, exam)"],
                                "name": ["type": "string", "description": "Display name"],
                                "summary": ["type": "string"],
                                "scope": ["type": "string", "enum": ["allApplications", "selectedApplications", "selectedCategories"]],
                                "allowedIdentifiers": ["type": "array", "items": ["type": "string"]],
                                "blockedIdentifiers": ["type": "array", "items": ["type": "string"]],
                                "categories": ["type": "array", "items": ["type": "string"]],
                                "blockSystemBypassTools": ["type": "boolean"],
                                "websiteBlockingEnabled": ["type": "boolean"],
                                "blockedDomains": ["type": "array", "items": ["type": "string"]]
                            ]
                        ]
                    ]
                ]
            ]
        ],
        [
            "name": "rulvo_apply_schedule_plan",
            "description": "Create or update a full customized schedule plan in Rulvo (with slot names, start/end times, task notes, alarm sounds, and per-slot blockingProfileID) and optionally sync blocking profiles in one call. During an active strict session, the plan is saved safely without interrupting or weakening the running session.",
            "inputSchema": [
                "type": "object",
                "required": ["planTitle", "items"],
                "properties": [
                    "planTitle": ["type": "string", "description": "Schedule plan title"],
                    "selectAfterSaving": ["type": "boolean", "description": "Switch today's selected schedule to this plan if unlocked (default true)"],
                    "replaceExistingByTitle": ["type": "boolean", "description": "Update an existing custom plan with the same title instead of duplicating (default true)"],
                    "profiles": [
                        "type": "array",
                        "description": "Optional per-slot blocking profiles to upsert before applying the schedule",
                        "items": ["type": "object"]
                    ],
                    "items": [
                        "type": "array",
                        "description": "Chronological non-overlapping schedule slots (minimum 5 minutes each)",
                        "items": [
                            "type": "object",
                            "required": ["title", "startTime", "endTime"],
                            "properties": [
                                "title": ["type": "string", "description": "Slot title"],
                                "stage": ["type": "string", "description": "Stage type (class, reading, eveningStudy, activityBreak, meal, nap, wake, exercise, eyeExercise, prepareForBed, lightsOut)"],
                                "startTime": ["type": "string", "description": "24h HH:mm (or use startMinutes integer)"],
                                "endTime": ["type": "string", "description": "24h HH:mm (or use endMinutes integer)"],
                                "isBlockingEnabled": ["type": "boolean"],
                                "startSoundID": ["type": "string"],
                                "endSoundID": ["type": "string"],
                                "blockingProfileID": ["type": "string", "description": "ID of blocking profile active during this slot"],
                                "taskNote": ["type": "string", "description": "Concrete task goal for this slot"]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        ]
    }
}

// MARK: - Core Tool Execution Engine

enum RulvoToolEngine {
    static let soundsCatalog: [[String: String]] = [
        ["id": "wake", "label": "起床铃"],
        ["id": "classStart", "label": "上课铃（经典）"],
        ["id": "classEnd", "label": "下课铃"],
        ["id": "breakStart", "label": "课间休息铃"],
        ["id": "studyStart", "label": "自习开始铃"],
        ["id": "restStart", "label": "休息开始铃"],
        ["id": "exercise", "label": "早操/跑操音乐"],
        ["id": "eyeExercise", "label": "眼保健操"],
        ["id": "breakfast", "label": "早餐提示"],
        ["id": "lunch", "label": "午餐提示"],
        ["id": "dinner", "label": "晚餐提示"],
        ["id": "napPreparation", "label": "午休准备"],
        ["id": "napStart", "label": "午休开始"],
        ["id": "napWake", "label": "午休起床"],
        ["id": "news", "label": "新闻/播报"],
        ["id": "prepareBed", "label": "洗漱就寝提示"],
        ["id": "lightsOut", "label": "晚休熄灯铃"],
        ["id": "internationalFocusStart", "label": "轻柔专注开始"],
        ["id": "internationalBreak", "label": "轻柔休息提示"],
        ["id": "internationalComplete", "label": "轻柔阶段完成"],
        ["id": "internationalDayComplete", "label": "轻柔全天结束"],
        ["id": "defaultSystem", "label": "系统提示音"]
    ]

    static let stagesCatalog: [[String: String]] = [
        ["id": "wake", "label": "起床（不屏蔽）"],
        ["id": "exercise", "label": "早操/运动（不屏蔽）"],
        ["id": "reading", "label": "早读/晨读（支持屏蔽）"],
        ["id": "meal", "label": "用餐（不屏蔽）"],
        ["id": "preparation", "label": "预备（支持屏蔽）"],
        ["id": "class", "label": "核心专注/上课（支持屏蔽）"],
        ["id": "activityBreak", "label": "课间/放松（不屏蔽）"],
        ["id": "nap", "label": "午休（支持屏蔽）"],
        ["id": "eyeExercise", "label": "护眼休息（不屏蔽）"],
        ["id": "eveningStudy", "label": "晚自习/晚间深度专注（支持屏蔽）"],
        ["id": "prepareForBed", "label": "睡前准备（不屏蔽）"],
        ["id": "lightsOut", "label": "晚休熄灯（支持屏蔽）"]
    ]

    private static func exchange() -> MacRestrictionExchange? {
        MacRestrictionExchange.production()
    }

    static func getStatus() -> [String: Any] {
        guard let exchange = exchange() else {
            return ["ok": false, "message": "Unable to resolve Rulvo shared container."]
        }
        let now = Date()
        let service = exchange.serviceStatus()
        let companionAlive = service?.isCurrent(at: now) == true
        let schedule = exchange.schedule()
        let companion = exchange.companionContext()
        let rulvo = exchange.rulvoContext()
        let activeWindow = schedule?.activeWindow(at: now)
        let isLocked = schedule?.isConfigurationLocked(at: now) == true

        var out: [String: Any] = [
            "ok": true,
            "exchangeDirectory": exchange.directory.path,
            "rulvoMacRunning": companionAlive,
            "rulvoMacVersion": service?.version ?? companion?.version ?? "unknown",
            "configurationLocked": isLocked,
            "restrictionInEffect": activeWindow != nil,
            "activeWindow": activeWindow.map { w -> [String: Any] in
                [
                    "id": w.id,
                    "label": w.label ?? "",
                    "profileID": w.profileID ?? "",
                    "taskNote": w.taskNote ?? "",
                    "startISO": ISO8601DateFormatter().string(from: w.start),
                    "endISO": ISO8601DateFormatter().string(from: w.end)
                ]
            } as Any
        ]

        if let rulvo {
            out["rulvo"] = [
                "canSelectSchedulePlan": rulvo.canSelectSchedulePlan,
                "activeSessionRunning": rulvo.activeSessionRunning,
                "selectedPlanID": rulvo.selectedPlanID ?? "",
                "selectedPlanTitle": rulvo.selectedPlanTitle ?? "",
                "plans": rulvo.plans.map { [
                    "id": $0.id,
                    "title": $0.title,
                    "isSelected": $0.isSelected,
                    "isBuiltIn": $0.isBuiltIn,
                    "stageCount": $0.stageCount,
                    "blockingStageCount": $0.blockingStageCount
                ] },
                "recentDailyFocus": rulvo.recentDailyFocus.map { [
                    "dateKey": $0.dateKey,
                    "studyMinutes": $0.studyMinutes,
                    "completedSessions": $0.completedSessions
                ] }
            ]
        }

        if let companion {
            out["profileCount"] = companion.profiles.count
            out["installedAppCount"] = companion.installedApps.count
            out["recentBlockEvents"] = companion.recentBlockEvents.prefix(10).map { [
                "targetName": $0.targetName,
                "detail": $0.detail,
                "isWebsite": $0.isWebsite
            ] }
        }
        return out
    }

    static func listInstalledApps(query: String?, category: String?, limit: Int) -> [String: Any] {
        guard let exchange = exchange(),
              let companion = exchange.companionContext() else {
            return [
                "ok": false,
                "message": "No companion context found yet. Please open RulvoMac once so it scans installed applications."
            ]
        }
        let q = query?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cat = category?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = companion.installedApps.filter { app in
            if let q, !q.isEmpty {
                let match = app.name.lowercased().contains(q) || app.id.lowercased().contains(q)
                if !match { return false }
            }
            if let cat, !cat.isEmpty {
                if app.categoryID?.lowercased() != cat { return false }
            }
            return true
        }

        let capped = Array(filtered.prefix(max(1, min(limit, 300))))
        return [
            "ok": true,
            "totalMatched": filtered.count,
            "apps": capped.map { [
                "bundleID": $0.id,
                "name": $0.name,
                "categoryID": $0.categoryID ?? "",
                "categoryTitle": $0.categoryTitle ?? ""
            ] }
        ]
    }

    static func listSoundsAndStages() -> [String: Any] {
        [
            "ok": true,
            "sounds": soundsCatalog,
            "stages": stagesCatalog
        ]
    }

    static func listProfiles() -> [String: Any] {
        guard let exchange = exchange() else {
            return ["ok": false, "message": "Unable to resolve Rulvo shared container."]
        }
        guard let companion = exchange.companionContext() else {
            return [
                "ok": true,
                "note": "RulvoMac has not published companion-context.json yet; showing built-in templates.",
                "profiles": encodeProfiles(MacRestrictionExchange.BlockingProfile.builtInTemplates)
            ]
        }
        return [
            "ok": true,
            "configurationLocked": companion.configurationLocked,
            "activeProfileID": companion.activeProfileID ?? "",
            "defaultScope": companion.defaultScope,
            "defaultAllowedIdentifiers": companion.defaultAllowedIdentifiers,
            "defaultBlockedIdentifiers": companion.defaultBlockedIdentifiers,
            "defaultBlockedDomains": companion.defaultBlockedDomains,
            "profiles": encodeProfiles(companion.profiles)
        ]
    }

    static func upsertProfiles(arguments: [String: Any]) -> [String: Any] {
        guard let exchange = exchange() else {
            return ["ok": false, "message": "Unable to resolve Rulvo shared container."]
        }
        if exchange.schedule()?.isConfigurationLocked(at: Date()) == true {
            return [
                "ok": false,
                "rejectedDueToLock": true,
                "message": "Strict session lock is active. Anti-bypass safeguard blocks modifying blocking profiles until the user returns to Rulvo Home."
            ]
        }
        guard let rawList = arguments["profiles"] as? [[String: Any]], !rawList.isEmpty else {
            return ["ok": false, "message": "profiles must be a non-empty array."]
        }
        let parsed = parseProfiles(rawList)
        guard !parsed.isEmpty else {
            return ["ok": false, "message": "No valid profiles found (each requires non-empty id and name)."]
        }

        let req = MacRestrictionExchange.IncomingProfilesRequest(
            requestID: UUID(),
            createdAt: Date(),
            source: "mcp",
            replaceAll: arguments["replaceAll"] as? Bool ?? false,
            profiles: parsed
        )
        do {
            try exchange.publishIncomingProfilesRequest(req)
        } catch {
            return ["ok": false, "message": "Failed to write incoming-profiles.json: \(error.localizedDescription)"]
        }

        // Wait up to 3 seconds for RulvoMac to process and acknowledge.
        let deadline = Date().addingTimeInterval(3.0)
        while Date() < deadline {
            if let res = exchange.incomingProfilesResult(), res.requestID == req.requestID {
                return [
                    "ok": res.succeeded,
                    "rejectedDueToLock": res.rejectedDueToLock,
                    "profileCount": res.profileCount,
                    "message": res.message
                ]
            }
            Thread.sleep(forTimeInterval: 0.12)
        }

        return [
            "ok": true,
            "queued": true,
            "message": "Profiles request queued in shared container. Open RulvoMac if it is not currently running to complete synchronization."
        ]
    }

    static func applySchedulePlan(arguments: [String: Any]) -> [String: Any] {
        guard let exchange = exchange() else {
            return ["ok": false, "message": "Unable to resolve Rulvo shared container."]
        }

        var profilesResultNote: String? = nil
        if let rawProfiles = arguments["profiles"] as? [[String: Any]], !rawProfiles.isEmpty {
            let pRes = upsertProfiles(arguments: ["profiles": rawProfiles, "replaceAll": false])
            profilesResultNote = pRes["message"] as? String
        }

        let planTitle = (arguments["planTitle"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !planTitle.isEmpty else {
            return ["ok": false, "message": "planTitle is required."]
        }
        guard let rawItems = arguments["items"] as? [[String: Any]], !rawItems.isEmpty else {
            return ["ok": false, "message": "items must be a non-empty array of schedule slots."]
        }

        let validSounds = Set(soundsCatalog.compactMap { $0["id"] })
        let validStages = Set(stagesCatalog.compactMap { $0["id"] })

        var items: [MacRestrictionExchange.IncomingScheduleItem] = []
        for raw in rawItems {
            let title = (raw["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty,
                  let start = parseMinutes(raw["startMinutes"] ?? raw["startTime"]),
                  let end = parseMinutes(raw["endMinutes"] ?? raw["endTime"]),
                  start >= 0, start < 24 * 60, end > start, end <= 24 * 60 else {
                continue
            }
            let adjustedEnd = max(end, min(start + 5, 24 * 60))
            guard adjustedEnd - start >= 5 else { continue }
            let rawStage = (raw["stage"] as? String ?? "class").trimmingCharacters(in: .whitespacesAndNewlines)
            let stage = validStages.contains(rawStage) ? rawStage : "class"
            let startSound = (raw["startSoundID"] as? String).flatMap { validSounds.contains($0) ? $0 : nil }
            let endSound = (raw["endSoundID"] as? String).flatMap { validSounds.contains($0) ? $0 : nil }
            let profileID = (raw["blockingProfileID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let taskNote = (raw["taskNote"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let blocking = raw["isBlockingEnabled"] as? Bool ?? (stage == "class" || stage == "reading" || stage == "eveningStudy")

            items.append(MacRestrictionExchange.IncomingScheduleItem(
                title: title,
                stage: stage,
                startMinutes: start,
                endMinutes: adjustedEnd,
                isEnabled: true,
                isBlockingEnabled: blocking,
                startSoundID: startSound,
                endSoundID: endSound,
                internalAudioCues: [],
                blockingProfileID: (profileID?.isEmpty == false) ? profileID : nil,
                taskNote: (taskNote?.isEmpty == false) ? taskNote : nil
            ))
        }

        // Chronological sort + deterministic overlap repair.
        items.sort { ($0.startMinutes, $0.endMinutes) < ($1.startMinutes, $1.endMinutes) }
        var cleaned: [MacRestrictionExchange.IncomingScheduleItem] = []
        for var item in items {
            if let last = cleaned.last, item.startMinutes < last.endMinutes {
                item.startMinutes = last.endMinutes
                if item.endMinutes - item.startMinutes < 5 { continue }
            }
            cleaned.append(item)
        }
        guard !cleaned.isEmpty else {
            return ["ok": false, "message": "No valid schedule slots remained after time validation."]
        }

        let request = MacRestrictionExchange.IncomingPlanRequest(
            requestID: UUID(),
            createdAt: Date(),
            source: "mcp",
            planTitle: planTitle,
            selectAfterSaving: arguments["selectAfterSaving"] as? Bool ?? true,
            replaceExistingByTitle: arguments["replaceExistingByTitle"] as? Bool ?? true,
            items: cleaned
        )

        do {
            try exchange.publishIncomingPlanRequest(request)
        } catch {
            return ["ok": false, "message": "Failed to write incoming-plan.json: \(error.localizedDescription)"]
        }

        // Wait up to 3.5 seconds for Rulvo to consume and reply.
        let deadline = Date().addingTimeInterval(3.5)
        while Date() < deadline {
            if let res = exchange.incomingPlanResult(), res.requestID == request.requestID {
                var out: [String: Any] = [
                    "ok": res.succeeded,
                    "savedPlanID": res.savedPlanID ?? "",
                    "selected": res.selected,
                    "deferredSelectionDueToLock": res.deferredSelectionDueToLock,
                    "slotCount": cleaned.count,
                    "message": res.message
                ]
                if let profilesResultNote {
                    out["profilesNote"] = profilesResultNote
                }
                return out
            }
            Thread.sleep(forTimeInterval: 0.15)
        }

        var out: [String: Any] = [
            "ok": true,
            "queued": true,
            "slotCount": cleaned.count,
            "message": "Schedule plan '\(planTitle)' queued for Rulvo. Open Rulvo app to import it automatically."
        ]
        if let profilesResultNote {
            out["profilesNote"] = profilesResultNote
        }
        return out
    }

    private static func parseProfiles(_ rawList: [[String: Any]]) -> [MacRestrictionExchange.BlockingProfile] {
        rawList.compactMap { raw in
            let id = (raw["id"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .replacingOccurrences(of: " ", with: "-")
            let name = (raw["name"] as? String ?? id).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !name.isEmpty else { return nil }
            let domains = (raw["blockedDomains"] as? [String] ?? [])
            return MacRestrictionExchange.BlockingProfile(
                id: id,
                name: name,
                summary: (raw["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                scope: (raw["scope"] as? String) ?? "allApplications",
                blockedIdentifiers: raw["blockedIdentifiers"] as? [String] ?? [],
                allowedIdentifiers: raw["allowedIdentifiers"] as? [String] ?? [],
                categories: raw["categories"] as? [String] ?? [],
                blockSystemBypassTools: raw["blockSystemBypassTools"] as? Bool ?? false,
                websiteBlockingEnabled: raw["websiteBlockingEnabled"] as? Bool ?? !domains.isEmpty,
                blockedDomains: domains
            )
        }
    }

    private static func encodeProfiles(_ profiles: [MacRestrictionExchange.BlockingProfile]) -> [[String: Any]] {
        profiles.map { p in
            [
                "id": p.id,
                "name": p.name,
                "summary": p.summary ?? "",
                "scope": p.scope,
                "allowedIdentifiers": p.allowedIdentifiers,
                "blockedIdentifiers": p.blockedIdentifiers,
                "categories": p.categories,
                "blockSystemBypassTools": p.blockSystemBypassTools,
                "websiteBlockingEnabled": p.websiteBlockingEnabled,
                "blockedDomains": p.blockedDomains
            ]
        }
    }

    private static func parseMinutes(_ value: Any?) -> Int? {
        if let intVal = value as? Int { return intVal }
        if let doubleVal = value as? Double { return Int(round(doubleVal)) }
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
}
