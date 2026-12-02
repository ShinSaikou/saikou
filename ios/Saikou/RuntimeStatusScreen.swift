import SaikouRuntime
import SwiftUI

/// More > Extension runtime: whether the runtime runs, what it is, and the app's memory.
struct RuntimeStatusScreen: View {
    @Environment(RuntimeModel.self) private var runtime

    var body: some View {
        Form {
            Section("Status") {
                switch runtime.state {
                case .starting(let since):
                    LabeledContent("State", value: String(localized: "Starting"))
                    LabeledContent("Elapsed") {
                        TimelineView(.periodic(from: since, by: 1)) { context in
                            Text(Self.seconds(context.date.timeIntervalSince(since)))
                        }
                    }
                case .running(let running):
                    LabeledContent("State", value: String(localized: "Running"))
                    LabeledContent("Boot time", value: Self.duration(running.bootDuration))
                case .failed(let message, let canRetry):
                    LabeledContent("State", value: String(localized: "Failed"))
                    Text(message)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                    if canRetry {
                        Button("Retry") { runtime.start() }
                    }
                }
            }
            if case .running(let running) = runtime.state {
                Section("Extension host") {
                    LabeledContent("Host version", value: running.hello.hostVersion)
                    LabeledContent("Protocol version", value: String(running.hello.protocolVersion))
                    LabeledContent("Java VM", value: running.hello.jvm)
                    LabeledContent("Extension library", value: Self.libraryRange(running.hello))
                    ForEach(running.hello.engines.sorted(by: { $0.key < $1.key }), id: \.key) { engine in
                        LabeledContent(Self.engineLabel(engine.key), value: engine.value)
                    }
                }
            }
            Section("Memory") {
                LabeledContent("App footprint") {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(memoryFootprint().map(Self.bytes) ?? String(localized: "Unavailable"))
                    }
                }
            }
        }
        .navigationTitle("Extension runtime")
    }

    private static func seconds(_ interval: TimeInterval) -> String {
        Duration.seconds(Int(interval.rounded(.down))).formatted(.units(allowed: [.seconds], width: .abbreviated))
    }

    private static func duration(_ duration: Duration) -> String {
        duration.formatted(.units(allowed: [.seconds], width: .abbreviated, fractionalPart: .show(length: 2)))
    }

    private static func bytes(_ count: UInt64) -> String {
        Int64(clamping: count).formatted(.byteCount(style: .memory))
    }

    private static func libraryRange(_ hello: Hello) -> String {
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1...))
        return String(localized: "\(hello.libVersionMin.formatted(format)) to \(hello.libVersionMax.formatted(format))")
    }

    private static func engineLabel(_ key: String) -> LocalizedStringKey {
        switch key {
        case "js": "JavaScript engine"
        case "graphics": "Graphics engine"
        case "webview": "WebView"
        default: LocalizedStringKey(key)
        }
    }
}
