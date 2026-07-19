//
//  BurnPonyCrypto.swift
//  BurnPony
//
//  Phase 1: crypto core. Must remain byte-compatible with the WebCrypto
//  reference in web/crypto-test.html and the shared cross-implementation
//  test vectors. Any change here requires regenerating and re-proving
//  the vectors on both sides.
//

import Foundation
import CryptoKit
import CommonCrypto

enum BurnPonyLimits {
    static let maxNoteCharacters = 50_000
}

struct NotePayload: Codable, Equatable {
    let v: Int
    let t: String
    let ah: Int

    var text: String { t }
    var autoHideSeconds: Int { ah }
}

struct NoteEnvelope: Codable, Equatable {
    let v: Int
    let pw: Bool
    let salt: String
    let nonce: String
    let ct: String
}

enum BurnPonyCryptoError: Error, Equatable {
    case badFragmentKey
    case badEnvelope
    case unsupportedVersion
    case keyDerivationFailed
    case decryptionFailed
    case encodingFailed
}

enum BurnPonyCrypto {

    static let infoString = "BurnPony-v1-key"
    static let pbkdf2Iterations = 600_000
    static let keyLength = 32
    static let saltLength = 16
    static let nonceLength = 12

    // MARK: - Random material

    static func generateFragmentKey() -> Data {
        randomBytes(count: keyLength)
    }

    static func generateSalt() -> Data {
        randomBytes(count: saltLength)
    }

    static func generateNonce() -> Data {
        randomBytes(count: nonceLength)
    }

    private static func randomBytes(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed")
        return Data(bytes)
    }

    // MARK: - Fragment key encoding (base64url, no padding)

