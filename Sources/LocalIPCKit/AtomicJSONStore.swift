import Foundation

/// Safe atomic JSON persistence (`write temp + fsync + replace`, mode `0600`)
/// stored under `~/Library/Application Support/<appName>/`.
public final class AtomicJSONStore<T: Codable>: @unchecked Sendable {
    public let fileURL: URL

    private let lock = NSLock()
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(appName: String, fileName: String, baseDirectory: URL? = nil) {
        let appSupport = baseDirectory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        self.fileURL = appSupport
            .appendingPathComponent(appName, isDirectory: true)
            .appendingPathComponent(fileName)

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    /// Loads and decodes the JSON file, or returns `nil` if the file does not exist.
    public func load() throws -> T? {
        lock.lock()
        defer { lock.unlock() }

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }
        let data = try Data(contentsOf: fileURL)
        return try decoder.decode(T.self, from: data)
    }

    /// Atomically writes `value` to disk (temp file + `fsync` + `0600` permissions + `replaceItemAt`).
    public func save(_ value: T) throws {
        lock.lock()
        defer { lock.unlock() }

        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let data = try encoder.encode(value)
        let tempURL = dir.appendingPathComponent(".\(fileURL.lastPathComponent).tmp.\(UUID().uuidString)")

        fm.createFile(atPath: tempURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        let handle = try FileHandle(forWritingTo: tempURL)
        do {
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
        } catch {
            try? handle.close()
            try? fm.removeItem(at: tempURL)
            throw error
        }

        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)
        _ = try fm.replaceItemAt(fileURL, withItemAt: tempURL, backupItemName: nil, options: [.usingNewMetadataOnly])
    }

    /// Deletes the persisted JSON file if present.
    public func delete() throws {
        lock.lock()
        defer { lock.unlock() }

        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
    }
}
