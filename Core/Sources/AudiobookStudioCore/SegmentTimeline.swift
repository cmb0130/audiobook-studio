import Foundation

/// Finds the passage that should be highlighted at a playback time.
///
/// A time inside `[start, end)` belongs to that segment. A time that lands in a
/// pause between segments keeps the segment that just finished, so the highlight
/// doesn't blink off. A time before the first start is nil. A time after the
/// last segment stays on the last segment.
public struct SegmentTimeline: Sendable {
    public let segments: [TimingSegment]

    public init(segments: [TimingSegment]) {
        self.segments = segments
    }

    public func segment(at time: TimeInterval) -> TimingSegment? {
        guard let first = segments.first else { return nil }
        if time < first.start { return nil }

        var low = 0
        var high = segments.count
        while low < high {
            let mid = (low + high) / 2
            if segments[mid].start <= time {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let index = low - 1
        guard index >= 0 else { return nil }
        return segments[index]
    }

    /// The word covering `time`, when this segment has word timings.
    /// Gaps between words return nil so the caller can fall back to the segment.
    public func word(at time: TimeInterval, in segment: TimingSegment) -> WordTiming? {
        guard let words = segment.words, !words.isEmpty else { return nil }
        if time < words[0].start { return nil }
        for (index, word) in words.enumerated() {
            let isLast = index == words.count - 1
            if word.start <= time && (time < word.end || (isLast && time <= word.end)) {
                return word
            }
        }
        return nil
    }
}
