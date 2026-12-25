@preconcurrency import ApplicationServices
import AppKit
import Foundation

/// Checks macOS privacy permissions (Accessibility & Automation) and opens exact System Settings panes.
public enum PermissionChecker: Sendable {
    public enum PrivacyPane: String, Sendable {
        case accessibility = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case automation = "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        case screenRecording = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"

        var modernSettingsURL: URL? {
            switch self {
            case .accessibility:
                URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")
            case .automation:
                URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation")
            case .screenRecording:
                URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture")
            }
        }
    }

    /// Returns `true` if Accessibility permission is granted. Optionally prompts the system dialog.
    public static func isAccessibilityTrusted(prompt: Bool = false) -> Bool {
        if prompt {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            return AXIsProcessTrustedWithOptions(options)
        }
        return AXIsProcessTrusted()
    }

    /// Checks Automation permission for targeting a specific application bundle identifier via AppleEvents.
    /// Note: Pass `askUserIfNeeded: true` only when triggered by an explicit user action.
    public static func automationStatus(
        forBundleIdentifier bundleID: String,
        askUserIfNeeded: Bool = false
    ) -> OSStatus {
        let targetDesc = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        return AEDeterminePermissionToAutomateTarget(
            targetDesc.aeDesc,
            typeWildCard,
            typeWildCard,
            askUserIfNeeded
        )
    }

    /// Opens the requested macOS System Settings privacy pane (using macOS 15+ extension scheme with legacy fallback).
    @MainActor
    @discardableResult
    public static func openPrivacySettings(_ pane: PrivacyPane) -> Bool {
        if #available(macOS 15.0, *),
           let modernURL = pane.modernSettingsURL,
           NSWorkspace.shared.open(modernURL)
        {
            return true
        }
        guard let url = URL(string: pane.rawValue) else { return false }
        return NSWorkspace.shared.open(url)
    }

    /// Returns `true` if Screen Recording permission is currently granted.
    public static func isScreenRecordingGranted() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Requests Screen Recording permission from the system if not yet granted.
    @discardableResult
    public static func requestScreenRecording() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// Clear System Settings label for Accessibility on macOS 27+.
    public static var accessibilitySettingsLabel: String {
        "Accessibility (Device Control and Data Access)"
    }
}
