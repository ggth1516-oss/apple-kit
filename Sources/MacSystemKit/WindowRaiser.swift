@preconcurrency import ApplicationServices
import AppKit
import Foundation

/// Reliably raises a target application or specific window across macOS Spaces and Stage Manager.
public enum WindowRaiser: Sendable {
    /// Activates the running application with `pid` and raises its focused/first window (or a window matching `titleContains`).
    @MainActor
    @discardableResult
    public static func raiseWindow(
        pid: pid_t,
        titleContains: String? = nil
    ) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid) else {
            return false
        }

        let activated = app.activate(options: [.activateAllWindows])

        guard PermissionChecker.isAccessibilityTrusted(prompt: false) else {
            return activated
        }

        let axApp = AXUIElementCreateApplication(pid)
        var windowsRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef)
        guard status == .success, let windows = windowsRef as? [AXUIElement], !windows.isEmpty else {
            return activated
        }

        let targetWindow: AXUIElement
        if let needle = titleContains, !needle.isEmpty {
            targetWindow = windows.first { win in
                var titleRef: CFTypeRef?
                AXUIElementCopyAttributeValue(win, kAXTitleAttribute as CFString, &titleRef)
                let title = titleRef as? String ?? ""
                return title.localizedCaseInsensitiveContains(needle)
            } ?? windows[0]
        } else {
            targetWindow = windows[0]
        }

        let raiseStatus = AXUIElementPerformAction(targetWindow, kAXRaiseAction as CFString)
        return raiseStatus == .success || activated
    }
}
