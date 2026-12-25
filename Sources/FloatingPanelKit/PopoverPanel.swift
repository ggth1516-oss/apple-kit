import AppKit
import SwiftUI

/// Key-capable non-activating popover panel anchored above an `AnchorPanel`.
/// Accepts text input and arrow keys without stealing active app focus,
/// and dismisses on click-outside or `Esc`.
@MainActor
public final class PopoverPanel: NSPanel {
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var isAnimatingOut = false

    public var onDismiss: (() -> Void)?

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public init<Content: View>(
        size: NSSize = NSSize(width: 340, height: 420),
        @ViewBuilder content: () -> Content
    ) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 2)
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false

        let hosting = NSHostingView(rootView: content())
        hosting.frame = NSRect(origin: .zero, size: size)
        contentView = hosting
    }

    /// Shows the panel anchored above `anchorFrame` with screen-edge clamping and spring animation.
    public func showAnchored(above anchorFrame: NSRect, gap: CGFloat = 10, on screen: NSScreen? = nil) {
        let targetScreen = screen ?? NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)

        let panelSize = frame.size
        var originX = anchorFrame.midX - (panelSize.width / 2.0)
        var originY = anchorFrame.maxY + gap

        // Clamp horizontally within visibleFrame
        let minX = visibleFrame.minX + 8
        let maxX = visibleFrame.maxX - panelSize.width - 8
        originX = min(max(originX, minX), max(minX, maxX))

        // If it overflows top, place below anchor
        if originY + panelSize.height > visibleFrame.maxY - 8 {
            originY = max(visibleFrame.minY + 8, anchorFrame.minY - panelSize.height - gap)
        }

        let targetFrame = NSRect(x: originX, y: originY, width: panelSize.width, height: panelSize.height)
        let startFrame = NSRect(x: originX, y: originY - 8, width: panelSize.width, height: panelSize.height)

        isAnimatingOut = false
        alphaValue = 0
        setFrame(startFrame, display: false)
        orderFrontRegardless()
        makeKey()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
            animator().setFrame(targetFrame, display: true)
        }

        installDismissMonitors()
    }

    /// Dismisses the panel with a short fade-out.
    public func dismiss() {
        guard isVisible, !isAnimatingOut else { return }
        isAnimatingOut = true
        removeDismissMonitors()

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.orderOut(nil)
                self.isAnimatingOut = false
                self.onDismiss?()
            }
        })
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.dismiss()
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.dismiss()
                return nil
            }
            return event
        }
    }

    private func removeDismissMonitors() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }
}
