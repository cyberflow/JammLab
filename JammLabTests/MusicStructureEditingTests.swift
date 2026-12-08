import XCTest
@testable import JammLab

final class MusicStructureEditingTests: XCTestCase {
    func testNoOpKeepsAutomaticOriginConfidenceVariantAndUnusedGroups() throws {
        let state = fixture()
        let first = try XCTUnwrap(state.effectiveStructure?.sections.first)
        XCTAssertEqual(try apply(.save, state: state, properties: properties(first)), state)
        var future = state
        future.automaticStructure?.sections[0].function = SectionFunction(rawValue: "future")
        let unknown = try XCTUnwrap(future.effectiveStructure?.sections.first)
        XCTAssertEqual(try apply(.save, state: future, properties: properties(unknown)), future)
    }

    func testFunctionNameAndGroupEditingAreIndependent() throws {
        let state = fixture()
        let first = try XCTUnwrap(state.effectiveStructure?.sections.first)
        var fields = properties(first)
        fields.function = .chorus
        fields.name = "My name"
        let edited = try apply(.save, state: state, properties: fields)
        let section = try XCTUnwrap(edited.effectiveStructure?.sections.first)
        XCTAssertEqual(section.function, .chorus)
        XCTAssertEqual(section.customName, "My name")
        XCTAssertEqual(section.structuralGroupID, first.structuralGroupID)
        XCTAssertEqual(section.structuralVariant, 2)
        XCTAssertEqual(section.origin, .manual)
        XCTAssertNil(section.confidence)
        XCTAssertEqual(edited.automaticStructure, state.automaticStructure)
        XCTAssertEqual(edited.analysisMetadata, state.analysisMetadata)
        XCTAssertEqual(edited.artifacts, state.artifacts)
        fields.name = "  "
        fields.group = .new
        let regrouped = try apply(.save, state: edited, properties: fields)
        let changed = try XCTUnwrap(regrouped.effectiveStructure?.sections.first)
        XCTAssertNil(changed.customName)
        XCTAssertNil(changed.structuralVariant)
        XCTAssertNotEqual(changed.structuralGroupID, first.structuralGroupID)
        XCTAssertEqual(regrouped.effectiveStructure?.sectionGroupLabels[changed.id], "B")
    }

    func testSplitPreservesLeftIdentityAndClearsMaterialGroups() throws {
        let state = fixture()
        let first = try XCTUnwrap(state.effectiveStructure?.sections.first)
        let result = try apply(.split(2), state: state, properties: properties(first))
        let sections = try XCTUnwrap(result.editedStructure).sections
        XCTAssertEqual(sections.count, 3)
        XCTAssertEqual(sections[0].id, first.id)
        XCTAssertNotEqual(sections[1].id, first.id)
        XCTAssertEqual(sections[0].endTime, 2)
        XCTAssertEqual(sections[1].startTime, 2)
        XCTAssertEqual(sections[1].endTime, 4)
        for section in sections.prefix(2) {
            XCTAssertEqual(section.function, first.function)
            XCTAssertEqual(section.customName, first.customName)
            XCTAssertNil(section.structuralGroupID)
            XCTAssertNil(section.structuralVariant)
            XCTAssertNil(section.confidence)
            XCTAssertEqual(section.origin, .manual)
        }
        XCTAssertEqual(result.automaticStructure, state.automaticStructure)
    }

    func testInvalidSplitMergeAndGroupAreRejected() throws {
        let state = fixture()
        let fields = properties(try XCTUnwrap(state.effectiveStructure?.sections.first))
        for position in [-1, 0, 4, 5, Double.nan, .infinity] {
            XCTAssertThrowsError(try apply(.split(position), state: state, properties: fields))
        }
        var gap = state
        gap.automaticStructure?.sections[1].startTime = 4.1
        XCTAssertThrowsError(try apply(.mergeNext, state: gap, properties: fields))
        var invalidGroup = fields
        invalidGroup.group = .existing(UUID())
        XCTAssertThrowsError(try apply(.save, state: state, properties: invalidGroup))
    }

