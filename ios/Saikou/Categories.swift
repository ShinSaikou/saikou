import SwiftUI

extension SyncCategory: Identifiable {
    var id: String { key }
    var active: Bool { (deletedAt ?? .min) <= (restoredAt ?? .min) }
}

enum CategoryError: LocalizedError {
    case name, parent
    var errorDescription: String? {
        switch self {
        case .name: "Enter a unique category name."
        case .parent: "Choose a top-level category. Only one level of subcategories is supported."
        }
    }
}

extension Listing {
    mutating func setCategories(_ names: Set<String>, keys: [String], clock: Int64) {
        var metadata = android ?? AndroidMetadata()
        metadata.categoryKeys = keys.sorted()
        metadata.categoryClock = clock
        categories = names.sorted()
        android = metadata
    }
}

extension LibraryImage {
    mutating func setCategories(_ names: Set<String>, for id: String, clock: Int64) {
        let keys = names.map(categoryKey)
        listings[id]?.setCategories(names, keys: keys, clock: clock)
    }

    // Names determine the sync key. Renaming creates a new key and retires the old one.
    mutating func editCategory(_ existing: SyncCategory?, name: String?, parent: String?, clock: Int64) throws {
        var replacement: SyncCategory?
        if let name {
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = categoryKey(clean)
            guard !clean.isEmpty, key == existing?.key || categories[key]?.active != true else { throw CategoryError.name }
            if let parent {
                guard categories[parent]?.active == true, categories[parent]?.parent == nil,
                      parent != existing?.key, !categories.values.contains(where: {
                          $0.active && $0.parent != nil && $0.parent == existing?.key
                      }) else { throw CategoryError.parent }
            }
            replacement = SyncCategory(key: key, name: clean, order: existing?.order ?? Int64(categories.count),
                flags: existing?.flags ?? 0, parent: parent, modifiedAt: clock, restoredAt: clock)
        }
        if let replacement { categories[replacement.key] = replacement }
        if let old = existing {
            if old.key != replacement?.key {
                categories[old.key]?.deletedAt = clock
                categories[old.key]?.modifiedAt = clock
                for child in categories.values where child.active && child.parent == old.key {
                    categories[child.key]?.parent = replacement?.key
                    categories[child.key]?.modifiedAt = clock
                }
            }
            for item in listings.values where item.categories?.contains(old.name) == true {
                var names = Set(item.categories ?? [])
                names.remove(old.name)
                if let replacement { names.insert(replacement.name) }
                setCategories(names, for: item.id, clock: clock)
            }
        }
    }
}

extension Library {
    func change(_ update: (inout LibraryImage) throws -> Void) async throws {
        var image = try snapshot()
        try update(&image)
        try await commit(image)
    }
}

