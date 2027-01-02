import AfterkeyKit
import Foundation

enum Diagnostics {
    static func report(runtime: Runtime) -> String {
        let files = FileManager.default
        let checks = [
            ("FFmpeg", files.isExecutableFile(atPath: runtime.ffmpeg.path)),
            ("Decoder", files.isReadableFile(atPath: runtime.bridge.path)),
            ("Kasper", ["s42", "s137"].allSatisfy { member in
                ["mlmodelc", "mlpackage"].contains {
                    files.isReadableFile(atPath: runtime.models.appending(path: "\(member).\($0)").path)
                }
            }),
            ("Salamander", stride(from: 21, through: 108, by: 3).allSatisfy {
                files.isReadableFile(atPath: runtime.samples.appending(path: "\($0).mp3").path)
            })
        ]
        return checks.map { "\($0.0)   \($0.1 ? "Ready" : "Missing")" }.joined(separator: "\n")
    }
}
