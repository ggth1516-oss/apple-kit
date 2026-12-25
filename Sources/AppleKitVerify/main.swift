import AppKit
import AppShellKit
import DesignTokens
import FloatingPanelKit
import Foundation
import LocalIPCKit
import MacSystemKit

struct TestPayload: Codable, Equatable {
    let name: String
    let count: Int
}

@main
struct AppleKitVerify {
    static func main() async throws {
        // 1. LocalIPCKit: AtomicJSONStore roundtrip + 0600 permissions
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("apple-kit-verify-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = AtomicJSONStore<TestPayload>(
            appName: "VerifyApp",
            fileName: "state.json",
            baseDirectory: tempDir
        )
        let sample = TestPayload(name: "studio", count: 42)
        try store.save(sample)
        let loaded = try store.load()
        precondition(loaded == sample, "AtomicJSONStore roundtrip failed")

        let attrs = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
        let posixPerms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        precondition((posixPerms & 0o777) == 0o600, "Expected 0600 permissions, got \(String(posixPerms, radix: 8))")

        // 2. DesignTokens: TabularFormat
        precondition(TabularFormat.duration(seconds: 65) == "01:05", "Duration format mismatch")
        precondition(TabularFormat.duration(seconds: 3661) == "01:01:01", "Hours duration format mismatch")

        // 3. MacSystemKit: AppScanner & PermissionChecker & AppleEventRunner
        let apps = AppScanner.scanInstalledApps()
        precondition(!apps.isEmpty, "AppScanner returned empty list")
        _ = PermissionChecker.isAccessibilityTrusted(prompt: false)
        let jxaResult = try await AppleEventRunner.run("1 + 1", language: .jxa, timeoutSeconds: 5.0)
        precondition(jxaResult == "2", "AppleEventRunner JXA returned '\(jxaResult)' instead of '2'")

        // 4. AppShellKit & FloatingPanelKit: MainActor type instantiation check
        await MainActor.run {
            let policy = DockPolicyManager(defaultMode: .accessory)
            precondition(policy.mode == .accessory, "DockPolicyManager mode mismatch")

            let tracker = DockPositionTracker(mode: .cornerAnchor(.bottomRight))
            tracker.recalculate()
            _ = tracker.suggestedOrigin
            _ = HotKeyManager.shared
        }

        // 5. DisplayGeometry: AppKit <-> AX round-trip (primary + negative secondary coords)
        let primaryHeight: CGFloat = 1080
        let primaryRect = CGRect(x: 100, y: 200, width: 800, height: 600)
        let secondaryRect = CGRect(x: -1440, y: -400, width: 1200, height: 700)
        precondition(
            DisplayGeometry.appKitRect(
                fromAX: DisplayGeometry.axRect(fromAppKit: primaryRect, primaryScreenHeight: primaryHeight),
                primaryScreenHeight: primaryHeight
            ) == primaryRect,
            "DisplayGeometry primary round-trip failed"
        )
        precondition(
            DisplayGeometry.appKitRect(
                fromAX: DisplayGeometry.axRect(fromAppKit: secondaryRect, primaryScreenHeight: primaryHeight),
                primaryScreenHeight: primaryHeight
            ) == secondaryRect,
            "DisplayGeometry secondary negative-coordinate round-trip failed"
        )

        // 6. StageDockIPCModels: Codable round-trip
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let rpcReq = IPCRequest(
            id: "req-1",
            method: .updateTile,
            params: .object([
                "flag": .bool(true),
                "count": .int(3),
                "ratio": .double(0.75),
                "note": .string("ok"),
                "items": .array([.null, .int(1)])
            ])
        )
        let decodedReq = try decoder.decode(IPCRequest.self, from: encoder.encode(rpcReq))
        precondition(decodedReq == rpcReq, "IPCRequest Codable round-trip failed")

        let ipcRect = IPCRect(x: 10, y: 20, width: 300, height: 48)
        let decodedRect = try decoder.decode(IPCRect.self, from: encoder.encode(ipcRect))
        precondition(decodedRect == ipcRect, "IPCRect round-trip failed")

        let tileState = ModuleTileState(
            moduleId: "docker",
            iconName: "shippingbox",
            badgeText: "2",
            badgeColorHex: "#22C55E",
            activityState: .active,
            subtitle: "Running"
        )
        let decodedTile = try decoder.decode(ModuleTileState.self, from: encoder.encode(tileState))
        precondition(decodedTile == tileState, "ModuleTileState round-trip failed")

        let popover = DeclarativePopoverModel(
            title: "Containers",
            sections: [
                PopoverSection(
                    title: "Status",
                    rows: [
                        .statusPill(label: "Healthy", colorHex: "#22C55E"),
                        .text("2 containers active"),
                        .actionButton(id: "restart", title: "Restart All"),
                        .logLines(["line 1", "line 2"])
                    ]
                )
            ]
        )
        let decodedPopover = try decoder.decode(DeclarativePopoverModel.self, from: encoder.encode(popover))
        precondition(decodedPopover == popover, "DeclarativePopoverModel round-trip failed")

        // 7. UnixDomainSocketIPC: Live ping + bidirectional actionInvoked + disconnect cleanup
        let shortUUID = String(UUID().uuidString.prefix(8))
        let socketPath = "/tmp/stagedock-ipc-\(shortUUID).sock"
        defer { try? FileManager.default.removeItem(atPath: socketPath) }

        actor DisconnectTracker {
            var disconnected: Set<String> = []
            func record(_ ids: Set<String>) { disconnected.formUnion(ids) }
            func snapshot() -> Set<String> { disconnected }
        }
        let tracker = DisconnectTracker()
        let serverBox = ManagedServerBox()
        let server = try StageDockSocketServer(
            socketPath: socketPath,
            onClientDisconnected: { moduleIDs in
                await tracker.record(moduleIDs)
            },
            contextualHandler: { clientID, request in
                if request.method == .registerModule,
                   case let .object(obj) = request.params,
                   case let .string(modID) = obj["moduleId"]
                {
                    await serverBox.server?.bindModule(modID, toClient: clientID)
                }
                return IPCResponse(id: request.id, result: .object(["pong": .bool(true), "method": .string(request.method.rawValue)]))
            }
        )
        await serverBox.set(server)
        try await server.start()

        let sockAttrs = try FileManager.default.attributesOfItem(atPath: socketPath)
        let sockPerms = (sockAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        precondition((sockPerms & 0o777) == 0o600, "Expected 0600 socket permissions, got \(String(sockPerms, radix: 8))")

        let client = try StageDockSocketClient(socketPath: socketPath)
        try await client.connect()
        let pingResponse = try await client.send(IPCRequest(id: "ping-1", method: .ping))
        precondition(
            pingResponse.id == "ping-1" &&
            pingResponse.error == nil &&
            pingResponse.result == .object(["pong": .bool(true), "method": .string("ping")]),
            "UnixDomainSocketIPC ping response mismatch"
        )

        let regResponse = try await client.send(IPCRequest(
            id: "reg-1",
            method: .registerModule,
            params: .object(["moduleId": .string("test-mod")])
        ))
        precondition(regResponse.error == nil, "registerModule failed")

        let pushed = await server.sendNotification(
            IPCNotification(method: .actionInvoked, params: .object(["moduleId": .string("test-mod"), "actionId": .string("refresh")])),
            toModule: "test-mod"
        )
        precondition(pushed, "Expected server.sendNotification to succeed")
        let receivedNote = try await client.readNotification()
        precondition(
            receivedNote?.method == .actionInvoked &&
            receivedNote?.params == .object(["moduleId": .string("test-mod"), "actionId": .string("refresh")]),
            "Expected actionInvoked notification on client"
        )

        await client.disconnect()
        try await Task.sleep(nanoseconds: 120_000_000)
        let disconnectedModules = await tracker.snapshot()
        precondition(disconnectedModules.contains("test-mod"), "Expected test-mod disconnect callback")
        await server.stop()

        print("AppleKitVerify: ALL CHECKS PASSED (apps discovered: \(apps.count), socketPerms: 0600, bidirectionalIPC: ok)")
    }
}

private actor ManagedServerBox {
    var server: StageDockSocketServer?
    func set(_ server: StageDockSocketServer) { self.server = server }
}
