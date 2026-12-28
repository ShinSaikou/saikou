import SwiftUI

/// The categories a setting is for, with the sheet to choose them.
struct CategoryRow: View {
    let title: String
    let note: String
    let excludes: Bool
    @Binding var rule: CategoryRule
    @Environment(Library.self) private var library
    @Environment(\.palette) private var colors
    @State private var picking = false

    /// Each category can be included, left out, or neither.
    init(_ title: String, note: String, rule: Binding<CategoryRule>) {
        (self.title, self.note, excludes) = (title, note, true)
        _rule = rule
    }

    /// Each category is in the set or isn't.
    init(_ title: String, note: String, keys: Binding<Set<String>>) {
        (self.title, self.note, excludes) = (title, note, false)
        _rule = Binding { CategoryRule(include: keys.wrappedValue) } set: { keys.wrappedValue = $0.include }
    }

    var body: some View {
        if !library.shelves.isEmpty {
            Button { picking = true } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                    ForEach(summary, id: \.self) { Text($0).font(.footnote).foregroundStyle(colors.muted) }
                }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).sheet(isPresented: $picking) { 
                CategoryPicker(title: title, note: note, excludes: excludes, choices: choices, rule: rule) { rule = $0 }
            }
        }
    }

    private var choices: [(key: String, name: String)] { library.categoryChoices }

    private var summary: [String] {
        func names(_ keys: Set<String>) -> [String] { choices.filter { keys.contains($0.key) }.map(\.name) }
        let (include, exclude) = (names(rule.include), names(rule.exclude))
        guard excludes else { return [include.isEmpty ? "None" : include.joined(separator: ", ")] }
        let all = choices.count
        return [
            "Include: " + (exclude.count == all ? "None" : include.isEmpty || include.count == all ? "All" : include.joined(separator: ", ")),
            "Exclude: " + (exclude.isEmpty ? "None" : exclude.count == all ? "All" : exclude.joined(separator: ", "))
        ]
    }
}

extension Library {
    /// The categories by key, after the one for titles without any.
    var categoryChoices: [(key: String, name: String)] { [(NewTitles.none, "Default")] + shelves.map { ($0.key, $0.name) } }
}

private struct CategoryPicker: View {
    let title: String
    let note: String
    let excludes: Bool
    let choices: [(key: String, name: String)]
    @State var rule: CategoryRule
    let save: (CategoryRule) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.title2).padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 12).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(note).font(.subheadline).foregroundStyle(colors.muted).padding(.horizontal, 24).padding(.bottom, 8)
                    ForEach(choices, id: \.key) { choice in
                        if excludes { SheetRow.rule(choice.name, $rule[choice.key]) }
                        else {
                            SheetRow.check(choice.name, Binding { rule.include.contains(choice.key) } set: { rule[choice.key] = $0 ? .include : .any })
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 24) {
                Spacer(minLength: 0)
                Button("Cancel") { dismiss() }
                Button("OK") { save(rule); dismiss() }
            }.font(.subheadline.weight(.medium)).foregroundStyle(colors.accent).frame(minHeight: 60).padding(.horizontal, 24)
        }
        .buttonStyle(.plain).foregroundStyle(colors.ink).background(colors.bar.ignoresSafeArea())
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
}
