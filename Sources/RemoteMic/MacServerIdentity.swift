import CryptoKit
import Foundation
import Security

final class MacServerIdentity: @unchecked Sendable {
    struct Operations {
        let copyMatching: ([String: Any]) -> (status: OSStatus, data: Data?)
        let add: ([String: Any]) -> OSStatus
        let delete: ([String: Any]) -> OSStatus

        static let live = Operations(
            copyMatching: { query in
                var result: CFTypeRef?
                let status = SecItemCopyMatching(
                    query as CFDictionary,
                    &result
                )
                return (status, result as? Data)
            },
            add: { attributes in
                SecItemAdd(attributes as CFDictionary, nil)
            },
            delete: { query in
                SecItemDelete(query as CFDictionary)
            }
        )
    }

    private enum ReadResult {
        case found(Data)
        case missing
        case invalid
        case failed
    }

    private static let keychainAccount = "nearby-host-identity-v1"

    static let shared = MacServerIdentity()

    private let service: String
    private let operations: Operations
    private let logger: (String) -> Void
    private let lock = NSLock()
    private var cachedRawRepresentation: Data?

    init(
        service: String = Bundle.main.bundleIdentifier ?? "RemoteMicMac",
        operations: Operations = .live,
        logger: @escaping (String) -> Void = {
            AppLogger.shared.write($0)
        }
    ) {
        self.service = service
        self.operations = operations
        self.logger = logger
    }

    static func loadOrCreateRawRepresentation() -> Data? {
        shared.loadOrCreate()
    }

    func loadOrCreate() -> Data? {
        lock.lock()
        defer { lock.unlock() }

        if let cachedRawRepresentation {
            return cachedRawRepresentation
        }

        switch readStoredKey(source: "keychain") {
        case .found(let rawRepresentation):
            cache(rawRepresentation)
            logger(
                "PHONE REMOTE server_identity phase=completed " +
                    "result=loaded source=keychain"
            )
            return rawRepresentation
        case .failed:
            return nil
        case .missing:
            return createStoredKey()
        case .invalid:
            guard deleteInvalidKey(source: "keychain") else {
                return nil
            }
            return createStoredKey()
        }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: Self.keychainAccount,
        ]
    }

    private func readStoredKey(source: String) -> ReadResult {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        let result = operations.copyMatching(query)
        switch result.status {
        case errSecSuccess:
            guard let data = result.data,
                  let rawRepresentation = validatedRawRepresentation(data)
            else {
                logger(
                    "PHONE REMOTE server_identity phase=rejected " +
                        "result=invalid_key source=\(source)"
                )
                return .invalid
            }
            return .found(rawRepresentation)
        case errSecItemNotFound:
            return .missing
        default:
            logger(
                "PHONE REMOTE server_identity phase=failed " +
                    "result=unavailable stage=read source=\(source) " +
                    "error_domain=keychain error_code=\(result.status)"
            )
            return .failed
        }
    }

    private func createStoredKey() -> Data? {
        var remainingAttempts = 2
        while remainingAttempts > 0 {
            remainingAttempts -= 1
            let key = P256.Signing.PrivateKey()
            let rawRepresentation = key.rawRepresentation
            var attributes = baseQuery
            attributes[kSecValueData as String] = rawRepresentation
            attributes[kSecAttrAccessible as String] =
                kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

            let status = operations.add(attributes)
            switch status {
            case errSecSuccess:
                cache(rawRepresentation)
                logger(
                    "PHONE REMOTE server_identity phase=completed " +
                        "result=created source=keychain"
                )
                return rawRepresentation
            case errSecDuplicateItem:
                logger(
                    "PHONE REMOTE server_identity phase=retry " +
                        "result=duplicate_item"
                )
                switch readStoredKey(source: "duplicate_recheck") {
                case .found(let existing):
                    cache(existing)
                    logger(
                        "PHONE REMOTE server_identity phase=completed " +
                            "result=recovered_existing source=keychain"
                    )
                    return existing
                case .invalid:
                    guard deleteInvalidKey(
                        source: "duplicate_recheck"
                    ) else {
                        return nil
                    }
                case .missing, .failed:
                    return nil
                }
            default:
                logger(
                    "PHONE REMOTE server_identity phase=failed " +
                        "result=unavailable stage=create " +
                        "error_domain=keychain error_code=\(status)"
                )
                return nil
            }
        }

        logger(
            "PHONE REMOTE server_identity phase=failed " +
                "result=unavailable stage=create reason=retry_exhausted"
        )
        return nil
    }

    private func deleteInvalidKey(source: String) -> Bool {
        let status = operations.delete(baseQuery)
        switch status {
        case errSecSuccess, errSecItemNotFound:
            logger(
                "PHONE REMOTE server_identity phase=retry " +
                    "result=deleted_invalid_key source=\(source)"
            )
            return true
        default:
            logger(
                "PHONE REMOTE server_identity phase=failed " +
                    "result=unavailable stage=delete source=\(source) " +
                    "error_domain=keychain error_code=\(status)"
            )
            return false
        }
    }

    private func validatedRawRepresentation(_ data: Data) -> Data? {
        guard let key = try? P256.Signing.PrivateKey(
            rawRepresentation: data
        ), key.rawRepresentation == data
        else {
            return nil
        }
        return data
    }

    private func cache(_ rawRepresentation: Data) {
        cachedRawRepresentation = rawRepresentation
    }
}
