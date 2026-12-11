import XCTest
@testable import JammLab

final class ViewModelStructureRegionsTests: XCTestCase {
    @MainActor
    func testImportRenameRangeDeleteUndoRedoAndLoopIndependence() async throws {
        let (vm, url) = try makeViewModel()
        defer { try? FileManager.default.removeItem(at: url) }
        let undo = UndoManager()
        undo.groupsByEvent = false
        vm.undoManager = undo
        let ordinary = TimecodedNote(kind: .region, time: 8, duration: 1, title: "Practice")
        vm.notes = [ordinary]
        undo.beginUndoGrouping()
        let result = try await vm.importMusicStructure(from: data())
        undo.endUndoGrouping()
        XCTAssertEqual(vm.notes.count, 3)
        XCTAssertTrue(vm.notes.contains(ordinary))
        let region = try XCTUnwrap(vm.notes.first { $0.structureSectionID != nil })
        undo.beginUndoGrouping()
        vm.activateInspectorItem(region)
        undo.endUndoGrouping()
        let loop = vm.loopRegion
        undo.beginUndoGrouping()
        vm.updateRegionRange(id: region.id, start: 0.5, end: 1.5)
        vm.updateNoteTitle(id: region.id, title: "Opening")
        undo.endUndoGrouping()
        XCTAssertEqual(vm.musicStructureState?.automaticStructure, result.state.automaticStructure)
        XCTAssertEqual(vm.musicStructureState?.editedStructure?.sections.first?.customName, "Opening")
        XCTAssertEqual(vm.musicStructureState?.editedStructure?.sections.first?.startTime, 0.5)
        XCTAssertEqual(vm.musicStructureState?.editedStructure?.sections.first?.endTime, 1.5)
        XCTAssertEqual(vm.notes.first?.time, 0.5)
        XCTAssertEqual(vm.notes.first?.duration, 1)
        XCTAssertEqual(vm.loopRegion, loop)
        XCTAssertNil(vm.activeLoopRegionID)
        vm.undoLastEdit()
        XCTAssertNil(vm.musicStructureState?.editedStructure)
        XCTAssertEqual(vm.notes.first?.title, "Verse")
        XCTAssertEqual(vm.notes.first?.time, 0)
        XCTAssertEqual(vm.notes.first?.duration, 2)
        XCTAssertEqual(vm.musicStructureState?.effectiveStructure?.sections.first?.endTime, 2)
        vm.redoLastEdit()
        XCTAssertEqual(vm.notes.first?.title, "Opening")
        XCTAssertEqual(vm.musicStructureState?.effectiveStructure?.sections.first?.startTime, 0.5)
        XCTAssertEqual(vm.musicStructureState?.effectiveStructure?.sections.first?.endTime, 1.5)
        XCTAssertEqual(vm.notes.first?.time, 0.5)
        XCTAssertEqual(vm.notes.first?.duration, 1)
        undo.beginUndoGrouping()
        for note in vm.notes where note.structureSectionID != nil { vm.deleteNote(id: note.id) }
        undo.endUndoGrouping()
        XCTAssertEqual(vm.musicStructureState?.editedStructure?.sections, [])
        XCTAssertEqual(vm.notes, [ordinary])
        vm.undoLastEdit()
        XCTAssertEqual(vm.notes.count, 3)
    }

    @MainActor
    func testShortLinkedRegionCanGrowAndShrinkWithoutMinimumExpansion() async throws {
        let (vm, url) = try makeViewModel()
        defer { try? FileManager.default.removeItem(at: url) }
        let short = try structureResultData(duration: 10, sections: [
            ["start": 0.1, "end": 0.12, "label": "intro", "raw_label": "intro"]
        ])
        _ = try await vm.importMusicStructure(from: short)
        let id = vm.notes[0].id
        vm.updateRegionRange(id: id, start: 0.1, end: 0.2)
        vm.updateRegionRange(id: id, start: 0.1, end: 0.12)
        XCTAssertEqual(vm.musicStructureState?.editedStructure?.sections.first?.endTime, 0.12)
        XCTAssertEqual(vm.notes[0].regionEndTime, 0.12, accuracy: 1e-14)
        let previous = vm.editableState
        vm.updateRegionRange(id: id, start: 0.1, end: 0.1)
        XCTAssertEqual(vm.editableState, previous)
        XCTAssertNotNil(vm.errorMessage)
    }

