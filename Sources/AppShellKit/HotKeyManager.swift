import Carbon
import Foundation

/// Lightweight global hotkey manager backed by Carbon `RegisterEventHotKey`.
/// Zero external dependencies and reliable in CLI SwiftPM builds.
/// For customizable user-facing shortcut recorder UIs, apps may optionally adopt `sindresorhus/KeyboardShortcuts`.
public final class HotKeyManager: @unchecked Sendable {
    public struct Registration: Sendable, Hashable {
        public let id: UInt32
        public let keyCode: UInt32
        public let modifiers: UInt32
    }

    public static let shared = HotKeyManager()

    private let lock = NSLock()
    private var nextID: UInt32 = 1
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var handlers: [UInt32: @Sendable () -> Void] = [:]
    private var eventHandlerRef: EventHandlerRef?

    private static let signature: OSType = 0x414B_484B // 'AKHK'

    private init() {}

    /// Registers a global hotkey. Returns a `Registration` token that can be passed to `unregister(_:)`.
    @discardableResult
    public func register(
        keyCode: UInt32,
        carbonModifiers: UInt32,
        handler: @escaping @Sendable () -> Void
    ) -> Registration? {
        lock.lock()
        defer { lock.unlock() }

        installEventHandlerIfNeeded()

        let id = nextID
        nextID &+= 1
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)

        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )

        guard status == noErr, let validRef = ref else {
            return nil
        }

        hotKeyRefs[id] = validRef
        handlers[id] = handler
        return Registration(id: id, keyCode: keyCode, modifiers: carbonModifiers)
    }

    /// Unregisters a previously registered hotkey.
    public func unregister(_ registration: Registration) {
        lock.lock()
        let ref = hotKeyRefs.removeValue(forKey: registration.id)
        handlers.removeValue(forKey: registration.id)
        lock.unlock()

        if let ref {
            UnregisterEventHotKey(ref)
        }
    }

    /// Unregisters all active hotkeys.
    public func unregisterAll() {
        lock.lock()
        let refs = Array(hotKeyRefs.values)
        hotKeyRefs.removeAll()
        handlers.removeAll()
        lock.unlock()

        for ref in refs {
            UnregisterEventHotKey(ref)
        }
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return OSStatus(eventNotHandledErr) }
                let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr else { return err }
                manager.dispatch(id: hotKeyID.id)
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )
    }

    private func dispatch(id: UInt32) {
        lock.lock()
        let handler = handlers[id]
        lock.unlock()
        handler?()
    }
}
