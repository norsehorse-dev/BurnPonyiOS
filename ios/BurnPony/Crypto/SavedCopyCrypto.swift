//
//  SavedCopyCrypto.swift
//  BurnPony
//
//  Opt-in saved copies of sent notes. Each copy is encrypted (ECIES, P-256,
//  AES-GCM) to the public half of a key whose private half lives in the
//  Secure Enclave with a userPresence access control. Encrypting needs only
//  the public key, so saving never prompts. Decrypting needs the Secure
//  Enclave to use the private key, which it does only after Face ID, Touch
//  ID or the device passcode; the app cannot read a copy without that, and
//  the key never leaves the device or reaches a backup.
//
//  Stored format: 0x01 || ECIES output, where the ECIES plaintext is
//  noteID (UTF-8) || 0x00 || note text (UTF-8). This ECIES variant has no
//  associated data, so the note ID is bound inside the plaintext and checked
//  on open; a copy moved onto a different record is rejected.
//
//  Nothing here talks to the server. Links, fragment keys, split keys and
//  passphrases are never passed in; callers hand over plain note text only.
//

import Foundation
import Security
import LocalAuthentication

nonisolated enum SavedCopyError: Error, Equatable {
    /// No key on this device (for example after a restore to new hardware).
    case keyUnavailable
    /// The device has no passcode, so a userPresence key cannot be used.
    case passcodeNotSet
    /// The user dismissed the Face ID, Touch ID or passcode prompt.
    case cancelled
    /// The Keychain refused a read or write.
    case keychain(OSStatus)
    /// Encryption produced no output.
    case sealFailed
    /// Wrong key or damaged bytes.
    case openFailed
    /// Unknown leading format byte.
    case unsupportedVersion
    /// Decrypted fine, but the embedded note ID is not this record's.
    case noteMismatch
}

nonisolated enum SavedCopyCrypto {
    static let formatVersion: UInt8 = 0x01
    static var algorithm: SecKeyAlgorithm { .eciesEncryptionCofactorVariableIVX963SHA256AESGCM }

    // MARK: Key-injectable core (tests pass a software key pair)

    static func seal(_ text: String, noteID: String, publicKey: SecKey) throws -> Data {
        guard SecKeyIsAlgorithmSupported(publicKey, .encrypt, algorithm) else { throw SavedCopyError.sealFailed }
        var plaintext = Data(noteID.utf8)
        plaintext.append(0x00)
        plaintext.append(Data(text.utf8))
        var cfError: Unmanaged<CFError>?
        guard let cipher = SecKeyCreateEncryptedData(publicKey, algorithm, plaintext as CFData, &cfError) as Data? else {
            _ = cfError?.takeRetainedValue()
            throw SavedCopyError.sealFailed
        }
        var sealed = Data([formatVersion])
        sealed.append(cipher)
        return sealed
    }

    /// With a Secure Enclave key this call blocks while the system shows
    /// the Face ID, Touch ID or passcode prompt. Never call it on the main
    /// thread.
    static func open(_ sealed: Data, noteID: String, privateKey: SecKey) throws -> String {
        guard let version = sealed.first, version == formatVersion else { throw SavedCopyError.unsupportedVersion }
        let cipher = Data(sealed.dropFirst())
        var cfError: Unmanaged<CFError>?
        guard let plain = SecKeyCreateDecryptedData(privateKey, algorithm, cipher as CFData, &cfError) as Data? else {
            throw classify(cfError?.takeRetainedValue(), otherwise: .openFailed)
        }
        var prefix = Data(noteID.utf8)
        prefix.append(0x00)
        guard plain.starts(with: prefix) else { throw SavedCopyError.noteMismatch }
        guard let text = String(data: Data(plain.dropFirst(prefix.count)), encoding: .utf8) else {
            throw SavedCopyError.openFailed
        }
        return text
    }

    // MARK: Device key

    /// Never prompts: uses the stored public key, creating the key pair on
    /// first use.
    static func sealWithDeviceKey(_ text: String, noteID: String) throws -> Data {
        try seal(text, noteID: noteID, publicKey: SavedCopyKeyStore.loadOrCreatePublicKey())
    }

    /// Prompts for Face ID, Touch ID or the passcode through the Secure
    /// Enclave. A fresh LAContext every call, so an earlier unlock is never
    /// reused. Blocking: run off the main thread.
    static func openWithDeviceKey(_ sealed: Data, noteID: String, reason: String) throws -> String {
        let context = LAContext()
        context.localizedReason = reason
        let privateKey = try SavedCopyKeyStore.privateKey(context: context)
        return try open(sealed, noteID: noteID, privateKey: privateKey)
    }

    /// Maps Security and LocalAuthentication errors to the cases the UI
    /// treats differently: cancel (silent) and no passcode.
    static func classify(_ error: CFError?, otherwise fallback: SavedCopyError) -> SavedCopyError {
        guard let error else { return fallback }
        let nsError = error as Error as NSError
        if nsError.domain == LAErrorDomain {
            switch nsError.code {
            case LAError.Code.userCancel.rawValue, LAError.Code.systemCancel.rawValue,
                 LAError.Code.appCancel.rawValue:
                return .cancelled
            case LAError.Code.passcodeNotSet.rawValue:
                return .passcodeNotSet
            default:
                return fallback
            }
        }
        if nsError.domain == NSOSStatusErrorDomain && nsError.code == Int(errSecUserCanceled) {
            return .cancelled
        }
        return fallback
    }
}

