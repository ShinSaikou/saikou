import SaikouRuntime
import SwiftUI

/// The releases expected for the library: a month to look at, over the list of days or beside it.
struct UpcomingScreen: View {
    @Environment(Library.self) private var library
    @Environment(\.palette) private var colors
    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var width
    @State private var rules = UpcomingRules.load()
    @State private var filtering = false
    @State private var today = Calendar.current.startOfDay(for: .now)
    private var name = DayStyle()

    var body: some View {
        let days = library.upcoming(rules.categories, now: today)
        VStack(spacing: 0) {
            ScreenBar("Upcoming", back: true) {
                Button("Filter", image: .filterList) { filtering = true }
                    .foregroundStyle(rules.categories == CategoryRule() ? colors.muted : colors.accent)
                Button("Upcoming guide", image: .helpOutline) { openURL(URL(string: "https://shinsaikou.com/docs/updates#upcoming")!) }
            }
            ScrollViewReader { list in
                let calendar = MonthView(today: today, counts: Dictionary(uniqueKeysWithValues: days.map { ($0.day, $0.books.count) })) { day in
                    withAnimation { list.scrollTo(day, anchor: .top) }
                }
                if width == .regular {
                    HStack(alignment: .top, spacing: 0) {
                        ScrollView { calendar.padding(.bottom, 16) }.scrollBounceBehavior(.basedOnSize).frame(maxWidth: 450)
                        ScrollView { releases(days) }
                    }
                } else {
                    ScrollView {
                        calendar
                        releases(days)
                    }
                }
            }
        }
        .screenSurface()
        .sheet(isPresented: $filtering) { filter }
        .onChange(of: rules) { rules.save() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            today = Calendar.current.startOfDay(for: .now)
        }
    }

    @ViewBuilder private func releases(_ days: [(day: Date, books: [Book])]) -> some View {
        if days.isEmpty {
            Text("No releases are predicted yet. Predictions come from each entry’s release dates after a library update.")
                .font(.subheadline).foregroundStyle(colors.muted).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).padding(.horizontal, 24).padding(.vertical, 32)
        }
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(days, id: \.day) { day, books in
                HStack(spacing: 8) {
                    SectionCaption(name(day))
                    Text("\(books.count)").font(.caption2.weight(.medium)).foregroundStyle(colors.onAccent)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(colors.accent, in: Capsule())
                }.padding(.horizontal, 16).padding(.vertical, 8).id(day)
                ForEach(books) { book in
                    NavigationLink { EntryScreen(book: book) } label: {
                        HStack(spacing: 16) {
                            Cover(book: book).frame(width: 42)
                            Text(book.title).lineLimit(2)
                            Spacer(minLength: 0)
                        }.padding(.horizontal, 16).padding(.vertical, 8).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }.padding(.bottom, 16)
    }

    private var filter: some View {
        OptionsSheet(tabs: ["Categories"], tab: .constant(0)) {
            Text("Titles in excluded categories are not shown, even if they are also in any of the included categories.")
                .font(.subheadline).foregroundStyle(colors.muted).padding(.horizontal, 24).padding(.vertical, 8)
            ForEach(library.categoryChoices, id: \.key) { choice in SheetRow.rule(choice.name, $rules.categories[choice.key]) }
        }
    }
}

/// A month with a dot for each release of a day, up to three.
struct MonthView: View {
    let today: Date
    /// By the start of the day.
    let counts: [Date: Int]
    let pick: (Date) -> Void
    @Environment(\.palette) private var colors
    @State private var month = Calendar.current.startOfMonth(for: .now)
    @State private var later = true
    private let calendar = Calendar.current

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                Text(month.formatted(.dateTime.month(.wide).year())).font(.title2).lineLimit(1).minimumScaleFactor(0.6)
                    .id(month).transition(.push(from: later ? .bottom : .top))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                arrow("Previous month", .keyboardArrowLeft, -1)
                arrow("Next month", .keyboardArrowRight, 1)
            }.padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 4).clipped()
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    let names = calendar.veryShortStandaloneWeekdaySymbols
                    ForEach(0..<7, id: \.self) { index in
                        Text(names[(index + calendar.firstWeekday - 1) % 7]).font(.callout.weight(.semibold)).frame(maxWidth: .infinity)
                    }
                }.accessibilityHidden(true)
                ForEach(Array(calendar.weeks(ofMonth: month).enumerated()), id: \.offset) { _, week in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { index in
                            if let day = week[index] { cell(day) } else { Color.clear.aspectRatio(1, contentMode: .fit) }
                        }
                    }
                }
            }.frame(maxWidth: 448)
        }.frame(maxWidth: .infinity)
    }

    private func arrow(_ name: String, _ image: ImageResource, _ months: Int) -> some View {
        Button {
            later = months > 0
            withAnimation(.easeInOut(duration: 0.2)) { month = calendar.date(byAdding: .month, value: months, to: month) ?? month }
        } label: { Image(image).frame(width: 48, height: 48).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(name)
    }

    private func cell(_ day: Date) -> some View {
        let count = counts[day] ?? 0
        return Button { pick(day) } label: {
            Text("\(calendar.component(.day, from: day))").font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.5)
                .foregroundStyle(colors.ink.opacity(day < today ? 0.38 : 1))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    HStack(spacing: 2) {
                        ForEach(0..<min(count, 3), id: \.self) { index in
                            Circle().fill(colors.accent.opacity(Double(index + 1) * 0.3)).frame(width: 5, height: 5)
                        }
                    }.offset(y: 14)
                }
                .overlay { if day == today { Circle().strokeBorder(colors.ink, lineWidth: 1) } }
                .contentShape(Circle())
        }
        .buttonStyle(.plain).aspectRatio(1, contentMode: .fit).allowsHitTesting(count > 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted) + (count == 0 ? "" : count == 1 ? ", 1 entry" : ", \(count) entries"))
        .accessibilityAddTraits(count > 0 ? .isButton : []).accessibilityAction { if count > 0 { pick(day) } }
    }
}

extension Calendar {
    func startOfMonth(for date: Date) -> Date { dateInterval(of: .month, for: date)?.start ?? startOfDay(for: date) }

    /// The month's days in rows of seven from the first day of the week. The days of other months are nil.
    func weeks(ofMonth month: Date) -> [[Date?]] {
        let first = startOfMonth(for: month)
        let count = range(of: .day, in: .month, for: first)?.count ?? 0
        let blanks = (component(.weekday, from: first) - firstWeekday + 7) % 7
        var days: [Date?] = Array(repeating: nil, count: blanks) + (0..<count).map { date(byAdding: .day, value: $0, to: first) }
        days += Array(repeating: nil, count: (7 - days.count % 7) % 7)
        return stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<$0 + 7]) }
    }
}
