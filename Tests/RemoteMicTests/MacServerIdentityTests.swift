import CryptoKit
import Foundation
import Security
import Testing
@testable import RemoteMic

@Suite("Mac server identity")
struct MacServerIdentityTests {
    private enum ReadScript {
        case stored
        case success(Data?)
        case status(OSStatus)
    }

    private struct ProbeState {
        var stored: Data?
        var readScripts: [ReadScript] = []
        var addStatuses: [OSStatus] = []
        var deleteStatuses: [OSStatus] = []
        var readQueries: [[String: Any]] = []
        var addAttributes: [[String: Any]] = []
        var deleteQueries: [[String: Any]] = []
        var logs: [String] = []
    }

    private final class Locked<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Value

        init(_ value: Value) {
            self.value = value
        }

        func withLock<Result>(_ body: (inout Value) -> Result) -> Result {
            lock.lock()
            defer { lock.unlock() }
            return body(&value)
        }
    }

    private static func makeIdentity(
        _ probe: Locked<ProbeState>,
        service: String
    ) -> MacServerIdentity {
        let operations = MacServerIdentity.Operations(
            copyMatching: { query in
                probe.withLock { state in
                    state.readQueries.append(query)
                    guard !state.readScripts.isEmpty else {
                        if let stored = state.stored {
                            return (errSecSuccess, stored)
                        }
                        return (errSecItemNotFound, nil)
                    }
                    switch state.readScripts.removeFirst() {
                    case .stored:
                        if let stored = state.stored {
                            return (errSecSuccess, stored)
                        }
                        return (errSecItemNotFound, nil)
                    case .success(let data):
                        return (errSecSuccess, data)
                    case .status(let status):
                        return (status, nil)
                    }
                }
            },
            add: { attributes in
                probe.withLock { state in
                    state.addAttributes.append(attributes)
                    let status = state.addStatuses.isEmpty
                        ? errSecSuccess
                        : state.addStatuses.removeFirst()
                    if status == errSecSuccess {
                        state.stored = attributes[kSecValueData as String] as? Data
                    }
                    return status
                }
            },
            delete: { query in
                probe.withLock { state in
                    state.deleteQueries.append(query)
                    let status = state.deleteStatuses.isEmpty
                        ? errSecSuccess
                        : state.deleteStatuses.removeFirst()
                    if status == errSecSuccess {
                        state.stored = nil
                    }
                    return status
                }
            }
        )
        return MacServerIdentity(
            service: service,
            operations: operations,
            logger: { line in
                probe.withLock { $0.logs.append(line) }
            }
        )
    }

    @Test func createsPersistsAndCachesFirstKey() {
        let probe = Locked(ProbeState(stored: nil))
        let identity = Self.makeIdentity(
            probe,
            service: "tests.mac-server-identity.create"
        )

        let first = identity.loadOrCreate()
        let second = identity.loadOrCreate()

        #expect(first != nil)
        #expect(first == second)
        #expect(first?.count == 32)
        if let first {
            #expect((try? P256.Signing.PrivateKey(rawRepresentation: first)) != nil)
        }
        probe.withLock { state in
            #expect(state.stored == first)
            #expect(state.readQueries.count == 1)
            #expect(state.addAttributes.count == 1)
            #expect(state.deleteQueries.isEmpty)
            #expect(
                state.readQueries[0][kSecClass as String] as? String
                    == kSecClassGenericPassword as String
            )
            #expect(
                state.readQueries[0][kSecAttrService as String] as? String
                    == "tests.mac-server-identity.create"
            )
            #expect(
                state.readQueries[0][kSecAttrAccount as String] as? String
                    == "nearby-host-identity-v1"
            )
            #expect(
                state.addAttributes[0][kSecAttrAccessible as String] as? String
                    == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String
            )
            let logs = state.logs.joined(separator: "\n")
            #expect(logs.contains("result=created"))
            if let first {
                #expect(!logs.contains(first.base64EncodedString()))
                #expect(
                    !logs.contains(
                        first.map { String(format: "%02x", $0) }.joined()
                    )
                )
            }
        }
    }

    @Test func returnsExistingStoredKeyWithoutWriting() {
        let existing = P256.Signing.PrivateKey().rawRepresentation
        let probe = Locked(ProbeState(stored: existing))
        let identity = Self.makeIdentity(
            probe,
            service: "tests.mac-server-identity.existing"
        )

        #expect(identity.loadOrCreate() == existing)
        #expect(identity.loadOrCreate() == existing)
        probe.withLock { state in
            #expect(state.readQueries.count == 1)
            #expect(state.addAttributes.isEmpty)
            #expect(state.logs.joined().contains("result=loaded"))
        }
    }

    @Test func duplicateAddRecoversPersistedKeyFromRecheck() {
        let existing = P256.Signing.PrivateKey().rawRepresentation
        var state = ProbeState(stored: existing)
        state.readScripts = [
            .status(errSecItemNotFound),
            .success(existing),
        ]
        state.addStatuses = [errSecDuplicateItem]
        let probe = Locked(state)
        let identity = Self.makeIdentity(
            probe,
            service: "tests.mac-server-identity.duplicate"
        )

        #expect(identity.loadOrCreate() == existing)
        probe.withLock { state in
            #expect(state.readQueries.count == 2)
            #expect(state.addAttributes.count == 1)
            #expect(state.deleteQueries.isEmpty)
            #expect(state.logs.joined().contains("result=recovered_existing"))
        }
    }

    @Test func corruptStoredKeyIsDeletedBeforeReplacement() {
        let invalid = Data([0x01, 0x02, 0x03])
        let probe = Locked(ProbeState(stored: invalid))
        let identity = Self.makeIdentity(
            probe,
            service: "tests.mac-server-identity.corrupt"
        )

        let created = identity.loadOrCreate()

        #expect(created != invalid)
        #expect(created?.count == 32)
        probe.withLock { state in
            #expect(state.deleteQueries.count == 1)
            #expect(state.addAttributes.count == 1)
            #expect(state.stored == created)
            let logs = state.logs.joined(separator: "\n")
            #expect(logs.contains("result=invalid_key"))
            #expect(logs.contains("result=deleted_invalid_key"))
        }
    }

    @Test func successWithoutDataIsTreatedAsCorrupt() {
        var state = ProbeState(stored: nil)
        state.readScripts = [.success(nil)]
        let probe = Locked(state)
        let identity = Self.makeIdentity(
            probe,
            service: "tests.mac-server-identity.missing-data"
        )

        #expect(identity.loadOrCreate() != nil)
        probe.withLock { state in
            #expect(state.deleteQueries.count == 1)
            #expect(state.addAttributes.count == 1)
        }
    }

    @Test func deleteFailureFailsClosedWithoutCreatingReplacement() {
        let probe = Locked(ProbeState(stored: Data([0x04, 0x05])))
        let identity = Self.makeIdentity(
            probe,
            service: "tests.mac-server-identity.delete-failed"
        )
        // Fail the delete operation itself.
        probe.withLock { $0.deleteStatuses = [errSecAuthFailed] }

        #expect(identity.loadOrCreate() == nil)
        probe.withLock { state in
            #expect(state.deleteQueries.count == 1)
            #expect(state.addAttributes.isEmpty)
            let logs = state.logs.joined(separator: "\n")
            #expect(logs.contains("stage=delete"))
            #expect(logs.contains("error_code=\(errSecAuthFailed)"))
        }
    }

    @Test func readFailureFailsClosedAndCanRecoverLater() {
        let existing = P256.Signing.PrivateKey().rawRepresentation
        var state = ProbeState(stored: existing)
        state.readScripts = [
            .status(errSecInteractionNotAllowed),
            .success(existing),
        ]
        let probe = Locked(state)
        let identity = Self.makeIdentity(
            probe,
            service: "tests.mac-server-identity.read-retry"
        )

        #expect(identity.loadOrCreate() == nil)
        #expect(identity.loadOrCreate() == existing)
        probe.withLock { state in
            #expect(state.addAttributes.isEmpty)
            #expect(state.readQueries.count == 2)
            #expect(
                state.logs.joined().contains(
                    "error_code=\(errSecInteractionNotAllowed)"
                )
            )
        }
    }

    @Test func addFailureFailsClosedAndDoesNotPoisonCache() {
        var state = ProbeState(stored: nil)
        state.addStatuses = [errSecAuthFailed, errSecSuccess]
        let probe = Locked(state)
        let identity = Self.makeIdentity(
            probe,
            service: "tests.mac-server-identity.add-retry"
        )

        #expect(identity.loadOrCreate() == nil)
        let created = identity.loadOrCreate()
        #expect(created?.count == 32)
        probe.withLock { state in
            #expect(state.addAttributes.count == 2)
            #expect(state.stored == created)
            #expect(state.logs.joined().contains("stage=create"))
        }
    }

    @Test func corruptDuplicateIsDeletedAndRetriedOnce() {
        var state = ProbeState(stored: nil)
        state.readScripts = [
            .status(errSecItemNotFound),
            .success(Data([0xff])),
        ]
        state.addStatuses = [errSecDuplicateItem, errSecSuccess]
        let probe = Locked(state)
        let identity = Self.makeIdentity(
            probe,
            service: "tests.mac-server-identity.corrupt-duplicate"
        )

        let created = identity.loadOrCreate()

        #expect(created?.count == 32)
        probe.withLock { state in
            #expect(state.deleteQueries.count == 1)
            #expect(state.addAttributes.count == 2)
            #expect(state.stored == created)
        }
    }

    @Test func concurrentFirstLoadsCreateOnlyOneKey() {
        let probe = Locked(ProbeState(stored: nil))
        let identity = Self.makeIdentity(
            probe,
            service: "tests.mac-server-identity.concurrent"
        )
        let results = Locked<[Data?]>([])

        DispatchQueue.concurrentPerform(iterations: 32) { _ in
            let raw = identity.loadOrCreate()
            results.withLock { $0.append(raw) }
        }

        let values = results.withLock { $0 }
        #expect(values.count == 32)
        #expect(values.allSatisfy { $0 != nil })
        #expect(Set(values.compactMap { $0 }).count == 1)
        probe.withLock { state in
            #expect(state.readQueries.count == 1)
            #expect(state.addAttributes.count == 1)
        }
    }
}