    static func fragmentEncode(_ key: Data) -> String {
        key.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func fragmentDecode(_ fragment: String) throws -> Data {
        var s = fragment
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        guard let key = Data(base64Encoded: s), key.count == keyLength else {
            throw BurnPonyCryptoError.badFragmentKey
        }
        return key
    }

    // MARK: - Key derivation

    // Passphrases are canonicalized before derivation: Unicode NFC
    // normalization plus trimming of leading and trailing whitespace and
    // U+FEFF. This must match bpCanonicalPassword in the WebCrypto core so
    // a passphrase typed with a stray keyboard space or in decomposed form
    // still unlocks the note. Capitalization and interior spacing are
    // deliberately not forgiven.
    static func canonicalPassword(_ password: String) -> String {
        let trimSet = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: "\u{FEFF}"))
        return password.precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: trimSet)
    }

    static func deriveKey(fragmentKey: Data, salt: Data, password: String?) throws -> SymmetricKey {
        guard fragmentKey.count == keyLength else {
            throw BurnPonyCryptoError.badFragmentKey
        }
        var ikm = fragmentKey
        if let password {
            let stretched = try pbkdf2(password: canonicalPassword(password), salt: salt)
            ikm.append(stretched)
        }
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: ikm),
            salt: salt,
            info: Data(infoString.utf8),
            outputByteCount: keyLength
        )
    }

    private static func pbkdf2(password: String, salt: Data) throws -> Data {
        let passwordBytes = Array(password.utf8)
        let saltBytes = [UInt8](salt)
        var derived = [UInt8](repeating: 0, count: keyLength)
        let status = passwordBytes.withUnsafeBufferPointer { passwordPtr in
            passwordPtr.baseAddress!.withMemoryRebound(to: Int8.self, capacity: passwordBytes.count) { typedPasswordPtr in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    typedPasswordPtr, passwordBytes.count,
                    saltBytes, saltBytes.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    UInt32(pbkdf2Iterations),
                    &derived, derived.count
                )
            }
        }
        guard status == kCCSuccess else {
            throw BurnPonyCryptoError.keyDerivationFailed
        }
        return Data(derived)
    }

    // MARK: - Payload serialization
    // Deterministic, byte-compatible with JSON.stringify({v:1,t:text,ah:n})
    // in the viewer and with the Python vector generator.

    static func payloadJSON(text: String, autoHideSeconds: Int) -> String {
        "{\"v\":1,\"t\":\"\(jsonEscape(text))\",\"ah\":\(autoHideSeconds)}"
    }

    private static func jsonEscape(_ s: String) -> String {
        var out = String()
        out.reserveCapacity(s.count + 8)
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"":
                out += "\\\""
            case "\\":
                out += "\\\\"
            case "\n":
                out += "\\n"
            case "\r":
                out += "\\r"
            case "\t":
                out += "\\t"
            case "\u{08}":
                out += "\\b"
            case "\u{0C}":
                out += "\\f"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out
    }

    // MARK: - Encrypt

    static func encryptNote(text: String, autoHideSeconds: Int, password: String?) throws -> (envelope: NoteEnvelope, fragmentKey: Data) {
        let key = generateFragmentKey()
        let envelope = try encryptNote(
            text: text,
            autoHideSeconds: autoHideSeconds,
            fragmentKey: key,
            salt: generateSalt(),
            nonce: generateNonce(),
            password: password
        )
        return (envelope, key)
    }

    static func encryptNote(text: String, autoHideSeconds: Int, fragmentKey: Data, salt: Data, nonce: Data, password: String?) throws -> NoteEnvelope {
        guard text.count <= BurnPonyLimits.maxNoteCharacters else {
            throw BurnPonyCryptoError.encodingFailed
        }
        guard salt.count == saltLength, nonce.count == nonceLength else {
            throw BurnPonyCryptoError.badEnvelope
        }
        let payload = Data(payloadJSON(text: text, autoHideSeconds: autoHideSeconds).utf8)
        let key = try deriveKey(fragmentKey: fragmentKey, salt: salt, password: password)
        let gcmNonce: AES.GCM.Nonce
        do {
            gcmNonce = try AES.GCM.Nonce(data: nonce)
        } catch {
            throw BurnPonyCryptoError.badEnvelope
        }
        let sealed: AES.GCM.SealedBox
        do {
            sealed = try AES.GCM.seal(payload, using: key, nonce: gcmNonce)
        } catch {
            throw BurnPonyCryptoError.encodingFailed
        }
        var ct = sealed.ciphertext
        ct.append(sealed.tag)
        return NoteEnvelope(
            v: 1,
            pw: password != nil,
            salt: salt.base64EncodedString(),
            nonce: nonce.base64EncodedString(),
            ct: ct.base64EncodedString()
        )
    }

    // MARK: - Decrypt

    static func decryptNote(envelope: NoteEnvelope, fragmentKey: Data, password: String?) throws -> NotePayload {
        guard envelope.v == 1 else {
            throw BurnPonyCryptoError.unsupportedVersion
        }
        guard
            let salt = Data(base64Encoded: envelope.salt), salt.count == saltLength,
            let nonce = Data(base64Encoded: envelope.nonce), nonce.count == nonceLength,
            let ct = Data(base64Encoded: envelope.ct), ct.count >= 16
        else {
            throw BurnPonyCryptoError.badEnvelope
        }
        let key = try deriveKey(fragmentKey: fragmentKey, salt: salt, password: envelope.pw ? password : nil)
        let tag = ct.suffix(16)
        let body = ct.prefix(ct.count - 16)
        let plaintext: Data
        do {
            let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce), ciphertext: body, tag: tag)
            plaintext = try AES.GCM.open(box, using: key)
        } catch {
            throw BurnPonyCryptoError.decryptionFailed
        }
        let payload: NotePayload
        do {
            payload = try JSONDecoder().decode(NotePayload.self, from: plaintext)
        } catch {
            throw BurnPonyCryptoError.badEnvelope
        }
        guard payload.v == 1 else {
            throw BurnPonyCryptoError.unsupportedVersion
        }
        return payload
    }

    // MARK: - Share link assembly
    // Fragment flags (Phase 3 addendum): .p passphrase set, .r receipts on.
    // Flags live in the fragment so the server never sees them; they let the
    // viewer show the passphrase field and receipt disclosure before the
    // view-consuming reveal tap.

    static func shareLink(baseURL: String, noteID: String, fragmentKey: Data) -> String {
        shareLink(baseURL: baseURL, noteID: noteID, fragmentKey: fragmentKey,
                  hasPassword: false, hasReceipt: false)
    }

    static func shareLink(baseURL: String, noteID: String, fragmentKey: Data, hasPassword: Bool, hasReceipt: Bool) -> String {
        var flags = ""
        if hasPassword { flags += "p" }
        if hasReceipt { flags += "r" }
        let suffix = flags.isEmpty ? "" : "." + flags
        return "\(baseURL)/n/\(noteID)#\(fragmentEncode(fragmentKey))\(suffix)"
    }
}
