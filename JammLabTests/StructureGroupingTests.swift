import XCTest
@testable import JammLab

final class StructureGroupingTests: XCTestCase {
    func testImportGroupsIndependentlyOfFunctionAndPreservesFields() throws {
        let state = try imported()
        let structure = try XCTUnwrap(state.automaticStructure)
        XCTAssertEqual(structure.structuralGroups.map(\.label), ["A", "B"])
        XCTAssertEqual(structure.sections[0].structuralGroupID, structure.sections[2].structuralGroupID)
        XCTAssertNotEqual(structure.sections[0].structuralGroupID, structure.sections[1].structuralGroupID)
        XCTAssertEqual(structure.sections.map(\.function), [.verse, .verse, .chorus])
        XCTAssertTrue(structure.sections.allSatisfy { $0.origin == .automatic && $0.confidence == nil && $0.structuralVariant == nil })
        XCTAssertEqual(state.analysisMetadata?.grouping?.threshold, 0.9)
        let notes = try MusicStructureRegions.projectedNotes([], state: state, duration: 12)
        XCTAssertEqual(notes.map(\.title), ["Verse", "Verse", "Chorus"])
        XCTAssertEqual(structure.sectionGroupLabels[structure.sections[2].id], "A")
    }

    func testMalformedGroupingRejected() throws {
        for assignments: [Any] in [[0, 1], [1, 0, 1], [-1, 0, 0], [0, 2, 0], [true, 1, 0], [0.5, 1, 0], [0, 1, NSNull()]] {
            XCTAssertThrowsError(try imported(assignments: assignments))
        }
        for (key, value): (String, Any) in [("schema_version", 2), ("threshold", 0.8), ("algorithm", "future"), ("temporal_bins", 8)] {
            var grouping = groupingObject(assignments: [0, 1, 0])
            grouping[key] = value
            XCTAssertThrowsError(try StructureAnalysisResultImporter().importResult(data(grouping: grouping), audioDuration: 12))
        }
    }

