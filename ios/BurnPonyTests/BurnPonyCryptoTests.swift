//
//  BurnPonyCryptoTests.swift
//  BurnPonyTests
//
//  Phase 1 cross-implementation verification. Every vector here must also
//  pass in web/crypto-test.html. If either side changes, both must be
//  re-proven against regenerated vectors.
//

import Testing
import Foundation
import CryptoKit
@testable import BurnPony

struct VectorEnvelope: Codable {
    let v: Int
    let pw: Bool
    let salt: String
    let nonce: String
    let ct: String
}

struct Vector: Codable, CustomTestStringConvertible {
    let name: String
    let keyFragment: String
    let salt: String
    let nonce: String
    let password: String?
    let plaintextPayload: String
    let derivedKey: String
    let ciphertext: String
    let envelope: VectorEnvelope

    var testDescription: String { name }
}

struct VectorSuite: Codable {
    let version: Int
    let vectors: [Vector]
}

enum TestVectors {
    static let suite: VectorSuite = {
        let data = Data(burnPonyTestVectorsJSON.utf8)
        return try! JSONDecoder().decode(VectorSuite.self, from: data)
    }()
}

struct PayloadFields: Codable {
    let v: Int
    let t: String
    let ah: Int
    /// Absent on the five pre-flag vectors, present on v6 and v7.
    let ns: Bool?

    var noSelect: Bool { ns == true }
}

struct BurnPonyCryptoVectorTests {

    @Test(arguments: TestVectors.suite.vectors)
    func fragmentRoundTrip(vector: Vector) throws {
        let key = try BurnPonyCrypto.fragmentDecode(vector.keyFragment)
        #expect(key.count == 32)
        #expect(BurnPonyCrypto.fragmentEncode(key) == vector.keyFragment)
    }

    @Test(arguments: TestVectors.suite.vectors)
    func keyDerivationMatchesGroundTruth(vector: Vector) throws {
        let fragmentKey = try BurnPonyCrypto.fragmentDecode(vector.keyFragment)
        let salt = try #require(Data(base64Encoded: vector.salt))
        let derived = try BurnPonyCrypto.deriveKey(fragmentKey: fragmentKey, salt: salt, password: vector.password)
        let derivedData = derived.withUnsafeBytes { Data($0) }
        #expect(derivedData.base64EncodedString() == vector.derivedKey)
    }

    @Test(arguments: TestVectors.suite.vectors)
    func encryptionReproducesCiphertextExactly(vector: Vector) throws {
        let fragmentKey = try BurnPonyCrypto.fragmentDecode(vector.keyFragment)
        let salt = try #require(Data(base64Encoded: vector.salt))
        let nonce = try #require(Data(base64Encoded: vector.nonce))
        let fields = try JSONDecoder().decode(PayloadFields.self, from: Data(vector.plaintextPayload.utf8))
        let envelope = try BurnPonyCrypto.encryptNote(
            text: fields.t,
            autoHideSeconds: fields.ah,
            fragmentKey: fragmentKey,
            salt: salt,
            nonce: nonce,
            password: vector.password,
            noSelect: fields.noSelect
        )
        #expect(envelope.ct == vector.ciphertext)
        #expect(envelope.pw == vector.envelope.pw)
        #expect(envelope.salt == vector.envelope.salt)
        #expect(envelope.nonce == vector.envelope.nonce)
        #expect(envelope.v == 1)
    }

    @Test(arguments: TestVectors.suite.vectors)
    func decryptionReproducesPayload(vector: Vector) throws {
        let fragmentKey = try BurnPonyCrypto.fragmentDecode(vector.keyFragment)
        let envelope = NoteEnvelope(
            v: vector.envelope.v,
            pw: vector.envelope.pw,
            salt: vector.envelope.salt,
            nonce: vector.envelope.nonce,
            ct: vector.envelope.ct
        )
        let payload = try BurnPonyCrypto.decryptNote(envelope: envelope, fragmentKey: fragmentKey, password: vector.password)
        let expected = try JSONDecoder().decode(PayloadFields.self, from: Data(vector.plaintextPayload.utf8))
        #expect(payload.v == 1)
        #expect(payload.text == expected.t)
        #expect(payload.autoHideSeconds == expected.ah)
        #expect(payload.noSelect == expected.noSelect)
    }

