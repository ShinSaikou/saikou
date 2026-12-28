import SwiftUI

extension Service {
    var logo: ImageResource {
        switch self {
        case .mal: .trackerMyAnimeList
        case .anilist: .trackerAniList
        case .mangabaka: .trackerMangaBaka
        case .comick, .drive: .trackerComick
        }
    }
}

/// A title's trackers: a card for each account, whose parts open a page each.
struct TrackSheet: View {
    let item: Listing
    let openSettings: () -> Void

    private enum Page: Hashable { case home, search, status, chapter, score, start, finish, remove }
    @Environment(Library.self) private var library
    @Environment(\.palette) private var colors
    @Environment(\.dismiss) private var dismiss
    @State private var page = Page.home
    @State private var service = Service.mal
    /// The entry a question was opened for. The title can come to follow another one meanwhile.
    @State private var asked: Track?
    @State private var problems: [Service: String] = [:]
    @State private var offers: [Service: Comparison] = [:]
    @State private var height: CGFloat = 200
    @State private var notice: String?
    private let accounts = TrackerAccounts.shared

    private func track(_ service: Service) -> Track? { library.track(item.id, on: service) }

    var body: some View {
        Group {
            if page == .search {
                TrackSearch(service: service, query: track(service)?.title ?? item.book.title, linked: track(service)?.remoteId) { page = .home } choose: { match, hidden in
                    run(service) { try await library.link(match, private: hidden, on: service, to: item) }
                }
            } else {
                ScrollView {
                    Group { if page == .home { home } else { question } }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                }.scrollBounceBehavior(.basedOnSize)
            }
        }
        .buttonStyle(.plain).foregroundStyle(colors.ink).background(colors.bar.ignoresSafeArea()).notice($notice)
        .presentationDetents([page == .search ? .large : .height(height)]).presentationDragIndicator(.visible)
        .interactiveDismissDisabled(page != .home)
        .task { await refresh() }
    }

    private func refresh() async {
        problems = await library.refreshTracks(item.id)
        for service in accounts.signedIn where problems[service] == nil && accounts[service]?.expired == false { offer(service) }
    }

    /// The service may be further than the chapters read here.
    private func offer(_ service: Service) {
        let row = library.comparison(item.id, service)
        offers[service] = row?.section == .remoteAhead && row?.marks.isEmpty == false ? row : nil
    }

    private func open(_ page: Page, _ service: Service) { (self.service, self.asked, self.page) = (service, track(service), page) }

    /// Goes back to the cards while the service answers.
    private func run(_ service: Service, _ action: @escaping () async throws -> Void) {
        page = .home
        (problems[service], offers[service]) = (nil, nil)
        Task { do { try await action() } catch { problems[service] = error.localizedDescription } }
    }

    private func edit(_ track: Track, _ change: @escaping (inout Track) -> Void) {
        let service = service
        run(service) { try await library.editTrack(item.id, track, on: service, change) }
    }

    // MARK: The cards

    private var home: some View {
        VStack(alignment: .leading, spacing: 24) {
            ForEach(accounts.signedIn) { service in
                VStack(alignment: .leading, spacing: 8) {
                    if accounts[service]?.expired == true { expired(service) }
                    else if let track = track(service) { card(track, service) }
                    else {
                        HStack(spacing: 16) {
                            logo(service)
                            Button { open(.search, service) } label: {
                                Text("Add tracking").font(.subheadline.weight(.medium)).foregroundStyle(colors.accent)
                                    .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                            }.accessibilityLabel("Add tracking on \(service.name)")
                        }
                    }
                    if let row = offers[service] {
                        HStack(spacing: 12) {
                            Text("\(service.name) is at chapter \(row.remote)").frame(maxWidth: .infinity, alignment: .leading)
                            Button("Mark read up to \(row.remote)") {
                                run(service) { _ = try await library.apply(.markRead, to: row); offer(service) }
                            }.fontWeight(.medium).foregroundStyle(colors.accent).frame(minHeight: 44)
                        }.font(.subheadline)
                    }
                    if let problem = problems[service] {
                        Text("\(service.name) error: \(problem)").font(.footnote).foregroundStyle(.red)
                    }
                }
            }
        }.padding(16).padding(.top, 12)
    }

    private func logo(_ service: Service) -> some View {
        Image(service.logo).resizable().frame(width: 48, height: 48).clipShape(.rect(cornerRadius: 12)).accessibilityLabel(service.name)
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
        notice = "Copied to clipboard"
    }

