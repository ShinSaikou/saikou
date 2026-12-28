import SwiftUI

/// Where the library and one tracker disagree. Nothing changes until a choice is made and applied.
struct ComparisonScreen: View {
    let service: Service
    @Environment(Library.self) private var library
    @Environment(\.palette) private var colors
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [Comparison]?
    @State private var choices: [String: Comparison.Choice] = [:]
    @State private var outcomes: [String: Comparison.Outcome] = [:]
    /// How many rows left the list because their choice was applied.
    @State private var settled = 0
    @State private var checked: (Int, Int)?
    @State private var failure: String?
    @State private var run = 0
    @State private var asking: Comparison?
    @State private var confirming = false
    @State private var applying: (current: Int, total: Int)?
    @State private var work: Task<Void, Never>?
    @State private var showUnclear = false
    @State private var notice: String?

    private var different: [Comparison] { (rows ?? []).filter { $0.section != nil } }
    private var changes: [Comparison] { different.filter { choices[$0.id, default: .nothing] != .nothing } }

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar("Compare with \(service.name)", back: true) {
                Button("Compare again", image: .refresh) { run += 1 }.disabled(rows == nil && failure == nil || applying != nil)
                if !different.isEmpty {
                    BarMenu("More options") {
                        Button("Keep the higher number", action: keepHigher)
                        Button("Don’t change any") { choices = [:] }
                    }.disabled(applying != nil)
                }
            }
            if let failure { stopped(failure) }
            else if rows == nil { reading }
            else if library.tracked(on: service).isEmpty {
                NoResults(title: "No library entries are tracked on \(service.name). Set up tracking for an entry from its tracking button.").frame(maxHeight: .infinity)
            } else if different.isEmpty && settled > 0 {
                NoResults(title: settled == 1 ? "Your choice is applied. Compare again to check it." : "Your \(settled) choices are applied. Compare again to check them.")
                    .frame(maxHeight: .infinity)
            } else if different.isEmpty {
                NoResults(title: rows?.count == 1 ? "The app and \(service.name) agree on the 1 entry." : "The app and \(service.name) agree on all \(rows?.count ?? 0) entries.")
                    .frame(maxHeight: .infinity)
            } else { list }
        }
        .screenSurface().notice($notice)
        .task(id: run) { await compare() }
        .onDisappear { if asking == nil { work?.cancel() } }
        .sheet(item: $asking) { row in ChoiceSheet(row: row, choice: choices[row.id] ?? .nothing) { choices[row.id] = $0 } }
        .alert(changes.count == 1 ? "Apply 1 change?" : "Apply \(changes.count) changes?", isPresented: $confirming) {
            Button("Apply", action: apply)
            Button("Cancel", role: .cancel) {}
        } message: { Text(summary) }
    }

    private func compare() async {
        (rows, failure, checked, choices, outcomes, settled) = (nil, nil, nil, [:], [:], 0)
        do { rows = try await library.compare(service) { checked = ($0, $1) } }
        catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }

    private var reading: some View {
        VStack(spacing: 16) {
            ProgressView()
            Text(checked.map { "Checking entry \($0.0 + 1) of \($0.1) on \(service.name)" } ?? "Reading your \(service.name) list").font(.subheadline)
        }.frame(maxHeight: .infinity)
    }

    private func stopped(_ text: String) -> some View {
        VStack(spacing: 24) {
            NoResults(title: text)
            if TrackerAccounts.shared[service]?.expired == true { EmptyAction(title: "Sign in again", symbol: .settings) { dismiss() } }
            else { EmptyAction(title: "Retry", symbol: .refresh) { run += 1 } }
        }.frame(maxHeight: .infinity)
    }

    private var list: some View {
        let sections = Dictionary(grouping: different) { $0.section! }
        let left = rows?.count ?? 0, count = left + settled, unclear = sections[.unclear]?.count ?? 0, differ = different.count - unclear, agree = left - different.count
        let applied = settled == 0 ? "" : settled == 1 ? " 1 choice is applied." : " \(settled) choices are applied."
        return VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Text("Compared \(count) \(count == 1 ? "entry" : "entries"): \(agree) \(agree == 1 ? "agrees" : "agree"), \(differ) \(differ == 1 ? "differs" : "differ"), \(unclear) can’t be compared.\(applied)")
                        .font(.subheadline).padding(16)
                    colors.outline.frame(height: 1)
                    ForEach(Comparison.Section.allCases, id: \.self) { section in
                        if let rows = sections[section] {
                            header(section, rows.count)
                            if section != .unclear || showUnclear || sections.count == 1 { ForEach(rows) { line($0) } }
                        }
                    }
                }
            }
            if sections.keys.contains(where: { $0 != .unclear }) {
                colors.outline.frame(height: 1)
                Button { confirming = true } label: {
                    Text(applying.map { "Applying \($0.current) of \($0.total)" } ?? "Apply").font(.subheadline.weight(.medium))
                        .foregroundStyle(colors.onAccent).frame(maxWidth: .infinity, minHeight: 44).background(colors.accent, in: .capsule)
                }.buttonStyle(.plain).disabled(changes.isEmpty || applying != nil).opacity(changes.isEmpty ? 0.38 : 1).padding(.horizontal, 16).padding(.vertical, 8)
            }
        }
    }

    @ViewBuilder private func header(_ section: Comparison.Section, _ count: Int) -> some View {
        let title = switch section {
        case .remoteAhead: "\(service.name) is ahead"
        case .appAhead: "The app is ahead"
        case .unlisted: "Not on your \(service.name) list"
        case .unclear: "Can’t compare (\(count))"
        }
        HStack {
            SectionCaption(title, accent: true)
            Spacer()
            if section == .unclear { Image(showUnclear ? .expandLess : .expandMore) }
        }.padding(.horizontal, 16).padding(.vertical, 12).contentShape(Rectangle()).onTapGesture { if section == .unclear { showUnclear.toggle() } }
    }

    private func line(_ row: Comparison) -> some View {
        let choice = choices[row.id] ?? .nothing
        let closed = [Comparison.Outcome.done(), .changed].contains(outcomes[row.id]) || row.choices.isEmpty
        return HStack(alignment: .top, spacing: 16) {
            NavigationLink { EntryScreen(book: row.item.book) } label: { Cover(book: row.item.book).frame(width: 48) }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.item.book.title).font(.callout).lineLimit(2)
                Group {
                    if row.section != .unclear || row.listed != nil { Text(row.here) }
                    if let there = row.there { Text(there) }
                }.font(.subheadline).foregroundStyle(colors.muted)
                ForEach(row.notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(colors.accent) }
                if let outcome = outcomes[row.id] { result(outcome) }
                else if !row.choices.isEmpty { Text(row.sentence(choice)).font(.subheadline) }
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                .onTapGesture { if !closed, applying == nil { asking = row } }
                .accessibilityElement(children: .combine).accessibilityAddTraits(closed ? [] : .isButton)
        }.buttonStyle(.plain).padding(.horizontal, 16).padding(.vertical, 8)
    }

    @ViewBuilder private func result(_ outcome: Comparison.Outcome) -> some View {
        switch outcome {
        case .done: EmptyView()
        case .changed: Text("Changed since you compared. Compare again to see it.").font(.subheadline)
        case .kept(let number): Text("\(service.name) kept chapter \(number).").font(.subheadline)
        case .failed(let reason): Text(reason).font(.subheadline).foregroundStyle(.red)
        }
    }

    // MARK: Choices

    private func keepHigher() {
        var chosen = 0, left = 0
        for row in different {
            guard let higher: Comparison.Choice = row.section == .remoteAhead ? .markRead : row.section == .appAhead ? .update : nil else { continue }
            if !row.warnings.isEmpty { left += 1 } else if row.choices.contains(higher) { choices[row.id] = higher; chosen += 1 }
        }
        notice = "Chose the higher number for \(chosen) \(chosen == 1 ? "entry" : "entries")."
            + (left == 0 ? "" : left == 1 ? " 1 entry with a warning is left for you to choose." : " \(left) entries with a warning are left for you to choose.")
    }

    private var summary: String {
        let kinds = Dictionary(grouping: changes) { choices[$0.id] ?? .nothing }
        func entries(_ rows: [Comparison]) -> String { rows.count == 1 ? "1 entry" : "\(rows.count) entries" }
        var lines: [String] = []
        if let rows = kinds[.markRead] {
            let chapters = rows.reduce(0) { $0 + $1.marks.count }
            lines.append("Mark \(chapters) \(chapters == 1 ? "chapter" : "chapters") as read on \(entries(rows)) in the app.")
        }
        if let rows = kinds[.update] { lines.append("Update \(service.name) on \(entries(rows)).") }
        for row in kinds[.setBack] ?? [] { lines.append("\(row.item.book.title) goes back from chapter \(row.remote) to \(row.read).") }
        let completed = (kinds[.update] ?? []).filter(\.completes)
        if !completed.isEmpty { lines.append("\(entries(completed)) will show Completed.") }
        if let rows = kinds[.addBack] { lines.append("Add \(entries(rows)) back to your \(service.name) list.") }
        if let rows = kinds[.unlink] { lines.append("Remove \(service.name) tracking from \(entries(rows)) in the app.") }
        if let rows = kinds[.keep] { lines.append(rows.count == 1 ? "Cancel 1 update waiting to be sent." : "Cancel \(rows.count) updates waiting to be sent.") }
        return lines.joined(separator: "\n")
    }

    /// Goes through the choices one at a time. Leaving the screen ends it after the title at hand.
    private func apply() {
        let changes = changes
        work = Task {
            var done = 0, changed = 0, failed = 0
            for (index, row) in changes.enumerated() where !Task.isCancelled {
                applying = (index + 1, changes.count)
                do {
                    let outcome = try await library.apply(choices[row.id] ?? .nothing, to: row)
                    if case .done = outcome { done += 1; settled += 1; rows?.removeAll { $0.id == row.id } } else {
                        if outcome == .changed { changed += 1 } else { failed += 1 }
                        outcomes[row.id] = outcome
                    }
                    choices[row.id] = nil
                } catch {
                    failed += 1
                    outcomes[row.id] = .failed(error.localizedDescription)
                    // The others would fail the same way.
                    if case TransferError.signIn = error { break }
                    if error is URLError { break }
                }
            }
            applying = nil
            notice = "Done: \(done). Changed since you compared: \(changed). Failed: \(failed)."
        }
    }
}

private struct ChoiceSheet: View {
    let row: Comparison
    @State var choice: Comparison.Choice
    let save: (Comparison.Choice) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var colors

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(row.item.book.title).font(.title2).padding(.top, 28).accessibilityAddTraits(.isHeader)
                    ForEach(row.choices, id: \.self) { option in
                        Button { choice = option } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(option == choice ? .radioButtonChecked : .radioButtonUnchecked).foregroundStyle(option == choice ? colors.accent : colors.muted)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.label(option)).font(.body)
                                    Text(row.sentence(option)).font(.footnote).foregroundStyle(colors.muted)
                                }.multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }.contentShape(Rectangle())
                        }.accessibilityAddTraits(option == choice ? .isSelected : [])
                    }
                    ForEach(row.notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(colors.accent) }
                }.padding(.horizontal, 24)
            }
            HStack(spacing: 24) {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("OK") { save(choice); dismiss() }
            }.font(.subheadline.weight(.medium)).foregroundStyle(colors.accent).padding(.horizontal, 24).frame(minHeight: 60)
        }
        .buttonStyle(.plain).foregroundStyle(colors.ink).background(colors.bar.ignoresSafeArea())
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
}
