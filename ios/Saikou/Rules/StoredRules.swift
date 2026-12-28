import Foundation

/// Settings that are stored together.
protocol StoredRules: Codable, Equatable, SettingGroup {
    init()
}

extension StoredRules {
    /// What an earlier version didn't store yet has its default.
    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key), let stored = try? jsonObject(data),
              let usual = try? jsonObject(JSONEncoder().encode(Self())),
              let all = try? jsonBytes(usual.merging(stored) { $1 }) else { return Self() }
        return (try? JSONDecoder().decode(Self.self, from: all)) ?? Self()
    }

    func save(to defaults: UserDefaults = .standard) { defaults.set(try? JSONEncoder().encode(self), forKey: Self.key) }

    static func change(_ change: (inout Self) -> Void) {
        var rules = load()
        change(&rules)
        rules.save()
    }
}

/// The categories a setting is for, by key. `NewTitles.none` stands for having no category.
struct CategoryRule: Codable, Equatable {
    var include: Set<String> = []
    var exclude: Set<String> = []

    /// Whether a title in these categories is meant. An excluded one wins, and with none included all
    /// of them are.
    func allows(_ own: Set<String>) -> Bool {
        exclude.isDisjoint(with: own) && (include.isEmpty || !include.isDisjoint(with: own))
    }

    subscript(_ key: String) -> UpdateRule {
        get { include.contains(key) ? .include : exclude.contains(key) ? .exclude : .any }
        set {
            include.remove(key)
            exclude.remove(key)
            if newValue == .include { include.insert(key) } else if newValue == .exclude { exclude.insert(key) }
        }
    }
}

extension [String: SyncCategory] {
    /// The keys of a title's categories. One that was renamed on another device kept its key, so the
    /// name alone doesn't tell it.
    func keys(of names: [String]?) -> Set<String> {
        let keys = Set((names ?? []).filter { !$0.isEmpty }.map(key(for:)))
        return keys.isEmpty ? [NewTitles.none] : keys
    }
}

enum Rules {
    /// Takes over what earlier versions stored on its own.
    static func migrate(_ defaults: UserDefaults = .standard) {
        if let count = defaults.object(forKey: "downloadAhead") as? Int {
            var rules = DownloadRules.load(from: defaults)
            rules.ahead = count
            rules.save(to: defaults)
            defaults.removeObject(forKey: "downloadAhead")
        }
        if let on = defaults.object(forKey: "refreshChapters") as? Bool {
            var rules = UpdateRules.load(from: defaults)
            rules.hours = on ? 12 : 0
            rules.save(to: defaults)
            defaults.removeObject(forKey: "refreshChapters")
        }
    }

    /// A category's key comes from its name, so the settings have to follow it. Nil is for one that
    /// was deleted.
    static func renamed(category old: String, to new: String?, _ defaults: UserDefaults = .standard) {
        func moved(_ keys: Set<String>) -> Set<String> {
            keys.contains(old) ? keys.subtracting([old]).union([new].compactMap(\.self)) : keys
        }
        func moved(_ rule: CategoryRule) -> CategoryRule { CategoryRule(include: moved(rule.include), exclude: moved(rule.exclude)) }
        guard old != new else { return }
        var downloads = DownloadRules.load(from: defaults), updates = UpdateRules.load(from: defaults)
        downloads.keep = moved(downloads.keep)
        downloads.categories = moved(downloads.categories)
        updates.categories = moved(updates.categories)
        var upcoming = UpcomingRules.load(from: defaults)
        upcoming.categories = moved(upcoming.categories)
        upcoming.save(to: defaults)
        downloads.save(to: defaults)
        updates.save(to: defaults)
        if defaults.string(forKey: NewTitles.key) == old { defaults.set(new ?? NewTitles.ask, forKey: NewTitles.key) }
    }
}