    func testMergeRetainsFirstIdentityPropertiesAndOriginalAnalysis() throws {
        let state = fixture()
        let first = try XCTUnwrap(state.effectiveStructure?.sections.first)
        let result = try apply(.mergeNext, state: state, properties: properties(first))
        let merged = try XCTUnwrap(result.effectiveStructure?.sections.first)
        XCTAssertEqual(result.effectiveStructure?.sections.count, 1)
        XCTAssertEqual(merged.id, first.id)
        XCTAssertEqual(merged.endTime, 8)
        XCTAssertEqual(merged.customName, first.customName)
        XCTAssertEqual(merged.function, first.function)
        XCTAssertNil(merged.structuralGroupID)
        XCTAssertEqual(result.effectiveStructure?.structuralGroups, [])
        XCTAssertEqual(result.automaticStructure, state.automaticStructure)
    }

    func testManualOnlyCreationAndOverlapValidation() throws {
        let empty = MusicStructureState(audio: StructureAudioReference(duration: 10))
        let section = MusicSection(startTime: 1, endTime: 3, function: .intro, origin: .manual)
        let result = try MusicStructureEditing.apply(.save, properties: .init(name: "", function: .intro, group: .none), sectionID: section.id, adding: section, to: empty)
        XCTAssertNil(result.automaticStructure)
        XCTAssertEqual(result.editedStructure?.sections.count, 1)
        XCTAssertNil(result.audio.fingerprint)
        let overlap = MusicSection(startTime: 2, endTime: 4, function: .verse)
        XCTAssertThrowsError(try MusicStructureEditing.apply(.save, properties: .init(name: "", function: .verse, group: .none), sectionID: overlap.id, adding: overlap, to: result))
        XCTAssertEqual(try JSONDecoder().decode(MusicStructureState.self, from: JSONEncoder().encode(result)), result)
    }

    @MainActor
    func testConversionSplitMergeUndoAndProjectRoundTrip() throws {
        let (vm, audio) = try viewModel()
        defer { try? FileManager.default.removeItem(at: audio) }
        let undo = UndoManager()
        undo.groupsByEvent = false
        vm.undoManager = undo
        var region = TimecodedNote(kind: .region, time: 0, duration: 8, title: "Manual")
        region.color = .regionPlum
        region.customColorHex = "#123456"
        region.comment = "Keep comment"
        let unrelated = TimecodedNote(kind: .region, time: 1, duration: 6, title: "Practice")
        vm.notes = [region, unrelated]
        let session = try XCTUnwrap(vm.beginStructureRegionEditing(region))
        let fields = MusicStructureEditing.Properties(name: "Manual", function: .verse, group: .new)
        undo.beginUndoGrouping()
        try vm.commitStructureRegionEditing(session, properties: fields, includeInStructure: true)
        undo.endUndoGrouping()
        let converted = try XCTUnwrap(vm.notes.first { $0.id == region.id })
        XCTAssertNotNil(converted.structureSectionID)
        XCTAssertNotEqual(converted.structureSectionID, region.id)
        XCTAssertEqual(converted.customColorHex, region.customColorHex)
        XCTAssertEqual(converted.comment, region.comment)
        XCTAssertTrue(vm.notes.contains(unrelated))
        XCTAssertNil(vm.musicStructureState?.automaticStructure)
        XCTAssertEqual(vm.structureIdentityVerification, .unverified)
        let created = vm.musicStructureState
        vm.undoLastEdit()
        XCTAssertNil(vm.musicStructureState)
        XCTAssertEqual(vm.notes, [region, unrelated])
        vm.redoLastEdit()
        XCTAssertEqual(vm.musicStructureState, created)
        let editing = try XCTUnwrap(vm.beginStructureRegionEditing(converted))
        let group = try XCTUnwrap(vm.musicStructureState?.effectiveStructure?.sections.first?.structuralGroupID)
        let sameFields = MusicStructureEditing.Properties(name: "Manual", function: .verse, group: .existing(group))
        vm.activeLoopRegionID = region.id
        vm.loopRegion = LoopRegion(start: 0, end: 8)
        let loop = vm.loopRegion
        undo.beginUndoGrouping()
        try vm.commitStructureRegionEditing(editing, properties: sameFields, includeInStructure: true, operation: .split(4))
        undo.endUndoGrouping()
        let split = try XCTUnwrap(vm.musicStructureState)
        let linked = vm.notes.filter { $0.structureSectionID != nil }
        XCTAssertEqual(linked.count, 2)
        XCTAssertTrue(linked.allSatisfy { $0.customColorHex == region.customColorHex && $0.comment == region.comment })
        XCTAssertEqual(vm.loopRegion, loop)
        XCTAssertNil(vm.activeLoopRegionID)
        vm.undoLastEdit()
        XCTAssertEqual(vm.musicStructureState, created)
        vm.redoLastEdit()
        XCTAssertEqual(vm.musicStructureState, split)
        let left = try XCTUnwrap(vm.notes.first { $0.id == region.id })
        let mergeSession = try XCTUnwrap(vm.beginStructureRegionEditing(left))
        undo.beginUndoGrouping()
        try vm.commitStructureRegionEditing(mergeSession, properties: .init(name: "Manual", function: .verse, group: .none), includeInStructure: true, operation: .mergeNext)
        undo.endUndoGrouping()
        XCTAssertEqual(vm.notes.filter { $0.structureSectionID != nil }.count, 1)
        XCTAssertTrue(vm.notes.contains(unrelated))
        XCTAssertEqual(vm.loopRegion, loop)
        let state = try XCTUnwrap(vm.musicStructureState)
        let project = JammLabProject(audioBookmarkData: Data(), audioDisplayName: "test.wav", audioDuration: 10, notes: vm.notes,
                                    loopStart: 0, loopEnd: 8, playbackRate: 1, pitchShiftSemitones: 0,
                                    tempoBPM: 123, beatGridSettings: BeatGridSettings(bpm: 123), musicStructureState: state)
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("manual.jammlab")
        try ProjectDocumentService().save(project, to: url)
        XCTAssertEqual(try ProjectDocumentService().load(from: url).musicStructureState, state)
    }

