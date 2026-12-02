import Foundation
import SaikouRuntime
import Testing

/// The VM options and the bundled runtime, without the VM.
struct ConfigurationTests {
    @Test func expandsTheOptionsFile() {
        let text = """
            # A comment
            -Xint

              -Xdump:directory=${cacheDir}  \r
            -Dsome.data=${dataDir}/x
            -Djava.io.tmp=${tmpDir}
            -Dhome=${javaHome}/lib:${javaHome}
            #-Xdisabled
            """
        let options = HostConfiguration.expandOptions(text, dataDir: "/d", cacheDir: "/c", tmpDir: "/t", javaHome: "/j")
        #expect(options == ["-Xint", "-Xdump:directory=/c", "-Dsome.data=/d/x", "-Djava.io.tmp=/t", "-Dhome=/j/lib:/j"])
    }

    @Test func findsTheBundledRuntime() throws {
        let configuration = try HostConfiguration.bundled()
        let files = FileManager.default
        #expect(files.fileExists(atPath: configuration.javaHome.appending(path: "lib/modules").path(percentEncoded: false)))
        #expect(files.fileExists(atPath: configuration.javaHome.appending(path: "lib/oneechan-jvm.options").path(percentEncoded: false)))
        #expect(files.fileExists(atPath: configuration.classPath.path(percentEncoded: false)))
        #expect(configuration.dataDir.path(percentEncoded: false).contains("/Library/Application Support/Runtime"))
        #expect(configuration.cacheDir.path(percentEncoded: false).contains("/Library/Caches/Runtime"))
        #expect(configuration.tmpDir.lastPathComponent == "runtime")
    }
}
