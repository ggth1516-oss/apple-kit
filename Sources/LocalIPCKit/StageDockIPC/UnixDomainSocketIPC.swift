import Darwin
import Foundation

public enum StageDockIPCError: Error, Sendable, CustomStringConvertible {
    case pathTooLong(length: Int, max: Int)
    case posixError(operation: String, errno: Int32)
    case invalidState(String)
    case connectionClosed
    case frameTooLarge

    public var description: String {
        switch self {
        case let .pathTooLong(length, max):
            "Socket path UTF-8 length \(length) exceeds sockaddr_un.sun_path limit (< \(max))"
        case let .posixError(operation, code):
            "\(operation) failed with errno \(code) (\(String(cString: strerror(code))))"
        case let .invalidState(message):
            "Invalid IPC state: \(message)"
        case .connectionClosed:
            "Unix domain socket connection closed"
        case .frameTooLarge:
            "IPC frame exceeded maximum size"
        }
    }
}

private func validateSocketPath(_ path: String) throws -> String {
    let expanded = NSString(string: path).expandingTildeInPath
    let byteCount = expanded.utf8.count
    guard byteCount > 0, byteCount < 104 else {
        throw StageDockIPCError.pathTooLong(length: byteCount, max: 104)
    }
    return expanded
}

private func makeUnixSockAddr(_ path: String) -> sockaddr_un {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    withUnsafeMutableBytes(of: &addr.sun_path) { dest in
        dest.copyBytes(from: bytes)
    }
    return addr
}

private func writeAll(fd: Int32, data: Data) throws {
    try data.withUnsafeBytes { rawBuffer in
        guard let base = rawBuffer.baseAddress else { return }
        var written = 0
        while written < rawBuffer.count {
            let n = Darwin.write(fd, base.advanced(by: written), rawBuffer.count - written)
            if n > 0 {
                written += n
            } else if n < 0 && (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK) {
                var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                _ = Darwin.poll(&pfd, 1, 100)
            } else {
                throw StageDockIPCError.posixError(operation: "write", errno: errno)
            }
        }
    }
}

private func readLine(fd: Int32, buffer: inout Data, maxBytes: Int) throws -> Data? {
    var chunk = [UInt8](repeating: 0, count: 4096)
    while true {
        if let newlineIndex = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<newlineIndex)
            buffer.removeSubrange(buffer.startIndex...newlineIndex)
            return line
        }
        if buffer.count > maxBytes {
            throw StageDockIPCError.frameTooLarge
        }

        let n = Darwin.read(fd, &chunk, chunk.count)
        if n > 0 {
            buffer.append(contentsOf: chunk[0..<n])
        } else if n == 0 {
            if buffer.isEmpty {
                return nil
            }
            let trailing = buffer
            buffer.removeAll()
            return trailing
        } else if errno == EINTR {
            continue
        } else if errno == EAGAIN || errno == EWOULDBLOCK {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = Darwin.poll(&pfd, 1, 100)
            if ready < 0 && errno != EINTR {
                throw StageDockIPCError.posixError(operation: "poll", errno: errno)
            }
        } else {
            throw StageDockIPCError.posixError(operation: "read", errno: errno)
        }
    }
}

// MARK: - Unix Domain Socket Server

