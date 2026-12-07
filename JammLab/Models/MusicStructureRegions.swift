import Foundation

/// Domain sections own musical coordinates/names. Linked notes project them through the existing region UI.
enum MusicStructureRegions {
    enum Edit {
        case rename(String)
        case range(start: TimeInterval, end: TimeInterval)
        case delete
        case appearance
    }

    /// Interaction-only equality: four ULPs absorb start + duration round-trip drift
    /// across continuous drag callbacks. Domain validation remains strict.
    static func sameInteractionTime(_ lhs: TimeInterval, _ rhs: TimeInterval) -> Bool {
        guard lhs.isFinite, rhs.isFinite else { return false }
        let scale = max(1, max(abs(lhs), abs(rhs)))
        return abs(lhs - rhs) <= 4 * scale.ulp
    }

    static func projectedNotes(_ notes: [TimecodedNote], state: MusicStructureState?, duration: TimeInterval) throws -> [TimecodedNote] {
        if let state { try MusicStructureValidation.validate(state, duration: duration) }
        let sections = state?.effectiveStructure?.sections ?? []
        let sectionIDs = Set(sections.map(\.id))
        var links = [UUID: TimecodedNote]()
        for note in notes {
            guard let sectionID = note.structureSectionID else { continue }
            guard note.isRegion, sectionIDs.contains(sectionID), links[sectionID] == nil else {
                try MusicStructureValidation.fail(.groupReference, "region \(note.id)", "structure link is duplicated, dangling, or attached to a marker.")
            }
            links[sectionID] = note
        }
        guard state != nil || !links.isEmpty else { return notes }
        var projected = notes.filter { $0.structureSectionID == nil }
        var noteIDs = Set(projected.map(\.id))
        for section in sections {
            var note = links[section.id] ?? TimecodedNote(
                id: section.id, kind: .region, time: section.startTime,
                duration: section.endTime - section.startTime, title: title(for: section),
                color: color(for: section.function), structureSectionID: section.id
            )
            guard noteIDs.insert(note.id).inserted else {
                try MusicStructureValidation.fail(.duplicateID, "regions", "a structure region has a duplicate note identity.")
            }
            note.kind = .region
            note.time = section.startTime
            note.duration = section.endTime - section.startTime
            note.title = title(for: section)
            projected.append(note)
        }
        return projected.sorted { $0.time < $1.time }
    }

    static func applying(_ edit: Edit, sectionID: UUID, to state: MusicStructureState, duration: TimeInterval) throws -> MusicStructureState {
        guard var structure = state.effectiveStructure,
              let index = structure.sections.firstIndex(where: { $0.id == sectionID }) else {
            try MusicStructureValidation.fail(.groupReference, "region", "linked section is unavailable.")
        }
        switch edit {
        case .rename(let title): structure.sections[index].customName = title
        case .range(let start, let end):
            if start != structure.sections[index].startTime || end != structure.sections[index].endTime {
                structure.sections[index].structuralGroupID = nil
                structure.sections[index].structuralVariant = nil
            }
            structure.sections[index].startTime = start
            structure.sections[index].endTime = end
        case .delete: structure.sections.remove(at: index)
        case .appearance: break
        }
        // Mark changed musical content as manual; appearance alone does not change its musical origin.
        switch edit {
        case .rename, .range:
            structure.sections[index].origin = .manual
            structure.sections[index].confidence = nil
        case .delete, .appearance: break
        }
        structure.removeUnusedGroups()
        structure.sections.sort { $0.startTime < $1.startTime }
        var result = state
        result.editedStructure = structure
        try MusicStructureValidation.validate(result, duration: duration)
        return result
    }

    private static func title(for section: MusicSection) -> String {
        if let name = section.customName { return name }
        switch section.function.knownValue {
        case .preChorus: return "Pre-Chorus"
        case .postChorus: return "Post-Chorus"
        default: return section.function.knownValue.rawValue.capitalized
        }
    }

    /// Reuses the user-configurable region palette; no new theme colors.
    private static func color(for function: SectionFunction) -> MarkerColor {
        switch function.knownValue {
        case .verse: return .regionGreen
        case .chorus, .postChorus: return .regionAmber
        case .intro, .outro: return .regionBlue
        case .bridge, .solo: return .regionPlum
        default: return .regionDefault
        }
    }
}
