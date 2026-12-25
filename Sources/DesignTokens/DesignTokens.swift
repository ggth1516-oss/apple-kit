import AppKit
import SwiftUI

/// SwiftUI wrapper around `NSVisualEffectView` for native macOS vibrancy/glass surfaces.
public struct VisualEffectGlass: NSViewRepresentable {
    public var material: NSVisualEffectView.Material
    public var blendingMode: NSVisualEffectView.BlendingMode
    public var state: NSVisualEffectView.State

    public init(
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        state: NSVisualEffectView.State = .active
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

/// Compact pill badge with a colored status dot and monospaced/tabular label.
public struct StatusPill: View {
    public let label: String
    public let color: Color

    public init(label: String, color: Color = .green) {
        self.label = label
        self.color = color
    }

    public var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.caption.weight(.medium))
                .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.quaternary.opacity(0.6), in: Capsule())
    }
}

private final class CopyBadgeState: ObservableObject {
    @Published var copied = false
}

/// Click-to-copy badge for tokens, bundle IDs, ports, or short hashes.
public struct CopyableBadge: View {
    public let text: String
    @ObservedObject private var state = CopyBadgeState()

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            state.copied = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                state.copied = false
            }
        } label: {
            HStack(spacing: 5) {
                Text(state.copied ? "Copied" : text)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                Image(systemName: state.copied ? "checkmark" : "doc.on.doc")
                    .font(.caption2)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Fixed-width tabular numeric formatting helpers for dashboards, timers, and HUDs.
public enum TabularFormat: Sendable {
    public static func integer(_ value: Int) -> String {
        value.formatted(.number.grouping(.automatic))
    }

    public static func decimal(_ value: Double, fractionDigits: Int = 2) -> String {
        value.formatted(.number.precision(.fractionLength(fractionDigits)))
    }

    public static func duration(seconds totalSeconds: Int) -> String {
        let clamped = max(0, totalSeconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let seconds = clamped % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}
