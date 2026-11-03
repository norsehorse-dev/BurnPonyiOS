//
//  SavedCopyRetention.swift
//  BurnPony
//
//  Settings keys for saved copies and the age-based cleanup. Cleanup clears
//  only the encrypted copy; the SentNote record and its status stay.
//

import Foundation
import SwiftData

nonisolated enum SavedCopyRetention {
    static let enabledKey = "savedCopiesEnabled"
    static let maxAgeDaysKey = "savedCopiesMaxAgeDays"

    static let enabledDefault = false
    static let maxAgeDaysDefault = 0

    /// Display key and day count. 0 means keep until deleted by hand.
    static let maxAgeChoices: [(String, Int)] = [
        ("Never", 0), ("7 days", 7), ("30 days", 30), ("90 days", 90),
    ]

    static var storedEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? enabledDefault
    }
    static var storedMaxAgeDays: Int {
        UserDefaults.standard.object(forKey: maxAgeDaysKey) as? Int ?? maxAgeDaysDefault
    }

    /// Copies of notes created before this date are cleared. nil when
    /// copies never age out.
    static func cutoff(maxAgeDays: Int, now: Date, calendar: Calendar = .current) -> Date? {
        guard maxAgeDays > 0 else { return nil }
        return calendar.date(byAdding: .day, value: -maxAgeDays, to: now)
    }

    static func isPastRetention(createdAt: Date, maxAgeDays: Int, now: Date,
                                calendar: Calendar = .current) -> Bool {
        guard let cutoff = cutoff(maxAgeDays: maxAgeDays, now: now, calendar: calendar) else { return false }
        return createdAt < cutoff
    }

    /// Clears saved copies older than the stored max age. Applies whether
    /// or not new copies are still being saved, so copies kept after the
    /// setting was turned off still age out.
    @MainActor
    static func purgeExpired(in context: ModelContext, now: Date = Date()) {
        guard let cutoff = cutoff(maxAgeDays: storedMaxAgeDays, now: now) else { return }
        let descriptor = FetchDescriptor<SentNote>(predicate: #Predicate { $0.createdAt < cutoff })
        guard let old = try? context.fetch(descriptor) else { return }
        var changed = false
        for note in old where note.savedCopy != nil {
            note.savedCopy = nil
            changed = true
        }
        if changed { try? context.save() }
    }

    /// Clears every saved copy on this device, keeping the records.
    @MainActor
    static func deleteAll(in context: ModelContext) {
        guard let all = try? context.fetch(FetchDescriptor<SentNote>()) else { return }
        for note in all where note.savedCopy != nil {
            note.savedCopy = nil
        }
        try? context.save()
    }

    @MainActor
    static func hasAny(in context: ModelContext) -> Bool {
        guard let all = try? context.fetch(FetchDescriptor<SentNote>()) else { return false }
        return all.contains { $0.savedCopy != nil }
    }
}
