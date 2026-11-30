//
//  AnyJSON.swift
//  Docky
//
//  A Codable JSON value, for payloads whose shape is only known at runtime
//  (Claude structured output, MCP tool arguments, mode files written by an
//  agent).
//

import Foundation

nonisolated enum AnyJSON: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([AnyJSON])
    case object([String: AnyJSON])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([AnyJSON].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: AnyJSON].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }

    /// Bridges from `JSONSerialization` output.
    init(_ any: Any?) {
        switch any {
        case nil, is NSNull: self = .null
        case let value as Bool where CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID(): self = .bool(value)
        case let value as NSNumber: self = .number(value.doubleValue)
        case let value as String: self = .string(value)
        case let value as [Any]: self = .array(value.map(AnyJSON.init))
        case let value as [String: Any]: self = .object(value.mapValues(AnyJSON.init))
        default: self = .string(String(describing: any!))
        }
    }

    /// Bridges to `JSONSerialization` input.
    var foundationValue: Any {
        switch self {
        case .null: return NSNull()
        case let .bool(value): return value
        case let .number(value): return value
        case let .string(value): return value
        case let .array(value): return value.map(\.foundationValue)
        case let .object(value): return value.mapValues(\.foundationValue)
        }
    }

    subscript(key: String) -> AnyJSON? {
        if case let .object(object) = self { return object[key] }
        return nil
    }

    var stringValue: String? {
        if case let .string(value) = self { return value }
        return nil
    }

    var doubleValue: Double? {
        switch self {
        case let .number(value): return value
        case let .string(value): return Double(value)
        default: return nil
        }
    }

    var boolValue: Bool? {
        switch self {
        case let .bool(value): return value
        case let .number(value): return value != 0
        case let .string(value): return ["true", "yes", "1", "on"].contains(value.lowercased())
        default: return nil
        }
    }
}
