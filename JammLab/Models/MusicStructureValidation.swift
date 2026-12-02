import Foundation

struct MusicStructureValidationError: LocalizedError, Equatable {
    enum Code: String { case rhythm, schema, duration, interval, order, overlap, duplicateID, groupReference, confidence, variant, artifactPath, fingerprint }
    var code: Code
    var location: String
    var reason: String
    var errorDescription: String? { "Music structure \(location): \(reason)" }
}

enum MusicStructureValidation {
    static func fail(_ code: MusicStructureValidationError.Code, _ location: String, _ reason: String) throws -> Never {
        throw MusicStructureValidationError(code: code, location: location, reason: reason)
    }

    static func validate(_ structure: MusicStructure, duration: TimeInterval) throws {
        guard duration.isFinite, duration > 0 else { try fail(.duration, "audio", "duration must be finite and positive.") }
        let groups = Set(structure.structuralGroups.map(\.id))
        guard groups.count == structure.structuralGroups.count else { try fail(.duplicateID, "groups", "duplicate group identity.") }
        var ids = Set<UUID>()
        var previous: MusicSection?
        for (index, section) in structure.sections.enumerated() {
            let location = "sections[\(index)]"
            guard ids.insert(section.id).inserted else { try fail(.duplicateID, location, "duplicate section identity.") }
            guard section.startTime.isFinite, section.endTime.isFinite,
                  section.startTime >= 0, section.startTime < section.endTime, section.endTime <= duration else {
                try fail(.interval, location, "expected 0 <= start < end <= audio duration (\(duration) seconds).")
            }
            if let previous {
                guard section.startTime >= previous.startTime else { try fail(.order, location, "sections must be ordered.") }
                guard section.startTime >= previous.endTime else { try fail(.overlap, location, "sections overlap.") }
            }
            if let group = section.structuralGroupID, !groups.contains(group) { try fail(.groupReference, location, "missing structural group \(group).") }
            if let confidence = section.confidence, !confidence.isFinite || !(0...1).contains(confidence) { try fail(.confidence, location, "confidence must be a calibrated probability in [0, 1].") }
            if let variant = section.structuralVariant, variant < 0 || section.structuralGroupID == nil { try fail(.variant, location, "a nonnegative variant requires a structural group.") }
            previous = section
        }
    }

    static func validate(_ state: MusicStructureState, duration: TimeInterval) throws {
        guard state.schemaVersion == 1 else { try fail(.schema, "schemaVersion", "unsupported version \(state.schemaVersion); use a compatible JammLab version.") }
        guard duration.isFinite, duration > 0, state.audio.duration.isFinite, state.audio.duration > 0,
              abs(state.audio.duration - duration) <= 0.01 else { try fail(.duration, "audio", "structure and audio durations differ.") }
        try state.detectedRhythm?.validate(duration: state.audio.duration + 0.01)
        try validateFingerprint(state.audio.fingerprint)
        try validateFingerprint(state.analysisMetadata?.audioFingerprint)
        if let structure = state.automaticStructure { try validate(structure, duration: duration) }
        if let structure = state.editedStructure { try validate(structure, duration: duration) }
        if let artifacts = state.artifacts {
            for path in [artifacts.projectRelativeDirectory, artifacts.rawResult, artifacts.embeddings, artifacts.activations, artifacts.metadata, artifacts.metrics].compactMap({ $0 }) {
                guard isSafeRelativePath(path) else { try fail(.artifactPath, "artifacts", "unsafe relative path: \(path)") }
            }
        }
    }

    static func isSafeRelativePath(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.contains("\\") && !path.contains(":") && !path.contains("\0")
            && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    static func validateFingerprint(_ fingerprint: String?) throws {
        guard let fingerprint else { return }
        guard fingerprint.range(of: "^sha256:[a-f0-9]{64}$", options: .regularExpression) != nil else {
            try fail(.fingerprint, "audio.fingerprint", "expected lowercase sha256 content digest.")
        }
    }
}
