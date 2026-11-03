//
//  SavedCopyTests.swift
//  BurnPonyTests
//
//  Saved copies of sent notes. The crypto core takes SecKeys, so these tests
//  inject a software P-256 pair (no token, no access control) and never touch
//  the Keychain or the Secure Enclave. Also covers the auto-delete cutoff.
//

import Testing
import Foundation
import Security
@testable import BurnPony

private func softwareKeyPair() throws -> (privateKey: SecKey, publicKey: SecKey) {
    let attributes: [String: Any] = [
        kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
        kSecAttrKeySizeInBits as String: 256,
    ]
    let privateKey = try #require(SecKeyCreateRandomKey(attributes as CFDictionary, nil))
    let publicKey = try #require(SecKeyCopyPublicKey(privateKey))
    return (privateKey, publicKey)
}

struct SavedCopyCryptoTests {

    @Test
    func roundTripWithInjectedKeyPair() throws {
        let keys = try softwareKeyPair()
        let text = "Meet at the north gate at 6.\nBring the blue folder. \u{1F525}"
        let sealed = try SavedCopyCrypto.seal(text, noteID: "AbC123xyz", publicKey: keys.publicKey)
        #expect(try SavedCopyCrypto.open(sealed, noteID: "AbC123xyz", privateKey: keys.privateKey) == text)
    }

    @Test
    func emptyTextRoundTrips() throws {
        let keys = try softwareKeyPair()
        let sealed = try SavedCopyCrypto.seal("", noteID: "n1", publicKey: keys.publicKey)
        #expect(try SavedCopyCrypto.open(sealed, noteID: "n1", privateKey: keys.privateKey) == "")
    }

    @Test
    func firstByteIsFormatVersion() throws {
        let keys = try softwareKeyPair()
        let sealed = try SavedCopyCrypto.seal("hello", noteID: "n1", publicKey: keys.publicKey)
        #expect(SavedCopyCrypto.formatVersion == 0x01)
        #expect(sealed.first == 0x01)
        #expect(sealed.range(of: Data("hello".utf8)) == nil)
    }

    @Test
    func unknownVersionIsRejected() throws {
        let keys = try softwareKeyPair()
        var sealed = try SavedCopyCrypto.seal("hello", noteID: "n1", publicKey: keys.publicKey)
        sealed[sealed.startIndex] = 0x02
        #expect(throws: SavedCopyError.unsupportedVersion) {
            _ = try SavedCopyCrypto.open(sealed, noteID: "n1", privateKey: keys.privateKey)
        }
        #expect(throws: SavedCopyError.unsupportedVersion) {
            _ = try SavedCopyCrypto.open(Data(), noteID: "n1", privateKey: keys.privateKey)
        }
    }

    @Test
    func differentNoteIDIsRejected() throws {
        let keys = try softwareKeyPair()
        let sealed = try SavedCopyCrypto.seal("bound to one note", noteID: "note-A", publicKey: keys.publicKey)
        #expect(throws: SavedCopyError.noteMismatch) {
            _ = try SavedCopyCrypto.open(sealed, noteID: "note-B", privateKey: keys.privateKey)
        }
    }

    @Test
    func noteIDPrefixIsRejected() throws {
        // The 0x00 separator stops "abc" from matching a copy made for "abcd"
        // and the reverse.
        let keys = try softwareKeyPair()
        let sealed = try SavedCopyCrypto.seal("x", noteID: "abcd", publicKey: keys.publicKey)
        #expect(throws: SavedCopyError.noteMismatch) {
            _ = try SavedCopyCrypto.open(sealed, noteID: "abc", privateKey: keys.privateKey)
        }
        let shorter = try SavedCopyCrypto.seal("x", noteID: "abc", publicKey: keys.publicKey)
        #expect(throws: SavedCopyError.noteMismatch) {
            _ = try SavedCopyCrypto.open(shorter, noteID: "abcd", privateKey: keys.privateKey)
        }
    }

    @Test
    func wrongKeyFailsToOpen() throws {
        let keys = try softwareKeyPair()
        let other = try softwareKeyPair()
        let sealed = try SavedCopyCrypto.seal("x", noteID: "n1", publicKey: keys.publicKey)
        #expect(throws: SavedCopyError.openFailed) {
            _ = try SavedCopyCrypto.open(sealed, noteID: "n1", privateKey: other.privateKey)
        }
    }

    @Test
    func tamperedBytesFailToOpen() throws {
        let keys = try softwareKeyPair()
        var sealed = try SavedCopyCrypto.seal("integrity", noteID: "n1", publicKey: keys.publicKey)
        sealed[sealed.endIndex - 1] ^= 0x01
        #expect(throws: SavedCopyError.openFailed) {
            _ = try SavedCopyCrypto.open(sealed, noteID: "n1", privateKey: keys.privateKey)
        }
    }

    @Test
    func sealingTwiceDiffers() throws {
        let keys = try softwareKeyPair()
        let a = try SavedCopyCrypto.seal("same", noteID: "n1", publicKey: keys.publicKey)
        let b = try SavedCopyCrypto.seal("same", noteID: "n1", publicKey: keys.publicKey)
        #expect(a != b)
    }
}

struct SavedCopyRetentionTests {

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private let now = Date(timeIntervalSince1970: 1_793_000_000)

    @Test
    func neverMeansNoCutoff() {
        #expect(SavedCopyRetention.cutoff(maxAgeDays: 0, now: now, calendar: utc) == nil)
        #expect(!SavedCopyRetention.isPastRetention(
            createdAt: now.addingTimeInterval(-400 * 86_400), maxAgeDays: 0, now: now, calendar: utc))
    }

    @Test(arguments: [7, 30, 90])
    func cutoffIsExactlyThatManyDaysBack(days: Int) {
        let cutoff = SavedCopyRetention.cutoff(maxAgeDays: days, now: now, calendar: utc)
        #expect(cutoff == now.addingTimeInterval(-Double(days) * 86_400))
    }

    @Test
    func olderThanCutoffIsCleared() {
        let day: TimeInterval = 86_400
        #expect(SavedCopyRetention.isPastRetention(
            createdAt: now.addingTimeInterval(-8 * day), maxAgeDays: 7, now: now, calendar: utc))
        #expect(SavedCopyRetention.isPastRetention(
            createdAt: now.addingTimeInterval(-7 * day - 1), maxAgeDays: 7, now: now, calendar: utc))
    }

    @Test
    func atOrNewerThanCutoffIsKept() {
        let day: TimeInterval = 86_400
        #expect(!SavedCopyRetention.isPastRetention(
            createdAt: now.addingTimeInterval(-7 * day), maxAgeDays: 7, now: now, calendar: utc))
        #expect(!SavedCopyRetention.isPastRetention(
            createdAt: now.addingTimeInterval(-6 * day), maxAgeDays: 7, now: now, calendar: utc))
        #expect(!SavedCopyRetention.isPastRetention(
            createdAt: now, maxAgeDays: 7, now: now, calendar: utc))
    }

    @Test
    func choicesMatchSettings() {
        #expect(SavedCopyRetention.maxAgeChoices.map(\.1) == [0, 7, 30, 90])
    }
}
