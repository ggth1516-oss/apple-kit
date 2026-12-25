@preconcurrency import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

/// Resolves `CGWindowID` values and applies messaging timeouts for `AXUIElement` instances.
public enum WindowIDResolver: Sendable {
    private typealias AXUIElementGetWindowFunc = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    private static let axGetWindow: AXUIElementGetWindowFunc? = {
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
        guard let symbol = dlsym(rtldDefault, "_AXUIElementGetWindow") else {
            return nil
        }
        return unsafeBitCast(symbol, to: AXUIElementGetWindowFunc.self)
    }()

    /// Resolves the `CGWindowID` for an `AXUIElement` using `_AXUIElementGetWindow`
    /// with a `(pid, frame)` `CGWindowListCopyWindowInfo` fallback.
    public static func windowID(for element: AXUIElement) -> CGWindowID? {
        if let axGetWindow {
            var windowID: CGWindowID = 0
            let error = axGetWindow(element, &windowID)
            if error == .success, windowID != 0 {
                return windowID
            }
            if error == .apiDisabled {
                return nil
            }
        }
        return matchWindowIDByGeometry(for: element)
    }

    /// Sets an Accessibility messaging timeout on `element` to prevent IPC hangs on unresponsive apps.
    public static func applyMessagingTimeout(_ timeout: Float = 0.5, to element: AXUIElement) {
        guard timeout.isFinite, timeout >= 0 else { return }
        _ = AXUIElementSetMessagingTimeout(element, timeout)
    }

    private static func matchWindowIDByGeometry(for element: AXUIElement) -> CGWindowID? {
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success,
              let axFrame = copyFrame(for: element),
              let windowInfoList = CGWindowListCopyWindowInfo(
                  [.optionOnScreenOnly, .excludeDesktopElements],
                  kCGNullWindowID
              ) as? [[String: Any]]
        else {
            return nil
        }

        let tolerance: CGFloat = 2.0
        for info in windowInfoList {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let windowNumber = info[kCGWindowNumber as String] as? CGWindowID,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else {
                continue
            }

            if abs(bounds.origin.x - axFrame.origin.x) <= tolerance,
               abs(bounds.origin.y - axFrame.origin.y) <= tolerance,
               abs(bounds.size.width - axFrame.size.width) <= tolerance,
               abs(bounds.size.height - axFrame.size.height) <= tolerance
            {
                return windowNumber
            }
        }
        return nil
    }

    private static func copyFrame(for element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, CFGetTypeID(posVal) == AXValueGetTypeID(),
              let sizeVal = sizeRef, CFGetTypeID(sizeVal) == AXValueGetTypeID()
        else {
            return nil
        }

        var origin = CGPoint.zero
        var size = CGSize.zero
        let posAX = unsafeDowncast(posVal, to: AXValue.self)
        let sizeAX = unsafeDowncast(sizeVal, to: AXValue.self)
        guard AXValueGetType(posAX) == .cgPoint,
              AXValueGetType(sizeAX) == .cgSize,
              AXValueGetValue(posAX, .cgPoint, &origin),
              AXValueGetValue(sizeAX, .cgSize, &size)
        else {
            return nil
        }
        return CGRect(origin: origin, size: size)
    }
}
