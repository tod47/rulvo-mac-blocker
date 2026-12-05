import Darwin
import Foundation
import ServiceManagement

/// Locks/unlocks files and app bundles using macOS BSD `UF_IMMUTABLE` (`chflags uchg`),
/// preventing Finder from moving the app or watchdog plist to Trash and blocking `rm -rf`
/// while a strict focus session is active. Automatically unlocked when the session ends.
enum AppDeleteProtection {
    static func setImmutable(_ locked: Bool, at url: URL, recursive: Bool = false) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        if recursive {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/chflags")
            process.arguments = ["-R", locked ? "uchg" : "nouchg", url.path]
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw NSError(domain: "RulvoMac.DeleteProtection", code: Int(process.terminationStatus), userInfo: [
                    NSLocalizedDescriptionKey: locked ? "无法为应用加防删除锁（chflags 失败）。" : "无法解除应用防删除锁。"
                ])
            }
            return
        }

        var st = stat()
        guard stat(url.path, &st) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        let newFlags: UInt32 = locked
            ? (st.st_flags | UInt32(UF_IMMUTABLE))
            : (st.st_flags & ~UInt32(UF_IMMUTABLE))
        guard chflags(url.path, newFlags) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    static func isImmutable(at url: URL) -> Bool {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return false }
        return (st.st_flags & UInt32(UF_IMMUTABLE)) != 0
    }

    static func setProtectionActive(_ locked: Bool, bundleURL: URL = Bundle.main.bundleURL) {
        if locked {
            // Lock watchdog plist first, then app bundle recursively (only when running inside a real .app bundle).
            if WatchdogLaunchAgent.isInstalled {
                try? setImmutable(true, at: WatchdogLaunchAgent.plistURL, recursive: false)
            }
            if bundleURL.pathExtension.lowercased() == "app" {
                try? setImmutable(true, at: bundleURL, recursive: true)
            }
        } else {
            if bundleURL.pathExtension.lowercased() == "app", isImmutable(at: bundleURL) {
                try? setImmutable(false, at: bundleURL, recursive: true)
            }
            if isImmutable(at: WatchdogLaunchAgent.plistURL) {
                try? setImmutable(false, at: WatchdogLaunchAgent.plistURL, recursive: false)
            }
        }
    }
}

/// Manages macOS launch-at-login (`SMAppService.mainApp`) and an optional LaunchAgent KeepAlive watchdog
/// that automatically relaunches `RulvoMac` if it is terminated during an active strict study session.
enum WatchdogLaunchAgent {
    static let label = "com.hengshuimode.simulator.mac.watchdog"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist", isDirectory: false)
    }

    static func plistDictionary(executablePath: String) -> [String: Any] {
        [
            "Label": label,
            "ProgramArguments": [executablePath],
            "RunAtLoad": true,
            "KeepAlive": [
                "SuccessfulExit": false
            ],
            "ThrottleInterval": 2,
            "ProcessType": "Interactive"
        ]
    }

    static func plistData(executablePath: String) throws -> Data {
        let dict = plistDictionary(executablePath: executablePath)
        return try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    }

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    static func installCurrentBundle() throws {
        guard let executablePath = Bundle.main.executablePath else {
            throw NSError(domain: "RulvoMac.Watchdog", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "无法定位当前可执行文件路径。"
            ])
        }
        // Unlock plist first if a previous strict lock existed
        if AppDeleteProtection.isImmutable(at: plistURL) {
            try? AppDeleteProtection.setImmutable(false, at: plistURL, recursive: false)
        }
        let data = try plistData(executablePath: executablePath)
        let directory = plistURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: plistURL, options: .atomic)
        let uid = getuid()
        _ = runLaunchctl(["bootout", "gui/\(uid)/\(label)"])
        let status = runLaunchctl(["bootstrap", "gui/\(uid)", plistURL.path])
        if status != 0 {
            _ = runLaunchctl(["load", "-w", plistURL.path])
        }
    }

    static func uninstall() throws {
        if AppDeleteProtection.isImmutable(at: plistURL) {
            try? AppDeleteProtection.setImmutable(false, at: plistURL, recursive: false)
        }
        let uid = getuid()
        _ = runLaunchctl(["bootout", "gui/\(uid)/\(label)"])
        if FileManager.default.fileExists(atPath: plistURL.path) {
            try FileManager.default.removeItem(at: plistURL)
        }
    }

    private static func runLaunchctl(_ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            return -1
        }
    }
}

@MainActor
enum LoginItemManager {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static var statusDescription: String {
        switch SMAppService.mainApp.status {
        case .enabled: "已开启（登录 Mac 自动运行）"
        case .requiresApproval: "需在「系统设置 → 登录项」中允许"
        case .notRegistered: "未开启"
        case .notFound: "未安装到「应用程序」目录"
        @unknown default: "未知状态"
        }
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
