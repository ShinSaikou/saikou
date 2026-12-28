import SaikouRuntime
import SwiftUI

struct SourcePreferences: Codable, SettingGroup {
    static let key = "sources.preferences"

    /// The languages to show. Nil until the sources have been read once, and everything shows until then.
    var languages: Set<String>?
    var hiddenLanguages: Set<String> = []
    var hiddenSources: Set<String> = []
    var pinned: Set<String> = []
    var hideAdult = false
    var hideSaved: Bool?
    var lastUsed: String?

    func includes(language: String) -> Bool { languages?.contains(language) ?? !hiddenLanguages.contains(language) }
    func includes(_ source: Source) -> Bool {
        includes(language: source.lang) && !hiddenSources.contains(source.id)
            && !(hideAdult && source.contentWarning == .nsfw)
    }

    /// At first English, the phone's language, the extensions for several languages, and whatever is
    /// installed already.
    mutating func settleLanguages(installed: [Source], phone: String? = Locale.current.language.languageCode?.identifier) {
        guard languages == nil else { return }
        languages = Set(["all", "en", phone].compactMap { $0 } + installed.map(\.lang)).subtracting(hiddenLanguages)
        hiddenLanguages = []
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key),
              let saved = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return saved
    }
    func save(to defaults: UserDefaults = .standard) {
        if let value = try? JSONEncoder().encode(self) { defaults.set(value, forKey: Self.key) }
    }
}

/// Settings > Browse.
struct BrowsePreferences: View {
    @Environment(Catalog.self) private var catalog
    var body: some View {
        @Bindable var catalog = catalog
        SettingsPage("Browse") {
            OptionLink("Languages", .translate, "Languages of the sources and extensions to show") { LanguageFilter() }
            OptionLink("Extension repositories", .puzzle, "Where extensions come from") { RepositoriesScreen() }
            Toggle(isOn: Binding(get: { !catalog.preferences.hideAdult }, set: { catalog.preferences.hideAdult = !$0 })) {
                label("Show mature sources", "Show sources marked with a content warning")
            }
            Toggle(isOn: Binding(get: { catalog.preferences.hideSaved == true }, set: { catalog.preferences.hideSaved = $0 })) {
                label("Hide library entries", "Hide entries already in the library from browse lists")
            }
        }
    }

    private func label(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// Which languages show, for the extensions; with `sources` also which sources.
struct LanguageFilter: View {
    var sources = false
    @Environment(Catalog.self) private var catalog
    @Environment(RuntimeModel.self) private var runtime
    @Environment(\.palette) private var colors

    var body: some View {
        let languages = Set(catalog.sources.map(\.lang) + (sources ? [] : catalog.availableLanguages))
        VStack(spacing: 0) {
            ScreenBar(sources ? "Sources" : "Languages", back: true) { EmptyView() }
            if languages.isEmpty {
                NoResults(title: sources ? "No installed source found" : "Languages appear here after you add a repository.")
                    .frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(languages.sorted(by: Catalog.languageOrder), id: \.self) { language in
                        Toggle(languageName(language), isOn: shown(language))
                            .padding(.horizontal, 16).frame(minHeight: 56).modifier(BareRow())
                        if sources && catalog.preferences.includes(language: language) {
                            ForEach(catalog.sources.filter { $0.lang == language }, id: \.id) { row($0) }
                        }
                    }.listRowBackground(colors.surface)
                }.listStyle(.plain).scrollContentBackground(.hidden)
            }
        }.screenSurface()
        .task(id: runtime.host != nil) {
            if let host = runtime.host { try? await catalog.reload(host, includeOffers: true) }
        }
    }

    private func row(_ source: Source) -> some View {
        let on = !catalog.preferences.hiddenSources.contains(source.id)
        return HStack(spacing: 16) {
            SourceIcon(source: source)
            Text(source.name).font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, alignment: .leading)
            Image(on ? .checkBox : .checkBoxOutlineBlank).foregroundStyle(on ? colors.accent : colors.muted)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .press(source.name, tap: { catalog.show(source, !on) }, hold: nil)
        .accessibilityAddTraits(on ? .isSelected : []).modifier(BareRow())
    }

    private func shown(_ language: String) -> Binding<Bool> {
        Binding(get: { catalog.preferences.includes(language: language) }, set: { catalog.preferences.setLanguage(language, shown: $0) })
    }
}

extension SourcePreferences {
    mutating func setLanguage(_ language: String, shown: Bool) {
        settleLanguages(installed: [])
        if shown { languages?.insert(language) } else { languages?.remove(language) }
    }
}

extension Catalog {
    func show(_ source: Source, _ shown: Bool) {
        if shown { preferences.hiddenSources.remove(source.id) } else { preferences.hiddenSources.insert(source.id) }
    }

    func pin(_ source: Source, _ pinned: Bool) {
        if pinned { preferences.pinned.insert(source.id) } else { preferences.pinned.remove(source.id) }
    }
}
