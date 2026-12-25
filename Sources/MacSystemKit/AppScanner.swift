import AppKit
import Foundation

/// Metadata for an installed macOS application bundle.
public struct DiscoveredApp: Identifiable, Hashable, Sendable {
    public let name: String
    public let bundleIdentifier: String
    public let path: URL

    public var id: String { "\(bundleIdentifier)::\(path.path)" }

    /// Loads the app icon via `NSWorkspace` (MainActor/AppKit).
    @MainActor
    public func loadIcon() -> NSImage {
        NSWorkspace.shared.icon(forFile: path.path)
    }
}

/// Scans standard macOS application directories (`/Applications`, `/System/Applications`, `~/Applications`).
public enum AppScanner: Sendable {
    public static var defaultSearchDirectories: [URL] {
        var dirs = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true)
        ]
        let userApps = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true)
        dirs.append(userApps)
        return dirs
    }

    /// Scans the given directories (1 level deep, plus `.app` bundles) and returns sorted `DiscoveredApp` entries.
    public static func scanInstalledApps(
        in directories: [URL] = defaultSearchDirectories
    ) -> [DiscoveredApp] {
        let fm = FileManager.default
        var results: [DiscoveredApp] = []
        var seenPaths = Set<String>()

        for dir in directories where fm.fileExists(atPath: dir.path) {
            guard let items = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for item in items where item.pathExtension.lowercased() == "app" {
                let resolved = item.resolvingSymlinksInPath()
                guard !seenPaths.contains(resolved.path),
                      let bundle = Bundle(url: resolved),
                      let bundleID = bundle.bundleIdentifier else {
                    continue
                }
                seenPaths.insert(resolved.path)

                let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? resolved.deletingPathExtension().lastPathComponent

                results.append(DiscoveredApp(
                    name: displayName,
                    bundleIdentifier: bundleID,
                    path: resolved
                ))
            }
        }

        return results.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }
}
