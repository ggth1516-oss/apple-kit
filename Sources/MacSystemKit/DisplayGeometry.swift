@preconcurrency import ApplicationServices
import CoreGraphics
import Foundation

/// Display UUID resolution, AppKit <-> AX coordinate conversion, and safe window frame application.
public enum DisplayGeometry: Sendable {
    /// Returns a persistent UUID string for a `CGDirectDisplayID`, falling back to `"display-<id>"`.
    public static func persistentDisplayUUID(for displayID: CGDirectDisplayID) -> String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue(),
              let uuidString = CFUUIDCreateString(nil, uuid) as String?
        else {
            return "display-\(displayID)"
        }
        return uuidString
    }

    /// Converts an AppKit (`NSScreen`, bottom-left origin) rect to an Accessibility/Quartz (top-left origin) rect.
    public static func axRect(fromAppKit rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - rect.origin.y - rect.size.height,
            width: rect.size.width,
            height: rect.size.height
        )
    }

    /// Converts an Accessibility/Quartz (top-left origin) rect to an AppKit (`NSScreen`, bottom-left origin) rect.
    public static func appKitRect(fromAX rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - rect.origin.y - rect.size.height,
            width: rect.size.width,
            height: rect.size.height
        )
    }

    /// Sets a window's frame using the Electron/Chrome-safe sequence:
    /// temporarily disables `AXEnhancedUserInterface` if enabled, applies `Size -> Position -> Size`,
    /// then restores `AXEnhancedUserInterface`.
    public static func setWindowFrameSafe(_ element: AXUIElement, frame: CGRect) {
        let enhancedAttr = "AXEnhancedUserInterface" as CFString
        var appElement: AXUIElement?
        var wasEnhanced = false

        var pid: pid_t = 0
        if AXUIElementGetPid(element, &pid) == .success {
            let app = AXUIElementCreateApplication(pid)
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, enhancedAttr, &value) == .success,
               let flag = value as? Bool, flag
            {
                wasEnhanced = true
                appElement = app
                _ = AXUIElementSetAttributeValue(app, enhancedAttr, kCFBooleanFalse)
            }
        }

        defer {
            if wasEnhanced, let appElement {
                _ = AXUIElementSetAttributeValue(appElement, enhancedAttr, kCFBooleanTrue)
            }
        }

        var size = frame.size
        var origin = frame.origin
        guard let sizeValue = AXValueCreate(.cgSize, &size),
              let posValue = AXValueCreate(.cgPoint, &origin)
        else {
            return
        }

        _ = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeValue)
        _ = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, posValue)
        _ = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeValue)
    }
}
