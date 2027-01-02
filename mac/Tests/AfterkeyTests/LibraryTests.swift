import Foundation
import Testing
@testable import Afterkey

@Test func explicitNativeStoreRequiresAbsolutePath() throws {
    let store = URL.temporaryDirectory.appending(path: "test store \(UUID())")
    let selected = try LibraryLocation.resolve(environment: ["AFTERKEY_LIBRARY": store.path])
    #expect(selected.standardizedFileURL.path == store.standardizedFileURL.path)
    #expect(throws: Error.self) {
        try LibraryLocation.resolve(environment: ["AFTERKEY_LIBRARY": "relative/store"])
    }
}

@Test func defaultLibraryIgnoresPythonStore() throws {
    let selected = try LibraryLocation.resolve(environment: ["PIANO_LAB_DATA": "/tmp/legacy"])
    #expect(selected.path == URL.applicationSupportDirectory.appending(path: "Afterkey/Native-v1").path)
}
