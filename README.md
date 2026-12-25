# apple-kit

Reusable zero-dependency Swift 6 modules for native macOS utilities (macOS 13+, Apple Silicon).

## Modules

- **`AppShellKit`** — Dock activation policy management, global hotkey registration (`Carbon`), and status bar popover controller.
- **`FloatingPanelKit`** — Non-activating floating `NSPanel` primitives, anchor panels, popover panels, and Dock position tracking.
- **`MacSystemKit`** — Accessibility and Screen Recording permission checks, `AppleEventRunner`, installed app discovery, display geometry, and window ID/raising helpers.
- **`LocalIPCKit`** — Atomic JSON persistence and Unix domain socket JSON-RPC IPC models, server, and client (including bidirectional notifications).
- **`DesignTokens`** — Shared spacing, typography, and surface token constants.
- **`AppleKitVerify`** — Headless CLI verification executable.

## Usage

Add `apple-kit` as a SwiftPM dependency:

```swift
.package(url: "https://github.com/ggth1516-oss/apple-kit.git", branch: "main")
```

## Verify

```bash
swift run \
  --cache-path "$HOME/Library/Caches/apple-kit/spm-cache" \
  --scratch-path "$HOME/Library/Caches/apple-kit/build" \
  AppleKitVerify
```

## License

MIT License — see [LICENSE](LICENSE). Copyright © 2026 `ggth1516-oss`.
