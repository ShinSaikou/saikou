import SaikouRuntime
import SwiftUI

extension Library {
    func setTrack(_ track: Track?, for service: Service, on original: Listing) {
        var item = listings[original.id] ?? original
        var entries = item.tracks ?? []
        entries.removeAll { $0.id == service.id }
        if let track { entries.append(track) }
        item.tracks = entries.sorted { $0.id < $1.id }
        item.trackersModifiedAt = Date.now.millis
        item.pendingTracks?[service.id] = nil
        save(item)
    }

    func advanceTracks(_ id: String, chapter: Chapter) {
        guard var item = listings[id], chapter.chapterNumber > 0 else { return }
        var pending = item.pendingTracks ?? [:]
        for track in item.tracks ?? [] {
            guard let service = Service(rawValue: track.id), service.automatic, service.connected else { continue }
            let number = service.wholeChapters ? chapter.chapterNumber.rounded(.down) : chapter.chapterNumber
            if number > track.lastChapterRead { pending[service.id] = max(number, pending[service.id] ?? 0) }
        }
        guard !pending.isEmpty else { return }
        item.pendingTracks = pending
        if save(item) { Task { await sendPendingTracks() } }
    }

    var queued: Int { listings.values.reduce(0) { $0 + ($1.pendingTracks?.count ?? 0) } }

    func sendPendingTracks() async {
        guard !sendingTracks, queued > 0 else { return }
        sendingTracks = true
        trackError = nil
        defer { sendingTracks = false }
        var failed: Set<String> = []
        while !Task.isCancelled {
            var attempted = false
            for item in Array(listings.values) {
                for (id, number) in item.pendingTracks ?? [:] {
                    let key = item.id + "-\(id)"
                    guard !failed.contains(key), let service = Service(rawValue: id), service.automatic, service.connected,
                          let track = item.tracks?.first(where: { $0.id == id }) else { continue }
                    attempted = true
                    do {
                        let api = TrackerAPI(service: service)
                        guard var remote = try await api.lookup(track) else { throw TransferError.empty }
                        if remote.lastChapterRead < number {
                            guard listings[item.id]?.tracks?.contains(track) == true, service.automatic else { continue }
                            remote.lastChapterRead = number
                            if remote.totalChapters > 0 && number >= Double(remote.totalChapters) { remote.status = 2 }
                            else if remote.status != (service == .mal ? 7 : 6) { remote.status = 1 }
                            remote = try await api.save(remote, adding: false)
                        }
                        guard listings[item.id]?.tracks?.contains(track) == true,
                              listings[item.id]?.pendingTracks?[id] == number else { continue }
                        setTrack(remote, for: service, on: item)
                        if listings[item.id]?.pendingTracks?[id] != nil { failed.insert(key) }
                    } catch {
                        failed.insert(key)
                        trackError = "\(service.name) · \(item.book.title) · \(error.localizedDescription)"
                    }
                }
            }
            if !attempted { break }
        }
    }
}

struct TrackingScreen: View {
    var item: Listing?
    @Environment(Library.self) private var library
    private var current: Listing? { item.map { library.listings[$0.id] ?? $0 } }

