import Foundation

/// Explicit user operations on the edited structure. Original analysis is never mutated.
enum MusicStructureEditing {
    enum Group: Hashable {
        case none
        case existing(UUID)
        case new
    }

    struct Properties: Equatable {
        var name: String
        var function: SectionFunction
        var group: Group
    }

    enum Operation {
        case save
        case split(TimeInterval)
        case mergeNext
    }

    static func nextGroupLabel(in groups: [StructuralGroup]) -> String {
        let used = Set(groups.map(\.label))
        var index = 0
        while used.contains(MusicStructure.groupLabel(index: index)) { index += 1 }
        return MusicStructure.groupLabel(index: index)
    }

    static func nextAdjacentSection(in structure: MusicStructure, after id: UUID) -> MusicSection? {
        guard let index = structure.sections.firstIndex(where: { $0.id == id }), index + 1 < structure.sections.count else { return nil }
        let first = structure.sections[index], next = structure.sections[index + 1]
        return MusicStructureRegions.sameInteractionTime(first.endTime, next.startTime) ? next : nil
    }

    static func apply(
        _ operation: Operation, properties: Properties, sectionID: UUID,
        adding section: MusicSection? = nil, to state: MusicStructureState
    ) throws -> MusicStructureState {
        try MusicStructureValidation.validate(state, duration: state.audio.duration)
        var structure = state.effectiveStructure ?? MusicStructure()
        let before = structure
        if let section {
            guard section.id == sectionID, !structure.sections.contains(where: { $0.id == sectionID }) else {
                try fail("Section identity already exists.")
            }
            structure.sections.append(section)
            structure.sections.sort { $0.startTime < $1.startTime }
        }
        guard let index = structure.sections.firstIndex(where: { $0.id == sectionID }) else { try fail("Section no longer exists. Reopen its editor.") }
        let original = structure.sections[index]
        var edited = original
        let trimmedName = properties.name.trimmingCharacters(in: .whitespacesAndNewlines)
        edited.customName = trimmedName.isEmpty ? nil : trimmedName
        edited.function = properties.function
        switch properties.group {
        case .none: edited.structuralGroupID = nil
        case .existing(let id):
            guard structure.structuralGroups.contains(where: { $0.id == id }) else { try fail("Selected group no longer exists. Reopen the editor.") }
            edited.structuralGroupID = id
        case .new:
            let group = StructuralGroup(label: nextGroupLabel(in: structure.structuralGroups))
            structure.structuralGroups.append(group)
            edited.structuralGroupID = group.id
        }
        if edited.structuralGroupID != original.structuralGroupID { edited.structuralVariant = nil }
        if edited != original || section != nil {
            edited.origin = .manual
            edited.confidence = nil
        }
        structure.sections[index] = edited
        switch operation {
        case .save: break
        case .split(let time):
            guard time.isFinite, time > edited.startTime, time < edited.endTime else { try fail("Place the playback marker strictly inside the section before opening Edit.") }
            var right = edited
            right.id = UUID()
            right.startTime = time
            structure.sections[index].endTime = time
            clearMaterialIdentity(&structure.sections[index])
            clearMaterialIdentity(&right)
            structure.sections.insert(right, at: index + 1)
        case .mergeNext:
            guard let next = nextAdjacentSection(in: structure, after: sectionID) else { try fail("Only adjacent musical sections can be merged; gaps cannot be filled by merging.") }
            structure.sections[index].endTime = next.endTime
            clearMaterialIdentity(&structure.sections[index])
            structure.sections.remove(at: index + 1)
        }
        guard structure != before else { return state }
        structure.removeUnusedGroups()
        var result = state
        result.editedStructure = structure
        try MusicStructureValidation.validate(result, duration: state.audio.duration)
        return result
    }

    private static func clearMaterialIdentity(_ section: inout MusicSection) {
        section.structuralGroupID = nil
        section.structuralVariant = nil
        section.confidence = nil
        section.origin = .manual
    }

    private static func fail(_ message: String) throws -> Never {
        try MusicStructureValidation.fail(.groupReference, "editing", message)
    }
}
