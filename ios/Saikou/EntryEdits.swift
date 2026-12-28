import SwiftUI
import SaikouRuntime

struct PageNoteEditor: View {
    let item: Listing
    let chapter: Chapter
    let index: Int
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Page note", text: $note, axis: .vertical).lineLimit(4...12)
                } header: { Text(chapter.name) }
                if !note.isEmpty { Button("Clear note", role: .destructive) { note = "" } }
            }
            .navigationTitle("Page \(index + 1)").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
            }
            .onAppear { note = library.listings[item.id]?.android?.chapters[chapter.url]?.notes?[index]?.text ?? "" }
        }.presentationDetents([.medium, .large])
    }
    private func save() {
        var current = library.listings[item.id] ?? item
        var metadata = current.android ?? AndroidMetadata()
        var info = metadata.chapters[chapter.url] ?? ChapterMetadata()
        var notes = info.notes ?? [:]
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        notes[index] = text.isEmpty ? nil : PageNote(text: text, date: Date.now.millis)
        info.notes = notes.isEmpty ? nil : notes
        info.notesClock = Date.now.millis
        metadata.chapters[chapter.url] = info
        current.android = metadata
        if library.save(current) { dismiss() }
    }
}

struct EntryEdits: View {
    let item: Listing
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var summary = ""
    @State private var notes = ""
    @State private var originalTitle = ""
    @State private var originalSummary = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Title") { TextField("Title", text: $title) }
                Section("Description") { TextField("Description", text: $summary, axis: .vertical).lineLimit(3...8) }
                Section("Notes") { TextField("Personal notes", text: $notes, axis: .vertical).lineLimit(2...8) }
                Button("Reset title and description") { title = originalTitle; summary = originalSummary }
            }
            .navigationTitle("Edit details").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                guard case .online(_, let manga) = item.book.origin else { return }
                title = manga.title
                summary = manga.description ?? ""
                if case .string(let value) = item.android?.fields["notes"] { notes = value }
                if case .string(let value) = item.android?.fields["title"] { originalTitle = value }
                else { originalTitle = title }
                if case .string(let value) = item.android?.fields["description"] { originalSummary = value }
                else { originalSummary = summary }
            }
        }
    }

    private func save() {
        var current = library.listings[item.id] ?? item
        guard case .online(let source, var manga) = current.book.origin else { return }
        var metadata = current.android ?? AndroidMetadata()
        let clock = Date.now.millis
        if title != manga.title || summary != (manga.description ?? "") {
            metadata.fields["title"] = .string(originalTitle)
            metadata.fields["description"] = .string(originalSummary)
            metadata.fields["titleOverride"] = title == originalTitle ? .null : .string(title)
            metadata.fields["descriptionOverride"] = summary == originalSummary ? .null : .string(summary)
            metadata.fields["detailsModifiedAt"] = .int(clock)
            manga.title = title
            manga.description = summary
            current.book.origin = .online(source, manga)
        }
        metadata.fields["notes"] = .string(notes)
        metadata.fields["notesModifiedAt"] = .int(clock)
        current.android = metadata
        if library.save(current) { dismiss() }
    }
}