    @MainActor
    func testSnappedEdgeEditKeepsOppositeOffGridBoundary() async throws {
        for editStart in [false, true] {
            let (vm, url) = try makeViewModel()
            defer { try? FileManager.default.removeItem(at: url) }
            let adjacent = try structureResultData(duration: 10, sections: [
                ["start": 0, "end": 2.12, "label": "intro", "raw_label": "intro"],
                ["start": 2.12, "end": 4.27, "label": "verse", "raw_label": "verse"],
                ["start": 4.27, "end": 10, "label": "chorus", "raw_label": "chorus"]
            ])
            _ = try await vm.importMusicStructure(from: adjacent)
            vm.beatGridSettings = BeatGridSettings(bpm: 120)
            vm.isSnapEnabled = true
            let note = vm.notes[1]
            vm.updateRegionRange(id: note.id, start: editStart ? 2.6 : note.time, end: editStart ? note.regionEndTime : 3.6)
            XCTAssertNil(vm.errorMessage)
            let section = try XCTUnwrap(vm.musicStructureState?.editedStructure?.sections[1])
            XCTAssertEqual(section.startTime, editStart ? 2.5 : 2.12)
            XCTAssertEqual(section.endTime, editStart ? 4.27 : 3.5)
            XCTAssertEqual(vm.musicStructureState?.automaticStructure?.sections[1].startTime, 2.12)
            XCTAssertEqual(vm.musicStructureState?.automaticStructure?.sections[1].endTime, 4.27)
        }
    }

    @MainActor
    func testLinkedEdgeWithoutAdmissibleGridLineUsesFreeDragWithinNeighborBounds() async throws {
        let (vm, url) = try makeViewModel()
        defer { try? FileManager.default.removeItem(at: url) }
        let data = try structureResultData(duration: 10, sections: [
            ["start": 0, "end": 2.12, "label": "intro", "raw_label": "intro"],
            ["start": 2.12, "end": 4.27, "label": "verse", "raw_label": "verse"],
            ["start": 4.82, "end": 10, "label": "chorus", "raw_label": "chorus"]
        ])
        _ = try await vm.importMusicStructure(from: data)
        let note = vm.notes[1]
        vm.activateRegionAsLoop(id: note.id)
        let loop = vm.loopRegion
        vm.isSnapEnabled = true
        let drag = try XCTUnwrap(vm.regionEdgeDrag(id: note.id, edge: .end, gridTimes: [0, 8]))
        XCTAssertEqual(drag.range(delta: 0.1).end, 4.37, accuracy: 1e-10)
        let preview = drag.range(delta: 2)
        XCTAssertEqual(preview, LoopRegion(start: 2.12, end: 4.82))
        vm.commitRegionEdge(id: note.id, drag: drag, range: preview)
        let section = try XCTUnwrap(vm.musicStructureState?.editedStructure?.sections[1])
        XCTAssertEqual(section.startTime, preview.start)
        XCTAssertEqual(section.endTime, preview.end)
        XCTAssertEqual(vm.loopRegion, loop)
        XCTAssertNil(vm.errorMessage)
    }

    @MainActor
    func testUnchangedLinkedRangeDoesNotSnapOrCreateEditFromRoundTripDrift() async throws {
        let (vm, url) = try makeViewModel()
        defer { try? FileManager.default.removeItem(at: url) }
        let adjacent = try structureResultData(duration: 10, sections: [
            ["start": 0.03, "end": 0.29, "label": "intro", "raw_label": "intro"],
            ["start": 0.29, "end": 10, "label": "verse", "raw_label": "verse"]
        ])
        _ = try await vm.importMusicStructure(from: adjacent)
        vm.beatGridSettings = BeatGridSettings(bpm: 120)
        vm.isSnapEnabled = true
        let note = vm.notes[0]
        vm.activateRegionAsLoop(id: note.id)
        vm.markProjectClean()
        let undo = UndoManager()
        vm.undoManager = undo
        let before = vm.editableState
        vm.updateRegionRange(id: note.id, start: note.time, end: note.regionEndTime)
        XCTAssertEqual(vm.editableState, before)
        XCTAssertFalse(vm.isProjectModified)
        XCTAssertFalse(undo.canUndo)
        XCTAssertNil(vm.errorMessage)
        // A real start change must retain the canonical end, not 0.29000000000000004.
        vm.isSnapEnabled = false
        vm.updateRegionRange(id: note.id, start: 0.04, end: note.regionEndTime)
        XCTAssertEqual(vm.musicStructureState?.editedStructure?.sections[0].endTime, 0.29)
        XCTAssertNil(vm.errorMessage)
        // The gesture retains its initial end across callbacks even after the note is reprojected.
        vm.updateRegionRange(id: note.id, start: 0.05, end: note.regionEndTime)
        XCTAssertEqual(vm.musicStructureState?.editedStructure?.sections[0].startTime, 0.05)
        XCTAssertEqual(vm.musicStructureState?.editedStructure?.sections[0].endTime, 0.29)
        XCTAssertNil(vm.errorMessage)
    }

