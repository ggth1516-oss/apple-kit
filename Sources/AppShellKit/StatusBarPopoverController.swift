import AppKit
import SwiftUI

/// Hosts an `NSStatusItem` with a transient `NSPopover` for any SwiftUI view,
/// supporting left-click popover toggle, right-click `NSMenu`, and colored non-template icons.
@MainActor
public final class StatusBarPopoverController: NSObject {
    public let statusItem: NSStatusItem
    public let popover: NSPopover

    private var contextMenuProvider: (() -> NSMenu)?
    private var eventMonitor: Any?

    public init<Content: View>(
        image: NSImage? = nil,
        isTemplate: Bool = true,
        title: String? = nil,
        contentSize: NSSize = NSSize(width: 320, height: 380),
        @ViewBuilder content: () -> Content
    ) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        popover.behavior = .transient
        popover.contentSize = contentSize
        popover.contentViewController = NSHostingController(rootView: content())

        if let button = statusItem.button {
            if let image {
                image.isTemplate = isTemplate
                button.image = image
            }
            if let title {
                button.title = title
            }
            button.target = self
            button.action = #selector(handleStatusButtonClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    /// Sets an optional right-click context menu provider.
    public func setContextMenuProvider(_ provider: @escaping () -> NSMenu) {
        contextMenuProvider = provider
    }

    /// Updates the status bar icon (set `isTemplate: false` for full-color icons).
    public func setImage(_ image: NSImage?, isTemplate: Bool = true) {
        image?.isTemplate = isTemplate
        statusItem.button?.image = image
    }

    public func showPopover() {
        guard let button = statusItem.button else { return }
        if !popover.isShown {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            startClickOutsideMonitor()
        }
    }

    public func closePopover() {
        if popover.isShown {
            popover.performClose(nil)
        }
        stopClickOutsideMonitor()
    }

    public func togglePopover() {
        if popover.isShown {
            closePopover()
        } else {
            showPopover()
        }
    }

    @objc private func handleStatusButtonClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }
        if event.type == .rightMouseUp, let provider = contextMenuProvider {
            closePopover()
            let menu = provider()
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            togglePopover()
        }
    }

    private func startClickOutsideMonitor() {
        stopClickOutsideMonitor()
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.closePopover()
            }
        }
    }

    private func stopClickOutsideMonitor() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }
}