    var body: some View {
        List {
            if let current { Text(current.book.title).font(.headline) }
            Section {
                ForEach(Service.trackers) { service in
                    NavigationLink { TrackerScreen(service: service, original: current) } label: {
                        VStack(alignment: .leading) {
                            Text(service.name)
                            if let track = current?.tracks?.first(where: { $0.id == service.id }) {
                                Text("\(track.title) · Ch. \(track.lastChapterRead.formatted())")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            } else if service.connected {
                                Text(current == nil ? "Connected" : "Find a match").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } footer: {
                Text("Link a title from its Tracking page. Turn on automatic updates for each account to send completed chapters.")
            }
            if library.queued > 0 {
                Section("Waiting to send") {
                    Text("\(library.queued) updates")
                    if let error = library.trackError { Text(error).font(.footnote).foregroundStyle(.secondary) }
                    Button("Retry updates") { Task { await library.sendPendingTracks() } }.disabled(library.sendingTracks)
                }
            }
        }.navigationTitle("Tracking")
    }
}

struct TrackerScreen: View {
    let service: Service
    let original: Listing?
    @Environment(Library.self) private var library
    @State private var query = ""
    @State private var results: [Track] = []
    @State private var selected: Track?
    @State private var draft: Track?
    @State private var message: String?
    @State private var working = false

    private var api: TrackerAPI { TrackerAPI(service: service) }
    private var linked: Track? {
        guard let original else { return nil }
        return (library.listings[original.id] ?? original).tracks?.first { $0.id == service.id }
    }

    var body: some View {
        Form {
            AccountSection(service: service)
            if original == nil && service.connected {
                NavigationLink("Compare with \(service.name)") { TrackerComparison(service: service) }
            }
            if let original {
                if let linked {
                    Section {
                        Text(linked.title).font(.headline)
                        if let url = URL(string: linked.remoteUrl), url.scheme == "https" { Link("Open on \(service.name)", destination: url) }
                        if let draft = Binding($draft) {
                            Picker("Status", selection: draft.status) {
                                ForEach(service.statuses.keys.sorted(), id: \.self) { status in Text(service.statusName(status)).tag(status) }
                            }
                            LabeledContent("Chapter") {
                                TextField("0", value: draft.lastChapterRead, format: .number)
                                    .keyboardType(service.wholeChapters ? .numberPad : .decimalPad).multilineTextAlignment(.trailing)
                            }
                            Button("Send changes") {
                                run {
                                    let updated = try await api.save(draft.wrappedValue, adding: false)
                                    library.setTrack(updated, for: service, on: original)
                                    self.draft = updated
                                    message = "Changes sent."
                                }
                            }.disabled(working || library.sendingTracks)
                        }
                        Button("Refresh from \(service.name)") {
                            run {
                                guard let remote = try await api.lookup(linked) else {
                                    message = "This title is missing from the account. Unlink and search to add it again."
                                    return
                                }
                                library.setTrack(remote, for: service, on: original)
                                draft = remote
                                message = "Up to date."
                            }
                        }.disabled(working)
                        Button("Unlink", role: .destructive) {
                            library.setTrack(nil, for: service, on: original)
                            draft = nil
                        }.disabled(working)
                    } footer: { Text("Unlinking keeps the entry on \(service.name).") }
                } else {
                    Section("Link a title") {
                        TextField("Title", text: $query).submitLabel(.search).onSubmit(search)
                        Button("Search", action: search).disabled(working || query.isEmpty)
                        ForEach(results, id: \.remoteId) { result in
                            Button { selected = result } label: {
                                VStack(alignment: .leading) {
                                    Text(result.title)
                                    Text(result.totalChapters > 0 ? "\(result.totalChapters) chapters" : "#\(result.remoteId)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }.disabled(working)
                        }
                    }
                    .confirmationDialog("Link this title?", isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }),
                                        presenting: selected) { match in
                        Button("Link and add if missing") {
                            run {
                                let track: Track
                                if let remote = try await api.lookup(match) { track = remote }
                                else { track = try await api.save(match, adding: true) }
                                library.setTrack(track, for: service, on: original)
                                draft = track
                            }
                        }
                    } message: { match in Text("Use \(match.title) on \(service.name). Existing progress will be kept.") }
                }
            }
            if working { ProgressView() }
            if let message { Text(message).font(.footnote) }
        }
        .onAppear { query = original?.book.title ?? ""; draft = linked }
        .navigationTitle(service.name).navigationBarTitleDisplayMode(.inline)
    }

    private func search() {
        guard !query.isEmpty, !working else { return }
        run {
            results = try await api.search(query)
            if results.isEmpty { message = "No matches found." }
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        working = true
        message = nil
        Task {
            defer { working = false }
            do { try await action() }
            catch { message = error.localizedDescription }
        }
    }
}
