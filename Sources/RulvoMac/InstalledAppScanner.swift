import AppKit
import Foundation

struct DiscoveredMacApp: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let bundleURL: URL
    let categoryID: String?
    let isRunning: Bool
}

enum InstalledAppScanner {
    static func scan(excludingIdentifiers: Set<String> = []) async -> [DiscoveredMacApp] {
        let running = await MainActor.run {
            NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular }
                .compactMap { app -> (String, URL)? in
                    guard let id = app.bundleIdentifier?.lowercased(),
                          let url = app.bundleURL else { return nil }
                    return (id, url)
                }
        }
        return await Task.detached(priority: .userInitiated) {
            var discoveredByID: [String: DiscoveredMacApp] = [:]
            let runningIDs = Set(running.map(\.0))

            // 1. Add currently running GUI apps first (catches apps outside /Applications, e.g. Homebrew/Steam/Downloads).
            for (_, url) in running {
                if let app = inspectAppBundle(at: url, runningIDs: runningIDs, excluding: excludingIdentifiers) {
                    discoveredByID[app.id] = app
                }
            }

            // 2. Scan standard macOS application directories (up to 2 levels deep for subfolders).
            let fileManager = FileManager.default
            let searchRoots: [URL] = [
                URL(filePath: "/Applications", directoryHint: .isDirectory),
                URL(filePath: "/System/Applications", directoryHint: .isDirectory),
                URL(filePath: "/System/Applications/Utilities", directoryHint: .isDirectory),
                fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
            ]

            for root in searchRoots {
                scanDirectory(
                    root,
                    depth: 0,
                    maxDepth: 2,
                    fileManager: fileManager,
                    runningIDs: runningIDs,
                    excluding: excludingIdentifiers,
                    into: &discoveredByID
                )
            }

            return discoveredByID.values.sorted { lhs, rhs in
                if lhs.isRunning != rhs.isRunning {
                    return lhs.isRunning && !rhs.isRunning
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }.value
    }

    private static func scanDirectory(
        _ directory: URL,
        depth: Int,
        maxDepth: Int,
        fileManager: FileManager,
        runningIDs: Set<String>,
        excluding: Set<String>,
        into result: inout [String: DiscoveredMacApp]
    ) {
        guard depth <= maxDepth,
              let entries = try? fileManager.contentsOfDirectory(
                  at: directory,
                  includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return
        }

        for entry in entries {
            if entry.pathExtension.lowercased() == "app" {
                if let app = inspectAppBundle(at: entry, runningIDs: runningIDs, excluding: excluding),
                   result[app.id] == nil {
                    result[app.id] = app
                }
                continue
            }
            guard depth < maxDepth,
                  let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
                  values.isDirectory == true,
                  values.isPackage != true else {
                continue
            }
            scanDirectory(
                entry,
                depth: depth + 1,
                maxDepth: maxDepth,
                fileManager: fileManager,
                runningIDs: runningIDs,
                excluding: excluding,
                into: &result
            )
        }
    }

    static func inspectAppBundle(
        at url: URL,
        runningIDs: Set<String> = [],
        excluding: Set<String> = []
    ) -> DiscoveredMacApp? {
        guard url.pathExtension.lowercased() == "app",
              let bundle = Bundle(url: url),
              bundle.object(forInfoDictionaryKey: "LSUIElement") as? Bool != true,
              bundle.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool != true,
              let identifier = bundle.bundleIdentifier?.lowercased(),
              !excluding.contains(identifier),
              MacFocusRules.canSelect(identifier, owner: MacRestrictionExchange.serviceBundleIdentifier) else {
            return nil
        }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? url.deletingPathExtension().lastPathComponent
        let rawCategory = bundle.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String
        let categoryID = MacApplicationCategory.identifier(for: rawCategory, bundleIdentifier: identifier)
        return DiscoveredMacApp(
            id: identifier,
            name: name,
            bundleURL: url,
            categoryID: categoryID,
            isRunning: runningIDs.contains(identifier)
        )
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
