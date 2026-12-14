import Foundation

/// Local policy for Reflections. The feature is off unless the user enables it and
/// explicitly allows at least one application.
struct TranscriptAccessPolicy: Equatable {
    /// Internal Bundle ID substring denylist. Keep this empty until a concrete product
    /// decision requires a restricted application. Matching is case-insensitive.
    static let blockedBundleIDSubstrings: [String] = []

    let isEnabled: Bool
    let isRecordingEnabled: Bool
    let allowedBundleIdentifiers: Set<String>

    static func isBlocked(
        bundleIdentifier: String,
        blockedSubstrings: [String] = blockedBundleIDSubstrings
    ) -> Bool {
        let normalized = bundleIdentifier
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !normalized.isEmpty else { return true }
        return blockedSubstrings.contains { substring in
            let value = substring
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            return !value.isEmpty && normalized.contains(value)
        }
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
