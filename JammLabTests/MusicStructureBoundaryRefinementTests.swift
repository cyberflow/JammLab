import XCTest
@testable import JammLab

final class MusicStructureBoundaryRefinementTests: XCTestCase {
    func testRefinementClearsOnlyMovedGroupMemberships() throws {
        var input = state([(0, 2.1), (2.1, 4), (4, 10)])
        let a = StructuralGroup(label: "A")
        let b = StructuralGroup(label: "B")
        input.automaticStructure?.structuralGroups = [a, b]
        input.automaticStructure?.sections[0].structuralGroupID = a.id
        input.automaticStructure?.sections[1].structuralGroupID = a.id
        input.automaticStructure?.sections[2].structuralGroupID = b.id
        let result = try refine(input)
        let edited = try XCTUnwrap(result.editedStructure)
        XCTAssertNil(edited.sections[0].structuralGroupID)
        XCTAssertNil(edited.sections[1].structuralGroupID)
        XCTAssertEqual(edited.sections[2].structuralGroupID, b.id)
        XCTAssertEqual(edited.structuralGroups, [b])
        XCTAssertEqual(result.automaticStructure, input.automaticStructure)
    }

    func testSharedBoundaryMovesOncePreservingOriginalAndIdentity() throws {
        var input = state([(0, 2.1), (2.1, 10)])
        input.automaticStructure?.sections[0].confidence = 0.8
        let output = try refine(input)
        let sections = try XCTUnwrap(output.editedStructure).sections
        XCTAssertEqual(sections.map(\.startTime), [0, 2])
        XCTAssertEqual(sections.map(\.endTime), [2, 10])
        XCTAssertNil(sections[0].confidence)
        XCTAssertEqual(output.automaticStructure, input.automaticStructure)
        XCTAssertEqual(sections.map(\.id), input.automaticStructure?.sections.map(\.id))
        XCTAssertEqual(output.analysisMetadata, input.analysisMetadata)
        XCTAssertEqual(output.artifacts, input.artifacts)
        XCTAssertEqual(try refine(output), output)
    }

    func testPopulatedEditedStructureAndProvenanceSurviveRefinement() throws {
        var input = state([(0, 2.1), (2.1, 4), (4.1, 7.1), (8, 10)])
        let group = StructuralGroup(label: "A")
        var edited = try XCTUnwrap(input.automaticStructure)
        edited.structuralGroups = [group]
        edited.sections[0].customName = "My introduction"
        edited.sections[0].structuralGroupID = group.id
        edited.sections[0].origin = .manual
        edited.sections[0].confidence = 0.7
        edited.sections[2].confidence = 0.8
        edited.sections[3].confidence = 0.9
        input.editedStructure = edited
        input.analysisMetadata = StructureAnalysisMetadata(provider: "fixture", providerVersion: "1",
            analyzedAt: Date(timeIntervalSince1970: 123), resultSchemaVersion: 1,
            sectionLabels: [StructureSourceLabel(sectionID: edited.sections[0].id, label: "verse", rawLabel: "provider-verse")])
        input.artifacts = StructureArtifactReferences(projectRelativeDirectory: "analysis/structure/test",
            rawResult: "raw_result.json", embeddings: "embeddings.npy", metadata: "artifacts.json")
        let output = try refine(input)
        let actual = try XCTUnwrap(output.editedStructure)
        XCTAssertEqual(output.automaticStructure, input.automaticStructure)
        XCTAssertEqual(output.analysisMetadata, input.analysisMetadata)
        XCTAssertEqual(output.artifacts, input.artifacts)
        XCTAssertEqual(actual.id, edited.id)
        XCTAssertEqual(actual.structuralGroups, edited.structuralGroups)
        XCTAssertEqual(actual.sections[0], edited.sections[0])
        XCTAssertEqual(actual.sections[1], edited.sections[1])
        XCTAssertEqual(actual.sections[2].startTime, 4.1) // Preserve the gap next to the fixed 4.0 edge.
        XCTAssertEqual(actual.sections[2].endTime, 7)
        XCTAssertNil(actual.sections[2].confidence)
        XCTAssertEqual(actual.sections[3], edited.sections[3])
    }

    func testProtectsManualImportedAndUnknownOriginsIncludingSharedEdges() throws {
        for origin in [SectionOrigin.manual, .imported, SectionOrigin(rawValue: "future")] {
            var input = state([(0, 2.1), (2.1, 4.1), (4.1, 10)])
            input.automaticStructure?.sections[1].origin = origin
            XCTAssertEqual(try refine(input), input)
        }
    }

