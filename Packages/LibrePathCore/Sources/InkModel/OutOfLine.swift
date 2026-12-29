/// Keeps a value few elements have outside of them. Groups nest deeply, and every step down
/// needs room for whole elements on the stack.
@propertyWrapper
public struct OutOfLine<Value: Hashable & Sendable & Codable>: Hashable, Sendable, Codable {
    private indirect enum Storage: Hashable, Sendable {
        case none
        case some(Value)
    }

    private var storage: Storage

    public init(wrappedValue: Value?) {
        storage = wrappedValue.map(Storage.some) ?? .none
    }

    public var wrappedValue: Value? {
        get { if case .some(let value) = storage { value } else { nil } }
        set { storage = newValue.map(Storage.some) ?? .none }
    }

    public init(from decoder: any Decoder) throws {
        self.init(wrappedValue: try decoder.singleValueContainer().decode(Value.self))
    }

    public func encode(to encoder: any Encoder) throws {
        try wrappedValue?.encode(to: encoder)
    }
}

/// Files leave the value out where there is none, as with any other optional.
extension KeyedDecodingContainer {
    public func decode<Value>(_ type: OutOfLine<Value>.Type, forKey key: Key) throws -> OutOfLine<Value> {
        OutOfLine(wrappedValue: try decodeIfPresent(Value.self, forKey: key))
    }
}

extension KeyedEncodingContainer {
    public mutating func encode<Value>(_ value: OutOfLine<Value>, forKey key: Key) throws {
        try encodeIfPresent(value.wrappedValue, forKey: key)
    }
}
