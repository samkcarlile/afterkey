import Foundation

/// One-to-one, chronological matches per key. Positive deltas mean later/louder.
public struct Comparison: Encodable, Sendable {
    public struct Change: Encodable, Sendable {
        public let before, after: PianoNote
        public let onset, release: Double
        public let velocity: Int
    }
    public private(set) var removed = [PianoNote]()
    public private(set) var added = [PianoNote]()
    public private(set) var changed = [Change]()
    public private(set) var matched = 0

    public init(_ before: [PianoNote], _ after: [PianoNote], tolerance: Double = 0.05) {
        let a = Dictionary(grouping: before, by: \.pitch)
        let b = Dictionary(grouping: after, by: \.pitch)
        for pitch in Set(a.keys).union(b.keys).sorted() {
            var left = (a[pitch] ?? []).sorted { $0.start < $1.start }[...]
            var right = (b[pitch] ?? []).sorted { $0.start < $1.start }[...]
            while let old = left.first, let new = right.first {
                let dt = new.start - old.start
                if dt > tolerance { removed.append(left.removeFirst()) }
                else if dt < -tolerance { added.append(right.removeFirst()) }
                else {
                    matched += 1
                    if old != new {
                        changed.append(Change(before: old, after: new, onset: dt,
                                              release: new.end - old.end, velocity: new.velocity - old.velocity))
                    }
                    left.removeFirst()
                    right.removeFirst()
                }
            }
            removed += left
            added += right
        }
    }
}