    @Test(arguments: TestVectors.suite.vectors)
    func payloadSerializationMatchesGroundTruthBytes(vector: Vector) throws {
        let fields = try JSONDecoder().decode(PayloadFields.self, from: Data(vector.plaintextPayload.utf8))
        let serialized = BurnPonyCrypto.payloadJSON(text: fields.t, autoHideSeconds: fields.ah, noSelect: fields.noSelect)
        #expect(serialized == vector.plaintextPayload)
    }
}

struct BurnPonyCryptoNegativeTests {

    @Test
    func wrongPasswordFailsAuthentication() throws {
        let vector = try #require(TestVectors.suite.vectors.first { $0.name == "v3-password-simple" })
        let fragmentKey = try BurnPonyCrypto.fragmentDecode(vector.keyFragment)
        let envelope = NoteEnvelope(
            v: 1,
            pw: true,
            salt: vector.envelope.salt,
            nonce: vector.envelope.nonce,
            ct: vector.envelope.ct
        )
        #expect(throws: BurnPonyCryptoError.decryptionFailed) {
            _ = try BurnPonyCrypto.decryptNote(envelope: envelope, fragmentKey: fragmentKey, password: "wrong horse battery staple")
        }
    }

    @Test
    func missingPasswordFailsAuthentication() throws {
        let vector = try #require(TestVectors.suite.vectors.first { $0.name == "v3-password-simple" })
        let fragmentKey = try BurnPonyCrypto.fragmentDecode(vector.keyFragment)
        let envelope = NoteEnvelope(
            v: 1,
            pw: true,
            salt: vector.envelope.salt,
            nonce: vector.envelope.nonce,
            ct: vector.envelope.ct
        )
        #expect(throws: BurnPonyCryptoError.decryptionFailed) {
            _ = try BurnPonyCrypto.decryptNote(envelope: envelope, fragmentKey: fragmentKey, password: nil)
        }
    }

    @Test
    func tamperedCiphertextFailsAuthentication() throws {
        let vector = try #require(TestVectors.suite.vectors.first { $0.name == "v1-basic-no-password" })
        let fragmentKey = try BurnPonyCrypto.fragmentDecode(vector.keyFragment)
        var ct = try #require(Data(base64Encoded: vector.envelope.ct))
        ct[0] ^= 0xFF
        let envelope = NoteEnvelope(
            v: 1,
            pw: false,
            salt: vector.envelope.salt,
            nonce: vector.envelope.nonce,
            ct: ct.base64EncodedString()
        )
        #expect(throws: BurnPonyCryptoError.decryptionFailed) {
            _ = try BurnPonyCrypto.decryptNote(envelope: envelope, fragmentKey: fragmentKey, password: nil)
        }
    }

    @Test
    func wrongFragmentKeyFailsAuthentication() throws {
        let vector = try #require(TestVectors.suite.vectors.first { $0.name == "v1-basic-no-password" })
        let wrongKey = Data(repeating: 0xAB, count: 32)
        let envelope = NoteEnvelope(
            v: 1,
            pw: false,
            salt: vector.envelope.salt,
            nonce: vector.envelope.nonce,
            ct: vector.envelope.ct
        )
        #expect(throws: BurnPonyCryptoError.decryptionFailed) {
            _ = try BurnPonyCrypto.decryptNote(envelope: envelope, fragmentKey: wrongKey, password: nil)
        }
    }

    @Test
    func unsupportedEnvelopeVersionIsRejected() throws {
        let vector = try #require(TestVectors.suite.vectors.first { $0.name == "v1-basic-no-password" })
        let fragmentKey = try BurnPonyCrypto.fragmentDecode(vector.keyFragment)
        let envelope = NoteEnvelope(
            v: 2,
            pw: false,
            salt: vector.envelope.salt,
            nonce: vector.envelope.nonce,
            ct: vector.envelope.ct
        )
        #expect(throws: BurnPonyCryptoError.unsupportedVersion) {
            _ = try BurnPonyCrypto.decryptNote(envelope: envelope, fragmentKey: fragmentKey, password: nil)
        }
    }

    @Test
    func malformedFragmentIsRejected() {
        #expect(throws: BurnPonyCryptoError.badFragmentKey) {
            _ = try BurnPonyCrypto.fragmentDecode("tooShort")
        }
        #expect(throws: BurnPonyCryptoError.badFragmentKey) {
            _ = try BurnPonyCrypto.fragmentDecode("!!!not-base64url-at-all!!!")
        }
    }

    @Test
    func oversizedNoteIsRejected() {
        let text = String(repeating: "a", count: BurnPonyLimits.maxNoteCharacters + 1)
        #expect(throws: BurnPonyCryptoError.encodingFailed) {
            _ = try BurnPonyCrypto.encryptNote(text: text, autoHideSeconds: 0, password: nil)
        }
    }
}

