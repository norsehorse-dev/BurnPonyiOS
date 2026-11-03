//
//  BurnPonyCryptoV2Tests.swift
//  BurnPonyTests
//
//  Phase 2.0-A cross-implementation verification for envelope v2. Every check
//  here must also pass in the Python and WebCrypto references against the same
//  vectors (shared/burnpony_v2_vectors.json). Format FROZEN (Aug 27, 2026).
//

import Testing
import Foundation
import CryptoKit
@testable import BurnPony

// MARK: - Vector decoding (v2 threshold and decoy share one loose struct)

struct V2VectorEnvelope: Codable {
    let v: Int
    let pw: Bool
    let salt: String
    let nonce: String?
    let ct: String
}

struct V2VectorShare: Codable {
    let x: Int
    let password: String?
    let salt: String?
    let wrapNonce: String?
    let fragment: String
}

struct V2VectorSlot: Codable {
    let index: Int
    let password: String
    let plaintextPayload: String
}

struct V2Vector: Codable, CustomTestStringConvertible {
    let name: String
    // threshold
    let masterSecret: String?
    let t: Int?
    let n: Int?
    let coeffBytes: [Int]?
    let shares: [V2VectorShare]?
    let plaintextPayload: String?
    // decoy
    let fragmentKey: String?
    let slotNonces: [String]?
    let slots: [V2VectorSlot]?
    let slotLen: Int?
    // both
    let envelope: V2VectorEnvelope

    var testDescription: String { name }
}

struct V2VectorSuite: Codable {
    let version: Int
    let decoySlots: Int
    let vectors: [V2Vector]
}

enum V2TestVectors {
    static let suite: V2VectorSuite = {
        try! JSONDecoder().decode(V2VectorSuite.self, from: Data(burnPonyV2TestVectorsJSON.utf8))
    }()
    static var threshold: V2Vector { suite.vectors.first { $0.name.hasPrefix("v2-threshold") }! }
    static var decoy: V2Vector { suite.vectors.first { $0.name.hasPrefix("v2-decoy") }! }
}

struct V2PayloadFields: Codable {
    let v: Int
    let t: String
    let ah: Int
}

// MARK: - Feature A: threshold unlock

struct BurnPonyV2ThresholdTests {

    @Test
    func shareFragmentsReproducedByteForByte() throws {
        let vec = V2TestVectors.threshold
        let master = try #require(Data(base64Encoded: vec.masterSecret!))
        let coeff = vec.coeffBytes!.map { [UInt8($0)] }
        let shares = BurnPonyCryptoV2.sssSplit(secret: master, t: vec.t!, n: vec.n!, coeff: coeff)
        for s in vec.shares! {
            let raw = shares[s.x - 1].1
            let frag = try BurnPonyCryptoV2.wrapShare(
                x: s.x, t: vec.t!, n: vec.n!, share: raw,
                password: s.password,
                shareSalt: s.salt.flatMap { Data(base64Encoded: $0) },
                wrapNonce: s.wrapNonce.flatMap { Data(base64Encoded: $0) })
            #expect(frag == s.fragment)
        }
    }

    @Test
    func reconstructsAndReproducesCiphertext() throws {
        let vec = V2TestVectors.threshold
        let master = try #require(Data(base64Encoded: vec.masterSecret!))
        // reconstruct M from readers 1 and 2 (t of n) via their passwords
        let u1 = try BurnPonyCryptoV2.unwrapShare(fragment: vec.shares![0].fragment, password: vec.shares![0].password)
        let u2 = try BurnPonyCryptoV2.unwrapShare(fragment: vec.shares![1].fragment, password: vec.shares![1].password)
        let rec = BurnPonyCryptoV2.sssCombine([(u1.x, u1.share), (u2.x, u2.share)])
        #expect(rec == master)

        // reproduce the note ciphertext exactly, then decrypt
        let fields = try JSONDecoder().decode(V2PayloadFields.self, from: Data(vec.plaintextPayload!.utf8))
        let salt = try #require(Data(base64Encoded: vec.envelope.salt))
        let nonce = try #require(Data(base64Encoded: vec.envelope.nonce!))
        let env = try BurnPonyCryptoV2.thresholdEncrypt(
            text: fields.t, autoHideSeconds: fields.ah, masterSecret: rec, salt: salt, nonce: nonce)
        #expect(env.ct == vec.envelope.ct)
        #expect(env.pw == false)
        #expect(env.v == 2)

        let payload = try BurnPonyCryptoV2.thresholdDecrypt(
            envelope: env,
            shares: [(vec.shares![0].fragment, vec.shares![0].password),
                     (vec.shares![1].fragment, vec.shares![1].password)])
        #expect(payload.text == fields.t)
        #expect(payload.autoHideSeconds == fields.ah)
    }

    @Test
    func anyTSharesReconstruct() throws {
        // readers 1 (wrapped) and 3 (raw) must reconstruct the same note
        let vec = V2TestVectors.threshold
        let payload = try BurnPonyCryptoV2.thresholdDecrypt(
            envelope: NoteEnvelope(v: 2, pw: false, salt: vec.envelope.salt,
                                   nonce: vec.envelope.nonce!, ct: vec.envelope.ct),
            shares: [(vec.shares![0].fragment, vec.shares![0].password),
                     (vec.shares![2].fragment, vec.shares![2].password)])
        let fields = try JSONDecoder().decode(V2PayloadFields.self, from: Data(vec.plaintextPayload!.utf8))
        #expect(payload.text == fields.t)
    }