    @MainActor
    func testNoOpFailureAndStaleSessionsLeaveStateAndUndoUntouched() throws {
        let (vm, audio) = try viewModel()
        defer { try? FileManager.default.removeItem(at: audio) }
        vm.musicStructureState = fixture()
        vm.notes = try MusicStructureRegions.projectedNotes([], state: vm.musicStructureState, duration: 10)
        let undo = UndoManager()
        undo.groupsByEvent = false
        vm.undoManager = undo
        let before = vm.editableState
        let note = try XCTUnwrap(vm.notes.first)
        let session = try XCTUnwrap(vm.beginStructureRegionEditing(note))
        let fields = properties(try XCTUnwrap(session.section))
        try vm.commitStructureRegionEditing(session, properties: fields, includeInStructure: true)
        XCTAssertEqual(vm.editableState, before)
        XCTAssertFalse(undo.canUndo)
        XCTAssertThrowsError(try vm.commitStructureRegionEditing(session, properties: fields, includeInStructure: true, operation: .split(0)))
        XCTAssertEqual(vm.editableState, before)
        XCTAssertFalse(undo.canUndo)
        vm.notes[0].comment = "Changed while open"
        let changed = vm.editableState
        XCTAssertThrowsError(try vm.commitStructureRegionEditing(session, properties: fields, includeInStructure: true))
        XCTAssertEqual(vm.editableState, changed)
        let newSession = try XCTUnwrap(vm.beginStructureRegionEditing(vm.notes[0]))
        vm.structureLifecycleID = UUID()
        XCTAssertThrowsError(try vm.commitStructureRegionEditing(newSession, properties: fields, includeInStructure: true))
        XCTAssertFalse(undo.canUndo)
    }


