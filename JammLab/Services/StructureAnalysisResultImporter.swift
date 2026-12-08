import Foundation

enum StructureIdentityVerification: Equatable {
    case verified
    case unverified
}

struct StructureAnalysisImportResult {
    var state: MusicStructureState
    var identityVerification: StructureIdentityVerification
    var warnings: [String]
}

enum StructureAnalysisImportError: LocalizedError, Equatable {
    case malformed(String)
    case unsupportedSchema(Int)
    case durationMismatch
    case fingerprintMismatch
    case unsupportedConfidence
    case editedStructureExists
    case staleOperation
    case rhythmDecisionStale
    case noAudio

    var errorDescription: String? {
        switch self {
        case .malformed(let detail): return "Invalid structure result: \(detail)"
        case .unsupportedSchema(let version): return "Structure result schema \(version) is unsupported; export schema 1."
        case .durationMismatch: return "Structure result duration differs from the current audio by more than 0.01 seconds."
        case .fingerprintMismatch: return "Structure result belongs to different audio bytes. Select the original analyzed audio."
        case .unsupportedConfidence: return "Schema 1 does not supply calibrated confidence; confidence must be null."
        case .editedStructureExists: return "An edited structure exists. Import cannot replace or merge it."
        case .staleOperation: return "Audio changed while importing structure. Import again for the current audio."
        case .rhythmDecisionStale: return "The structure or Beat Grid changed during confirmation. Apply the structure rhythm again."
        case .noAudio: return "Open audio before importing structure."
        }
    }
}

/// Pure decoding boundary. Rhythm is preserved; only the ViewModel may apply it to the Beat Grid.
struct StructureAnalysisResultImporter {
    static let durationTolerance: TimeInterval = 0.01

    func importResult(_ data: Data, audioDuration: TimeInterval, audioFingerprint: String? = nil) throws -> StructureAnalysisImportResult {
        let decoder = JSONDecoder()
        let header: Header
        do { header = try decoder.decode(Header.self, from: data) }
        catch { throw StructureAnalysisImportError.malformed(error.localizedDescription) }
        guard header.schema_version == 1 else { throw StructureAnalysisImportError.unsupportedSchema(header.schema_version) }
        let dto: ResultDTO
        do { dto = try decoder.decode(ResultDTO.self, from: data) }
        catch { throw StructureAnalysisImportError.malformed(error.localizedDescription) }
        guard audioDuration.isFinite, audioDuration > 0, dto.audio.duration.isFinite, dto.audio.duration > 0,
              abs(dto.audio.duration - audioDuration) <= Self.durationTolerance else { throw StructureAnalysisImportError.durationMismatch }
        try MusicStructureValidation.validateFingerprint(dto.audio.fingerprint)
        try MusicStructureValidation.validateFingerprint(audioFingerprint)
        if let source = dto.audio.fingerprint, let target = audioFingerprint, source != target { throw StructureAnalysisImportError.fingerprintMismatch }
        let verified = dto.audio.fingerprint != nil && audioFingerprint != nil
        var warnings = verified ? [] : ["Audio identity is unverified: comparable source and target fingerprints are not both available."]
        try dto.structural_grouping?.validate(sectionCount: dto.sections.count)
        var groups: [StructuralGroup] = []
        var sections: [MusicSection] = []
        var labels: [StructureSourceLabel] = []
        for (index, item) in dto.sections.enumerated() {
            guard item.confidence == nil else { throw StructureAnalysisImportError.unsupportedConfidence }
            // Only zero-width endpoint sentinels; positive unknown spans are musical sections.
            if item.start == item.end,
               (item.raw_label == "start" && item.start == 0 || item.raw_label == "end" && item.end == dto.audio.duration) {
                guard dto.structural_grouping?.assignments[index] == nil else {
                    throw StructureAnalysisImportError.malformed("Endpoint sentinel cannot have a structural group.")
                }
                warnings.append("Excluded endpoint sentinel at source section \(index).")
                continue
            }
            guard item.start.isFinite, item.end.isFinite, item.start >= 0, item.start < item.end, item.end <= dto.audio.duration else {
                try MusicStructureValidation.fail(.interval, "source sections[\(index)]", "expected 0 <= start < end <= declared source duration.")
            }
            var end = item.end
            if end > audioDuration, end <= dto.audio.duration, end - audioDuration <= Self.durationTolerance {
                end = audioDuration
                warnings.append("Normalized section \(index) end to decoded audio duration (<= 10 ms).")
            }
            var section = MusicSection(startTime: item.start, endTime: end, function: Self.function(for: item.label))
            if let grouping = dto.structural_grouping, let group = grouping.assignments[index] {
                guard item.end - item.start >= grouping.minimum_section_seconds else {
                    throw StructureAnalysisImportError.malformed("Short section cannot have a structural group.")
                }
                if group == groups.count { groups.append(StructuralGroup(label: MusicStructure.groupLabel(index: group))) }
                section.structuralGroupID = groups[group].id
            }
            sections.append(section)
            labels.append(StructureSourceLabel(sectionID: section.id, label: item.label, rawLabel: item.raw_label))
        }
        var metadata = StructureAnalysisMetadata(
            provider: dto.analysis?.provider, providerVersion: dto.analysis?.provider_version,
            providerCommit: dto.analysis?.provider_commit, modelVersion: dto.analysis?.model_version,
            pipelineVersion: dto.analysis?.pipeline_version, audioFingerprint: dto.audio.fingerprint,
            resultSchemaVersion: header.schema_version, processingTimeSeconds: dto.analysis?.processing_time_seconds,
            sectionLabels: labels
        )
        if let grouping = dto.structural_grouping {
            metadata.grouping = StructureGroupingMetadata(
                algorithm: grouping.algorithm, resultSchemaVersion: grouping.schema_version,
                threshold: grouping.threshold, temporalBins: grouping.temporal_bins,
                minimumSectionSeconds: grouping.minimum_section_seconds, maximumDurationRatio: grouping.maximum_duration_ratio
            )
        }
        if let timestamp = dto.analysis?.analyzed_at {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let fractional = formatter.date(from: timestamp)
            formatter.formatOptions = [.withInternetDateTime]
            guard let date = fractional ?? formatter.date(from: timestamp) else { throw StructureAnalysisImportError.malformed("analyzed_at must be an ISO-8601 date.") }
            metadata.analyzedAt = date
        }
        if let time = metadata.processingTimeSeconds, !time.isFinite || time < 0 { throw StructureAnalysisImportError.malformed("processing_time_seconds must be finite and nonnegative.") }
        let artifacts = dto.artifacts.map {
            StructureArtifactReferences(rawResult: $0.raw_result, embeddings: $0.embeddings, activations: $0.activations, metadata: $0.metadata, metrics: $0.metrics)
        }
        let rhythm = dto.rhythm.map { StructureRhythm(bpm: $0.bpm, beats: $0.beats, downbeats: $0.downbeats) }
        try rhythm?.validate(duration: dto.audio.duration)
        if let rhythm, rhythm.bpm == nil || rhythm.downbeats?.isEmpty != false {
            warnings.append("Detected rhythm has no complete BPM/downbeat pair; the current Beat Grid is preserved.")
        }
        let state = MusicStructureState(
            audio: StructureAudioReference(duration: audioDuration, fingerprint: audioFingerprint ?? dto.audio.fingerprint),
            automaticStructure: MusicStructure(sections: sections, structuralGroups: groups), analysisMetadata: metadata, artifacts: artifacts, detectedRhythm: rhythm
        )
        try MusicStructureValidation.validate(state, duration: audioDuration)
        return StructureAnalysisImportResult(state: state, identityVerification: verified ? .verified : .unverified, warnings: warnings)
    }

