import Foundation

/// Open string vocabulary: future values survive round trips; `knownValue` is safe for presentation.
struct SectionFunction: RawRepresentable, Codable, Hashable {
    enum Known: String, CaseIterable {
        case intro, verse, preChorus, chorus, postChorus, bridge, solo, instrumental
        case interlude, breakdown, `break`, outro, unknown
    }
    var rawValue: String
    var knownValue: Known { Known(rawValue: rawValue) ?? .unknown }
    init(rawValue: String) { self.rawValue = rawValue }
    init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(rawValue) }
    static let unknown = Self(rawValue: "unknown")
    static let intro = Self(rawValue: "intro")
    static let verse = Self(rawValue: "verse")
    static let chorus = Self(rawValue: "chorus")
}

struct SectionOrigin: RawRepresentable, Codable, Hashable {
    enum Known: String { case automatic, manual, imported, unknown }
    var knownValue: Known { Known(rawValue: rawValue) ?? .unknown }
    var rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(rawValue) }
    static let automatic = Self(rawValue: "automatic")
    static let manual = Self(rawValue: "manual")
    /// Human/externally authored material, not automatically analyzed material transported via a file.
    static let imported = Self(rawValue: "imported")
}

struct MusicSection: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    /// Original audio seconds, half-open interval [startTime, endTime).
    var startTime: TimeInterval
    var endTime: TimeInterval
    var function: SectionFunction
    var structuralGroupID: UUID?
    var structuralVariant: Int?
    var customName: String?
    /// Optional calibrated probability in [0, 1]. Phase 1 supplies no confidence.
    var confidence: Float?
    var origin: SectionOrigin = .automatic
}

struct StructuralGroup: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var label: String
}

struct MusicStructure: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var sections: [MusicSection] = []
    var structuralGroups: [StructuralGroup] = []
}

struct StructureAnalysisMetadata: Codable, Equatable {
    var provider: String?
    var providerVersion: String?
    var providerCommit: String?
    var modelVersion: String?
    var pipelineVersion: String?
    var analyzedAt: Date?
    var audioFingerprint: String?
    var resultSchemaVersion: Int?
    var processingTimeSeconds: Double?
    var sectionLabels: [StructureSourceLabel] = []
    var grouping: StructureGroupingMetadata? = nil
}

struct StructureSourceLabel: Codable, Equatable {
    var sectionID: UUID
    var label: String
    var rawLabel: String
}

/// Names are relative to an analysis bundle. Without a project directory they are unresolved.
struct StructureArtifactReferences: Codable, Equatable {
    var projectRelativeDirectory: String?
    var rawResult: String?
    var embeddings: String?
    var activations: String?
    var metadata: String?
    var metrics: String?
}

struct StructureAudioReference: Codable, Equatable {
    var duration: TimeInterval
    /// Identity of attached audio bytes, separate from the analyzer's provenance fingerprint.
    var fingerprint: String?
}

struct MusicStructureState: Codable, Equatable {
    var schemaVersion: Int = 1
    var audio: StructureAudioReference
    var automaticStructure: MusicStructure?
    var editedStructure: MusicStructure?
    var analysisMetadata: StructureAnalysisMetadata?
    var artifacts: StructureArtifactReferences?
    var detectedRhythm: StructureRhythm? = nil
    var effectiveStructure: MusicStructure? { editedStructure ?? automaticStructure }
}

/// Provider-detected beat rate and events, always in the original audio timeline.
/// This is provenance; it does not itself mutate the active Beat Grid.
struct StructureRhythm: Codable, Equatable {
    var bpm: Double?
    var beats: [TimeInterval]?
    var downbeats: [TimeInterval]?

    func validate(duration: TimeInterval) throws {
        if let bpm, !bpm.isFinite || bpm <= 0 {
            try MusicStructureValidation.fail(.rhythm, "rhythm.bpm", "expected a positive finite BPM or null.")
        }
        for (name, events) in [("beats", beats), ("downbeats", downbeats)] {
            var previous: TimeInterval = -1
            for event in events ?? [] {
                guard event.isFinite, event >= 0, event <= duration, event > previous else {
                    try MusicStructureValidation.fail(.rhythm, "rhythm.\(name)", "events must increase strictly within the audio duration.")
                }
                previous = event
            }
        }
    }

    func gridSettings(replacing current: BeatGridSettings, duration: TimeInterval) -> BeatGridSettings? {
        guard let bpm, let first = downbeats?.first, first < duration else { return nil }
        // App BPM is quarter notes/minute; detector BPM counts its detected beats.
        let quarterBPM = bpm * 4 / Double(current.timeSignature.beatUnit)
        guard quarterBPM.isFinite, (0.1...999.9).contains(quarterBPM) else { return nil }
        var result = current
        result.bpm = ProjectStateNormalizer.normalizedTempo(quarterBPM)
        result.firstBeatTime = first
        result.automaticFirstBeatTime = first
        result.alignmentSource = .automatic
        result.rhythmSource = .structureAnalysis
        return result
    }
}

/// Algorithm provenance, not calibrated confidence or an editable grouping recipe.
struct StructureGroupingMetadata: Codable, Equatable {
    var algorithm: String
    var resultSchemaVersion: Int
    var threshold: Double
    var temporalBins: Int
    var minimumSectionSeconds: Double
    var maximumDurationRatio: Double
}

extension MusicStructure {
    /// Group labels are presentation only, never section titles or persistent identities.
    var sectionGroupLabels: [UUID: String] {
        let labels = Dictionary(structuralGroups.map { ($0.id, $0.label) }, uniquingKeysWith: { first, _ in first })
        return sections.reduce(into: [:]) { result, section in
            if let group = section.structuralGroupID { result[section.id] = labels[group] }
        }
    }

    mutating func removeUnusedGroups() {
        let used = Set(sections.compactMap(\.structuralGroupID))
        structuralGroups.removeAll { !used.contains($0.id) }
    }

    static func groupLabel(index: Int) -> String {
        var number = index + 1
        var result = ""
        while number > 0 {
            number -= 1
            result = String(UnicodeScalar(65 + number % 26)!) + result
            number /= 26
        }
        return result
    }
}

extension SectionFunction {
    var displayName: String {
        switch knownValue {
        case .preChorus: return "Pre-Chorus"
        case .postChorus: return "Post-Chorus"
        default: return Known(rawValue: rawValue) == nil ? rawValue : rawValue.capitalized
        }
    }
}
