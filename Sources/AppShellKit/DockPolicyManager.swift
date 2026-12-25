import AppKit
import Combine

/// Controls how the application appears in the macOS Dock.
public enum DockPolicyMode: String, CaseIterable, Codable, Sendable {
    /// Always visible in the Dock and Command+Tab switcher.
    case regular
    /// Visible in the Dock only while at least one standard window is open.
    case smartWhenWindowOpen
    /// Menu bar / floating utility only (hidden from Dock).
    case accessory
}

/// Manages macOS `NSApplication.ActivationPolicy` with UserDefaults persistence.
@MainActor
public final class DockPolicyManager: ObservableObject {
    @Published public private(set) var mode: DockPolicyMode

    private let defaults: UserDefaults
    private let defaultsKey: String
    private var windowObservers: [NSObjectProtocol] = []

    public init(
        defaults: UserDefaults = .standard,
        defaultsKey: String = "applekit.dockPolicyMode",
        defaultMode: DockPolicyMode = .accessory
    ) {
        self.defaults = defaults
        self.defaultsKey = defaultsKey
        if let raw = defaults.string(forKey: defaultsKey),
           let saved = DockPolicyMode(rawValue: raw) {
            self.mode = saved
        } else {
            self.mode = defaultMode
        }
    }

    /// Updates the Dock visibility mode, persists it, and applies it immediately.
    public func setMode(_ newMode: DockPolicyMode) {
        mode = newMode
        defaults.set(newMode.rawValue, forKey: defaultsKey)
        applyCurrentPolicy()
    }

    /// Starts observing window open/close events for `.smartWhenWindowOpen`.
    public func startObservingWindows() {
        stopObservingWindows()
        let center = NotificationCenter.default
        let openObs = center.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.applyCurrentPolicy()
            }
        }
        let closeObs = center.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                // Defer slightly so the closing window is no longer counted as visible.
                try? await Task.sleep(nanoseconds: 50_000_000)
                self?.applyCurrentPolicy()
            }
        }
        windowObservers = [openObs, closeObs]
        applyCurrentPolicy()
    }

    public func stopObservingWindows() {
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        windowObservers.removeAll()
    }

    /// Applies the activation policy corresponding to the current `mode`.
    public func applyCurrentPolicy() {
        guard let app = NSApp else { return }
        let targetPolicy: NSApplication.ActivationPolicy
        switch mode {
        case .regular:
            targetPolicy = .regular
        case .accessory:
            targetPolicy = .accessory
        case .smartWhenWindowOpen:
            let hasStandardWindow = app.windows.contains { window in
                !(window is NSPanel) && window.isVisible && window.canBecomeMain
            }
            targetPolicy = hasStandardWindow ? .regular : .accessory
        }

        if app.activationPolicy() != targetPolicy {
            app.setActivationPolicy(targetPolicy)
        }
    }
}
