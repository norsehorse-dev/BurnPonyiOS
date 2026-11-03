//
//  BurnPonyCryptoV2.swift
//  BurnPony
//
//  Phase 2.0-A: envelope v2 crypto core. Must remain byte-compatible with the
//  Python ground truth (shared/burnpony_v2_reference.py) and the WebCrypto
//  reference (shared/burnpony_v2_verify.mjs), proven by shared/burnpony_v2_vectors.json.
//  Status: FROZEN (Aug 27, 2026). Any format change from here means a new
//  envelope version and a new vector suite, not an edit to these bytes.
//
//  Covers the two crypto-enforced 2.0 features:
//    A. Multi-reader threshold unlock (Shamir over GF(2^8), AES field).
//    B. Double-bottom / decoy notes (fixed 3-slot envelope).
//  Time-window access is a server-policy control and lives with the server code.
//
//  This file adds new types and does not modify BurnPonyCrypto (v1). It reuses
//  v1's password canonicalization and payload types where they are identical.
//

import Foundation
import CryptoKit
import CommonCrypto
import Security

/// Slotted envelope for decoy notes. Distinct from NoteEnvelope: it has no
/// server-visible nonce field (each slot carries its own nonce inside ct).
struct SlottedEnvelope: Codable, Equatable {
    let v: Int
    let pw: Bool
    let salt: String
    let ct: String
}

enum BurnPonyCryptoV2 {

    static let infoKey = "BurnPony-v2-key"
    static let infoSlotPrefix = "BurnPony-v2-slot"
    static let infoShare = "BurnPony-v2-share"
    static let pbkdf2Iterations = 600_000
    static let keyLength = 32
    static let decoySlots = 3
    static let slotTiers = [1024, 4096, 16384, 65536, 262144]

    // MARK: - Payload serialization (v:2), byte-compatible with the references

    static func payloadJSON(text: String, autoHideSeconds: Int) -> String {
        "{\"v\":2,\"t\":\"\(jsonEscape(text))\",\"ah\":\(autoHideSeconds)}"
    }