    @MainActor
    func testSplitUsesCapturedSnappedMarkerAndEndpointAvailability() throws {
        let (vm, audio) = try viewModel()
        defer { try? FileManager.default.removeItem(at: audio) }
        vm.musicStructureState = fixture()
        vm.notes = try MusicStructureRegions.projectedNotes([], state: vm.musicStructureState, duration: 10)
        vm.beatGridSettings = BeatGridSettings(bpm: 120, firstBeatTime: 0)
        vm.isSnapEnabled = true
        vm.playbackMarkerTime = 2.12
        let note = try XCTUnwrap(vm.notes.first)
        let session = try XCTUnwrap(vm.beginStructureRegionEditing(note))
        XCTAssertEqual(session.splitTime, 2, accuracy: 1e-10)
        XCTAssertTrue(session.canSplit)
        XCTAssertTrue(session.canMerge)
        vm.playbackMarkerTime = 3
        try vm.commitStructureRegionEditing(session, properties: properties(try XCTUnwrap(session.section)),
                                             includeInStructure: true, operation: .split(session.splitTime))
        XCTAssertEqual(vm.musicStructureState?.effectiveStructure?.sections.first?.endTime, 2)
        vm.playbackMarkerTime = 0
        XCTAssertFalse(try XCTUnwrap(vm.beginStructureRegionEditing(vm.notes[0])).canSplit)
        vm.playbackMarkerTime = 2
        XCTAssertFalse(try XCTUnwrap(vm.beginStructureRegionEditing(vm.notes[0])).canSplit)
    }

    @MainActor
    func testMergeOwnsFirstDetailsDetachesSecondLoopAndUndoRestoresExactly() throws {
        let (vm, audio) = try viewModel()
        defer { try? FileManager.default.removeItem(at: audio) }
        vm.musicStructureState = fixture()
        vm.notes = try MusicStructureRegions.projectedNotes([], state: vm.musicStructureState, duration: 10)
        vm.notes[0].comment = "First comment"
        vm.notes[0].color = .regionBlue
        vm.notes[1].comment = "Second comment"
        vm.notes[1].color = .regionAmber
        vm.activeLoopRegionID = vm.notes[1].id
        vm.loopRegion = LoopRegion(start: 4, end: 8)
        let undo = UndoManager()
        undo.groupsByEvent = false
        vm.undoManager = undo
        let before = vm.editableState
        let session = try XCTUnwrap(vm.beginStructureRegionEditing(vm.notes[0]))
        undo.beginUndoGrouping()
        try vm.commitStructureRegionEditing(session, properties: properties(try XCTUnwrap(session.section)),
                                             includeInStructure: true, operation: .mergeNext)
        undo.endUndoGrouping()
        let after = vm.editableState
        XCTAssertEqual(vm.notes.count, 1)
        XCTAssertEqual(vm.notes[0].id, before.notes[0].id)
        XCTAssertEqual(vm.notes[0].comment, "First comment")
        XCTAssertEqual(vm.notes[0].color, .regionBlue)
        XCTAssertNil(vm.activeLoopRegionID)
        XCTAssertEqual(vm.loopRegion, before.loopRegion)
        vm.undoLastEdit()
        XCTAssertEqual(vm.editableState, before)
        vm.redoLastEdit()
        XCTAssertEqual(vm.editableState, after)
    }

    @MainActor
    func testOverlappingConversionAndBusyCommitsAreAtomic() throws {
        let (vm, audio) = try viewModel()
        defer { try? FileManager.default.removeItem(at: audio) }
        vm.musicStructureState = fixture()
        vm.notes = try MusicStructureRegions.projectedNotes([], state: vm.musicStructureState, duration: 10)
        let overlap = TimecodedNote(kind: .region, time: 1, duration: 1, title: "Overlap")
        vm.notes.append(overlap)
        let undo = UndoManager()
        undo.groupsByEvent = false
        vm.undoManager = undo
        let before = vm.editableState
        let dirty = vm.isProjectModified
        let session = try XCTUnwrap(vm.beginStructureRegionEditing(overlap))
        let fields = MusicStructureEditing.Properties(name: "", function: .verse, group: .none)
        XCTAssertThrowsError(try vm.commitStructureRegionEditing(session, properties: fields, includeInStructure: true))
        XCTAssertEqual(vm.editableState, before)
        XCTAssertEqual(vm.isProjectModified, dirty)
        XCTAssertFalse(undo.canUndo)
        let valid = try XCTUnwrap(vm.beginStructureRegionEditing(vm.notes[0]))
        vm.isAnalyzingStructure = true
        XCTAssertNil(vm.beginStructureRegionEditing(vm.notes[0]))
        XCTAssertThrowsError(try vm.commitStructureRegionEditing(valid, properties: fields, includeInStructure: true))
        vm.isAnalyzingStructure = false
        vm.structureImportRunID = UUID()
        XCTAssertThrowsError(try vm.commitStructureRegionEditing(valid, properties: fields, includeInStructure: true))
        vm.structureImportRunID = nil
        vm.isImporting = true
        XCTAssertThrowsError(try vm.commitStructureRegionEditing(valid, properties: fields, includeInStructure: true))
        vm.isImporting = false
        XCTAssertEqual(vm.editableState, before)
        XCTAssertEqual(vm.isProjectModified, dirty)
        XCTAssertFalse(undo.canUndo)
    }