struct BurnPonyCryptoCanonicalizationTests {

    @Test
    func trailingWhitespaceForgiven() throws {
        let vector = try #require(TestVectors.suite.vectors.first { $0.name == "v3-password-simple" })
        let fragmentKey = try BurnPonyCrypto.fragmentDecode(vector.keyFragment)
        let envelope = NoteEnvelope(
            v: 1, pw: true,
            salt: vector.envelope.salt, nonce: vector.envelope.nonce, ct: vector.envelope.ct
        )
        let payload = try BurnPonyCrypto.decryptNote(
            envelope: envelope, fragmentKey: fragmentKey,
            password: "correct horse battery staple \n"
        )
        #expect(payload.text == "meet at the usual place, 7pm")
    }

    @Test
    func decomposedUnicodePassphraseForgiven() throws {
        let vector = try #require(TestVectors.suite.vectors.first { $0.name == "v4-password-unicode" })
        let fragmentKey = try BurnPonyCrypto.fragmentDecode(vector.keyFragment)
        let envelope = NoteEnvelope(
            v: 1, pw: true,
            salt: vector.envelope.salt, nonce: vector.envelope.nonce, ct: vector.envelope.ct
        )
        let decomposed = try #require(vector.password).decomposedStringWithCanonicalMapping
        let payload = try BurnPonyCrypto.decryptNote(
            envelope: envelope, fragmentKey: fragmentKey, password: decomposed
        )
        #expect(payload.v == 1)
    }

    @Test
    func capitalizationStillRejected() throws {
        let vector = try #require(TestVectors.suite.vectors.first { $0.name == "v3-password-simple" })
        let fragmentKey = try BurnPonyCrypto.fragmentDecode(vector.keyFragment)
        let envelope = NoteEnvelope(
            v: 1, pw: true,
            salt: vector.envelope.salt, nonce: vector.envelope.nonce, ct: vector.envelope.ct
        )
        #expect(throws: BurnPonyCryptoError.decryptionFailed) {
            _ = try BurnPonyCrypto.decryptNote(
                envelope: envelope, fragmentKey: fragmentKey,
                password: "Correct horse battery staple"
            )
        }
    }
}

struct BurnPonyCryptoRoundTripTests {

    @Test
    func randomRoundTripNoPassword() throws {
        let text = "Round trip \u{1F434}\u{1F525} with random material and \"quotes\" plus a\nnewline."
        let result = try BurnPonyCrypto.encryptNote(text: text, autoHideSeconds: 15, password: nil)
        let payload = try BurnPonyCrypto.decryptNote(envelope: result.envelope, fragmentKey: result.fragmentKey, password: nil)
        #expect(payload.text == text)
        #expect(payload.autoHideSeconds == 15)
        #expect(result.envelope.pw == false)
    }