    func testEndpointSentinelsCannotHaveGroups() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data(grouping: nil)) as? [String: Any])
        var sections = try XCTUnwrap(object["sections"] as? [[String: Any]])
        sections.insert(["start": 0, "end": 0, "label": "unknown", "raw_label": "start"], at: 0)
        object["sections"] = sections
        var grouping = groupingObject(assignments: [NSNull(), 0, 1, 0])
        grouping["unassigned_reasons"] = ["short_section", NSNull(), NSNull(), NSNull()]
        object["structural_grouping"] = grouping
        let valid = try StructureAnalysisResultImporter().importResult(JSONSerialization.data(withJSONObject: object), audioDuration: 12)
        XCTAssertEqual(valid.state.automaticStructure?.sections.count, 3)
        grouping["assignments"] = [0, 0, 1, 0]
        grouping["unassigned_reasons"] = [NSNull(), NSNull(), NSNull(), NSNull()]
        object["structural_grouping"] = grouping
        XCTAssertThrowsError(try StructureAnalysisResultImporter().importResult(JSONSerialization.data(withJSONObject: object), audioDuration: 12))
    }

    func testRangeInvalidationRenameNoOpAndAutomaticPreservation() throws {
        let original = try imported()
        let section = try XCTUnwrap(original.effectiveStructure?.sections[0])
        let renamed = try MusicStructureRegions.applying(.rename("Custom"), sectionID: section.id, to: original, duration: 12)
        XCTAssertEqual(renamed.effectiveStructure?.sections[0].structuralGroupID, section.structuralGroupID)
        let noOp = try MusicStructureRegions.applying(.range(start: 0, end: 4), sectionID: section.id, to: original, duration: 12)
        XCTAssertEqual(noOp.effectiveStructure?.sections[0].structuralGroupID, section.structuralGroupID)
        let moved = try MusicStructureRegions.applying(.range(start: 0.1, end: 4), sectionID: section.id, to: renamed, duration: 12)
        XCTAssertNil(moved.effectiveStructure?.sections[0].structuralGroupID)
        XCTAssertEqual(moved.effectiveStructure?.sections[0].customName, "Custom")
        XCTAssertEqual(moved.automaticStructure, original.automaticStructure)
        XCTAssertEqual(moved.effectiveStructure?.structuralGroups.count, 2) // A still used by third section.
        let second = try XCTUnwrap(moved.effectiveStructure?.sections[1])
        let deleted = try MusicStructureRegions.applying(.delete, sectionID: second.id, to: moved, duration: 12)
        XCTAssertEqual(deleted.effectiveStructure?.structuralGroups.map(\.label), ["A"])
    }

    func testLabelsBeyondZAndLegacyAbsence() throws {
        XCTAssertEqual([0, 25, 26, 27, 51, 52].map(MusicStructure.groupLabel(index:)), ["A", "Z", "AA", "AB", "AZ", "BA"])
        let legacy = try StructureAnalysisResultImporter().importResult(data(grouping: nil), audioDuration: 12)
        XCTAssertEqual(legacy.state.automaticStructure?.structuralGroups, [])
        XCTAssertNil(legacy.state.analysisMetadata?.grouping)
    }

    func testRealGroupedResultProjectRoundTrip() throws {
        let input = try musicStructureFixture("phase6-grouped-result-v1")
        let state = try StructureAnalysisResultImporter().importResult(input, audioDuration: 183.8470068027211).state
        XCTAssertFalse(try XCTUnwrap(state.automaticStructure).structuralGroups.isEmpty)
        let project = JammLabProject(audioBookmarkData: Data(), audioDisplayName: "fixture.wav", audioDuration: state.audio.duration,
                                    notes: try MusicStructureRegions.projectedNotes([], state: state, duration: state.audio.duration),
                                    loopStart: 0, loopEnd: 10, playbackRate: 1, pitchShiftSemitones: 0,
                                    tempoBPM: 123, beatGridSettings: BeatGridSettings(bpm: 123), musicStructureState: state)
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("grouped.jammlab")
        try ProjectDocumentService().save(project, to: url)
        let loaded = try ProjectDocumentService().load(from: url)
        XCTAssertEqual(loaded.musicStructureState, state)
        XCTAssertEqual(loaded.notes, project.notes)
        XCTAssertEqual(loaded.beatGridSettings, project.beatGridSettings)
        XCTAssertEqual(loaded.tempoBPM, 123)
    }

    @MainActor
    func testGroupedImportIsOneUndoAndMalformedImportIsAtomic() async throws {
        let audio = try temporaryAudioFile()
        defer { try? FileManager.default.removeItem(at: audio) }
        let vm = AudioPlayerViewModel(analyzer: MockAnalyzer(), playbackEngine: MockPlaybackEngine(),
                                      recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()), isSandboxed: { false })
        try vm.loadImportedAudio(ImportedAudioFile(url: audio, displayName: "test.wav", duration: 12))
        let undo = UndoManager()
        undo.groupsByEvent = false
        vm.undoManager = undo
        let grid = vm.beatGridSettings
        undo.beginUndoGrouping()
        _ = try await vm.importMusicStructure(from: data(grouping: groupingObject(assignments: [0, 1, 0])),
                                             fingerprint: { _ in "sha256:" + String(repeating: "a", count: 64) })
        undo.endUndoGrouping()
        let grouped = vm.musicStructureState
        XCTAssertEqual(grouped?.automaticStructure?.structuralGroups.count, 2)
        XCTAssertEqual(vm.beatGridSettings, grid)
        vm.undoLastEdit()
        XCTAssertNil(vm.musicStructureState)
        vm.redoLastEdit()
        XCTAssertEqual(vm.musicStructureState, grouped)
        do {
            _ = try await vm.importMusicStructure(from: data(grouping: groupingObject(assignments: [0, 99, 0])),
                                                 fingerprint: { _ in "sha256:" + String(repeating: "a", count: 64) })
            XCTFail("Malformed grouping accepted")
        } catch { }
        XCTAssertEqual(vm.musicStructureState, grouped)
        XCTAssertEqual(vm.beatGridSettings, grid)
    }

    private func imported(assignments: [Any] = [0, 1, 0]) throws -> MusicStructureState {
        try StructureAnalysisResultImporter().importResult(data(grouping: groupingObject(assignments: assignments)), audioDuration: 12).state
    }

    private func data(grouping: [String: Any]?) throws -> Data {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: structureResultData(duration: 12, sections: [
            ["start": 0, "end": 4, "label": "verse", "raw_label": "verse"],
            ["start": 4, "end": 8, "label": "verse", "raw_label": "verse"],
            ["start": 8, "end": 12, "label": "chorus", "raw_label": "chorus"]
        ])) as? [String: Any])
        object["structural_grouping"] = grouping
        return try JSONSerialization.data(withJSONObject: object)
    }
}

func groupingObject(assignments: [Any]) -> [String: Any] {
    ["schema_version": 1, "algorithm": "temporal-cosine-complete-link-v1",
     "threshold": 0.9, "temporal_bins": 4, "minimum_section_seconds": 2, "maximum_duration_ratio": 2,
     "assignments": assignments, "unassigned_reasons": assignments.map { _ in NSNull() }]
}
