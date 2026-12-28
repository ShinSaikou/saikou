import SwiftUI
import SaikouRuntime

struct SourcePreference: Decodable, Sendable {
    let type: String
    let key: String?
    let title: String?
    let summary: String?
    let visible: Bool
    let enabled: Bool
    let entries: [String]?
    let entryValues: [String]?
    let value: JSONValue?
    let `default`: JSONValue?
    let text: String?
    var current: JSONValue { value ?? self.default ?? .null }
    var name: String { title ?? key ?? "Setting" }
}

private struct PreferenceChange: Encodable, Sendable {
    let sourceId: String
    let index: Int
    let key: String?
    let value: JSONValue
}
private struct PreferenceResult: Decodable, Sendable {
    let accepted: Bool
    let preferences: [SourcePreference]
}

struct SourceSettings: View {
    let source: Source
    @Environment(RuntimeModel.self) private var runtime
    @Environment(Catalog.self) private var catalog
    @Environment(\.palette) private var colors
    @State private var preferences: [SourcePreference] = []
    @State private var loading = false
    @State private var failure: String?
    @State private var editIndex: Int?
    @State private var draft = ""
    var body: some View {
        SettingsPage(source.name) {
            Toggle("Pin source", isOn: Binding(get: { catalog.preferences.pinned.contains(source.id) }, set: { pinned in
                if pinned { catalog.preferences.pinned.insert(source.id) }
                else { catalog.preferences.pinned.remove(source.id) }
            }))
            LabeledContent("Language", value: languageName(source.lang))
            if let address = source.baseUrl { Text(address).font(.footnote).textSelection(.enabled) }
            if source.isConfigurable {
                SectionCaption("Source settings")
                if loading { ProgressView() }
                if let failure { Text(failure).font(.footnote).foregroundStyle(.red) }
                ForEach(preferences.indices, id: \.self) { i in
                    let pref = preferences[i]
                    if pref.visible {
                        VStack(alignment: .leading, spacing: 6) {
                            control(pref, index: i)
                            if let summary = pref.summary, !summary.isEmpty {
                                Text(summary).font(.footnote).foregroundStyle(colors.muted)
                            }
                        }.disabled(!pref.enabled || loading)
                        Divider()
                    }
                }
            }
        }
        .task(id: runtime.host != nil) {
            guard source.isConfigurable, let host = runtime.host else { return }
            loading = true
            defer { loading = false }
            do { preferences = try await host.call("source.preferences", SourceIDParams(sourceId: source.id)) }
            catch { failure = message(error) }
        }
        .alert("Edit source setting", isPresented: Binding(get: { editIndex != nil }, set: { if !$0 { editIndex = nil } }),
               presenting: editIndex) { index in
            TextField("Value", text: $draft).autocorrectionDisabled().textInputAutocapitalization(.never)
            Button("Save") { save(index, .string(draft)) }
            Button("Cancel", role: .cancel) {}
        } message: { index in Text(preferences[index].name) }
    }

    @ViewBuilder private func control(_ pref: SourcePreference, index: Int) -> some View {
        let options = Array(zip(pref.entries ?? [], pref.entryValues ?? []))
        switch pref.type {
        case "switch", "checkBox":
            Toggle(pref.name, isOn: Binding(get: { pref.current == .bool(true) }, set: { save(index, .bool($0)) }))
        case "editText":
            Button(pref.name) {
                if case .string(let value) = pref.current { draft = value } else { draft = pref.text ?? "" }
                editIndex = index
            }
        case "list":
            Menu {
                ForEach(options.indices, id: \.self) { i in
                    let option = options[i]
                    Button { save(index, .string(option.1)) } label: {
                        if pref.current == .string(option.1) { Label(option.0, image: .done) }
                        else { Text(option.0) }
                    }
                }
            } label: { LabeledContent(pref.name, value: options.first { pref.current == .string($0.1) }?.0 ?? "Choose") }
        case "multiSelectList":
            DisclosureGroup(pref.name) {
                ForEach(options.indices, id: \.self) { i in
                    let option = options[i]
                    let value = JSONValue.string(option.1)
                    let selected: [JSONValue] = { if case .array(let array) = pref.current { return array }; return [] }()
                    Toggle(option.0, isOn: Binding(get: { selected.contains(value) }, set: { checked in
                        save(index, .array(checked ? selected + [value] : selected.filter { $0 != value }))
                    }))
                }
            }
        default: Text(pref.name)
        }
    }

    private func save(_ index: Int, _ value: JSONValue) {
        guard !loading, let host = runtime.host, preferences.indices.contains(index) else { return }
        let params = PreferenceChange(sourceId: source.id, index: index, key: preferences[index].key, value: value)
        loading = true
        failure = nil
        Task {
            defer { loading = false }
            do {
                let response: PreferenceResult = try await host.call("source.setPreference", params)
                preferences = response.preferences
                if !response.accepted { failure = "The source declined this change." }
            } catch { failure = message(error) }
        }
    }
}