    @ViewBuilder private func card(_ track: Track, _ service: Service) -> some View {
        let page = URL(string: track.remoteUrl)
        HStack(spacing: 0) {
            logo(service).press(service.name, held: "Copy link", tap: { page.map { UIApplication.shared.open($0) } }, hold: { copy(track.remoteUrl) })
            Text(track.title).font(.callout.weight(.medium)).lineLimit(1).padding(.leading, 16)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .press(track.title, held: "Copy title", tap: { open(.search, service) }, hold: { copy(track.title) })
            if track.private {
                Image(.visibilityOff).icon(18).foregroundStyle(colors.accent).padding(.horizontal, 8).accessibilityLabel("Tracked privately")
            }
            colors.outline.frame(width: 1, height: 48)
            Menu {
                if let page { Link("Open in browser", destination: page) }
                Button("Copy link") { copy(track.remoteUrl) }
                if service.hasPrivate {
                    Button(track.private ? "Track publicly" : "Track privately") { self.service = service; edit(track) { $0.private = !track.private } }
                }
                Button("Remove") { open(.remove, service) }
            } label: { Image(.moreVert).frame(width: 48, height: 48).contentShape(Rectangle()) }
                .menuIndicator(.hidden).accessibilityLabel("\(service.name) menu")
        }
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                cell(service.statusName(track.status), "Status", .status, service)
                line
                cell("\(Int(track.lastChapterRead))" + (track.totalChapters > 0 ? " / \(track.totalChapters)" : ""), "Chapters", .chapter, service)
                line
                cell(track.score > 0 ? service.scoreName(track.score, accounts[service]?.scale) : nil, "Score", .score, service)
            }.fixedSize(horizontal: false, vertical: true)
            if service.hasDates {
                colors.outline.frame(height: 1)
                HStack(spacing: 0) {
                    cell(day(track.startDate), "Start date", .start, service)
                    line
                    cell(day(track.finishDate), "Finish date", .finish, service)
                }.fixedSize(horizontal: false, vertical: true)
            }
        }.padding(8).background(colors.raised, in: .rect(cornerRadius: 12)).padding(.top, 4)
    }

    private var line: some View { colors.outline.frame(width: 1) }

    private func day(_ value: Int64) -> String? {
        value > 0 ? DayText.date(Date(millis: value), format: UserDefaults.standard.string(forKey: DayStyle.formatKey) ?? "") : nil
    }

    private func cell(_ value: String?, _ name: String, _ page: Page, _ service: Service) -> some View {
        Button { open(page, service) } label: {
            Text(value ?? name).font(.subheadline).multilineTextAlignment(.center).lineLimit(2).opacity(value == nil ? 0.5 : 1)
                .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }.accessibilityLabel(name).accessibilityValue(value ?? "Not set")
    }

    @ViewBuilder private func expired(_ service: Service) -> some View {
        HStack(spacing: 16) {
            logo(service)
            Text(track(service)?.title ?? service.name).font(.callout.weight(.medium)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if track(service) != nil {
                Button("Remove") { open(.remove, service) }.font(.subheadline.weight(.medium)).foregroundStyle(colors.accent).frame(minHeight: 44)
            }
        }
        Text("The tracker no longer accepts this device’s sign-in. Sign in again").font(.subheadline).foregroundStyle(.red)
        PillButton("Sign in again") { dismiss(); openSettings() }
    }

    // MARK: The questions

    @ViewBuilder private var question: some View {
        if let track = asked {
            let back = { page = .home }
            switch page {
            case .status:
                Choose("Status", from: track.status, back: back) { status in edit(track) { [service] in $0.choose(status: status, on: service) } } content: { status in
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(service.statuses.keys.sorted(), id: \.self) { code in
                            SheetRow.radio(service.statusName(code), status.wrappedValue == code) { status.wrappedValue = code }
                        }
                    }
                }
            case .chapter:
                let count = track.totalChapters > 0 ? track.totalChapters : 10000
                Choose("Chapters", from: min(count, Int(track.lastChapterRead)), back: back) { chapter in
                    edit(track) { [service] in $0.choose(chapter: Double(chapter), on: service) }
                } content: { chapter in
                    TextField("Chapter", text: Binding { "\(chapter.wrappedValue)" } set: { text in
                        chapter.wrappedValue = min(count, Int(text.filter(\.isNumber).prefix(6)) ?? 0)
                    }).keyboardType(.numberPad).multilineTextAlignment(.center).font(.title3).frame(width: 120, height: 44)
                        .overlay { RoundedRectangle(cornerRadius: 8).stroke(colors.outline, lineWidth: 1) }
                    Wheel(count: count + 1, row: chapter) { "\($0)" }
                }
            case .score:
                let scores = service.scores(accounts[service]?.scale)
                Choose("Score", from: track.score > 0 ? scores.lastIndex { $0.value <= track.score } ?? 0 : scores.count / 2, back: back) { row in
                    edit(track) { $0.score = scores[row].value }
                } content: { row in Wheel(count: scores.count, row: row) { scores[$0].label } }
            case .start: date(track, \.startDate, "Start date", from: nil, to: track.finishDate, back)
            case .finish: date(track, \.finishDate, "Finish date", from: track.startDate, to: 0, back)
            default:
                Choose("Remove \(service.name) tracking?", from: false, icon: .delete, back: back) { [service] everywhere in
                    run(service) { try await library.unlink(track, on: service, from: item.id, everywhere: everywhere) }
                } content: { everywhere in
                    Text("This will remove the tracking locally.").font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24)
                    if accounts[service]?.expired == false { SheetRow.check("Also remove from \(service.name)", everywhere) }
                }
            }
        }
    }

    private func date(_ track: Track, _ field: WritableKeyPath<Track, Int64> & Sendable, _ title: String, from: Int64?, to: Int64, _ back: @escaping () -> Void) -> some View {
        let now = Date.now, value = track[keyPath: field]
        let first = from.map { $0 > 0 ? Date(millis: $0) : .distantPast } ?? .distantPast
        let end = max(first, to > 0 ? min(now, Date(millis: to)) : now)
        return Choose(title, from: value > 0 ? Date(millis: value) : end, back: back) { date in edit(track) { $0[keyPath: field] = TrackDay.of(date) } }
            remove: { value > 0 ? { edit(track) { $0[keyPath: field] = 0 } } : nil }
            content: { date in
                DatePicker(title, selection: date, in: first...end, displayedComponents: .date).datePickerStyle(.graphical).labelsHidden()
                    .tint(colors.accent).padding(.horizontal, 12)
            }
    }

    /// A title, the choice, and the buttons under it.
    private struct Choose<Value, Content: View>: View {
        let title: String
        let icon: ImageResource?
        let back: () -> Void
        let save: (Value) -> Void
        let remove: (() -> Void)?
        let content: (Binding<Value>) -> Content
        @State private var value: Value
        @State private var removing = false
        @Environment(\.palette) private var colors

        init(_ title: String, from value: Value, icon: ImageResource? = nil, back: @escaping () -> Void, save: @escaping (Value) -> Void,
             remove: () -> (() -> Void)? = { nil }, @ViewBuilder content: @escaping (Binding<Value>) -> Content) {
            (self.title, self.icon, self.back, self.save, self.remove, self.content) = (title, icon, back, save, remove(), content)
            _value = State(initialValue: value)
        }

        var body: some View {
            VStack(spacing: 16) {
                if let icon { Image(icon).foregroundStyle(colors.accent) }
                Text(title).font(.title2).multilineTextAlignment(icon == nil ? .leading : .center)
                    .frame(maxWidth: .infinity, alignment: icon == nil ? .leading : .center).padding(.horizontal, 24).accessibilityAddTraits(.isHeader)
                content($value)
                HStack(spacing: 8) {
                    if remove != nil { button("Remove") { removing = true } }
                    Spacer()
                    button("Cancel", back)
                    button("OK") { save(value) }
                }.padding(.horizontal, 12)
            }
            .padding(.top, 28).padding(.bottom, 12)
            .alert("Remove date?", isPresented: $removing) {
                Button("Remove", role: .destructive) { remove?() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("This will remove your previously selected \(title.lowercased()) from the tracker.") }
        }

        private func button(_ title: String, _ action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(colors.accent).padding(.horizontal, 12)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
        }
    }
}

