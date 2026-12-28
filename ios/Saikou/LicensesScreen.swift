import SwiftUI

/// One thing the app contains and the texts that go with it, as files in the bundle.
struct Notice: Identifiable, Equatable {
    var name: String
    var detail: String?
    var files: [URL]
    var id: String { name }

    static func all(in bundle: Bundle = .main) -> [(group: String, notices: [Notice])] {
        [
            ("App", app(in: bundle)),
            ("Extension engine", engine(in: bundle)),
            ("Java VM", vm(in: bundle)),
        ].filter { !$0.1.isEmpty }
    }

    private static func app(in bundle: Bundle) -> [Notice] {
        [("AndroidX Compose Material Icons", "MaterialIcons-License"), ("ZIPFoundation", "ZIPFoundation-License")]
            .compactMap { name, file in
                bundle.url(forResource: file, withExtension: "txt").map { Notice(name: name, files: [$0]) }
            }
    }

    /// `ios/engine/notices`: a text for each licence, named after what it covers.
    private static func engine(in bundle: Bundle) -> [Notice] {
        files(in: bundle.resourceURL?.appending(path: "notices")).map {
            Notice(name: $0.deletingPathExtension().lastPathComponent, files: [$0])
        }
    }

    /// `ios/vm/package.sh` writes a folder for each component; the class library's image brings
    /// notices of its own.
    private static func vm(in bundle: Bundle) -> [Notice] {
        guard let runtime = bundle.resourceURL?.appending(path: "Runtime") else { return [] }
        var notices = files(in: runtime.appending(path: "licenses")).compactMap { folder -> Notice? in
            guard let about = try? String(contentsOf: folder.appending(path: "component.toml"), encoding: .utf8) else { return nil }
            let texts = files(in: folder).filter { !["toml", "html"].contains($0.pathExtension) }
            return Notice(
                name: value("name", in: about) ?? folder.lastPathComponent,
                detail: ["version", "license", "url", "linking"].compactMap { value($0, in: about) }.joined(separator: "\n"),
                files: texts
            )
        }
        let library = files(in: runtime.appending(path: "jre/legal")).flatMap { files(in: $0) }.filter { $0.pathExtension == "md" }
        if !library.isEmpty { notices.append(Notice(name: "In the class library", files: library)) }
        return notices
    }

    /// These texts are broken into lines for a wide screen. A line that was full goes on in the next one.
    static func flowing(_ paragraph: String) -> String {
        var text = ""
        var full = false
        for line in paragraph.components(separatedBy: "\n") {
            let words = line.trimmingCharacters(in: .whitespaces)
            if words.isEmpty { continue }
            let starts = words.first.map { "-*#|=".contains($0) } ?? false
            text += text.isEmpty ? words : (full && !starts ? " " : "\n") + words
            full = line.count > 60
        }
        return text
    }

    private static func files(in folder: URL?) -> [URL] {
        guard let folder else { return [] }
        let found = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        return (found ?? []).sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }

    private static func value(_ key: String, in toml: String) -> String? {
        toml.split(separator: "\n").first { $0.hasPrefix(key + " = \"") }.map { String($0.dropFirst(key.count + 4).dropLast()) }
    }
}

struct LicensesScreen: View {
    private let groups = Notice.all()

    var body: some View {
        SettingsPage("Open source licenses") {
            ForEach(groups, id: \.group) { group, notices in
                SectionCaption(group)
                ForEach(notices) { notice in
                    OptionLink(notice.name, .description) { NoticeScreen(notice: notice) }
                }
            }
        }
    }
}

private struct NoticeScreen: View {
    let notice: Notice
    @State private var paragraphs: [String] = []

    var body: some View {
        SettingsPage(notice.name) {
            // Some of these run to thousands of lines, so only what is on screen is laid out.
            LazyVStack(alignment: .leading, spacing: 12) {
                if let detail = notice.detail { Text(detail).font(.callout).textSelection(.enabled) }
                ForEach(paragraphs.indices, id: \.self) { Text(paragraphs[$0]).font(.callout).textSelection(.enabled) }
            }
        }
        .task {
            let files = notice.files
            paragraphs = await Task.detached {
                files.flatMap { file in
                    ((try? String(contentsOf: file, encoding: .utf8)) ?? "").components(separatedBy: "\n\n")
                        .filter { !$0.allSatisfy(\.isWhitespace) }.map(Notice.flowing)
                }
            }.value
        }
    }
}
