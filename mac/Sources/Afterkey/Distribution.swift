import AfterkeyKit
import Foundation

extension Runtime {
    static var current: Runtime {
        let bundle = Bundle.main
        var runtime: Runtime
        if bundle.object(forInfoDictionaryKey: "Standalone") as? Bool == true {
            let root = bundle.bundleURL.appending(path: "Contents")
            runtime = Runtime(models: root.appending(path: "Resources/Models"),
                              bridge: root.appending(path: "Frameworks/libafterkey_kasper.dylib"),
                              ffmpeg: root.appending(path: "MacOS/ffmpeg"),
                              samples: root.appending(path: "Resources/Salamander"))
        } else {
            #if DEBUG
            let fallback = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().path
            #else
            let fallback = FileManager.default.currentDirectoryPath
            #endif
            let checkout = bundle.object(forInfoDictionaryKey: "Checkout") as? String ?? fallback
            let ffmpeg = bundle.object(forInfoDictionaryKey: "FFmpeg") as? String ?? "/opt/homebrew/bin/ffmpeg"
            runtime = Runtime(checkout: URL(filePath: checkout), ffmpeg: URL(filePath: ffmpeg))
        }
        if ProcessInfo.processInfo.environment["AFTERKEY_COMPUTE"] == "cpu" { runtime.compute = .cpu }
        return runtime
    }
}