public actor StageDockSocketServer {
    public let socketPath: String
    public let maxMessageSize: Int

    private let contextualHandler: @Sendable (UUID, IPCRequest) async -> IPCResponse
    private let onClientDisconnected: (@Sendable (Set<String>) async -> Void)?
    private let listenerState = ListenerState()
    private var acceptTask: Task<Void, Never>?
    private var clientTasks: [UUID: Task<Void, Never>] = [:]
    private var clientConnections: [UUID: ClientConnection] = [:]
    private var moduleToClient: [String: UUID] = [:]
    private var clientToModules: [UUID: Set<String>] = [:]
    public private(set) var isRunning = false

    private final class ClientConnection: @unchecked Sendable {
        let fd: Int32
        private let writeLock = NSLock()
        private var isClosed = false

        init(fd: Int32) {
            self.fd = fd
        }

        func writeLine(_ data: Data) throws {
            try writeLock.withLock {
                guard !isClosed else {
                    throw StageDockIPCError.connectionClosed
                }
                try writeAll(fd: fd, data: data)
            }
        }

        func close() {
            writeLock.withLock {
                guard !isClosed else { return }
                isClosed = true
                Darwin.close(fd)
            }
        }
    }

    private final class ListenerState: @unchecked Sendable {
        let wakeReadFD: Int32
        private let wakeWriteFD: Int32
        private let lock = NSLock()
        private var listenFD: Int32 = -1

        init() {
            var pair: [Int32] = [-1, -1]
            guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else {
                fatalError("StageDockSocketServer: socketpair failed with errno \(errno)")
            }
            for fd in pair {
                _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK)
            }
            wakeReadFD = pair[0]
            wakeWriteFD = pair[1]
        }

        deinit {
            Darwin.close(wakeReadFD)
            Darwin.close(wakeWriteFD)
        }

        func install(_ fd: Int32) {
            lock.withLock { listenFD = fd }
        }

        func listenDescriptor() -> Int32 {
            lock.withLock { listenFD }
        }

        func drainWake() {
            var sink: [UInt8] = [0, 0, 0, 0]
            while Darwin.read(wakeReadFD, &sink, sink.count) > 0 {}
        }

        @discardableResult
        func closeListenerAndWake() -> Bool {
            let doomed: Int32 = lock.withLock {
                let fd = listenFD
                listenFD = -1
                return fd
            }
            guard doomed >= 0 else { return false }
            Darwin.close(doomed)
            var byte: UInt8 = 1
            _ = Darwin.write(wakeWriteFD, &byte, 1)
            return true
        }
    }

    public static func defaultSocketPath() -> String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/StageDock/ipc.sock")
            .path
    }

    public init(
        socketPath: String = StageDockSocketServer.defaultSocketPath(),
        maxMessageSize: Int = 1 << 20,
        handler: @escaping @Sendable (IPCRequest) async -> IPCResponse
    ) throws {
        self.socketPath = try validateSocketPath(socketPath)
        self.maxMessageSize = maxMessageSize
        self.contextualHandler = { _, request in
            await handler(request)
        }
        self.onClientDisconnected = nil
    }

    public init(
        socketPath: String = StageDockSocketServer.defaultSocketPath(),
        maxMessageSize: Int = 1 << 20,
        onClientDisconnected: (@Sendable (Set<String>) async -> Void)? = nil,
        contextualHandler: @escaping @Sendable (UUID, IPCRequest) async -> IPCResponse
    ) throws {
        self.socketPath = try validateSocketPath(socketPath)
        self.maxMessageSize = maxMessageSize
        self.onClientDisconnected = onClientDisconnected
        self.contextualHandler = contextualHandler
    }

    public func start() throws {
        guard !isRunning else { return }

        _ = signal(SIGPIPE, SIG_IGN)

        let parentURL = URL(fileURLWithPath: socketPath).deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: parentURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        unlink(socketPath)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw StageDockIPCError.posixError(operation: "socket", errno: errno)
        }

        let flags = fcntl(fd, F_GETFL, 0)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
            let code = errno
            Darwin.close(fd)
            throw StageDockIPCError.posixError(operation: "fcntl(O_NONBLOCK)", errno: code)
        }

        var addr = makeUnixSockAddr(socketPath)
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            let code = errno
            Darwin.close(fd)
            throw StageDockIPCError.posixError(operation: "bind", errno: code)
        }

        guard Darwin.chmod(socketPath, 0o600) == 0 else {
            let code = errno
            Darwin.close(fd)
            unlink(socketPath)
            throw StageDockIPCError.posixError(operation: "chmod", errno: code)
        }

        guard Darwin.listen(fd, 16) == 0 else {
            let code = errno
            Darwin.close(fd)
            unlink(socketPath)
            throw StageDockIPCError.posixError(operation: "listen", errno: code)
        }

        listenerState.drainWake()
        listenerState.install(fd)
        isRunning = true

        let state = listenerState
        acceptTask = Task.detached { [weak self] in
            while !Task.isCancelled {
                let listenFD = state.listenDescriptor()
                guard listenFD >= 0 else { break }

                var watchers = [
                    pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0),
                    pollfd(fd: state.wakeReadFD, events: Int16(POLLIN), revents: 0)
                ]
                let ready = watchers.withUnsafeMutableBufferPointer { buf in
                    Darwin.poll(buf.baseAddress, nfds_t(buf.count), -1)
                }
                if ready < 0 {
                    if errno == EINTR { continue }
                    break
                }
                if watchers[0].revents & Int16(POLLNVAL) != 0 ||
                    watchers[1].revents & Int16(POLLIN | POLLHUP | POLLERR | POLLNVAL) != 0
                {
                    break
                }
                guard watchers[0].revents & Int16(POLLIN) != 0 else {
                    continue
                }

                while true {
                    let clientFD = Darwin.accept(listenFD, nil, nil)
                    if clientFD < 0 {
                        if errno == EAGAIN || errno == EWOULDBLOCK { break }
                        if errno == EINTR { continue }
                        break
                    }
                    var noSigPipe: Int32 = 1
                    _ = setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
                    await self?.spawnClientHandler(fd: clientFD)
                }
            }
        }
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        listenerState.closeListenerAndWake()
        acceptTask?.cancel()
        acceptTask = nil
        for (_, task) in clientTasks {
            task.cancel()
        }
        clientTasks.removeAll()
        for (_, conn) in clientConnections {
            conn.close()
        }
        clientConnections.removeAll()
        moduleToClient.removeAll()
        clientToModules.removeAll()
        unlink(socketPath)
    }

    public func bindModule(_ moduleId: String, toClient clientID: UUID) {
        guard clientConnections[clientID] != nil else { return }
        if let oldClient = moduleToClient[moduleId], oldClient != clientID {
            clientToModules[oldClient]?.remove(moduleId)
        }
        moduleToClient[moduleId] = clientID
        clientToModules[clientID, default: []].insert(moduleId)
    }

    @discardableResult
    public func sendNotification(_ notification: IPCNotification, toModule moduleId: String) -> Bool {
        guard let clientID = moduleToClient[moduleId],
              let conn = clientConnections[clientID]
        else {
            return false
        }
        let encoder = JSONEncoder()
        guard var payload = try? encoder.encode(notification) else {
            return false
        }
        payload.append(0x0A)
        do {
            try conn.writeLine(payload)
            return true
        } catch {
            return false
        }
    }

    private func spawnClientHandler(fd: Int32) {
        let clientID = UUID()
        let maxBytes = maxMessageSize
        let requestHandler = contextualHandler
        let connection = ClientConnection(fd: fd)
        clientConnections[clientID] = connection

        let task = Task.detached { [weak self] in
            let weakServer = self
            defer {
                connection.close()
                Task { await weakServer?.removeClient(id: clientID) }
            }

            let decoder = JSONDecoder()
            let encoder = JSONEncoder()
            var buffer = Data()

            while !Task.isCancelled {
                do {
                    guard let line = try readLine(fd: fd, buffer: &buffer, maxBytes: maxBytes) else {
                        break
                    }
                    if line.isEmpty { continue }

                    let request = try decoder.decode(IPCRequest.self, from: line)
                    let response = await requestHandler(clientID, request)
                    var encoded = try encoder.encode(response)
                    encoded.append(0x0A)
                    try connection.writeLine(encoded)
                } catch {
                    break
                }
            }
        }
        clientTasks[clientID] = task
    }

    private func removeClient(id: UUID) async {
        clientTasks.removeValue(forKey: id)
        clientConnections.removeValue(forKey: id)?.close()
        let boundModules = clientToModules.removeValue(forKey: id) ?? []
        var orphanedModules: Set<String> = []
        for moduleId in boundModules {
            if moduleToClient[moduleId] == id {
                moduleToClient.removeValue(forKey: moduleId)
                orphanedModules.insert(moduleId)
            }
        }
        if !orphanedModules.isEmpty, let onClientDisconnected {
            await onClientDisconnected(orphanedModules)
        }
    }
}

