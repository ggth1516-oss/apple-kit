import AppKit
import CoreGraphics
import SwiftUI

/// Borderless, non-activating floating anchor panel ("Dock Satellite" orb)
/// that stays visible across Spaces and supports Option+Drag repositioning saved per display.
@MainActor
public final class AnchorPanel: NSPanel {
    private let defaultsKeyPrefix: String
    private var dragStartLocation: NSPoint?
    private var dragStartOrigin: NSPoint?

    /// Called when the user finishes an Option+Drag move on the current screen.
    public var onRepositioned: ((CGDirectDisplayID, NSPoint) -> Void)?

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public init<Content: View>(
        size: NSSize = NSSize(width: 48, height: 48),
        defaultsKeyPrefix: String = "applekit.anchorOrigin",
        @ViewBuilder content: () -> Content
    ) {
        self.defaultsKeyPrefix = defaultsKeyPrefix
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = false
        hidesOnDeactivate = false

        let hosting = NSHostingView(rootView: content())
        hosting.frame = NSRect(origin: .zero, size: size)
        contentView = hosting
    }

    public override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.option) {
            dragStartLocation = NSEvent.mouseLocation
            dragStartOrigin = frame.origin
        } else {
            super.mouseDown(with: event)
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let startLoc = dragStartLocation,
              let startOrigin = dragStartOrigin,
              event.modifierFlags.contains(.option) else {
            super.mouseDragged(with: event)
            return
        }
        let current = NSEvent.mouseLocation
        let dx = current.x - startLoc.x
        let dy = current.y - startLoc.y
        setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
    }

    public override func mouseUp(with event: NSEvent) {
        if dragStartLocation != nil {
            dragStartLocation = nil
            dragStartOrigin = nil
            if let displayID = currentDisplayID() {
                saveOrigin(frame.origin, for: displayID)
                onRepositioned?(displayID, frame.origin)
            }
        } else {
            super.mouseUp(with: event)
        }
    }

    public func currentDisplayID() -> CGDirectDisplayID? {
        let targetScreen = screen ?? NSScreen.main
        guard let number = targetScreen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(number.uint32Value)
    }

    public func savedOrigin(for displayID: CGDirectDisplayID) -> NSPoint? {
        let key = "\(defaultsKeyPrefix).\(displayID)"
        guard let dict = UserDefaults.standard.dictionary(forKey: key),
              let x = dict["x"] as? Double,
              let y = dict["y"] as? Double else {
            return nil
        }
        return NSPoint(x: x, y: y)
    }

    public func saveOrigin(_ origin: NSPoint, for displayID: CGDirectDisplayID) {
        let key = "\(defaultsKeyPrefix).\(displayID)"
        UserDefaults.standard.set(["x": Double(origin.x), "y": Double(origin.y)], forKey: key)
    }
}
