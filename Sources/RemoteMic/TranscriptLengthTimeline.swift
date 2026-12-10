import Foundation

/// Length-only observations of the focused field during one voice session.
/// The field text itself is never kept here, so the log can show when the text
/// changed without recording what the text was.
struct TranscriptLengthTimeline: Equatable {
    struct Sample: Equatable {
        let offsetMilliseconds: Int
        let characters: Int
        let selectionLocation: Int
        let selectionLength: Int
    }

    private(set) var samples: [Sample] = []
    private(set) var unavailableSamples = 0
    private(set) var focusChangedSamples = 0

    /// The first observation is the baseline. A later observation is kept only
    /// when the length or the selection differs from the last kept observation.
    mutating func observe(
        characters: Int?,
        selectionLocation: Int?,
        selectionLength: Int?,
        focusMatches: Bool,
        offsetMilliseconds: Int
    ) {
        guard let characters, let selectionLocation, let selectionLength else {
            unavailableSamples += 1
            return
        }
        if !focusMatches { focusChangedSamples += 1 }
        let sample = Sample(
            offsetMilliseconds: offsetMilliseconds,
            characters: characters,
            selectionLocation: selectionLocation,
            selectionLength: selectionLength
        )
        if let last = samples.last,
           last.characters == sample.characters,
           last.selectionLocation == sample.selectionLocation,
           last.selectionLength == sample.selectionLength {
            return
        }
        samples.append(sample)
    }

    var changes: Int { max(0, samples.count - 1) }

    var decreases: Int {
        zip(samples, samples.dropFirst()).filter { $1.characters < $0.characters }.count
    }

    /// Offsets count from the baseline observation. `none` means that the text
    /// never changed; `unknown` means that the field could not be read.
    var encoded: String {
        func count(_ value: Int?) -> String { value.map(String.init) ?? "unknown" }
        func offset(_ sample: Sample?) -> String { sample.map { String($0.offsetMilliseconds) } ?? "none" }
        let last = samples.last
        return "text_changes=\(changes) text_decreases=\(decreases) " +
            "text_first_change_ms=\(offset(samples.count > 1 ? samples[1] : nil)) " +
            "text_last_change_ms=\(offset(samples.count > 1 ? last : nil)) " +
            "text_initial_characters=\(count(samples.first?.characters)) " +
            "text_final_characters=\(count(last?.characters)) " +
            "text_max_characters=\(count(samples.map(\.characters).max())) " +
            "text_selection_location=\(count(last?.selectionLocation)) " +
            "text_selection_length=\(count(last?.selectionLength)) " +
            "text_focus_changed_samples=\(focusChangedSamples) " +
            "text_unavailable_samples=\(unavailableSamples)"
    }
}