    /// Single external normalization table. Unknown text survives in provenance, not as an invented function.
    static func function(for label: String) -> SectionFunction {
        switch label {
        case "intro", "verse", "chorus", "bridge", "solo", "instrumental", "interlude", "breakdown", "break", "outro", "unknown":
            return SectionFunction(rawValue: label)
        case "preChorus", "pre-chorus", "pre_chorus": return SectionFunction(rawValue: "preChorus")
        case "postChorus", "post-chorus", "post_chorus": return SectionFunction(rawValue: "postChorus")
        default: return .unknown
        }
    }

    private struct Header: Decodable { var schema_version: Int }
    private struct ResultDTO: Decodable {
        var structural_grouping: GroupingDTO?
        var rhythm: RhythmDTO?
        var audio: AudioDTO
        var analysis: AnalysisDTO?
        var sections: [SectionDTO]
        var artifacts: ArtifactsDTO?
    }
    private struct GroupingDTO: Decodable {
        var schema_version: Int
        var algorithm: String
        var threshold: Double
        var temporal_bins: Int
        var minimum_section_seconds: Double
        var maximum_duration_ratio: Double
        var assignments: [Int?]
        var unassigned_reasons: [String?]

        func validate(sectionCount: Int) throws {
            guard schema_version == 1, algorithm == "temporal-cosine-complete-link-v1",
                  threshold == 0.9, temporal_bins == 4, minimum_section_seconds == 2,
                  maximum_duration_ratio == 2, sectionCount <= 512,
                  assignments.count == sectionCount, unassigned_reasons.count == sectionCount else {
                throw StructureAnalysisImportError.malformed("Unsupported or incomplete structural grouping; update JammLab or rerun analysis.")
            }
            var seen = Set<Int>()
            for (group, reason) in zip(assignments, unassigned_reasons) {
                guard (group == nil) == (reason != nil),
                      reason == nil || reason == "short_section" || reason == "degenerate_embedding" else {
                    throw StructureAnalysisImportError.malformed("Invalid unassigned-group reason.")
                }
                if let group {
                    guard group >= 0, group < 512, seen.contains(group) || group == seen.count else {
                        throw StructureAnalysisImportError.malformed("Groups must be numbered by first occurrence.")
                    }
                    seen.insert(group)
                }
            }
        }
    }
    private struct RhythmDTO: Decodable {
        var bpm: Double?
        var beats: [Double]?
        var downbeats: [Double]?
    }
    private struct AudioDTO: Decodable { var duration: Double; var fingerprint: String? }
    private struct SectionDTO: Decodable {
        var start: Double
        var end: Double
        var label: String
        var raw_label: String
        var confidence: Double?
    }
    private struct AnalysisDTO: Decodable {
        var provider: String?
        var provider_version: String?
        var provider_commit: String?
        var model_version: String?
        var pipeline_version: String?
        var analyzed_at: String?
        var processing_time_seconds: Double?
    }
    private struct ArtifactsDTO: Decodable {
        var raw_result: String?
        var embeddings: String?
        var activations: String?
        var metadata: String?
        var metrics: String?
    }
}
