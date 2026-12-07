import Foundation

/// `UserDefaults` backed by an in-process store.
///
/// Use this for short-lived staging, screenshot, and test suites. Real
/// `UserDefaults(suiteName:)` domains are flushed by cfprefsd when the process
/// exits; repeated short-lived suites can leave plist files behind and exhaust
/// cfprefsd's file descriptors.
class InMemoryUserDefaults: UserDefaults {
    private static let lock = NSRecursiveLock()
    private static var stores: [String: [String: Any]] = [:]

    private let suite: String

    override init?(suiteName: String?) {
        guard let suiteName else { return nil }
        suite = suiteName
        // Do not call `super.init(suiteName:)`: that is the operation that
        // registers a real preference domain with cfprefsd.
        super.init(suiteName: nil)
        Self.withLock {
            if Self.stores[suiteName] == nil {
                Self.stores[suiteName] = [:]
            }
        }
    }

    override func object(forKey defaultName: String) -> Any? {
        Self.withLock { Self.stores[suite]?[defaultName] }
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        Self.withLock {
            guard let value else {
                Self.stores[suite]?.removeValue(forKey: defaultName)
                return
            }
            Self.stores[suite, default: [:]][defaultName] = value
        }
    }

    override func removeObject(forKey defaultName: String) {
        Self.withLock {
            Self.stores[suite]?.removeValue(forKey: defaultName)
        }
    }

    override func string(forKey defaultName: String) -> String? {
        object(forKey: defaultName) as? String
    }

    override func stringArray(forKey defaultName: String) -> [String]? {
        object(forKey: defaultName) as? [String]
    }

    override func data(forKey defaultName: String) -> Data? {
        object(forKey: defaultName) as? Data
    }

    override func integer(forKey defaultName: String) -> Int {
        (object(forKey: defaultName) as? NSNumber)?.intValue ?? 0
    }

    override func bool(forKey defaultName: String) -> Bool {
        (object(forKey: defaultName) as? NSNumber)?.boolValue ?? false
    }

    override func double(forKey defaultName: String) -> Double {
        (object(forKey: defaultName) as? NSNumber)?.doubleValue ?? 0
    }

    override func float(forKey defaultName: String) -> Float {
        (object(forKey: defaultName) as? NSNumber)?.floatValue ?? 0
    }

    override func dictionary(forKey defaultName: String) -> [String: Any]? {
        object(forKey: defaultName) as? [String: Any]
    }

    override func array(forKey defaultName: String) -> [Any]? {
        object(forKey: defaultName) as? [Any]
    }

    override func dictionaryRepresentation() -> [String: Any] {
        Self.withLock { Self.stores[suite] ?? [:] }
    }

    override func synchronize() -> Bool {
        true
    }

    override func persistentDomain(forName domainName: String) -> [String: Any]? {
        Self.withLock { Self.stores[domainName] }
    }

    override func setPersistentDomain(_ domain: [String: Any], forName domainName: String) {
        Self.withLock {
            Self.stores[domainName] = domain
        }
    }

    override func removePersistentDomain(forName domainName: String) {
        Self.removeStore(for: domainName)
    }

    static func removeStore(for suiteName: String) {
        withLock {
            stores.removeValue(forKey: suiteName)
        }
    }

    @discardableResult
    private static func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }
}
