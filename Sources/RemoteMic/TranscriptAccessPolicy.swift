import CryptoKit
import Foundation

/// Local policy for Reflections. The feature is off unless the user enables it and
/// explicitly allows at least one application.
struct TranscriptAccessPolicy: Equatable {
    /// Internal Bundle ID substring denylist. The source stores only digests so the
    /// keywords are not visible as plaintext. This is obfuscation, not a secret: a
    /// local user can still brute-force low-entropy keywords.
    private static let blockedKeywordDigests: Set<String> = [
        "d5c77f87655091762342b42f1ae54036be88c9ac8bb218885289fd4dc0bd502a",
        "c0910fbffd6cbfc1074b7c300f8d02710d180e17ed15e7df0389498244de3c0d",
        "dc805e85c3e7b7cecf6bfc21fb22a95de7611873feb4c554712d3f5b9ca3e43c",
        "20502a2a68cb9686c1a83c7c7bd0702a9aef1f6da2c61173e1f5de1cf8bd3dee",
        "06ec6290af42a081a7ee66a18c6e479a37dff5b8175e0e677cd6d8f96701779d",
        "5a1d61c921f52cf2dfa9f81b48c7cb1d604c56ac63fe720f6007a5b17f9ee306",
        "46001a755629012db87ae974d38b9aee26b7c9201a077a4a53900970cc09da75",
    ]
    private static let blockedKeywordLengths: Set<Int> = [2, 6, 7, 9]
    private static let blockedCache = NSCache<NSString, NSNumber>()

    let isEnabled: Bool
    let isRecordingEnabled: Bool
    let allowedBundleIdentifiers: Set<String>

    static func isBlocked(bundleIdentifier: String) -> Bool {
        let normalized = normalizedIdentifier(bundleIdentifier)
        guard !normalized.isEmpty else { return true }
        let key = normalized as NSString
        if let cached = blockedCache.object(forKey: key) {
            return cached.boolValue
        }
        let result = isBlocked(
            normalizedIdentifier: normalized,
            keywordDigests: blockedKeywordDigests,
            keywordLengths: blockedKeywordLengths
        )
        blockedCache.setObject(NSNumber(value: result), forKey: key)
        return result
    }

    /// Deterministic matcher used by tests and by the production digest table.
    static func isBlocked(
        bundleIdentifier: String,
        keywordDigests: Set<String>,
        keywordLengths: Set<Int>
    ) -> Bool {
        let normalized = normalizedIdentifier(bundleIdentifier)
        guard !normalized.isEmpty else { return true }
        return isBlocked(
            normalizedIdentifier: normalized,
            keywordDigests: keywordDigests,
            keywordLengths: keywordLengths
        )
    }

    private static func isBlocked(
        normalizedIdentifier: String,
        keywordDigests: Set<String>,
        keywordLengths: Set<Int>
    ) -> Bool {
        guard !keywordDigests.isEmpty else { return false }
        let characters = Array(normalizedIdentifier)
        for length in keywordLengths where length > 0 && length <= characters.count {
            for start in 0...(characters.count - length) {
                let candidate = String(characters[start..<(start + length)])
                if keywordDigests.contains(keywordDigest(candidate)) {
                    return true
                }
            }
        }
        return false
    }

    private static func normalizedIdentifier(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func keywordDigest(_ value: String) -> String {
        let data = Data(("Reflections.BlockedKeyword.v1:" + value).utf8)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func isAllowed(bundleIdentifier: String) -> Bool {
        guard isEnabled else { return false }
        let identifier = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !identifier.isEmpty,
              allowedBundleIdentifiers.contains(identifier)
        else { return false }
        return !Self.isBlocked(bundleIdentifier: identifier)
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
                  !isBlocked(bundleIdentifier: identifier),
                  seen.insert(identifier).inserted
            else { return nil }
            return identifier
        }
        .sorted()
    }
}