    @MainActor
    func testRejectedOverlapLeavesStateLoopDirtyAndUndoUnchanged() async throws {
        let (vm, url) = try makeViewModel()
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try await vm.importMusicStructure(from: data())
        let region = vm.notes[0]
        vm.activateRegionAsLoop(id: region.id)
        vm.markProjectClean()
        let undo = UndoManager()
        vm.undoManager = undo
        await vm.analysisTask?.value
        let before = vm.editableState
        vm.updateRegionRange(id: region.id, start: 0, end: 5)
        XCTAssertEqual(vm.editableState, before)
        XCTAssertFalse(vm.isProjectModified)
        XCTAssertFalse(undo.canUndo)
        XCTAssertNil(vm.errorMessage)
    }

    @MainActor
    func testOverlapDragStaysAtLastValidPositionWithoutExtraUndoOrDialog() async throws {
        let (vm, url) = try makeViewModel()
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try await vm.importMusicStructure(from: data())
        let region = vm.notes[0]
        let original = vm.musicStructureState
        let undo = UndoManager()
        undo.groupsByEvent = false
        vm.undoManager = undo
        undo.beginUndoGrouping()
        vm.updateRegionRange(id: region.id, start: 0, end: 3)
        undo.endUndoGrouping()
        let lastValid = vm.editableState
        let wasDirty = vm.isProjectModified
        for (start, end) in [(0.0, 5.0), (3.0, 6.0), (0.0, 4.1)] {
            vm.updateRegionRange(id: region.id, start: start, end: end)
            XCTAssertEqual(vm.editableState, lastValid)
            XCTAssertEqual(vm.isProjectModified, wasDirty)
            XCTAssertNil(vm.errorMessage)
        }
        vm.errorMessage = "Existing unrelated error"
        vm.updateRegionRange(id: region.id, start: 0, end: 5)
        XCTAssertEqual(vm.errorMessage, "Existing unrelated error")
        vm.undoLastEdit()
        XCTAssertEqual(vm.musicStructureState, original)
        XCTAssertEqual(vm.notes.first?.regionEndTime, 2)
        XCTAssertFalse(undo.canUndo)
        vm.redoLastEdit()
        XCTAssertEqual(vm.musicStructureState, lastValid.musicStructureState)
        XCTAssertEqual(vm.notes, lastValid.notes)
    }

    @MainActor
    func testReimportReplacesOnlyLinkedRegionsAndUndoRestoresSelection() async throws {
        let (vm, url) = try makeViewModel()
        defer { try? FileManager.default.removeItem(at: url) }
        let ordinary = TimecodedNote(time: 5, title: "Marker")
        vm.notes = [ordinary]
        _ = try await vm.importMusicStructure(from: data())
        vm.activateRegionAsLoop(id: vm.notes[0].id)
        let previous = vm.editableState
        let undo = UndoManager()
        undo.groupsByEvent = false
        vm.undoManager = undo
        undo.beginUndoGrouping()
        _ = try await vm.importMusicStructure(from: data())
        undo.endUndoGrouping()
        XCTAssertEqual(vm.notes.count, 3)
        XCTAssertTrue(vm.notes.contains(ordinary))
        XCTAssertNil(vm.selectedRegionID)
        XCTAssertNil(vm.activeLoopRegionID)
        XCTAssertEqual(vm.loopRegion, previous.loopRegion)
        vm.undoLastEdit()
        XCTAssertEqual(vm.musicStructureState, previous.musicStructureState)
        XCTAssertEqual(vm.notes, previous.notes)
        XCTAssertEqual(vm.selectedRegionID, previous.selectedRegionID)
    }

