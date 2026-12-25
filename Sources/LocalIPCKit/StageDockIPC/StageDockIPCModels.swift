import CoreGraphics
import Foundation

// MARK: - Strict Sendable JSON Value

public enum JSONValue: Codable, Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported JSONValue"
            )
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case let .bool(value):
            try container.encode(value)
        case let .int(value):
            try container.encode(value)
        case let .double(value):
            try container.encode(value)
        case let .string(value):
            try container.encode(value)
        case let .array(value):
            try container.encode(value)
        case let .object(value):
            try container.encode(value)
        }
    }
}

// MARK: - Cross-Language Rect

public struct IPCRect: Codable, Sendable, Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public init(cgRect: CGRect) {
        self.x = Double(cgRect.origin.x)
        self.y = Double(cgRect.origin.y)
        self.width = Double(cgRect.size.width)
        self.height = Double(cgRect.size.height)
    }

    public var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

// MARK: - JSON-RPC 2.0 Envelope

public enum StageDockIPCMethod: String, Codable, Sendable {
    case ping
    case registerModule
    case updateTile
    case presentPopover
    case openCompanion
    case ephemeralTile
    case registerSpotlightItems
    case actionInvoked
}

public struct IPCNotification: Codable, Sendable, Equatable {
    public let jsonrpc: String
    public let method: StageDockIPCMethod
    public let params: JSONValue?

    public init(
        method: StageDockIPCMethod,
        params: JSONValue? = nil
    ) {
        self.jsonrpc = "2.0"
        self.method = method
        self.params = params
    }
}

public struct IPCRequest: Codable, Sendable, Equatable {
    public let jsonrpc: String
    public let id: String
    public let method: StageDockIPCMethod
    public let params: JSONValue?

    public init(
        id: String = UUID().uuidString,
        method: StageDockIPCMethod,
        params: JSONValue? = nil
    ) {
        self.jsonrpc = "2.0"
        self.id = id
        self.method = method
        self.params = params
    }
}

public struct IPCError: Codable, Sendable, Equatable, Error {
    public let code: Int
    public let message: String
    public let data: JSONValue?

    public init(code: Int, message: String, data: JSONValue? = nil) {
        self.code = code
        self.message = message
        self.data = data
    }
}

public struct IPCResponse: Codable, Sendable, Equatable {
    public let jsonrpc: String
    public let id: String
    public let result: JSONValue?
    public let error: IPCError?

    public init(id: String, result: JSONValue? = nil, error: IPCError? = nil) {
        self.jsonrpc = "2.0"
        self.id = id
        self.result = result
        self.error = error
    }
}

// MARK: - Module Contract Primitives

public enum ModuleActivityState: String, Codable, Sendable, Equatable {
    case idle
    case active
    case attention
    case error
}

public struct ModuleTileState: Codable, Sendable, Equatable {
    public let moduleId: String
    public let iconName: String?
    public let iconPath: String?
    public let badgeText: String?
    public let badgeColorHex: String?
    public let activityState: ModuleActivityState
    public let subtitle: String?

    public init(
        moduleId: String,
        iconName: String? = nil,
        iconPath: String? = nil,
        badgeText: String? = nil,
        badgeColorHex: String? = nil,
        activityState: ModuleActivityState = .idle,
        subtitle: String? = nil
    ) {
        self.moduleId = moduleId
        self.iconName = iconName
        self.iconPath = iconPath
        self.badgeText = badgeText
        self.badgeColorHex = badgeColorHex
        self.activityState = activityState
        self.subtitle = subtitle
    }
}

public enum PopoverRow: Codable, Sendable, Equatable {
    case text(String)
    case statusPill(label: String, colorHex: String)
    case actionButton(id: String, title: String)
    case logLines([String])
}

public struct PopoverSection: Codable, Sendable, Equatable {
    public let title: String?
    public let rows: [PopoverRow]

    public init(title: String? = nil, rows: [PopoverRow]) {
        self.title = title
        self.rows = rows
    }
}

public struct DeclarativePopoverModel: Codable, Sendable, Equatable {
    public let title: String
    public let sections: [PopoverSection]

    public init(title: String, sections: [PopoverSection]) {
        self.title = title
        self.sections = sections
    }
}

public struct AnchorHandshakePayload: Codable, Sendable, Equatable {
    public let moduleId: String
    public let anchorRect: IPCRect
    public let displayUUID: String
    public let edge: String

    public init(moduleId: String, anchorRect: IPCRect, displayUUID: String, edge: String) {
        self.moduleId = moduleId
        self.anchorRect = anchorRect
        self.displayUUID = displayUUID
        self.edge = edge
    }
}

public struct SpotlightItem: Codable, Sendable, Equatable {
    public let id: String
    public let moduleId: String
    public let title: String
    public let subtitle: String?
    public let iconName: String?
    public let actionCommand: String

    public init(
        id: String,
        moduleId: String,
        title: String,
        subtitle: String? = nil,
        iconName: String? = nil,
        actionCommand: String
    ) {
        self.id = id
        self.moduleId = moduleId
        self.title = title
        self.subtitle = subtitle
        self.iconName = iconName
        self.actionCommand = actionCommand
    }
}

// MARK: - Distribution Metadata

public enum ModuleKind: String, Codable, Sendable, Equatable {
    case lightweight
    case companion
}

public struct HomebrewDependencySpec: Codable, Sendable, Equatable {
    public let formula: String
    public let binaryName: String

    public init(formula: String, binaryName: String) {
        self.formula = formula
        self.binaryName = binaryName
    }
}

public struct ModuleManifest: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let version: String
    public let kind: ModuleKind
    public let executable: String
    public let sha256: String
    public let homebrewDependencies: [HomebrewDependencySpec]

    public init(
        id: String,
        name: String,
        version: String,
        kind: ModuleKind,
        executable: String,
        sha256: String,
        homebrewDependencies: [HomebrewDependencySpec] = []
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.kind = kind
        self.executable = executable
        self.sha256 = sha256
        self.homebrewDependencies = homebrewDependencies
    }
}
