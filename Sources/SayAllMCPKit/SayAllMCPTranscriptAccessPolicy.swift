import Darwin
import Foundation

/// The host app writes this small policy file before any Reflections record can be
/// read. A missing or invalid file fails closed, so the MCP helper returns no history.
public struct SayAllMCPTranscriptAccessPolicy: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 2

    public let schemaVersion: Int
    public let enabled: Bool
    public let allowedBundleIdentifiers: [String]
    /// Application directory keys derived by the host for every allowed Bundle ID.
    /// The helper uses these to skip disallowed day files before decoding them.
    public let allowedApplicationKeys: [String]
    public let blockedBundleIDSubstrings: [String]

    public init(
        schemaVersion: Int = SayAllMCPTranscriptAccessPolicy.currentSchemaVersion,
        enabled: Bool,
        allowedBundleIdentifiers: [String],
        allowedApplicationKeys: [String],
        blockedBundleIDSubstrings: [String]
    ) {
        self.schemaVersion = schemaVersion
        self.enabled = enabled
        self.allowedBundleIdentifiers = allowedBundleIdentifiers
        self.allowedApplicationKeys = allowedApplicationKeys
        self.blockedBundleIDSubstrings = blockedBundleIDSubstrings
    }

    public func isAllowed(bundleIdentifier: String) -> Bool {
        guard enabled else { return false }
        let identifier = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !identifier.isEmpty,
              allowedBundleIdentifiers.contains(identifier)
        else { return false }
        let normalized = identifier.lowercased()
        return !blockedBundleIDSubstrings.contains { substring in
            let value = substring
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            return !value.isEmpty && normalized.contains(value)
        }
    }
}

public enum SayAllMCPTranscriptAccessPolicyStore {
    public static func policyURL(transcriptRoot: URL) -> URL {
        transcriptRoot.appendingPathComponent("policy.json", isDirectory: false)
    }

    public static func load(
        transcriptRoot: URL,
        fileManager: FileManager = .default
    ) -> SayAllMCPTranscriptAccessPolicy? {
        let url = policyURL(transcriptRoot: transcriptRoot)
        guard let status = try? SayAllMCPFileSecurity.fileStatus(at: url),
              status.isRegularFile,
              !status.isSymbolicLink,
              status.size <= 64 * 1024,
              let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
              let policy = try? JSONDecoder().decode(
                  SayAllMCPTranscriptAccessPolicy.self,
                  from: data
              ),
              policy.schemaVersion == SayAllMCPTranscriptAccessPolicy.currentSchemaVersion
        else { return nil }
        return policy
    }

    public static func write(
        _ policy: SayAllMCPTranscriptAccessPolicy,
        transcriptRoot: URL,
        fileManager: FileManager = .default
    ) throws {
        try SayAllMCPFileSecurity.ensurePrivateDirectory(transcriptRoot)
        let url = policyURL(transcriptRoot: transcriptRoot)
        if fileManager.fileExists(atPath: url.path) {
            let status = try SayAllMCPFileSecurity.fileStatus(at: url)
            guard status.isRegularFile, !status.isSymbolicLink else {
                throw SayAllMCPStorageError.invalidPrivatePath
            }
        }
        let data = try JSONEncoder().encode(policy)
        try data.write(to: url, options: [.atomic])
        guard Darwin.chmod(url.path, 0o600) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
