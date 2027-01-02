import Foundation

public struct Runtime: Sendable {
    public let models, bridge, ffmpeg, samples: URL

    public var compute: KasperEngine.Compute = .automatic
    public var revision: String { compute == .cpu ? KasperEngine.revision : KasperEngine.automaticRevision }

    public init(models: URL, bridge: URL, ffmpeg: URL, samples: URL) {
        self.models = models
        self.bridge = bridge
        self.ffmpeg = ffmpeg
        self.samples = samples
    }

    public init(checkout: URL, ffmpeg: URL) {
        let compiled = checkout.appending(path: "kit/.build/models").resolvingSymlinksInPath()
        let ready = ["s42", "s137"].allSatisfy {
            FileManager.default.fileExists(atPath: compiled.appending(path: "\($0).mlmodelc").path)
        }
        self.init(models: ready ? compiled : checkout.appending(path: "adapters/kasper/.cache"),
                  bridge: checkout.appending(path: "kit/.build/engine/release/libafterkey_kasper.dylib"),
                  ffmpeg: ffmpeg, samples: checkout.appending(path: ".lab/samples/salamander"))
    }

    public func open(_ root: URL) throws -> Library {
        try Library(root: root, media: Media(ffmpeg: ffmpeg, samples: samples))
    }

    public func scheduler(for library: Library) throws -> Scheduler {
        try Scheduler(library: library, engine: KasperEngine(models: models, bridge: bridge, ffmpeg: ffmpeg, compute: compute),
                      revision: revision)
    }
}
