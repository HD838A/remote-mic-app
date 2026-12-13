#if canImport(RemoteMic)
@testable import RemoteMic
#endif
import Foundation

/// Test-only `UserDefaults` backed by an in-process store.
///
/// Creating a real `UserDefaults(suiteName:)` makes cfprefsd open a preference
/// domain. cfprefsd flushes those domains when the test process exits, after
/// `removePersistentDomain(forName:)` has already deleted the plist. Thousands
/// of suites therefore leave plist files in `~/Library/Preferences` and exhaust
/// cfprefsd's file descriptors, which makes the real app read its preferences
/// as empty and show first-run onboarding again.
///
/// Tests must not create real preference domains. This class keeps values in
/// memory, keyed by suite name so a later instance with the same suite name can
/// see values written earlier in the same test process. It never touches
/// `~/Library/Preferences`.
final class TestUserDefaults: InMemoryUserDefaults {
    static func cleanupForTesting(_ suiteName: String) {
        removeStore(for: suiteName)
    }
}
