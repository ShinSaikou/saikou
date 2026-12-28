import SwiftUI

/// Where a title goes when it joins the library: the key of a category, `none`, or `ask`.
enum NewTitles {
    static let key = "defaultCategory"
    static let ask = ""
    static let none = "none"
}

/// One of the labelled icons under a title's details.
struct EntryAction: View {
    let title: String
    /// What VoiceOver says when the title is too short to stand alone.
    var label: String?
    let symbol: ImageResource
    var active = false
    /// What holding the icon does, and its name for VoiceOver.
    var hold: (name: String, action: () -> Void)?
    let action: () -> Void
    @State private var pressed = false
    @Environment(\.palette) private var colors

    var body: some View {
        let label = VStack(spacing: 4) {
            Image(symbol)
            Text(title).font(.caption).multilineTextAlignment(.center)
        }
        .foregroundStyle(active ? colors.accent : colors.ink.opacity(0.38))
        .opacity(pressed ? 0.5 : 1)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .top).padding(.top, 8).contentShape(Rectangle())
        .onTapGesture(perform: action)
        .accessibilityElement(children: .ignore).accessibilityLabel(label ?? title)
        .accessibilityAddTraits(.isButton).accessibilityAction(.default, action)
        if let hold {
            label.onLongPressGesture(perform: hold.action) { pressed = $0 }
                .accessibilityAction(named: hold.name, hold.action)
        } else { label }
    }
}

/// Asks what to do when the library already has a title like the one being added.
struct DuplicateTitles: View {
    let titles: [Listing]
    let add: () -> Void
    let migrate: (Listing) -> Void
    let open: (Listing) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var colors

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Possible duplicates").font(.title).padding(.top, 28).padding(.horizontal, 24)
                    .accessibilityAddTraits(.isHeader)
                Text("Your library has entries with a similar name.\n\nSelect one to migrate it to this source, hold it to open it, or add this one anyway.")
                    .font(.subheadline).padding(.horizontal, 24)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(titles) { card($0) }
                    }.fixedSize(horizontal: false, vertical: true).padding(.horizontal, 24)
                }
                VStack(spacing: 8) {
                    colors.outline.frame(height: 0.6)
                    Button { add() } label: {
                        Label("Add anyway", image: .add).labelStyle(.titleAndIcon)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
                    }
                    Button { dismiss() } label: {
                        Text("Cancel").foregroundStyle(colors.accent).frame(maxWidth: .infinity, minHeight: 48)
                            .overlay { Capsule().stroke(colors.outline, lineWidth: 1) }.contentShape(Capsule())
                    }
                }.padding(.horizontal, 24).padding(.bottom, 16)
            }
        }
        .buttonStyle(.plain).foregroundStyle(colors.ink).background(colors.bar.ignoresSafeArea())
        .presentationDetents([.large]).presentationDragIndicator(.visible)
    }

    private func card(_ item: Listing) -> some View {
        // A comic from Files has no source to move from.
        let choose = { item.book.isLocal ? open(item) : migrate(item) }
        return VStack(alignment: .leading, spacing: 4) {
            Cover(book: item.book).overlay(alignment: .topLeading) {
                Text("^[\(item.chapters.count) chapter](inflect: true)").font(.caption2.weight(.bold)).padding(.horizontal, 4)
                    .frame(minHeight: 18).foregroundStyle(colors.onUnread)
                    .background(colors.unread, in: .rect(cornerRadius: 4)).padding(4)
            }
            Text(item.book.title).font(.footnote.weight(.medium)).lineLimit(2)
            if case .online(_, let manga) = item.book.origin {
                if let author = manga.author, !author.isEmpty { detail(author, .personOutline) }
                detail(EntryStatus.name(manga.status), EntryStatus.symbol(manga.status))
            }
            Spacer(minLength: 4)
            Text(item.book.subtitle).font(.caption2).lineLimit(1).frame(maxWidth: .infinity)
        }
        .padding(8).frame(width: 150).frame(maxHeight: .infinity)
        .background(colors.surface, in: .rect(cornerRadius: 12)).contentShape(Rectangle())
        .onTapGesture(perform: choose)
        .onLongPressGesture { open(item) }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, choose)
        .accessibilityAction(named: "Open") { open(item) }
    }

    private func detail(_ text: String, _ symbol: ImageResource) -> some View {
        HStack(spacing: 4) {
            Image(symbol).icon(16)
            Text(text).lineLimit(2)
        }.font(.caption).foregroundStyle(colors.muted)
    }
}

enum EntryStatus {
    private static let all: [(String, ImageResource)] = [("Unknown", .helpOutline), ("Ongoing", .schedule), ("Completed", .doneAll),
                              ("Licensed", .attachMoney), ("Publishing finished", .done),
                              ("Cancelled", .close), ("On hiatus", .pause)]
    static func name(_ value: Int) -> String { all[all.indices.contains(value) ? value : 0].0 }
    static func symbol(_ value: Int) -> ImageResource { all[all.indices.contains(value) ? value : 0].1 }
}

/// A line at the bottom of a screen, with a question's button when there is one to answer.
struct SnackBar: View {
    let text: String
    var button: String?
    var action: () -> Void = {}
    var close: (() -> Void)?
    @Environment(\.palette) private var colors

    var body: some View {
        HStack(spacing: 4) {
            Text(text).font(.subheadline).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            if let button {
                Button(button, action: action).font(.subheadline.weight(.bold)).frame(minWidth: 56, minHeight: 48)
            }
            if let close {
                Button("Dismiss", image: .close, action: close).labelStyle(.iconOnly).frame(width: 44, height: 48)
            }
        }
        .buttonStyle(.plain).padding(.leading, 16).padding(.trailing, close == nil ? 16 : 0).foregroundStyle(colors.surface)
        .background(colors.ink, in: .rect(cornerRadius: 6)).padding(12)
        .accessibilityElement(children: .contain)
    }
}
