//
//  LabelStore.swift
//  BurnPony
//
//  Device-local note labels, shared with the notification service extension
//  through the app group. Labels never leave the device: they are not part
//  of the note payload, the envelope, or any API request. If the app group
//  entitlement is missing, standard UserDefaults keeps the app-side features
//  working and only the notification rewrite degrades to the generic text.
//

import Foundation

enum LabelStore {
    static let appGroupID = "group.com.burnpony.app"
    private static let mapKey = "noteLabels"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    static func label(for noteID: String) -> String? {
        (defaults.dictionary(forKey: mapKey) as? [String: String])?[noteID]
    }

    static func set(label: String, for noteID: String) {
        var map = (defaults.dictionary(forKey: mapKey) as? [String: String]) ?? [:]
        map[noteID] = label
        defaults.set(map, forKey: mapKey)
    }

    static func remove(for noteID: String) {
        var map = (defaults.dictionary(forKey: mapKey) as? [String: String]) ?? [:]
        map.removeValue(forKey: noteID)
        defaults.set(map, forKey: mapKey)
    }
}
