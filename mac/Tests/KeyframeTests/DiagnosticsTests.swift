import Foundation
import Testing
@testable import Keyframe

@Test func diagnosticsReportMissingDependenciesWithoutPaths() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "Empty checkout \(UUID())")
    try files.createDirectory(at: root.appending(path: "mac"), withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    let store = root.appending(path: "store")
    let unavailable = await Diagnostics.report(checkout: root, store: store)
    #expect(unavailable.contains("./mac/build"))
    let mac = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    try files.copyItem(at: mac.appending(path: "doctor"), to: root.appending(path: "mac/doctor"))
    let report = await Diagnostics.report(checkout: root, store: store)
    #expect(report.contains("Check    API environment"))
    #expect(report.contains("Check    Kasper"))
    #expect(report.contains("Check    Node and Vite"))
    #expect(report.contains("./setup"))
    #expect(!report.contains(root.lastPathComponent))
    #expect(!files.fileExists(atPath: store.path))
}