    func testDoesNotCollapseShortSectionOrCloseGap() throws {
        for intervals in [[(0.0, 0.9), (0.9, 1.1), (1.1, 10)], [(0.0, 0.9), (1.1, 10)]] {
            let input = state(intervals)
            XCTAssertEqual(try refine(input), input)
            XCTAssertNil(try refine(input).editedStructure)
        }
    }

    func testPreservesGapsWhileMovingSafeEdges() throws {
        let input = state([(0.1, 2.1), (4.1, 9.9)])
        let sections = try XCTUnwrap(refine(input).editedStructure).sections
        XCTAssertEqual(sections.map(\.startTime), [0.1, 4]) // Audio start is not a fabricated beat target.
        XCTAssertEqual(sections.map(\.endTime), [2, 9.9])
        XCTAssertGreaterThan(sections[1].startTime, sections[0].endTime)
    }

    func testLimitsAreQuarterLocalBeatAndAtMostQuarterSecond() throws {
        let outsideFastLimit = state([(0, 2.13), (2.13, 10)])
        XCTAssertEqual(try refine(outsideFastLimit), outsideFastLimit)
        let atFastLimit = state([(0, 2.125), (2.125, 10)])
        XCTAssertEqual(try refine(atFastLimit).effectiveStructure?.sections[0].endTime, 2)
        let outsideAbsoluteLimit = state([(0, 2.3), (2.3, 10)])
        XCTAssertEqual(try refine(outsideAbsoluteLimit, bpm: 30), outsideAbsoluteLimit)
    }

    func testUsesTempoChangesAndBeatUnit() throws {
        let marker = TimecodedNote(time: 2, title: "60", metadata: TempoTimeSignatureMarkerPayload(bpm: 60, beatsPerBar: 3).metadata)
        let map = TempoMap(baseSettings: BeatGridSettings(bpm: 120), markers: [marker], duration: 10)
        let input = state([(0, 1.9), (1.9, 3.2), (3.2, 10)])
        let output = try MusicStructureBoundaryRefinement.refine(input, tempoMap: map)
        XCTAssertEqual(output.effectiveStructure?.sections.map(\.endTime), [2, 3, 10])
        XCTAssertEqual(try MusicStructureBoundaryRefinement.refine(output, tempoMap: map), output)
        let eighths = TempoMap(baseSettings: BeatGridSettings(bpm: 60, timeSignature: TimeSignature(beatsPerBar: 6, beatUnit: 8)), markers: [], duration: 10)
        let outside = state([(0, 2.2), (2.2, 10)])
        XCTAssertEqual(try MusicStructureBoundaryRefinement.refine(outside, tempoMap: eighths), outside)
    }

    func testNoTempoEmptyAndExplicitEmptyEditsAreNoOps() throws {
        for input in [state([]), state([(0, 2.1), (2.1, 10)])] {
            XCTAssertEqual(try refine(input, bpm: nil), input)
        }
        var input = state([(0, 2.1), (2.1, 10)])
        input.editedStructure = MusicStructure(sections: [])
        XCTAssertEqual(try refine(input), input)
    }

    func testRejectsInvalidInputWithoutCorrection() throws {
        for input in [state([(0, 3), (2, 10)]), state([(0, .nan)]), state([(0, 0)])] {
            XCTAssertThrowsError(try refine(input))
        }
    }

    func testTempoResetTieChoosesEarlierBeatAndIsRepeatable() throws {
        let marker = TimecodedNote(time: 2.125, title: "reset", metadata: TempoTimeSignatureMarkerPayload(bpm: 120).metadata)
        let map = TempoMap(baseSettings: BeatGridSettings(bpm: 120), markers: [marker], duration: 10)
        let input = state([(0, 2.0625), (2.0625, 10)])
        let result = try MusicStructureBoundaryRefinement.refine(input, tempoMap: map)
        XCTAssertEqual(result.effectiveStructure?.sections[0].endTime, 2)
        XCTAssertEqual(try MusicStructureBoundaryRefinement.refine(result, tempoMap: map), result)
    }

    func testDenseBoundaryPairsAroundTempoResetRemainValidAndIdempotent() throws {
        let marker = TimecodedNote(time: 2.125, title: "reset", metadata: TempoTimeSignatureMarkerPayload(bpm: 90).metadata)
        let map = TempoMap(baseSettings: BeatGridSettings(bpm: 120), markers: [marker], duration: 10)
        for left in 0..<24 {
            for right in (left + 1)..<25 {
                let input = state([(0, 1.8 + Double(left) * 0.025),
                                   (1.8 + Double(left) * 0.025, 1.8 + Double(right) * 0.025),
                                   (1.8 + Double(right) * 0.025, 10)])
                let result = try MusicStructureBoundaryRefinement.refine(input, tempoMap: map)
                try MusicStructureValidation.validate(result, duration: 10)
                XCTAssertEqual(try MusicStructureBoundaryRefinement.refine(result, tempoMap: map), result, "pair \(left), \(right)")
            }
        }
    }

