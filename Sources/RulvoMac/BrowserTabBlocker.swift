import AppKit
import Foundation

struct BrowserBlockHit: Sendable, Equatable {
    let browserName: String
    let bundleIdentifier: String
    let matchedDomain: String
    let url: String
}

struct BrowserInspectionReport: Sendable {
    let hits: [BrowserBlockHit]
    let automationPermissionDeniedBrowsers: [String]
}

enum SupportedMacBrowser: String, CaseIterable, Sendable {
    case safari = "com.apple.safari"
    case chrome = "com.google.chrome"
    case edge = "com.microsoft.edgemac"
    case brave = "com.brave.browser"
    case arc = "company.thebrowser.browser"
    case vivaldi = "com.vivaldi.vivaldi"
    case chromium = "org.chromium.chromium"

    var displayName: String {
        switch self {
        case .safari: "Safari"
        case .chrome: "Google Chrome"
        case .edge: "Microsoft Edge"
        case .brave: "Brave Browser"
        case .arc: "Arc"
        case .vivaldi: "Vivaldi"
        case .chromium: "Chromium"
        }
    }

    var appleScriptAppName: String { displayName }

    var activeTabURLScript: String {
        switch self {
        case .safari:
            return """
            tell application "Safari"
                if (count of windows) is 0 then return ""
                return URL of current tab of front window
            end tell
            """
        case .arc:
            return """
            tell application "Arc"
                if (count of windows) is 0 then return ""
                return URL of active tab of front window
            end tell
            """
        case .chrome, .edge, .brave, .vivaldi, .chromium:
            return """
            tell application "\(appleScriptAppName)"
                if (count of windows) is 0 then return ""
                return URL of active tab of front window
            end tell
            """
        }
    }

    var closeActiveTabScript: String {
        switch self {
        case .safari:
            return """
            tell application "Safari"
                if (count of windows) is 0 then return
                close current tab of front window
            end tell
            """
        case .arc:
            return """
            tell application "Arc"
                if (count of windows) is 0 then return
                close active tab of front window
            end tell
            """
        case .chrome, .edge, .brave, .vivaldi, .chromium:
            return """
            tell application "\(appleScriptAppName)"
                if (count of windows) is 0 then return
                close active tab of front window
            end tell
            """
        }
    }
}

/// Inspects active tabs of currently running supported browsers via short-timeout `osascript`
/// subprocesses so it never blocks MainActor and never launches closed browsers.
enum BrowserTabBlocker {
    static func enforce(
        policy: MacApplicationRestrictionPolicy,
        runningBrowserIDs: Set<String>
    ) async -> BrowserInspectionReport {
        guard policy.isWebsiteBlockingConfigured else {
            return BrowserInspectionReport(hits: [], automationPermissionDeniedBrowsers: [])
        }
        let activeBrowsers = SupportedMacBrowser.allCases.filter {
            runningBrowserIDs.contains($0.rawValue)
        }
        guard !activeBrowsers.isEmpty else {
            return BrowserInspectionReport(hits: [], automationPermissionDeniedBrowsers: [])
        }

        return await Task.detached(priority: .utility) {
            var hits: [BrowserBlockHit] = []
            var denied: [String] = []

            for browser in activeBrowsers {
                let result = runAppleScript(browser.activeTabURLScript, timeout: 1.5)
                switch result {
                case .permissionDenied:
                    denied.append(browser.displayName)
                case .failure:
                    continue
                case .output(let urlString):
                    let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty,
                          let matchedDomain = policy.matchedBlockedDomain(for: trimmed) else {
                        continue
                    }
                    _ = runAppleScript(browser.closeActiveTabScript, timeout: 1.5)
                    hits.append(BrowserBlockHit(
                        browserName: browser.displayName,
                        bundleIdentifier: browser.rawValue,
                        matchedDomain: matchedDomain,
                        url: trimmed
                    ))
                }
            }

            return BrowserInspectionReport(hits: hits, automationPermissionDeniedBrowsers: denied)
        }.value
    }

    private enum ScriptResult {
        case output(String)
        case permissionDenied
        case failure
    }

    private static func runAppleScript(_ script: String, timeout: TimeInterval) -> ScriptResult {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = ["-e", script]

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        do {
            try process.run()
        } catch {
            return .failure
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.03)
        }
        if process.isRunning {
            process.terminate()
            return .failure
        }

        let outData = stdout.fileHandleForReading.readDataToEndOfFile()
        let errData = stderr.fileHandleForReading.readDataToEndOfFile()
        let errText = String(data: errData, encoding: .utf8) ?? ""

        if process.terminationStatus != 0 {
            if errText.contains("-1743") || errText.localizedCaseInsensitiveContains("not authorized") {
                return .permissionDenied
            }
            return .failure
        }

        let outText = String(data: outData, encoding: .utf8) ?? ""
        return .output(outText)
    }
}
