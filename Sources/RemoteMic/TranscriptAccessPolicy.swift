import CryptoKit
import Foundation

/// Local policy for Reflections. The feature is off unless the user enables it and
/// explicitly allows at least one application.
struct TranscriptAccessPolicy: Equatable {
    private static let digestSalt = "309a5fdfdc0f20fe75f0265bc131bf9832d8720b5fd5ac14b4e58a93eca2065e"
    private static let digestValues: Set<String> = [
        "11e21478a3054895d17d2d2792dab9f7402f5dbdcfa5e675a1fd70c4a36a78df",
        "3b166e838b54f8dba03fe9f74afcc0665e3c844ba3dd447e5779de53c31605a2",
        "0959fc21e75e1de72de7c4c2ee16ac32be59ddb5339eaf3ffc7326d71bd9dfa7",
        "eb6793a22629a1c543e0aa22778615440daafb83ee6445e2a56fbd3c6f96cd58",
        "926f59e0480d1fd23d12a2e21cd314e27bb950801f74e370eeb29b956f0da06d",
        "2c4ce2c1f5ea91252771b9593b04d07a2412110818ea93331180393bd06dd879",
        "db771b3851d6780e39067a7e61c8d955478234138549f7fe04aae9746f3728b6",
    ]
    private static let digestLengths: Set<Int> = [2, 6, 7, 9]
    private static let digestCache = NSCache<NSString, NSNumber>()

    let isEnabled: Bool
    let isRecordingEnabled: Bool
    let allowedBundleIdentifiers: Set<String>

    static func isExcluded(bundleIdentifier: String) -> Bool {
        let normalized = normalizedIdentifier(bundleIdentifier)
        guard !normalized.isEmpty else { return true }
        let key = normalized as NSString
        if let cached = digestCache.object(forKey: key) {
            return cached.boolValue
        }
        let result = isExcluded(
            normalizedIdentifier: normalized,
            digests: digestValues,
            lengths: digestLengths,
            salt: digestSalt
        )
        digestCache.setObject(NSNumber(value: result), forKey: key)
        return result
    }

    static func isExcluded(
        bundleIdentifier: String,
        digests: Set<String>,
        lengths: Set<Int>,
        salt: String
    ) -> Bool {
        let normalized = normalizedIdentifier(bundleIdentifier)
        guard !normalized.isEmpty else { return true }
        return isExcluded(
            normalizedIdentifier: normalized,
            digests: digests,
            lengths: lengths,
            salt: salt
        )
    }

    private static func isExcluded(
        normalizedIdentifier: String,
        digests: Set<String>,
        lengths: Set<Int>,
        salt: String
    ) -> Bool {
        guard !digests.isEmpty else { return false }
        let characters = Array(normalizedIdentifier)
        for length in lengths where length > 0 && length <= characters.count {
            for start in 0...(characters.count - length) {
                let candidate = String(characters[start..<(start + length)])
                if digests.contains(digest(candidate, salt: salt)) {
                    return true
                }
            }
        }
        return false
    }

    private static func normalizedIdentifier(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func digest(_ value: String, salt: String) -> String {
        let data = Data((salt + ":" + value).utf8)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func isAllowed(bundleIdentifier: String) -> Bool {
        guard isEnabled else { return false }
        let identifier = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !identifier.isEmpty,
              allowedBundleIdentifiers.contains(identifier)
        else { return false }
        return !Self.isExcluded(bundleIdentifier: identifier)
    }

    func canRecord(bundleIdentifier: String) -> Bool {
        isRecordingEnabled && isAllowed(bundleIdentifier: bundleIdentifier)
    }

    static func sanitizedAllowedBundleIdentifiers(_ identifiers: [String]) -> [String] {
        var seen = Set<String>()
        return identifiers.compactMap { rawIdentifier in
            let identifier = rawIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !identifier.isEmpty,
                  identifier.count <= 500,
                  !isExcluded(bundleIdentifier: identifier),
                  seen.insert(identifier).inserted
            else { return nil }
            return identifier
        }
        .sorted()
    }
}