    @MainActor
    func testConversionSeparatesNoteAndSectionIdentityAndFutureFunctionChoiceIsStable() throws {
        let (vm, audio) = try viewModel()
        defer { try? FileManager.default.removeItem(at: audio) }
        var state = fixture()
        state.automaticStructure?.sections[0].function = SectionFunction(rawValue: "future-function")
        vm.musicStructureState = state
        vm.notes = try MusicStructureRegions.projectedNotes([], state: state, duration: 10)
        let existingSectionID = try XCTUnwrap(state.effectiveStructure?.sections[0].id)
        vm.notes[0].id = UUID()
        let independent = TimecodedNote(id: existingSectionID, kind: .region, time: 8, duration: 2, title: "Tail")
        vm.notes.append(independent)
        let knownSession = try XCTUnwrap(vm.beginStructureRegionEditing(vm.notes[0]))
        XCTAssertTrue(knownSession.availableFunctions.contains(SectionFunction(rawValue: "future-function")))
        XCTAssertTrue(knownSession.availableFunctions.contains(.verse))
        let session = try XCTUnwrap(vm.beginStructureRegionEditing(independent))
        try vm.commitStructureRegionEditing(session, properties: .init(name: "Tail", function: .unknown, group: .none), includeInStructure: true)
        let converted = try XCTUnwrap(vm.notes.first { $0.id == independent.id })
        XCTAssertNotNil(converted.structureSectionID)
        XCTAssertNotEqual(converted.structureSectionID, existingSectionID)
        XCTAssertEqual(vm.musicStructureState?.effectiveStructure?.sections.count, 3)
    }

    private func fixture() -> MusicStructureState {
        let group = StructuralGroup(label: "A")
        let unused = StructuralGroup(label: "C")
        let first = MusicSection(startTime: 0, endTime: 4, function: .verse, structuralGroupID: group.id,
                                 structuralVariant: 2, customName: "Opening", confidence: 0.8)
        let second = MusicSection(startTime: 4, endTime: 8, function: .chorus, structuralGroupID: group.id)
        return MusicStructureState(audio: StructureAudioReference(duration: 10),
                                   automaticStructure: MusicStructure(sections: [first, second], structuralGroups: [group, unused]),
                                   analysisMetadata: StructureAnalysisMetadata(provider: "fixture"),
                                   artifacts: StructureArtifactReferences(rawResult: "raw_result.json"))
    }

    private func properties(_ section: MusicSection) -> MusicStructureEditing.Properties {
        .init(name: section.customName ?? "", function: section.function,
              group: section.structuralGroupID.map(MusicStructureEditing.Group.existing) ?? .none)
    }

    private func apply(_ operation: MusicStructureEditing.Operation, state: MusicStructureState,
                       properties: MusicStructureEditing.Properties) throws -> MusicStructureState {
        try MusicStructureEditing.apply(operation, properties: properties, sectionID: XCTUnwrap(state.effectiveStructure?.sections.first?.id), to: state)
    }

    @MainActor private func viewModel() throws -> (AudioPlayerViewModel, URL) {
        let audio = try temporaryAudioFile()
        let vm = AudioPlayerViewModel(analyzer: MockAnalyzer(), playbackEngine: MockPlaybackEngine(), recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()), isSandboxed: { false })
        try vm.loadImportedAudio(ImportedAudioFile(url: audio, displayName: "test.wav", duration: 10))
        return (vm, audio)
    }
}