struct CategoriesScreen: View {
    @Environment(Library.self) private var library
    @Environment(\.palette) private var colors
    @State private var edited: SyncCategory?
    @State private var editing = false
    @State private var deletion: SyncCategory?
    @State private var reorder = false

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar("Categories", back: true) {
                if library.shelves.count > 1 {
                    Button(reorder ? "Done" : "Reorder", image: reorder ? .done : .swapVert) {
                        reorder.toggle()
                    }
                }
                Button("Add category", image: .add) { edited = nil; editing = true }
            }
            if library.shelves.isEmpty {
                VStack(spacing: 22) {
                    NoResults(title: "No categories yet. Everything stays in the default one.")
                    EmptyAction(title: "Add category", symbol: .add) { edited = nil; editing = true }
                }.frame(maxHeight: .infinity)
            } else {
                let counts = Dictionary(grouping: library.favorites.flatMap { $0.categories ?? [] }, by: { $0 })
                List {
                    ForEach(library.shelves) { shelf in
                        HStack(spacing: 14) {
                            Button { edited = shelf; editing = true } label: {
                                HStack(spacing: 16) {
                                    Image(shelf.parent == nil ? .label : .subdirectoryArrowRight)
                                        .foregroundStyle(colors.muted).frame(width: 26)
                                    Text(shelf.name)
                                    Spacer()
                                    Text("\(counts[shelf.name]?.count ?? 0)").foregroundStyle(colors.muted)
                                }.contentShape(Rectangle())
                            }.accessibilityLabel(shelf.name)
                            if !reorder {
                                Menu {
                                    Button("Edit") { edited = shelf; editing = true }
                                    Button("Delete", role: .destructive) { deletion = shelf }
                                } label: { Image(.moreVert).frame(width: 44, height: 44) }
                            }
                        }.padding(.leading, shelf.parent == nil ? 0 : 20)
                        .buttonStyle(.borderless).listRowBackground(colors.surface)
                    }.onMove { from, to in
                        var rows = library.shelves
                        rows.move(fromOffsets: from, toOffset: to)
                        Task {
                            do {
                                try await library.change { image in
                                    for (index, row) in rows.enumerated() {
                                        image.categories[row.key]?.order = Int64(index)
                                        image.categories[row.key]?.modifiedAt = Date.now.millis
                                    }
                                }
                            } catch { library.error = error.localizedDescription }
                        }
                    }
                }.listStyle(.plain).environment(\.editMode, .constant(reorder ? .active : .inactive))
            }
        }.screenSurface()
        .sheet(isPresented: $editing) { CategoryEditor(existing: edited) }
        .alert("Delete category?", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
               presenting: deletion) { shelf in
            Button("Delete", role: .destructive) {
                Task {
                    do {
                        try await library.change { try $0.editCategory(shelf, name: nil, parent: nil, clock: Date.now.millis) }
                        Rules.renamed(category: shelf.key, to: nil)
                    }
                    catch { library.error = error.localizedDescription }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Titles in \($0.name) will stay in your library. Subcategories will become top-level categories.") }
    }
}

private struct CategoryEditor: View {
    let existing: SyncCategory?
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var parent = ""
    @State private var failure: String?
    @State private var saving = false
    var body: some View {
        NavigationStack {
            Form {
                TextField("Category name", text: $name)
                Picker("Parent category", selection: $parent) {
                    Text("None").tag("")
                    ForEach(library.shelves.filter { $0.parent == nil && $0.key != existing?.key }) {
                        Text($0.name).tag($0.key)
                    }
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .navigationTitle(existing == nil ? "New category" : "Edit category").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        Task {
                            defer { saving = false }
                            do {
                                try await library.change {
                                    try $0.editCategory(existing, name: name, parent: parent.isEmpty ? nil : parent, clock: Date.now.millis)
                                }
                                if let existing {
                                    Rules.renamed(category: existing.key, to: library.categoryKey(name.trimmingCharacters(in: .whitespacesAndNewlines)))
                                }
                                dismiss()
                            } catch { failure = error.localizedDescription }
                        }
                    }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving)
                }
            }
            .onAppear { name = existing?.name ?? ""; parent = existing?.parent ?? "" }
        }.presentationDetents([.medium, .large])
    }
}

struct AssignCategories: View {
    let ids: Set<String>
    /// Titles that join the library once their categories are chosen.
    var adding: [Listing] = []
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var colors
    @State private var choices: [String: Bool] = [:]
    @State private var creating = false
    @State private var failure: String?
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Set categories").font(.title2).padding(.top, 28).padding(.bottom, 12)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if library.shelves.isEmpty { Text("You don’t have any categories yet.").foregroundStyle(colors.muted) }
                    ForEach(library.shelves) { row($0) }
                    if let failure { Text(failure).font(.footnote).foregroundStyle(.red) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 24) {
                Button("New category") { creating = true }
                Spacer(minLength: 0)
                Button("Cancel") { dismiss() }
                Button("OK", action: save).disabled(saving)
            }.font(.subheadline.weight(.medium)).foregroundStyle(colors.accent).frame(minHeight: 60)
        }
        .buttonStyle(.plain).padding(.horizontal, 24)
        .foregroundStyle(colors.ink).background(colors.bar.ignoresSafeArea())
        .sheet(isPresented: $creating) { CategoryEditor(existing: nil) }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }

    private func row(_ category: SyncCategory) -> some View {
        let name = category.name
        let count = ids.count { library.listings[$0]?.categories?.contains(name) == true }
        let mixed = choices[name] == nil && count > 0 && count < ids.count
        let selected = choices[name] ?? (count == ids.count)
        return Button { choices[name] = !selected } label: {
            HStack(spacing: 16) {
                Image(mixed ? .indeterminateCheckBox : selected ? .checkBox : .checkBoxOutlineBlank)
                    .foregroundStyle(mixed || selected ? colors.accent : colors.muted)
                Text(name)
                Spacer(minLength: 0)
            }.padding(.leading, category.parent == nil ? 0 : 24).frame(minHeight: 48).contentShape(Rectangle())
        }.accessibilityLabel(name).accessibilityValue(mixed ? "Some" : selected ? "Selected" : "Unselected")
    }

    private func chosen(from names: [String]?) -> Set<String> {
        var names = Set(names ?? [])
        for (name, selected) in choices {
            if selected { names.insert(name) } else { names.remove(name) }
        }
        return names
    }

    private func save() {
        if !adding.isEmpty {
            for item in adding { library.add(item, to: chosen(from: library.listing(item.book).categories)) }
            dismiss()
            return
        }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await library.change { image in
                    for id in ids {
                        image.setCategories(chosen(from: image.listings[id]?.categories), for: id, clock: Date.now.millis)
                    }
                }
                dismiss()
            } catch { failure = error.localizedDescription }
        }
    }
}
