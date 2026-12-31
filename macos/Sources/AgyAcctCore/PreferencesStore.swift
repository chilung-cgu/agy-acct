import Foundation

public protocol PreferencesStore: AnyObject, Sendable {
    func string(forKey key: String) -> String?
    func bool(forKey key: String) -> Bool
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
}

public final class UserDefaultsPreferencesStore: PreferencesStore, @unchecked Sendable {
    private let defaults: UserDefaults

    public init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func string(forKey key: String) -> String? {
        defaults.string(forKey: key)
    }

    public func bool(forKey key: String) -> Bool {
        defaults.bool(forKey: key)
    }

    public func object(forKey key: String) -> Any? {
        defaults.object(forKey: key)
    }

    public func set(_ value: Any?, forKey key: String) {
        defaults.set(value, forKey: key)
    }
}

/// Pure in-memory store for unit tests so tests never write plist files to `~/Library/Preferences/`.
public final class InMemoryPreferencesStore: PreferencesStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Any]

    public init(initial: [String: Any] = [:]) {
        self.storage = initial
    }

    public func string(forKey key: String) -> String? {
        lock.withLock { storage[key] as? String }
    }

    public func bool(forKey key: String) -> Bool {
        lock.withLock {
            if let b = storage[key] as? Bool { return b }
            if let n = storage[key] as? NSNumber { return n.boolValue }
            return false
        }
    }

    public func object(forKey key: String) -> Any? {
        lock.withLock { storage[key] }
    }

    public func set(_ value: Any?, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        if let value {
            storage[key] = value
        } else {
            storage.removeValue(forKey: key)
        }
    }
}