    private static func jsonEscape(_ s: String) -> String {
        var out = String()
        out.reserveCapacity(s.count + 8)
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if scalar.value < 0x20 { out += String(format: "\\u%04x", scalar.value) }
                else { out.unicodeScalars.append(scalar) }
            }
        }
        return out
    }

    // MARK: - base64url (no padding)

    static func b64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func b64urlDecode(_ s: String) throws -> Data {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        guard let d = Data(base64Encoded: t) else { throw BurnPonyCryptoError.badEnvelope }
        return d
    }

    // MARK: - Primitives

    static func pbkdf2(password: String, salt: Data) -> Data {
        // Password canonicalization is shared with v1 so a passphrase typed with
        // a stray space or in decomposed form still derives the same key.
        let pw = Array(BurnPonyCrypto.canonicalPassword(password).utf8)
        let saltBytes = [UInt8](salt)
        var derived = [UInt8](repeating: 0, count: keyLength)
        let pwPtrSource = pw.isEmpty ? [UInt8(0)] : pw
        let status = pwPtrSource.withUnsafeBufferPointer { p in
            p.baseAddress!.withMemoryRebound(to: Int8.self, capacity: max(pw.count, 1)) { tp in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    tp, pw.count,
                    saltBytes, saltBytes.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    UInt32(pbkdf2Iterations),
                    &derived, derived.count)
            }
        }
        precondition(status == kCCSuccess, "PBKDF2 failed")
        return Data(derived)
    }

    static func hkdf(ikm: Data, salt: Data, info: Data) -> Data {
        let key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: ikm),
            salt: salt, info: info, outputByteCount: keyLength)
        return key.withUnsafeBytes { Data($0) }
    }

    static func aesSeal(key: Data, nonce: Data, plaintext: Data) throws -> Data {
        let sealed = try AES.GCM.seal(plaintext, using: SymmetricKey(data: key),
                                      nonce: try AES.GCM.Nonce(data: nonce))
        var out = sealed.ciphertext
        out.append(sealed.tag)
        return out
    }

    static func aesOpen(key: Data, nonce: Data, ctTag: Data) throws -> Data {
        guard ctTag.count >= 16 else { throw BurnPonyCryptoError.decryptionFailed }
        let tag = Data(ctTag.suffix(16))
        let body = Data(ctTag.prefix(ctTag.count - 16))
        // Surface a consistent error to callers: CryptoKit throws its own
        // authenticationFailure on a wrong key or password, but every caller
        // (share unwrap, threshold decrypt, decoy slot probe) treats an auth
        // failure as decryptionFailed, matching the v1 contract.
        do {
            let box = try AES.GCM.SealedBox(nonce: try AES.GCM.Nonce(data: nonce),
                                            ciphertext: body, tag: tag)
            return try AES.GCM.open(box, using: SymmetricKey(data: key))
        } catch {
            throw BurnPonyCryptoError.decryptionFailed
        }
    }

    // MARK: - Shamir Secret Sharing over GF(2^8), poly 0x11b, generator 3

    private static let gf: (exp: [UInt8], log: [UInt8]) = {
        var exp = [UInt8](repeating: 0, count: 512)
        var log = [UInt8](repeating: 0, count: 256)
        func xtime(_ a: Int) -> Int { var b = a << 1; if b & 0x100 != 0 { b ^= 0x11b }; return b & 0xff }
        var x = 1
        for i in 0..<255 { exp[i] = UInt8(x); log[x] = UInt8(i); x ^= xtime(x) }  // multiply by 3
        for i in 255..<512 { exp[i] = exp[i - 255] }
        return (exp, log)
    }()

    static func gfMul(_ a: UInt8, _ b: UInt8) -> UInt8 {
        if a == 0 || b == 0 { return 0 }
        return gf.exp[Int(gf.log[Int(a)]) + Int(gf.log[Int(b)])]
    }

    static func gfInv(_ a: UInt8) -> UInt8 { gf.exp[255 - Int(gf.log[Int(a)])] }

    /// Split into n shares, threshold t. coeff[j] supplies the (t-1) polynomial
    /// coefficients for secret byte j (passed in for deterministic vectors).
    static func sssSplit(secret: Data, t: Int, n: Int, coeff: [[UInt8]]) -> [(Int, Data)] {
        let s = [UInt8](secret)
        var shares: [(Int, Data)] = []
        for x in 1...n {
            var out = [UInt8](repeating: 0, count: s.count)
            for j in 0..<s.count {
                var acc = s[j]
                var xp: UInt8 = 1
                for c in 0..<(t - 1) {
                    xp = gfMul(xp, UInt8(x))
                    acc ^= gfMul(coeff[j][c], xp)
                }
                out[j] = acc
            }
            shares.append((x, Data(out)))
        }
        return shares
    }

    /// Reconstruct via Lagrange interpolation at x = 0.
    static func sssCombine(_ shares: [(Int, Data)]) -> Data {
        let ys = shares.map { [UInt8]($0.1) }
        let xs = shares.map { UInt8($0.0) }
        let length = ys[0].count
        var secret = [UInt8](repeating: 0, count: length)
        for j in 0..<length {
            var acc: UInt8 = 0
            for i in 0..<shares.count {
                var num: UInt8 = 1
                var den: UInt8 = 1
                for m in 0..<shares.count where m != i {
                    num = gfMul(num, xs[m])
                    den = gfMul(den, xs[i] ^ xs[m])
                }
                acc ^= gfMul(ys[i][j], gfMul(num, gfInv(den)))
            }
            secret[j] = acc
        }
        return Data(secret)
    }

    // MARK: - Feature A: threshold unlock

    /// Encrypt a single-payload note keyed by a Shamir master secret. The
    /// envelope is byte-identical in shape to a plain no-password v2 note.
    static func thresholdEncrypt(text: String, autoHideSeconds: Int,
                                 masterSecret: Data, salt: Data, nonce: Data) throws -> NoteEnvelope {
        let key = hkdf(ikm: masterSecret, salt: salt, info: Data(infoKey.utf8))
        let payload = Data(payloadJSON(text: text, autoHideSeconds: autoHideSeconds).utf8)
        let ct = try aesSeal(key: key, nonce: nonce, plaintext: payload)
        return NoteEnvelope(v: 2, pw: false,
                            salt: salt.base64EncodedString(),
                            nonce: nonce.base64EncodedString(),
                            ct: ct.base64EncodedString())
    }

    /// Serialize one share into a URL-fragment record (base64url of a binary blob):
    /// magic(0x02) t n x flags [ shareSalt(16) wrapNonce(12) gcm(share) | share ].
    static func wrapShare(x: Int, t: Int, n: Int, share: Data,
                          password: String?, shareSalt: Data?, wrapNonce: Data?) throws -> String {
        var blob = Data([0x02, UInt8(t), UInt8(n), UInt8(x)])
        if let password {
            guard let shareSalt, let wrapNonce else { throw BurnPonyCryptoError.badEnvelope }
            blob.append(0x01)
            let wkey = hkdf(ikm: pbkdf2(password: password, salt: shareSalt),
                            salt: shareSalt, info: Data(infoShare.utf8))
            let wrapped = try aesSeal(key: wkey, nonce: wrapNonce, plaintext: share)
            blob.append(shareSalt); blob.append(wrapNonce); blob.append(wrapped)
        } else {
            blob.append(0x00)
            blob.append(share)
        }
        return b64url(blob)
    }

    static func unwrapShare(fragment: String, password: String?) throws -> (t: Int, n: Int, x: Int, share: Data) {
        let bytes = [UInt8](try b64urlDecode(fragment))
        guard bytes.count >= 5, bytes[0] == 0x02 else { throw BurnPonyCryptoError.badEnvelope }
        let t = Int(bytes[1]), n = Int(bytes[2]), x = Int(bytes[3]), flags = bytes[4]
        let body = Array(bytes[5...])
        if flags & 0x01 != 0 {
            guard let password, body.count >= 28 else { throw BurnPonyCryptoError.decryptionFailed }
            let shareSalt = Data(body[0..<16])
            let wrapNonce = Data(body[16..<28])
            let wrapped = Data(body[28...])
            let wkey = hkdf(ikm: pbkdf2(password: password, salt: shareSalt),
                            salt: shareSalt, info: Data(infoShare.utf8))
            let share = try aesOpen(key: wkey, nonce: wrapNonce, ctTag: wrapped)
            return (t, n, x, share)
        }
        return (t, n, x, Data(body))
    }

    static func thresholdDecrypt(envelope: NoteEnvelope,
                                 shares: [(fragment: String, password: String?)]) throws -> NotePayload {
        var pairs: [(Int, Data)] = []
        var threshold = 0
        for s in shares {
            let u = try unwrapShare(fragment: s.fragment, password: s.password)
            threshold = u.t
            pairs.append((u.x, u.share))
        }
        guard pairs.count >= threshold else { throw BurnPonyCryptoError.keyDerivationFailed }
        let master = sssCombine(Array(pairs.prefix(threshold)))
        guard
            let salt = Data(base64Encoded: envelope.salt),
            let nonce = Data(base64Encoded: envelope.nonce),
            let ct = Data(base64Encoded: envelope.ct)
        else { throw BurnPonyCryptoError.badEnvelope }
        let key = hkdf(ikm: master, salt: salt, info: Data(infoKey.utf8))
        let pt = try aesOpen(key: key, nonce: nonce, ctTag: ct)
        return try JSONDecoder().decode(NotePayload.self, from: pt)
    }

    // MARK: - Feature B: decoy notes

    private static func pickTier(_ blockLen: Int) throws -> Int {
        for tier in slotTiers where blockLen <= tier { return tier }
        throw BurnPonyCryptoError.encodingFailed
    }

    private static func padBlock(_ payload: Data, tier: Int) -> Data {
        var block = Data(count: tier)
        var lenBE = UInt32(payload.count).bigEndian
        let lenData = withUnsafeBytes(of: &lenBE) { Data($0) }
        block.replaceSubrange(0..<4, with: lenData)
        block.replaceSubrange(4..<(4 + payload.count), with: payload)
        return block
    }

    private static func unpadBlock(_ block: Data) -> Data {
        let b = [UInt8](block)
        let n = (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])
        return Data(b[4..<(4 + Int(n))])
    }

    static func slotKey(fragmentKey: Data, salt: Data, password: String, index: Int) -> Data {
        var ikm = fragmentKey
        ikm.append(pbkdf2(password: password, salt: salt))
        var info = Data(infoSlotPrefix.utf8)
        info.append(UInt8(index))
        return hkdf(ikm: ikm, salt: salt, info: info)
    }

    /// slots: (password, text, ah) for each real compartment (1...decoySlots).
    /// Unused slots come from fill[index] (whole-slot random bytes). slotNonces
    /// supplies one nonce per real slot. All slots are padded to one tier so the
    /// envelope reveals only the larger compartment's size, never that a second exists.
    static func decoyEncrypt(slots: [(password: String, text: String, ah: Int)],
                             fragmentKey: Data, salt: Data,
                             slotNonces: [Data], fill: [Int: Data]) throws -> SlottedEnvelope {
        var tier = 1
        for i in 0..<decoySlots where i < slots.count {
            let pb = Data(payloadJSON(text: slots[i].text, autoHideSeconds: slots[i].ah).utf8)
            tier = max(tier, try pickTier(4 + pb.count))
        }
        let slotLen = 12 + tier + 16
        var ct = Data()
        for i in 0..<decoySlots {
            if i < slots.count {
                let pb = Data(payloadJSON(text: slots[i].text, autoHideSeconds: slots[i].ah).utf8)
                let block = padBlock(pb, tier: tier)
                let key = slotKey(fragmentKey: fragmentKey, salt: salt, password: slots[i].password, index: i)
                let body = try aesSeal(key: key, nonce: slotNonces[i], plaintext: block)
                ct.append(slotNonces[i]); ct.append(body)
            } else {
                // Unused slot: caller-supplied fill keeps vectors deterministic;
                // otherwise fill with random bytes indistinguishable from a real slot.
                let f: Data
                if let provided = fill[i] {
                    f = provided
                } else {
                    var rnd = [UInt8](repeating: 0, count: slotLen)
                    _ = SecRandomCopyBytes(kSecRandomDefault, slotLen, &rnd)
                    f = Data(rnd)
                }
                ct.append(Data(f.prefix(slotLen)))
            }
        }
        return SlottedEnvelope(v: 2, pw: true, salt: salt.base64EncodedString(),
                               ct: ct.base64EncodedString())
    }

    static func decoyDecrypt(envelope: SlottedEnvelope, fragmentKey: Data,
                             password: String) throws -> (payload: NotePayload, slotIndex: Int) {
        guard
            let salt = Data(base64Encoded: envelope.salt),
            let ctData = Data(base64Encoded: envelope.ct)
        else { throw BurnPonyCryptoError.badEnvelope }
        let bytes = [UInt8](ctData)
        let slotLen = bytes.count / decoySlots
        for i in 0..<decoySlots {
            let slot = Array(bytes[(i * slotLen)..<((i + 1) * slotLen)])
            let nonce = Data(slot[0..<12])
            let body = Data(slot[12...])
            let key = slotKey(fragmentKey: fragmentKey, salt: salt, password: password, index: i)
            if let block = try? aesOpen(key: key, nonce: nonce, ctTag: body) {
                let payload = try JSONDecoder().decode(NotePayload.self, from: unpadBlock(block))
                return (payload, i)
            }
        }
        throw BurnPonyCryptoError.decryptionFailed
    }
}
