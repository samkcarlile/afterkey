import Foundation
import Testing
@testable import Keyframe

@Test func explicitStoreWorksEvenWithMissingCheckout() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let store = root.appending(path: "test store")
    let selected = try LibraryLocation.resolve(checkout: root, environment: ["PIANO_LAB_DATA": store.path])
    #expect(selected.path == store.path)
    #expect(throws: Error.self) {
        try LibraryLocation.resolve(checkout: root, environment: [:])
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["KEYFRAME_LIBRARY_FIXTURE"] == "1"))
func libraryResolverValidatesIdentityAndRespectsExplicitStore() throws {
    let checkout = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let root = home.appending(path: "Library/Application Support/Keyframe")
    let library = root.appending(path: "Library")
    let active = root.appending(path: "active")
    try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
    func resolve() throws -> URL {
        try LibraryLocation.resolve(checkout: checkout, environment: ["HOME": home.path])
    }
    #expect(try resolve().path == checkout.appending(path: ".lab").resolvingSymlinksInPath().path)
    try Data("bad".utf8).write(to: active)
    #expect(throws: Error.self) { try resolve() }
    let id = String(repeating: "a", count: 32)
    try Data(id.utf8).write(to: active)
    #expect(throws: Error.self) { try resolve() }
    let collection = library.appending(path: "collection_id")
    try Data(String(repeating: "b", count: 32).utf8).write(to: collection)
    #expect(throws: Error.self) { try resolve() }
    try Data((id + "\n").utf8).write(to: collection)
    #expect(try resolve().resolvingSymlinksInPath().path == library.resolvingSymlinksInPath().path)
}