    @Test
    func insufficientSharesFail() throws {
        let vec = V2TestVectors.threshold
        #expect(throws: (any Error).self) {
            _ = try BurnPonyCryptoV2.thresholdDecrypt(
                envelope: NoteEnvelope(v: 2, pw: false, salt: vec.envelope.salt,
                                       nonce: vec.envelope.nonce!, ct: vec.envelope.ct),
                shares: [(vec.shares![0].fragment, vec.shares![0].password)])
        }
    }

    @Test
    func wrongSharePasswordFails() throws {
        let vec = V2TestVectors.threshold
        #expect(throws: BurnPonyCryptoError.decryptionFailed) {
            _ = try BurnPonyCryptoV2.unwrapShare(fragment: vec.shares![0].fragment, password: "wrong")
        }
    }
}

// MARK: - Feature B: decoy notes

struct BurnPonyV2DecoyTests {

    private func decoyInputs() throws -> (fk: Data, salt: Data, nonces: [Data], slots: [(password: String, text: String, ah: Int)]) {
        let vec = V2TestVectors.decoy
        let fk = try #require(Data(base64Encoded: vec.fragmentKey!))
        let salt = try #require(Data(base64Encoded: vec.envelope.salt))
        let nonces = try vec.slotNonces!.map { try #require(Data(base64Encoded: $0)) }
        var slots: [(password: String, text: String, ah: Int)] = []
        for s in vec.slots! {
            let f = try JSONDecoder().decode(V2PayloadFields.self, from: Data(s.plaintextPayload.utf8))
            slots.append((s.password, f.t, f.ah))
        }
        return (fk, salt, nonces, slots)
    }

    @Test
    func ciphertextReproducedByteForByte() throws {
        let vec = V2TestVectors.decoy
        let (fk, salt, nonces, slots) = try decoyInputs()
        let env = try BurnPonyCryptoV2.decoyEncrypt(
            slots: slots, fragmentKey: fk, salt: salt, slotNonces: nonces, fill: [:])
        #expect(env.ct == vec.envelope.ct)
        #expect(env.pw == true)
        let ctLen = try #require(Data(base64Encoded: env.ct)).count
        #expect(ctLen == vec.slotLen! * V2TestVectors.suite.decoySlots)
    }

    @Test
    func bothSlotsDecryptUnderTheirPassword() throws {
        let vec = V2TestVectors.decoy
        let fk = try #require(Data(base64Encoded: vec.fragmentKey!))
        let env = SlottedEnvelope(v: 2, pw: true, salt: vec.envelope.salt, ct: vec.envelope.ct)
        for s in vec.slots! {
            let expected = try JSONDecoder().decode(V2PayloadFields.self, from: Data(s.plaintextPayload.utf8))
            let (payload, idx) = try BurnPonyCryptoV2.decoyDecrypt(envelope: env, fragmentKey: fk, password: s.password)
            #expect(idx == s.index)
            #expect(payload.text == expected.t)
            #expect(payload.autoHideSeconds == expected.ah)
        }
    }

    @Test
    func wrongPasswordAuthenticatesNoSlot() throws {
        let vec = V2TestVectors.decoy
        let fk = try #require(Data(base64Encoded: vec.fragmentKey!))
        let env = SlottedEnvelope(v: 2, pw: true, salt: vec.envelope.salt, ct: vec.envelope.ct)
        #expect(throws: BurnPonyCryptoError.decryptionFailed) {
            _ = try BurnPonyCryptoV2.decoyDecrypt(envelope: env, fragmentKey: fk, password: "definitely-wrong")
        }
    }

    @Test
    func plainPasswordNoteIsByteLengthIdenticalToDecoy() throws {
        // A note with a single real compartment plus random fill must produce a
        // ciphertext the same length as a full multi-compartment decoy note.
        let (fk, salt, nonces, slots) = try decoyInputs()
        let decoyEnv = try BurnPonyCryptoV2.decoyEncrypt(
            slots: slots, fragmentKey: fk, salt: salt, slotNonces: nonces, fill: [:])
        let decoyLen = try #require(Data(base64Encoded: decoyEnv.ct)).count
        let slotLen = decoyLen / V2TestVectors.suite.decoySlots
        let fillBytes = Data(repeating: 0x99, count: slotLen)
        var fill: [Int: Data] = [:]
        for i in 1..<V2TestVectors.suite.decoySlots { fill[i] = fillBytes }
        let plainEnv = try BurnPonyCryptoV2.decoyEncrypt(
            slots: [slots[0]], fragmentKey: fk, salt: salt, slotNonces: [nonces[0]], fill: fill)
        let plainLen = try #require(Data(base64Encoded: plainEnv.ct)).count
        #expect(plainLen == decoyLen)
        #expect(Set([decoyEnv.v, decoyEnv.pw ? 1 : 0]) == Set([plainEnv.v, plainEnv.pw ? 1 : 0]))
        // and the real compartment still opens
        let (payload, idx) = try BurnPonyCryptoV2.decoyDecrypt(envelope: plainEnv, fragmentKey: fk, password: slots[0].password)
        #expect(idx == 0)
        #expect(payload.text == slots[0].text)
    }
}