/// A wheel to pick a row from. SwiftUI's own would make all the rows at once, and there can be ten
/// thousand.
private struct Wheel: UIViewRepresentable {
    let count: Int
    @Binding var row: Int
    let label: (Int) -> String

    final class Rows: NSObject, UIPickerViewDataSource, UIPickerViewDelegate {
        var wheel: Wheel
        init(_ wheel: Wheel) { self.wheel = wheel }
        func numberOfComponents(in pickerView: UIPickerView) -> Int { 1 }
        func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int { wheel.count }
        func pickerView(_ pickerView: UIPickerView, titleForRow row: Int, forComponent component: Int) -> String? { wheel.label(row) }
        func pickerView(_ pickerView: UIPickerView, didSelectRow row: Int, inComponent component: Int) { wheel.row = row }
    }

    func makeCoordinator() -> Rows { Rows(self) }
    func makeUIView(context: Context) -> UIPickerView {
        let picker = UIPickerView()
        picker.dataSource = context.coordinator
        picker.delegate = context.coordinator
        picker.selectRow(row, inComponent: 0, animated: false)
        return picker
    }
    func updateUIView(_ picker: UIPickerView, context: Context) {
        context.coordinator.wheel = self
        if picker.selectedRow(inComponent: 0) != row { picker.selectRow(row, inComponent: 0, animated: true) }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIPickerView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 320, height: 162)
    }
}

/// Android's filled button.
struct PillButton: View {
    let title: String
    var outlined = false
    let action: () -> Void
    @Environment(\.palette) private var colors
    @Environment(\.isEnabled) private var enabled

    init(_ title: String, outlined: Bool = false, action: @escaping () -> Void) {
        (self.title, self.outlined, self.action) = (title, outlined, action)
    }

    var body: some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.medium)).padding(.horizontal, 24).frame(minHeight: 40)
                .foregroundStyle(outlined ? colors.accent : colors.onAccent)
                .background(outlined ? .clear : colors.accent, in: .capsule)
                .overlay { if outlined { Capsule().stroke(colors.outline, lineWidth: 1) } }.contentShape(Capsule())
        }.buttonStyle(.plain).opacity(enabled ? 1 : 0.38)
    }
}
