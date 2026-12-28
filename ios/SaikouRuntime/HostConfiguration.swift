import Foundation

/// Where the runtime lives and keeps its files, and the VM options built from that.
public struct HostConfiguration: Hashable, Sendable {
    /// The jlinked java.home.
    public var javaHome: URL
    /// The engine's jar, built from `ios/engine`.
    public var classPath: URL
    /// The VM's own options (`ios/engine/jvm.options`).
    public var optionsFile: URL
    /// Installed extensions, repos, preferences: kept.
    public var dataDir: URL
    /// Images and other caches: the system may clear them.
    public var cacheDir: URL
    /// Scratch files.
    public var tmpDir: URL
    /// The VM's maximum heap (`-Xmx`).
    public var maxHeap = "512m"
    /// The engine's class the shim registers its natives on.
    public var bridgeClass = "com/shinsaikou/engine/Bridge"

    public init(javaHome: URL, classPath: URL, optionsFile: URL, dataDir: URL, cacheDir: URL, tmpDir: URL) {
        self.javaHome = javaHome
        self.classPath = classPath
        self.optionsFile = optionsFile
        self.dataDir = dataDir
        self.cacheDir = cacheDir
        self.tmpDir = tmpDir
    }

    /// The engine in the app bundle, with its files in Application Support, Caches and the temporary
    /// folder.
    public static func bundled(_ bundle: Bundle = .main) throws(RuntimeError) -> HostConfiguration {
        guard let runtime = bundle.url(forResource: "Runtime", withExtension: nil) else {
            throw .notBundled("Runtime folder")
        }
        let javaHome = runtime.appending(path: "jre", directoryHint: .isDirectory)
        guard let jar = bundle.url(forResource: "engine", withExtension: "jar"),
              let options = bundle.url(forResource: "jvm", withExtension: "options") else {
            throw .notBundled("engine.jar")
        }
        let files = FileManager.default
        guard files.fileExists(atPath: javaHome.appending(path: "lib/modules").path(percentEncoded: false)) else {
            throw .notBundled("Runtime/jre")
        }
        let support: URL
        let caches: URL
        do {
            support = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            caches = try files.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        } catch {
            throw .preparationFailed(error.localizedDescription)
        }
        return HostConfiguration(
            javaHome: javaHome,
            classPath: jar,
            optionsFile: options,
            dataDir: support.appending(path: "Runtime", directoryHint: .isDirectory),
            cacheDir: caches.appending(path: "Runtime", directoryHint: .isDirectory),
            tmpDir: files.temporaryDirectory.appending(path: "runtime", directoryHint: .isDirectory)
        )
    }

    /// Creates the data, cache and temporary folders.
    func createDirectories() throws(RuntimeError) {
        for directory in [dataDir, cacheDir, tmpDir] {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                throw .preparationFailed("\(directory.lastPathComponent): \(error.localizedDescription)")
            }
        }
    }

    /// Every VM option: the common ones, then the engine's own list with its placeholders filled in.
    func vmOptions() throws(RuntimeError) -> [String] {
        let text: String
        do {
            text = try String(contentsOf: optionsFile, encoding: .utf8)
        } catch {
            throw .notBundled(optionsFile.lastPathComponent)
        }
        return commonOptions + Self.expandOptions(text, dataDir: path(dataDir), cacheDir: path(cacheDir), tmpDir: path(tmpDir),
                                                  javaHome: path(javaHome))
    }

    var commonOptions: [String] {
        [
            "-Djava.class.path=\(path(classPath))",
            "-Djava.io.tmpdir=\(path(tmpDir))",
            "-Duser.home=\(path(dataDir))",
            "-Xmx\(maxHeap)",
            "-Djava.awt.headless=true",
            "-Dfile.encoding=UTF-8",
            "-Djava.home=\(path(javaHome))",
        ]
    }

    /// What the engine is started with (`EngineConfig`).
    func startConfiguration() throws(RuntimeError) -> Data {
        do {
            return try JSONEncoder().encode([
                "dataDir": path(dataDir), "cacheDir": path(cacheDir), "tmpDir": path(tmpDir), "userAgent": Self.userAgent,
                "appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
            ])
        } catch {
            throw .preparationFailed(error.localizedDescription)
        }
    }

    /// What sources say they are when they have no name of their own. The requests are an iPhone's, and
    /// a site that checks browsers compares the name with how the connection is made. It is also the
    /// name of the browser a reader solves such a check in, because the pass is given to that name.
    public static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 "
        + "(KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"

    /// The options in an options file: one per line; blank lines and `#` comments skipped;
    /// `${cacheDir}`, `${dataDir}`, `${tmpDir}` and `${javaHome}` replaced.
    public static func expandOptions(_ text: String, dataDir: String, cacheDir: String, tmpDir: String, javaHome: String) -> [String] {
        // isNewline: "\r\n" is one Character, so splitting on "\n" alone would miss it.
        text.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
            return line
                .replacingOccurrences(of: "${cacheDir}", with: cacheDir)
                .replacingOccurrences(of: "${dataDir}", with: dataDir)
                .replacingOccurrences(of: "${tmpDir}", with: tmpDir)
                .replacingOccurrences(of: "${javaHome}", with: javaHome)
        }
    }

    /// A folder's path without the trailing slash, as the VM expects it.
    private func path(_ url: URL) -> String {
        let text = url.path(percentEncoded: false)
        return text.count > 1 && text.hasSuffix("/") ? String(text.dropLast()) : text
    }
}