    @MainActor
    func testColorEditProtectsReimportAndSurvivesProjectReopen() async throws {
        let (vm, url) = try makeViewModel()
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: directory) }
        _ = try await vm.importMusicStructure(from: data())
        let id = vm.notes[0].id
        vm.updateRegionRange(id: id, start: 0.5, end: 1.5)
        vm.updateNoteCustomColor(id: id, hex: "#123456")
        XCTAssertNotNil(vm.musicStructureState?.editedStructure)
        do { _ = try await vm.importMusicStructure(from: data()); XCTFail("overwrote edit") }
        catch { XCTAssertEqual(error as? StructureAnalysisImportError, .editedStructureExists) }
        let project = directory.appendingPathComponent("regions.jammlab")
        let saved = await vm.saveProject(to: project)
        XCTAssertTrue(saved, vm.errorMessage ?? "")
        let expected = vm.musicStructureState
        await vm.openProject(at: project)
        XCTAssertEqual(vm.musicStructureState, expected)
        XCTAssertEqual(vm.notes.first { $0.id == id }?.customColorHex, "#123456")
        XCTAssertEqual(vm.notes.first { $0.id == id }?.time, 0.5)
        XCTAssertEqual(vm.notes.first { $0.id == id }?.duration, 1)
        XCTAssertEqual(vm.musicStructureState?.effectiveStructure?.sections.first?.startTime, 0.5)
        XCTAssertEqual(vm.musicStructureState?.effectiveStructure?.sections.first?.endTime, 1.5)
        XCTAssertEqual(vm.musicStructureState?.automaticStructure?.sections.first?.startTime, 0)
        XCTAssertEqual(vm.musicStructureState?.automaticStructure?.sections.first?.endTime, 2)
        XCTAssertFalse(vm.isProjectModified)
    }

    @MainActor
    func testOlderFileReadCannotReplaceNewerImportAndUndoCancelsRead() async throws {
        let (vm, url) = try makeViewModel()
        defer { try? FileManager.default.removeItem(at: url) }
        let data = try data()
        for undoDuringRead in [false, true] {
            let started = expectation(description: "read started")
            var continuation: CheckedContinuation<Data, Never>?
            let pending = Task { @MainActor in
                try await vm.importMusicStructureFile(from: url, read: { _ in
                    await withCheckedContinuation { continuation = $0; started.fulfill() }
                })
            }
            await fulfillment(of: [started], timeout: 2)
            if undoDuringRead { vm.restoreEditableState(vm.editableState) }
            else { _ = try await vm.importMusicStructureFile(from: url, read: { _ in data }) }
            let expected = vm.musicStructureState
            continuation?.resume(returning: data)
            do { _ = try await pending.value; XCTFail("stale read applied") }
            catch { XCTAssertEqual(error as? StructureAnalysisImportError, .staleOperation) }
            XCTAssertEqual(vm.musicStructureState, expected)
        }
    }

    @MainActor
    func testActualFileReadAndMalformedResultDoNotLoseRegions() async throws {
        let (vm, url) = try makeViewModel()
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let resultURL = directory.appendingPathComponent("result.json")
        try data().write(to: resultURL)
        _ = try await vm.importMusicStructureFile(from: resultURL)
        XCTAssertEqual(vm.regionNotes.count, 2)
        XCTAssertNotNil(vm.structureWarning)
        let previous = vm.editableState
        try Data("{}".utf8).write(to: resultURL)
        do { _ = try await vm.importMusicStructureFile(from: resultURL); XCTFail("malformed result accepted") }
        catch { XCTAssertEqual(vm.editableState, previous) }
        XCTAssertNil(vm.structureImportRunID)
        XCTAssertTrue(vm.canImportMusicStructure)
        do { _ = try await vm.importMusicStructureFile(from: directory.appendingPathComponent("missing.json")); XCTFail("missing file accepted") }
        catch { XCTAssertEqual(vm.editableState, previous) }
    }

    @MainActor
    func testPhase2DocumentMaterializesRegionsAndOpensClean() async throws {
        let (vm, url) = try makeViewModel()
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: directory) }
        let service = ProjectDocumentService()
        let state = try StructureAnalysisResultImporter().importResult(data(), audioDuration: 10).state
        let document = JammLabProject(audioBookmarkData: try service.bookmarkData(for: url), audioDisplayName: "test", audioDuration: 10, notes: [], loopStart: 0, loopEnd: 1, playbackRate: 1, pitchShiftSemitones: 0, tempoBPM: 120, musicStructureState: state)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(document)) as? [String: Any])
        json["notes"] = []
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let projectURL = directory.appendingPathComponent("phase2.jammlab")
        try JSONSerialization.data(withJSONObject: json).write(to: projectURL)
        await vm.openProject(at: projectURL)
        XCTAssertEqual(vm.musicStructureState, state, vm.errorMessage ?? "")
        XCTAssertEqual(vm.regionNotes.count, 2)
        XCTAssertFalse(vm.isProjectModified)
        XCTAssertNil(vm.musicStructureState?.editedStructure)
    }

    @MainActor
    private func makeViewModel() throws -> (AudioPlayerViewModel, URL) {
        let url = try temporaryAudioFile(duration: 10)
        let vm = AudioPlayerViewModel(analyzer: MockAnalyzer(), playbackEngine: MockPlaybackEngine(), recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()), isSandboxed: { false })
        try vm.loadImportedAudio(ImportedAudioFile(url: url, displayName: "test", duration: 10))
        return (vm, url)
    }

    private func data() throws -> Data {
        try structureResultData(duration: 10, sections: [
            ["start": 0, "end": 2, "label": "verse", "raw_label": "verse"],
            ["start": 4, "end": 8, "label": "chorus", "raw_label": "chorus"]
        ])
    }
}
