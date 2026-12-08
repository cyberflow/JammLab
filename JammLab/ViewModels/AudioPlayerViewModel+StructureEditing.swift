import Foundation

/// Immutable editor input. Commit checks the snapshot instead of writing into a newer project.
struct StructureRegionEditSession: Identifiable {
    let id = UUID()
    let lifecycle: UUID
    let note: TimecodedNote
    let notes: [TimecodedNote]
    let state: MusicStructureState?
    let duration: TimeInterval
    let splitTime: TimeInterval

    var section: MusicSection? {
        state?.effectiveStructure?.sections.first { $0.id == note.structureSectionID }
    }
    var groups: [StructuralGroup] { state?.effectiveStructure?.structuralGroups ?? [] }
    var availableFunctions: [SectionFunction] {
        var values = SectionFunction.Known.allCases.map { SectionFunction(rawValue: $0.rawValue) }
        if let original = section?.function, SectionFunction.Known(rawValue: original.rawValue) == nil {
            values.append(original)
        }
        return values
    }
    var canSplit: Bool {
        guard let section else { return false }
        return splitTime.isFinite && splitTime > section.startTime && splitTime < section.endTime
    }
    var canMerge: Bool {
        guard let section, let structure = state?.effectiveStructure else { return false }
        return MusicStructureEditing.nextAdjacentSection(in: structure, after: section.id) != nil
    }
}

extension AudioPlayerViewModel {
    private var canEditStructureRegions: Bool {
        importedFile != nil && !isImporting && !isAnalyzingStructure && structureImportRunID == nil
    }

    func beginStructureRegionEditing(_ note: TimecodedNote) -> StructureRegionEditSession? {
        guard canEditStructureRegions, note.isRegion, notes.contains(note) else { return nil }
        return StructureRegionEditSession(lifecycle: structureLifecycleID, note: note, notes: notes,
                                          state: musicStructureState, duration: duration,
                                          splitTime: snappedTimelineTime(playbackMarkerTime))
    }

    func commitStructureRegionEditing(
        _ session: StructureRegionEditSession, properties: MusicStructureEditing.Properties,
        includeInStructure: Bool, operation: MusicStructureEditing.Operation = .save
    ) throws {
        guard canEditStructureRegions, session.lifecycle == structureLifecycleID,
              session.duration == duration, session.state == musicStructureState, session.notes == notes else {
            try MusicStructureValidation.fail(.groupReference, "editing", "The project or regions changed while editing, or analysis is running. Close and reopen Edit.")
        }
        if !includeInStructure {
            guard session.note.structureSectionID == nil, case .save = operation else {
                try MusicStructureValidation.fail(.groupReference, "editing", "A musical section cannot be unlinked through this editor.")
            }
            updateNoteTitle(id: session.note.id, title: properties.name)
            return
        }
        let isAdding = session.note.structureSectionID == nil
        let id = session.note.structureSectionID ?? UUID()
        let state = musicStructureState ?? MusicStructureState(audio: StructureAudioReference(duration: duration))
        let section = isAdding ? MusicSection(id: id, startTime: session.note.time, endTime: session.note.regionEndTime,
                                              function: properties.function, origin: .manual) : nil
        let result = try MusicStructureEditing.apply(operation, properties: properties, sectionID: id, adding: section, to: state)
        if result == musicStructureState { return }
        let newSections = result.effectiveStructure?.sections ?? []
        let newIDs = Set(newSections.map(\.id))
        var candidates = notes.filter { note in
            guard let linkedID = note.structureSectionID else { return true }
            return newIDs.contains(linkedID)
        }
        if isAdding, let index = candidates.firstIndex(where: { $0.id == session.note.id }) {
            candidates[index].structureSectionID = id
        }
        // Split children inherit the original region appearance/comments without creating a second store.
        let knownIDs = Set(candidates.compactMap(\.structureSectionID))
        for newSection in newSections where !knownIDs.contains(newSection.id) {
            var child = session.note
            child.id = newSection.id
            child.structureSectionID = newSection.id
            candidates.append(child)
        }
        let projected = try MusicStructureRegions.projectedNotes(candidates, state: result, duration: duration)
        let oldActive = notes.first { $0.id == activeLoopRegionID }
        let newActive = projected.first { $0.id == activeLoopRegionID }
        let action: String
        switch operation {
        case .save: action = isAdding ? "Add Music Section" : "Edit Music Section"
        case .split: action = "Split Music Section"
        case .mergeNext: action = "Merge Music Sections"
        }
        performUndoableEdit(action) {
            musicStructureState = result
            if session.state == nil { structureIdentityVerification = .unverified }
            notes = projected
            selectedRegionID = session.note.id
            if oldActive?.time != newActive?.time || oldActive?.duration != newActive?.duration {
                activeLoopRegionID = nil
            }
        }
    }
}
