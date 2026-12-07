import Foundation
import Testing

@Suite("Test preference isolation")
struct TestUserDefaultsTests {
    @Test func suitesNeverCreateOnDiskPreferences() throws {
        let suite = "RemoteMicTests.TestUserDefaults.isolation.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { TestUserDefaults.cleanupForTesting(suite) }

        defaults.set("value", forKey: "key")

        #expect(defaults.string(forKey: "key") == "value")
        #expect(!FileManager.default.fileExists(atPath: plistURL(for: suite).path))
    }

    @Test func sameSuiteNameSharesValuesWithinTheTestProcess() throws {
        let suite = "RemoteMicTests.TestUserDefaults.shared.\(UUID().uuidString)"
        defer { TestUserDefaults.cleanupForTesting(suite) }

        let first = try #require(TestUserDefaults(suiteName: suite))
        first.set("value", forKey: "key")

        let second = try #require(TestUserDefaults(suiteName: suite))
        #expect(second.string(forKey: "key") == "value")

        second.removePersistentDomain(forName: suite)

        let third = try #require(TestUserDefaults(suiteName: suite))
        #expect(third.object(forKey: "key") == nil)
    }

    @Test func cleanupForTestingRemovesTheWholeSuite() throws {
        let suite = "RemoteMicTests.TestUserDefaults.cleanup.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defaults.set("value", forKey: "key")

        TestUserDefaults.cleanupForTesting(suite)

        let reopened = try #require(TestUserDefaults(suiteName: suite))
        #expect(reopened.object(forKey: "key") == nil)
        #expect(!FileManager.default.fileExists(atPath: plistURL(for: suite).path))
        TestUserDefaults.cleanupForTesting(suite)
    }

    @Test func testSourcesNeverCreateRealPreferenceSuites() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let directories = [
            root.appendingPathComponent("Tests/RemoteMicTests", isDirectory: true),
            root.appendingPathComponent("Tests/SelfTest", isDirectory: true),
        ]
        let directSuitePattern = #"(?<![A-Za-z0-9_])UserDefaults\(suiteName:"#
        for directory in directories {
            let files = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil
            )
            for file in files where file.pathExtension == "swift" {
                guard file.lastPathComponent != "TestUserDefaults.swift" else { continue }
                let source = try String(contentsOf: file, encoding: .utf8)
                #expect(
                    source.range(of: directSuitePattern, options: .regularExpression) == nil,
                    "\(file.lastPathComponent) 必须使用 TestUserDefaults，不能创建真实偏好域"
                )
            }
        }
        let stagingFiles = [
            "Sources/RemoteMic/OnboardingScreenshotRenderer.swift",
            "Sources/RemoteMic/SettingsScreenshotRenderer.swift",
            "Sources/RemoteMic/ActionFeedbackScreenshotRenderer.swift",
            "Sources/RemoteMic/AgentConfigurationCommand.swift",
        ]
        for relativePath in stagingFiles {
            let source = try String(
                contentsOf: root.appendingPathComponent(relativePath),
                encoding: .utf8
            )
            #expect(
                source.range(of: directSuitePattern, options: .regularExpression) == nil,
                "\(relativePath) 必须使用 InMemoryUserDefaults，不能创建真实偏好域"
            )
        }
    }

    private func plistURL(for suite: String) -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/\(suite).plist")
    }
}