    @Test
    func randomRoundTripWithPassword() throws {
        let text = "Second factor round trip."
        let result = try BurnPonyCrypto.encryptNote(text: text, autoHideSeconds: 0, password: "swordfish")
        let payload = try BurnPonyCrypto.decryptNote(envelope: result.envelope, fragmentKey: result.fragmentKey, password: "swordfish")
        #expect(payload.text == text)
        #expect(result.envelope.pw == true)
        #expect(throws: BurnPonyCryptoError.decryptionFailed) {
            _ = try BurnPonyCrypto.decryptNote(envelope: result.envelope, fragmentKey: result.fragmentKey, password: "sword-fish")
        }
    }

    @Test
    func maximumLengthNoteRoundTrips() throws {
        let text = String(repeating: "b", count: BurnPonyLimits.maxNoteCharacters)
        let result = try BurnPonyCrypto.encryptNote(text: text, autoHideSeconds: 0, password: nil)
        let payload = try BurnPonyCrypto.decryptNote(envelope: result.envelope, fragmentKey: result.fragmentKey, password: nil)
        #expect(payload.text.count == BurnPonyLimits.maxNoteCharacters)
    }

    @Test
    func shareLinkAssembly() {
        let key = Data(repeating: 0x01, count: 32)
        let link = BurnPonyCrypto.shareLink(baseURL: "https://burnpony.app", noteID: "abc123XYZ", fragmentKey: key)
        #expect(link == "https://burnpony.app/n/abc123XYZ#AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE")
        #expect(!link.contains("="))
    }

    @Test
    func shareLinkFragmentFlags() {
        let key = Data(repeating: 0x01, count: 32)
        let base = "https://burnpony.app/n/abc123XYZ#AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE"
        #expect(BurnPonyCrypto.shareLink(baseURL: "https://burnpony.app", noteID: "abc123XYZ", fragmentKey: key, hasPassword: true, hasReceipt: false) == base + ".p")
        #expect(BurnPonyCrypto.shareLink(baseURL: "https://burnpony.app", noteID: "abc123XYZ", fragmentKey: key, hasPassword: false, hasReceipt: true) == base + ".r")
        #expect(BurnPonyCrypto.shareLink(baseURL: "https://burnpony.app", noteID: "abc123XYZ", fragmentKey: key, hasPassword: true, hasReceipt: true) == base + ".pr")
        #expect(BurnPonyCrypto.shareLink(baseURL: "https://burnpony.app", noteID: "abc123XYZ", fragmentKey: key, hasPassword: false, hasReceipt: false) == base)
    }

    @Test
    func shareLinkInstantOpenFlag() {
        let key = Data(repeating: 0x01, count: 32)
        let base = "https://burnpony.app/n/abc123XYZ#AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE"
        #expect(BurnPonyCrypto.shareLink(baseURL: "https://burnpony.app", noteID: "abc123XYZ", fragmentKey: key, hasPassword: false, hasReceipt: false, instantOpen: true) == base + ".i")
        #expect(BurnPonyCrypto.shareLink(baseURL: "https://burnpony.app", noteID: "abc123XYZ", fragmentKey: key, hasPassword: true, hasReceipt: false, instantOpen: true) == base + ".pi")
        // A receipt wins: the instant-open flag is dropped.
        #expect(BurnPonyCrypto.shareLink(baseURL: "https://burnpony.app", noteID: "abc123XYZ", fragmentKey: key, hasPassword: false, hasReceipt: true, instantOpen: true) == base + ".r")
        #expect(BurnPonyCrypto.shareLink(baseURL: "https://burnpony.app", noteID: "abc123XYZ", fragmentKey: key, hasPassword: true, hasReceipt: true, instantOpen: true) == base + ".pr")
        #expect(BurnPonyCrypto.shareLink(baseURL: "https://burnpony.app", noteID: "abc123XYZ", fragmentKey: key, hasPassword: false, hasReceipt: false, instantOpen: false) == base)
    }
}