// MARK: - Unix Domain Socket Client

public actor StageDockSocketClient {
    public let socketPath: String
    public let maxMessageSize: Int

    private var fd: Int32 = -1
    private var readBuffer = Data()
    private var pendingNotifications: [IPCNotification] = []
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(
        socketPath: String = StageDockSocketServer.defaultSocketPath(),
        maxMessageSize: Int = 1 << 20
    ) throws {
        self.socketPath = try validateSocketPath(socketPath)
        self.maxMessageSize = maxMessageSize
    }

    public func connect() throws {
        guard fd < 0 else { return }

        let clientFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard clientFD >= 0 else {
            throw StageDockIPCError.posixError(operation: "socket", errno: errno)
        }

        var noSigPipe: Int32 = 1
        _ = setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = makeUnixSockAddr(socketPath)
        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(clientFD, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectResult == 0 else {
            let code = errno
            Darwin.close(clientFD)
            throw StageDockIPCError.posixError(operation: "connect", errno: code)
        }

        self.fd = clientFD
        self.readBuffer.removeAll()
    }

    public func send(_ request: IPCRequest) throws -> IPCResponse {
        guard fd >= 0 else {
            throw StageDockIPCError.invalidState("Client is not connected")
        }

        var payload = try encoder.encode(request)
        payload.append(0x0A)
        try writeAll(fd: fd, data: payload)

        while true {
            guard let line = try readLine(fd: fd, buffer: &readBuffer, maxBytes: maxMessageSize) else {
                throw StageDockIPCError.connectionClosed
            }
            if line.isEmpty { continue }
            if let response = try? decoder.decode(IPCResponse.self, from: line) {
                return response
            }
            if let notification = try? decoder.decode(IPCNotification.self, from: line) {
                pendingNotifications.append(notification)
                continue
            }
            return try decoder.decode(IPCResponse.self, from: line)
        }
    }

    public func readNotification() throws -> IPCNotification? {
        if !pendingNotifications.isEmpty {
            return pendingNotifications.removeFirst()
        }
        guard fd >= 0 else {
            throw StageDockIPCError.invalidState("Client is not connected")
        }
        guard let line = try readLine(fd: fd, buffer: &readBuffer, maxBytes: maxMessageSize) else {
            return nil
        }
        if line.isEmpty { return nil }
        return try decoder.decode(IPCNotification.self, from: line)
    }

    public func drainBufferedNotifications() -> [IPCNotification] {
        let items = pendingNotifications
        pendingNotifications.removeAll()
        return items
    }

    public func disconnect() {
        guard fd >= 0 else { return }
        Darwin.close(fd)
        fd = -1
        readBuffer.removeAll()
        pendingNotifications.removeAll()
    }
}
