//
//  BurnPonyComposeV2Tests.swift
//  BurnPonyTests
//
//  Round-trips the app-facing v2 compose helpers (which generate random
//  material) back through the frozen decrypt path. Complements the byte-exact
//  vector tests in BurnPonyCryptoV2Tests.
//

import Testing
import Foundation
@testable import BurnPony

struct BurnPonyComposeV2DecoyTests {

    @Test
    func decoyRoundTripsEachCompartment() throws {
        let (env, fk) = try BurnPonyComposeV2.decoy(
            compartments: [(text: "grocery decoy", password: "d1"),
                           (text: "the real secret", password: "d2")],
            autoHideSeconds: 0)
        let (p0, i0) = try BurnPonyCryptoV2.decoyDecrypt(envelope: env, fragmentKey: fk, password: "d1")
        #expect(i0 == 0)
        #expect(p0.text == "grocery decoy")
        let (p1, i1) = try BurnPonyCryptoV2.decoyDecrypt(envelope: env, fragmentKey: fk, password: "d2")
        #expect(i1 == 1)
        #expect(p1.text == "the real secret")
    }

    @Test
    func decoyWrongPasswordRevealsNothing() throws {
        let (env, fk) = try BurnPonyComposeV2.decoy(
            compartments: [(text: "a", password: "p1"), (text: "b", password: "p2")],
            autoHideSeconds: 0)
        #expect(throws: BurnPonyCryptoError.decryptionFailed) {
            _ = try BurnPonyCryptoV2.decoyDecrypt(envelope: env, fragmentKey: fk, password: "wrong")
        }
    }

    @Test
    func decoyIsAlwaysFullSlotCountAndSlotted() throws {
        // Two real compartments still produce the fixed slot count, so a decoy
        // note is indistinguishable from a note with more real compartments.
        let (env, _) = try BurnPonyComposeV2.decoy(
            compartments: [(text: "x", password: "p1"), (text: "y", password: "p2")],
            autoHideSeconds: 0)
        #expect(env.pw == true)
        let ct = try #require(Data(base64Encoded: env.ct))
        #expect(ct.count % BurnPonyCryptoV2.decoySlots == 0)
    }
}

struct BurnPonyComposeV2ThresholdTests {

    @Test
    func thresholdAnyTOfNReconstruct() throws {
        let (env, frags) = try BurnPonyComposeV2.threshold(
            text: "split note", autoHideSeconds: 0, t: 2, n: 3, passwords: ["k1", "k2", nil])
        #expect(frags.count == 3)
        let a = try BurnPonyCryptoV2.thresholdDecrypt(envelope: env, shares: [(frags[0], "k1"), (frags[2], nil)])
        #expect(a.text == "split note")
        let b = try BurnPonyCryptoV2.thresholdDecrypt(envelope: env, shares: [(frags[1], "k2"), (frags[2], nil)])
        #expect(b.text == "split note")
    }

    @Test
    func thresholdInsufficientSharesFail() throws {
        let (env, frags) = try BurnPonyComposeV2.threshold(
            text: "n", autoHideSeconds: 0, t: 2, n: 3, passwords: [nil, nil, nil])
        #expect(throws: (any Error).self) {
            _ = try BurnPonyCryptoV2.thresholdDecrypt(envelope: env, shares: [(frags[0], nil)])
        }
    }

    @Test
    func thresholdWrongKeyPasswordFails() throws {
        let (_, frags) = try BurnPonyComposeV2.threshold(
            text: "n", autoHideSeconds: 0, t: 2, n: 2, passwords: ["k1", "k2"])
        #expect(throws: BurnPonyCryptoError.decryptionFailed) {
            _ = try BurnPonyCryptoV2.unwrapShare(fragment: frags[0], password: "wrong")
        }
    }
}
