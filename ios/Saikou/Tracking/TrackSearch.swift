import SwiftUI

/// Finds the entry a title belongs to.
struct TrackSearch: View {
    let service: Service
    let linked: Int64?
    let back: () -> Void
    let choose: (Track, _ hidden: Bool) -> Void
    @Environment(Library.self) private var library
    @Environment(\.palette) private var colors
    @State private var query: String
    /// What was searched for last. Its change starts the search.
    @State private var asked: Asked
    @State private var results: [TrackMatch]?
    @State private var failure: String?
    @State private var picked: TrackMatch?
    @FocusState private var focused: Bool

    private struct Asked: Equatable {
        var text: String
        var count = 0
    }

    init(service: Service, query: String, linked: Int64?, back: @escaping () -> Void, choose: @escaping (Track, Bool) -> Void) {
        (self.service, self.linked, self.back, self.choose) = (service, linked, back, choose)
        _query = State(initialValue: query)
        _asked = State(initialValue: Asked(text: query))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button("Back", image: .arrowBack, action: back)
                TextField("Search…", text: $query).focused($focused).autocorrectionDisabled().submitLabel(.search).font(.body).padding(.leading, 6)
                    .foregroundStyle(colors.ink)
                    .onSubmit { asked = Asked(text: query, count: asked.count + 1) }
                if !query.isEmpty { Button("Clear", image: .close) { query = ""; focused = true } }
            }.labelStyle(BarIconStyle()).foregroundStyle(colors.muted).padding(.horizontal, 4).padding(.top, 14).frame(minHeight: 64)
            colors.outline.frame(height: 1)
            content.frame(maxHeight: .infinity)
            if let picked {
                HStack(spacing: 8) {
                    wide(Text("Track").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity)) { choose(picked.track, false) }
                    if service.hasPrivate {
                        wide(Image(.visibilityOff).icon(20).padding(.horizontal, 20)) { choose(picked.track, true) }.accessibilityLabel("Track privately")
                    }
                }.padding(8)
            }
        }
        .task(id: asked) {
            guard !asked.text.isEmpty else { return }
            (results, failure, picked) = (nil, nil, nil)
            do {
                let found = try await library.trackers.api(service).search(asked.text)
                guard !Task.isCancelled else { return }
                (results, picked) = (found, found.first { $0.id == linked })
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }

    private func wide(_ label: some View, action: @escaping () -> Void) -> some View {
        Button(action: action) { label.frame(minHeight: 40).foregroundStyle(colors.onAccent).background(colors.accent, in: .capsule).contentShape(Capsule()) }
    }

    @ViewBuilder private var content: some View {
        if let failure { NoResults(title: failure) }
        else if let results {
            if results.isEmpty { NoResults(title: "No results found") }
            else {
                ScrollView { LazyVStack(spacing: 12) { ForEach(results) { row($0) } }.padding(12) }.scrollDismissesKeyboard(.immediately)
            }
        } else { ProgressView() }
    }

    private func row(_ match: TrackMatch) -> some View {
        let selected = match == picked
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                AsyncImage(url: URL(string: match.cover)) { $0.resizable().scaledToFill() } placeholder: { colors.outline.opacity(0.4) }
                    .frame(width: 64, height: 96).clipShape(.rect(cornerRadius: 4)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(match.track.title).font(.callout.weight(.medium)).lineLimit(2).padding(.trailing, 28)
                    if !match.people.isEmpty { Text(match.people).font(.caption).foregroundStyle(colors.muted).lineLimit(1) }
                    detail("Type", match.type)
                    detail("Started", match.started)
                    detail("Status", match.status)
                    detail("Score", match.score.map { $0.formatted(.number.precision(.fractionLength(0...2))) } ?? "")
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if !match.summary.isEmpty { Text(match.summary).font(.caption).foregroundStyle(colors.muted).lineLimit(4) }
        }
        .padding(12).background(colors.surface, in: .rect(cornerRadius: 16))
        .overlay(alignment: .topTrailing) { if selected { Image(.checkCircle).foregroundStyle(colors.accent).padding(12) } }
        .overlay { if selected { RoundedRectangle(cornerRadius: 16).stroke(colors.outline, lineWidth: 2) } }
        .contentShape(.rect(cornerRadius: 16)).onTapGesture { focused = false; picked = match }
        .contextMenu {
            Button("Copy to clipboard") { UIPasteboard.general.string = match.track.title }
            if let page = URL(string: match.track.remoteUrl) { Link("Open in browser", destination: page) }
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private func detail(_ name: String, _ value: String) -> some View {
        if !value.isEmpty {
            HStack(spacing: 4) {
                Text(name).fontWeight(.medium)
                Text(value).foregroundStyle(colors.muted)
            }.font(.footnote).lineLimit(1)
        }
    }
}
