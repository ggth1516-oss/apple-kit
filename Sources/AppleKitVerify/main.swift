import AppKit
import AppShellKit
import DesignTokens
import FloatingPanelKit
import Foundation
import LocalIPCKit
import MacSystemKit

struct TestPayload: Codable, Equatable {
    let name: String
    let count: Int
}

@main
struct AppleKitVerify {
    static func main() async throws {
        // 1. LocalIPCKit: AtomicJSONStore roundtrip + 0600 permissions
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("apple-kit-verify-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = AtomicJSONStore<TestPayload>(
            appName: "VerifyApp",
            fileName: "state.json",
            baseDirectory: tempDir
        )
        let sample = TestPayload(name: "studio", count: 42)
        try store.save(sample)
        let loaded = try store.load()
        precondition(loaded == sample, "AtomicJSONStore roundtrip failed")

        let attrs = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
        let posixPerms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        precondition((posixPerms & 0o777) == 0o600, "Expected 0600 permissions, got \(String(posixPerms, radix: 8))")

        // 2. DesignTokens: TabularFormat
        precondition(TabularFormat.duration(seconds: 65) == "01:05", "Duration format mismatch")
        precondition(TabularFormat.duration(seconds: 3661) == "01:01:01", "Hours duration format mismatch")

        // 3. MacSystemKit: AppScanner & PermissionChecker & AppleEventRunner
        let apps = AppScanner.scanInstalledApps()
        precondition(!apps.isEmpty, "AppScanner returned empty list")
        _ = PermissionChecker.isAccessibilityTrusted(prompt: false)
        let jxaResult = try await AppleEventRunner.run("1 + 1", language: .jxa, timeoutSeconds: 5.0)
        precondition(jxaResult == "2", "AppleEventRunner JXA returned '\(jxaResult)' instead of '2'")

        // 4. AppShellKit & FloatingPanelKit: MainActor type instantiation check
        await MainActor.run {
            let policy = DockPolicyManager(defaultMode: .accessory)
            precondition(policy.mode == .accessory, "DockPolicyManager mode mismatch")

            let tracker = DockPositionTracker(mode: .cornerAnchor(.bottomRight))
            tracker.recalculate()
            _ = tracker.suggestedOrigin
            _ = HotKeyManager.shared
        }

        print("AppleKitVerify: ALL CHECKS PASSED (apps discovered: \(apps.count))")
    }
}
