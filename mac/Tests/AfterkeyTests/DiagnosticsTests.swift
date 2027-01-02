import AfterkeyKit
import Foundation
import Testing
@testable import Afterkey

@Test func diagnosticsReportMissingDependenciesWithoutPaths() {
    let root = URL.temporaryDirectory.appending(path: "Empty checkout \(UUID())")
    let runtime = Runtime(checkout: root, ffmpeg: root.appending(path: "ffmpeg"))
    let report = Diagnostics.report(runtime: runtime)
    for component in ["FFmpeg", "Kasper", "Salamander", "Decoder", "Missing"] {
        #expect(report.contains(component))
    }
    #expect(!report.contains(root.lastPathComponent))
    #expect(!FileManager.default.fileExists(atPath: root.path))
}
