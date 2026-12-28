import Foundation

/// What a backup holds.
struct BackupOptions: Equatable, Sendable {
    var entries = true
    var categories = true
    var chapters = true
    var tracking = true
    var history = true
    /// Titles outside of the library that were read.
    var outside = true
    var settings = true
    var repositories = true
    var sourceSettings = true
    /// Sign-ins, and what sources call private.
    var secrets = false

    var isEmpty: Bool { !(entries || categories || settings || repositories || sourceSettings) }

    static let choices: [(name: String, path: WritableKeyPath<Self, Bool> & Sendable)] = [
        ("Library entries", \.entries), ("Categories", \.categories), ("Chapters", \.chapters), ("Tracking", \.tracking),
        ("Reading history", \.history), ("Entries read outside the library", \.outside), ("App settings", \.settings),
        ("Extension repositories", \.repositories), ("Source settings", \.sourceSettings), ("Private settings", \.secrets),
    ]
}

/// What to take from a backup.
struct RestoreOptions: Equatable, Sendable {
    var entries = true
    var categories = true
    var settings = true
    var repositories = true
    var sourceSettings = true
    var install = true

    /// Installing extensions is nothing to restore from a file by itself.
    var isEmpty: Bool { !(entries || categories || settings || repositories || sourceSettings) }

    static let choices: [(name: String, note: String?, path: WritableKeyPath<Self, Bool> & Sendable)] = [
        ("Library entries", nil, \.entries), ("Categories", nil, \.categories), ("App settings", nil, \.settings),
        ("Extension repositories", nil, \.repositories), ("Source settings", nil, \.sourceSettings),
        ("Install extensions", "After the restore, installs the extensions the backup’s sources come from, using only the " +
            "repositories you already had. Extensions from a repository the backup adds wait in the restore report until you " +
            "tap Install all.", \.install),
    ]
}
