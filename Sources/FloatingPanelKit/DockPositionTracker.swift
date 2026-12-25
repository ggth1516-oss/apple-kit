import AppKit
import Combine
import CoreGraphics

/// Placement mode for an `AnchorPanel` relative to the macOS Dock or screen corners.
public enum AnchorPlacementMode: Equatable, Codable, Sendable {
    public enum Corner: String, Codable, Sendable {
        case bottomLeft
        case bottomRight
    }

    case dockMagnetRight
    case dockMagnetLeft
    case cornerAnchor(Corner)
    case freeCustom
}

/// Event-driven tracker (0% idle CPU) that computes the Dock Satellite anchor origin
/// and detects full-screen Spaces so floating orbs can auto-fade during full-screen video/IDEs.
@MainActor
public final class DockPositionTracker: ObservableObject {
    @Published public private(set) var suggestedOrigin: NSPoint = .zero
    @Published public private(set) var isFullScreenActive: Bool = false

    public var mode: AnchorPlacementMode {
        didSet { recalculate() }
    }

    public var anchorSize: NSSize {
        didSet { recalculate() }
    }

    public var margin: CGFloat {
        didSet { recalculate() }
    }

    private var workspaceObservers: [NSObjectProtocol] = []
    private var defaultObservers: [NSObjectProtocol] = []

    public init(
        mode: AnchorPlacementMode = .dockMagnetRight,
        anchorSize: NSSize = NSSize(width: 48, height: 48),
        margin: CGFloat = 12
    ) {
        self.mode = mode
        self.anchorSize = anchorSize
        self.margin = margin
    }

    /// Starts listening to workspace, space, and screen parameter notifications.
    public func startTracking() {
        stopTracking()

        let wsCenter = NSWorkspace.shared.notificationCenter
        let wsNames: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didActivateApplicationNotification
        ]
        workspaceObservers = wsNames.map { name in
            wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.recalculate()
                }
            }
        }

        let screenObs = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.recalculate()
            }
        }
        defaultObservers = [screenObs]

        recalculate()
    }

    public func stopTracking() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers {
            wsCenter.removeObserver(obs)
        }
        workspaceObservers.removeAll()

        for obs in defaultObservers {
            NotificationCenter.default.removeObserver(obs)
        }
        defaultObservers.removeAll()
    }

    /// Recomputes `suggestedOrigin` and `isFullScreenActive` for the main screen.
    public func recalculate(for targetScreen: NSScreen? = nil) {
        guard let screen = targetScreen ?? NSScreen.main ?? NSScreen.screens.first else {
            return
        }

        let dockRect = readDockWindowRect(on: screen)
        isFullScreenActive = detectFullScreen(on: screen, dockRect: dockRect)

        let frame = screen.frame
        let visible = screen.visibleFrame

        switch mode {
        case .dockMagnetRight:
            if let dockRect, dockRect.width > 0 {
                let x = min(dockRect.maxX + margin, visible.maxX - anchorSize.width - margin)
                let y = max(visible.minY + margin, dockRect.midY - anchorSize.height / 2.0)
                suggestedOrigin = NSPoint(x: x, y: y)
            } else {
                suggestedOrigin = NSPoint(
                    x: visible.maxX - anchorSize.width - margin,
                    y: visible.minY + margin
                )
            }

        case .dockMagnetLeft:
            if let dockRect, dockRect.width > 0 {
                let x = max(dockRect.minX - anchorSize.width - margin, visible.minX + margin)
                let y = max(visible.minY + margin, dockRect.midY - anchorSize.height / 2.0)
                suggestedOrigin = NSPoint(x: x, y: y)
            } else {
                suggestedOrigin = NSPoint(
                    x: visible.minX + margin,
                    y: visible.minY + margin
                )
            }

        case .cornerAnchor(.bottomLeft):
            suggestedOrigin = NSPoint(
                x: visible.minX + margin,
                y: visible.minY + margin
            )

        case .cornerAnchor(.bottomRight):
            suggestedOrigin = NSPoint(
                x: visible.maxX - anchorSize.width - margin,
                y: visible.minY + margin
            )

        case .freeCustom:
            // Keep existing origin or fallback to bottom-right if unset
            if suggestedOrigin == .zero {
                suggestedOrigin = NSPoint(
                    x: frame.maxX - anchorSize.width - margin,
                    y: visible.minY + margin
                )
            }
        }
    }

    /// Reads the Dock window bounds via `CGWindowListCopyWindowInfo`, converted to AppKit screen coordinates.
    private func readDockWindowRect(on screen: NSScreen) -> NSRect? {
        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }

        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        for info in windowList {
            guard let owner = info[kCGWindowOwnerName as String] as? String,
                  owner == "Dock",
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 20,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let x = boundsDict["X"] as? CGFloat,
                  let y = boundsDict["Y"] as? CGFloat,
                  let w = boundsDict["Width"] as? CGFloat,
                  let h = boundsDict["Height"] as? CGFloat,
                  w > 40, h > 20 else {
                continue
            }
            // Convert CG top-left origin to AppKit bottom-left origin
            let appKitY = primaryHeight - y - h
            let rect = NSRect(x: x, y: appKitY, width: w, height: h)
            if screen.frame.intersects(rect) {
                return rect
            }
        }
        return nil
    }

    private func detectFullScreen(on screen: NSScreen, dockRect: NSRect?) -> Bool {
        // When an app is in native macOS full-screen on this screen, the Dock window is hidden
        // and visibleFrame equals frame (no menu bar / Dock inset).
        let noMenuBarInset = abs(screen.visibleFrame.height - screen.frame.height) < 2
        return dockRect == nil && noMenuBarInset
    }
}