/// The saved-copy key pair. The private key is a permanent Keychain key
/// (Secure Enclave on device, software on the Simulator, which has no
/// Secure Enclave) with userPresence access control. Its public half is kept
/// as a separate device-only item with no access control, so encrypting
/// never touches the private key and never prompts.
nonisolated enum SavedCopyKeyStore {
    static let applicationTag = "app.burnpony.savedcopies.key"
    static let publicKeyService = "app.burnpony.savedcopies"
    static let publicKeyAccount = "public-key"

    private static var tagData: Data { Data(applicationTag.utf8) }

    /// Called when the setting is turned on, so a missing passcode is
    /// reported before any note relies on it.
    static func ensureKey() throws {
        _ = try loadOrCreatePublicKey()
    }

    static func loadOrCreatePublicKey() throws -> SecKey {
        if let existing = try loadPublicKey() { return existing }
        return try createKeyPair()
    }

    /// A reference to the private key. Using it (not fetching it) is what
    /// makes the Secure Enclave ask for Face ID, Touch ID or the passcode,
    /// against the given context.
    static func privateKey(context: LAContext) throws -> SecKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrApplicationTag as String: tagData,
            kSecReturnRef as String: true,
            kSecUseAuthenticationContext as String: context,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess: break
        case errSecItemNotFound: throw SavedCopyError.keyUnavailable
        case errSecUserCanceled: throw SavedCopyError.cancelled
        default: throw SavedCopyError.keychain(status)
        }
        guard let item, CFGetTypeID(item) == SecKeyGetTypeID() else { throw SavedCopyError.keyUnavailable }
        return item as! SecKey
    }

    private static func loadPublicKey() throws -> SecKey? {
        var query = publicKeyItemQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw SavedCopyError.keychain(status) }
        guard let data = item as? Data else { return nil }
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: 256,
        ]
        return SecKeyCreateWithData(data as CFData, attributes as CFDictionary, nil)
    }

    private static var publicKeyItemQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: publicKeyService,
            kSecAttrAccount as String: publicKeyAccount,
            kSecAttrSynchronizable as String: false,
        ]
    }

    private static func createKeyPair() throws -> SecKey {
        // A userPresence key is useless without a passcode; refuse up front
        // rather than create a key nothing can ever open.
        var policyError: NSError?
        if !LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &policyError),
           policyError?.code == LAError.Code.passcodeNotSet.rawValue {
            throw SavedCopyError.passcodeNotSet
        }

        // Only reached when the public half is missing, which leaves any old
        // private key unusable for new copies. Start clean.
        deleteKeyItems()

        // .userPresence: Face ID, Touch ID or passcode, and it survives
        // biometric enrollment changes (same behavior as Android).
        var flags: SecAccessControlCreateFlags = [.userPresence]
        #if !targetEnvironment(simulator)
        flags.insert(.privateKeyUsage)
        #endif
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, flags, nil) else {
            throw SavedCopyError.keyUnavailable
        }
        let privateAttributes: [String: Any] = [
            kSecAttrIsPermanent as String: true,
            kSecAttrApplicationTag as String: tagData,
            kSecAttrAccessControl as String: access,
        ]
        var attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecPrivateKeyAttrs as String: privateAttributes,
        ]
        #if !targetEnvironment(simulator)
        attributes[kSecAttrTokenID as String] = kSecAttrTokenIDSecureEnclave
        #endif

        var cfError: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &cfError) else {
            throw SavedCopyCrypto.classify(cfError?.takeRetainedValue(), otherwise: .keyUnavailable)
        }
        guard let publicKey = SecKeyCopyPublicKey(privateKey),
              let publicData = SecKeyCopyExternalRepresentation(publicKey, nil) as Data? else {
            throw SavedCopyError.keyUnavailable
        }

        var add = publicKeyItemQuery
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        add[kSecValueData as String] = publicData
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw SavedCopyError.keychain(status) }
        return publicKey
    }

    private static func deleteKeyItems() {
        let privateQuery: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecAttrApplicationTag as String: tagData,
        ]
        SecItemDelete(privateQuery as CFDictionary)
        SecItemDelete(publicKeyItemQuery as CFDictionary)
    }
}
