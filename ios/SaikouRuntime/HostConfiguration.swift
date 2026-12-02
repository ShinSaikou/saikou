import Foundation

/// Where the runtime lives and keeps its files, and the VM options built from that.
public struct HostConfiguration: Hashable, Sendable {
    /// The jlinked java.home.
    public var javaHome: URL
    /// The extension host jar.
    public var classPath: URL
    /// Installed extensions, repos, preferences: kept.
    public var dataDir: URL
    /// Images and other caches: the system may clear them.
    public var cacheDir: URL
    /// Scratch files.
    public var tmpDir: URL
    /// The VM's maximum heap (`-Xmx`).
    public var maxHeap = "512m"
    /// The runtime defines this class; the shim registers its natives on it.
    public var bridgeClass = "oneechan/host/embedded/EmbeddedBridge"

    /// The VM's own options, in java.home.
    static let optionsFile = "lib/oneechan-jvm.options"

    public init(javaHome: URL, classPath: URL, dataDir: URL, cacheDir: URL, tmpDir: URL) {
        self.javaHome = javaHome
        self.classPath = classPath
        self.dataDir = dataDir
        self.cacheDir = cacheDir
        self.tmpDir = tmpDir
    }

    /// The runtime in the app bundle's `Runtime/` folder, with its files in Application Support,
    /// Caches and the temporary folder.
    public static func bundled(_ bundle: Bundle = .main) throws(RuntimeError) -> HostConfiguration {
        guard let runtime = bundle.url(forResource: "Runtime", withExtension: nil) else {
            throw .notBundled("Runtime folder")
        }
        let javaHome = runtime.appending(path: "jre", directoryHint: .isDirectory)
        let jar = runtime.appending(path: "oneechan-host.jar", directoryHint: .notDirectory)
        let files = FileManager.default
        guard files.fileExists(atPath: javaHome.appending(path: "lib/modules").path(percentEncoded: false)) else {
            throw .notBundled("Runtime/jre")
        }
        guard files.fileExists(atPath: jar.path(percentEncoded: false)) else {
            throw .notBundled("Runtime/oneechan-host.jar")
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

    /// Every VM option: the common ones, then the runtime's own list with its placeholders filled in.
    func vmOptions() throws(RuntimeError) -> [String] {
        let file = javaHome.appending(path: Self.optionsFile, directoryHint: .notDirectory)
        let text: String
        do {
            text = try String(contentsOf: file, encoding: .utf8)
        } catch {
            throw .notBundled("Runtime/jre/\(Self.optionsFile)")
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

    /// The host's start configuration (`EmbeddedConfig`): its three folders.
    func startConfiguration() throws(RuntimeError) -> Data {
        do {
            return try JSONEncoder().encode(["dataDir": path(dataDir), "cacheDir": path(cacheDir), "tmpDir": path(tmpDir)])
        } catch {
            throw .preparationFailed(error.localizedDescription)
        }
    }

    /// The options in a runtime options file: one per line; blank lines and `#` comments skipped;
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
