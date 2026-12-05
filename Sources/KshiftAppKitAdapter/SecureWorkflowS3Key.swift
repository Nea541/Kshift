#if os(macOS)
import CryptoKit
import Foundation
import KshiftPresentation
import LocalAuthentication
import Security

/// Production-only OS boundary: the key never leaves Secure Enclave. Every
/// signature uses a new authentication context and the enrolled biometric set.
public struct SecureWorkflowS3Key: WorkflowS3Key {
    private let authority: String
    public init(authority: String) { self.authority = authority }

    private func tag(_ project: String) -> Data {
        Data("com.wyz541.kshift.s3.".utf8) + Data(SHA256.hash(data: Data((authority + "|" + project).utf8)))
    }

    private func lookup(project: String, context: LAContext) -> (OSStatus, SecKey?) {
        let lookup: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecAttrApplicationTag as String: tag(project),
            kSecUseDataProtectionKeychain as String: true,
            kSecUseAuthenticationContext as String: context,
            kSecReturnRef as String: true,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        guard status == errSecSuccess, let result, CFGetTypeID(result) == SecKeyGetTypeID() else {
            return (status, nil)
        }
        let key = result as! SecKey
        let attributes = SecKeyCopyAttributes(key) as? [String: Any]
        guard attributes?[kSecAttrTokenID as String] as? String == kSecAttrTokenIDSecureEnclave as String else {
            return (errSecAuthFailed, nil)
        }
        return (status, key)
    }

    public func publicEnrollment(project: String, createIfMissing: Bool) async throws -> WorkflowS3Enrollment {
        try await Task.detached {
            let context = LAContext()
            context.interactionNotAllowed = true
            defer { context.invalidate() }
            let (status, existing) = lookup(project: project, context: context)
            let key: SecKey
            if let existing { key = existing }
            else {
                guard status == errSecItemNotFound, createIfMissing,
                      LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil),
                      let control = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                          [.privateKeyUsage, .biometryCurrentSet], nil) else { throw WorkflowS3Error.keyUnavailable }
                let attributes: [String: Any] = [
                    kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
                    kSecAttrKeySizeInBits as String: 256,
                    kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
                    kSecUseDataProtectionKeychain as String: true,
                    kSecPrivateKeyAttrs as String: [
                        kSecAttrIsPermanent as String: true,
                        kSecAttrApplicationTag as String: tag(project),
                        kSecAttrAccessControl as String: control,
                    ],
                ]
                guard let generated = SecKeyCreateRandomKey(attributes as CFDictionary, nil) else {
                    throw WorkflowS3Error.keyUnavailable
                }
                key = generated
            }
            guard let publicKey = SecKeyCopyPublicKey(key),
                  let bytes = SecKeyCopyExternalRepresentation(publicKey, nil) as Data?,
                  bytes.count == 65, bytes.first == 4 else { throw WorkflowS3Error.keyUnavailable }
            let hex = bytes.map { String(format: "%02x", $0) }.joined()
            let fingerprint = SHA256.hash(data: bytes).prefix(16).map { String(format: "%02x", $0) }.joined()
            let parts = [8, 4, 4, 4, 12]
            var rest = fingerprint[...]
            let id = parts.map { length in
                let part = String(rest.prefix(length)); rest = rest.dropFirst(length); return part
            }.joined(separator: "-")
            return WorkflowS3Enrollment(credentialID: id, publicKeyHex: hex)
        }.value
    }

    // Shared by windows/launches for this configured authority. Never replace
    // a pending envelope. Its server-bound actor/session and exact command are
    // inside the item, and are reauthenticated by Core on every recovery.
    private var recoveryQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.wyz541.kshift.s3.recovery.v1",
         kSecAttrAccount as String: Data(SHA256.hash(data: Data(authority.utf8))).base64EncodedString(),
         kSecUseDataProtectionKeychain as String: true,
         kSecAttrSynchronizable as String: false]
    }

    public func loadRecovery() async throws -> Data? {
        var query = recoveryQuery
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data else { throw WorkflowS3Error.recoveryStorage }
        return bytes
    }

    public func saveRecovery(_ envelope: Data) async throws {
        var query = recoveryQuery
        query[kSecValueData as String] = envelope
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecDuplicateItem { throw WorkflowS3Error.awaitingReceipt }
        guard status == errSecSuccess else { throw WorkflowS3Error.recoveryStorage }
    }

    public func removeRecovery(_ envelope: Data) async throws {
        var query = recoveryQuery
        query[kSecReturnData as String] = true
        query[kSecReturnPersistentRef as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return }
        guard status == errSecSuccess, let item = result as? [String: Any],
              let current = item[kSecValueData as String] as? Data,
              let reference = item[kSecValuePersistentRef as String] as? Data else { throw WorkflowS3Error.recoveryStorage }
        guard current == envelope else { return }
        let deletion: [String: Any] = [kSecValuePersistentRef as String: reference, kSecUseDataProtectionKeychain as String: true]
        let deleted = SecItemDelete(deletion as CFDictionary)
        guard [errSecSuccess, errSecItemNotFound].contains(deleted) else { throw WorkflowS3Error.recoveryStorage }
    }

    public func sign(project: String, message: Data) async throws -> Data {
        guard message.count == 32 else { throw WorkflowS3Error.noPreview }
        return try await Task.detached {
            let context = LAContext()
            context.touchIDAuthenticationAllowableReuseDuration = 0
            context.localizedFallbackTitle = ""
            context.localizedReason = "确认 Kshift 工作流变更"
            defer { context.invalidate() }
            guard let key = lookup(project: project, context: context).1 else { throw WorkflowS3Error.keyUnavailable }
            guard let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, message as CFData, nil) else {
                throw WorkflowS3Error.canceled
            }
            return signature as Data
        }.value
    }
}
#endif