    @MainActor
    func testCommandUndoLoopAppearanceAndProjectRoundTrip() async throws {
        let audio = try temporaryAudioFile(duration: 10)
        let folder = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: audio); try? FileManager.default.removeItem(at: folder) }
        let vm = AudioPlayerViewModel(analyzer: MockAnalyzer(), playbackEngine: MockPlaybackEngine(), recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()), isSandboxed: { false })
        try vm.loadImportedAudio(ImportedAudioFile(url: audio, displayName: "test", duration: 10))
        await vm.waveformTask?.value
        vm.setTempoBPM(120)
        _ = try await vm.importMusicStructure(from: structureResultData(duration: 10, sections: [
            ["start": 0, "end": 2.1, "label": "verse", "raw_label": "verse"],
            ["start": 2.1, "end": 10, "label": "chorus", "raw_label": "chorus"]
        ]))
        let region = try XCTUnwrap(vm.regionNotes.first)
        vm.activateInspectorItem(region)
        let before = vm.editableState
        let loop = vm.loopRegion
        let grid = vm.beatGridSettings
        let undo = UndoManager()
        undo.groupsByEvent = false
        vm.undoManager = undo
        undo.beginUndoGrouping()
        vm.refineMusicStructureBoundaries()
        undo.endUndoGrouping()
        XCTAssertEqual(vm.musicStructureState?.automaticStructure, before.musicStructureState?.automaticStructure)
        XCTAssertEqual(vm.regionNotes.map(\.id), before.notes.filter(\.isRegion).map(\.id))
        XCTAssertEqual(vm.regionNotes.first?.color, region.color)
        XCTAssertEqual(vm.loopRegion, loop)
        XCTAssertNil(vm.activeLoopRegionID)
        XCTAssertEqual(vm.beatGridSettings, grid)
        XCTAssertEqual(vm.tempoBPM, 120)
        let refined = vm.musicStructureState
        vm.undoLastEdit()
        XCTAssertEqual(vm.editableState, before)
        vm.redoLastEdit()
        XCTAssertEqual(vm.musicStructureState, refined)
        let project = folder.appendingPathComponent("song.jammlab")
        let saved = await vm.saveProject(to: project)
        XCTAssertTrue(saved, vm.errorMessage ?? "")
        XCTAssertEqual(try ProjectDocumentService().load(from: project).musicStructureState, refined)
        undo.removeAllActions()
        vm.refineMusicStructureBoundaries()
        XCTAssertFalse(undo.canUndo)
        XCTAssertFalse(vm.isProjectModified)
    }

    @MainActor
    func testCommandUnavailableDuringAnalysisOrImport() async throws {
        let audio = try temporaryAudioFile(duration: 10)
        defer { try? FileManager.default.removeItem(at: audio) }
        let vm = AudioPlayerViewModel(analyzer: MockAnalyzer(), playbackEngine: MockPlaybackEngine(), recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()), isSandboxed: { false })
        try vm.loadImportedAudio(ImportedAudioFile(url: audio, displayName: "test", duration: 10))
        vm.musicStructureState = state([(0, 2.1), (2.1, 10)])
        vm.setTempoBPM(120)
        let original = vm.musicStructureState
        vm.isAnalyzingStructure = true
        XCTAssertFalse(vm.canRefineMusicStructureBoundaries)
        vm.refineMusicStructureBoundaries()
        XCTAssertEqual(vm.musicStructureState, original)
        vm.isAnalyzingStructure = false
        vm.structureImportRunID = UUID()
        XCTAssertFalse(vm.canRefineMusicStructureBoundaries)
    }

    private func state(_ ranges: [(Double, Double)]) -> MusicStructureState {
        MusicStructureState(audio: StructureAudioReference(duration: 10),
                            automaticStructure: MusicStructure(sections: ranges.map { MusicSection(startTime: $0.0, endTime: $0.1, function: .verse) }))
    }

    private func refine(_ state: MusicStructureState, bpm: Double? = 120) throws -> MusicStructureState {
        try MusicStructureBoundaryRefinement.refine(state, tempoMap: TempoMap(baseSettings: BeatGridSettings(bpm: bpm), markers: [], duration: 10))
    }
}
