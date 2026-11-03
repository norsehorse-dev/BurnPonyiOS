//
//  BurnPonyComposeV2.swift
//  BurnPony
//
//  App-facing helpers that build v2 notes with fresh random material, on top
//  of the frozen BurnPonyCryptoV2 core. The core takes explicit salts/nonces
//  so the cross-implementation vectors stay deterministic; these wrappers
//  generate that material for real note creation.
//

import Foundation
import Security

enum BurnPonyComposeV2 {

    static func randomData(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed")
        return Data(bytes)
    }

    /// A double-bottom (decoy) note. `compartments` are ordered decoy first,
    /// then the real one(s); 1...BurnPonyCryptoV2.decoySlots of them, each with
    /// its own passphrase. Unused slots are filled with random bytes by the core.
    static func decoy(compartments: [(text: String, password: String)],
                      autoHideSeconds: Int) throws -> (envelope: SlottedEnvelope, fragmentKey: Data) {
        guard (1...BurnPonyCryptoV2.decoySlots).contains(compartments.count) else {
            throw BurnPonyCryptoError.badEnvelope
        }
        let fragmentKey = randomData(32)
        let salt = randomData(16)
        let nonces = compartments.map { _ in randomData(12) }
        let slots = compartments.map { (password: $0.password, text: $0.text, ah: autoHideSeconds) }
        let envelope = try BurnPonyCryptoV2.decoyEncrypt(
            slots: slots, fragmentKey: fragmentKey, salt: salt, slotNonces: nonces, fill: [:])
        return (envelope, fragmentKey)
    }

    /// A multi-reader threshold note. Returns the envelope plus one share
    /// fragment per key (n of them); any t reconstruct the note. `passwords`
    /// has one entry per key, nil for an unwrapped key.
    static func threshold(text: String, autoHideSeconds: Int, t: Int, n: Int,
                          passwords: [String?]) throws -> (envelope: NoteEnvelope, fragments: [String]) {
        guard n >= 2, t >= 2, t <= n, passwords.count == n else {
            throw BurnPonyCryptoError.badEnvelope
        }
        let master = randomData(32)
        let salt = randomData(16)
        let nonce = randomData(12)
        let envelope = try BurnPonyCryptoV2.thresholdEncrypt(
            text: text, autoHideSeconds: autoHideSeconds, masterSecret: master, salt: salt, nonce: nonce)
        // One fixed random polynomial per secret byte (t-1 coefficients each).
        var coeff = [[UInt8]]()
        coeff.reserveCapacity(master.count)
        for _ in 0..<master.count { coeff.append([UInt8](randomData(max(t - 1, 0)))) }
        let shares = BurnPonyCryptoV2.sssSplit(secret: master, t: t, n: n, coeff: coeff)
        var fragments = [String]()
        for i in 0..<n {
            let pw = passwords[i]
            let shareSalt: Data? = pw != nil ? randomData(16) : nil
            let wrapNonce: Data? = pw != nil ? randomData(12) : nil
            fragments.append(try BurnPonyCryptoV2.wrapShare(
                x: shares[i].0, t: t, n: n, share: shares[i].1,
                password: pw, shareSalt: shareSalt, wrapNonce: wrapNonce))
        }
        return (envelope, fragments)
    }

    /// Share link for a threshold key fragment. Threshold fragments carry no
    /// flag suffix (the fragment itself tells the viewer it is a share).
    static func shareLink(baseURL: String, noteID: String, fragment: String) -> String {
        let trimmed = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        return "\(trimmed)/n/\(noteID)#\(fragment)"
    }
}
