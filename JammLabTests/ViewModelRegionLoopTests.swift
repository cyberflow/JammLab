import XCTest
@testable import JammLab

final class ViewModelRegionLoopTests: XCTestCase {
    @MainActor
    func testRegionEdgePreviewAndCommitUseVisibleGridAndKeepOppositeEdge() throws {
        let vm = AudioPlayerViewModel(analyzer: MockAnalyzer(), peakformProvider: MockPeakformProvider(), playbackEngine: MockPlaybackEngine())
        let audioURL = try temporaryAudioFile(duration: 8)
        defer { try? FileManager.default.removeItem(at: audioURL) }
        try vm.loadImportedAudio(ImportedAudioFile(url: audioURL, displayName: "edges.wav", duration: 8))
        let region = TimecodedNote(kind: .region, time: 1.125, duration: 3.125, title: "Region")
        vm.notes = [region]
        vm.isSnapEnabled = true
        vm.beatGridSettings = BeatGridSettings(bpm: 120)
        let undo = UndoManager()
        undo.groupsByEvent = false
        vm.undoManager = undo
        let drag = try XCTUnwrap(vm.regionEdgeDrag(id: region.id, edge: .end, gridTimes: [0, 2, 4, 6, 8]))
        XCTAssertEqual(drag.range(delta: 0).end, 4.25)
        XCTAssertEqual(drag.range(delta: -10).end, 2)
        let range = drag.range(delta: 0.4)
        XCTAssertEqual(range, LoopRegion(start: 1.125, end: 4))
        XCTAssertEqual(vm.notes, [region])
        XCTAssertFalse(undo.canUndo)
        undo.beginUndoGrouping()
        vm.commitRegionEdge(id: region.id, drag: drag, range: range)
        undo.endUndoGrouping()
        XCTAssertEqual(vm.notes.first?.time, region.time)
        XCTAssertEqual(vm.notes.first?.regionEndTime, 4)

        vm.undoLastEdit()
        XCTAssertEqual(vm.notes, [region])
        XCTAssertFalse(undo.canUndo)
        vm.redoLastEdit()
        vm.isSnapEnabled = false
        let free = try XCTUnwrap(vm.regionEdgeDrag(id: region.id, edge: .start, gridTimes: []))
        XCTAssertEqual(free.range(delta: 0.125), LoopRegion(start: 1.25, end: 4))
        XCTAssertEqual(free.range(delta: 10), LoopRegion(start: 3.5, end: 4))
        XCTAssertEqual(free.range(delta: -10), LoopRegion(start: 0, end: 4))
    }

    @MainActor
    func testSelectionOnlyRegionFocusDoesNotMarkProjectModified() async throws {
        let audioURL = try temporaryAudioFile(duration: 2)
        let projectURL = temporaryDirectory().appendingPathComponent("selection.jammlab")
        try FileManager.default.createDirectory(at: projectURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: audioURL)
            try? FileManager.default.removeItem(at: projectURL.deletingLastPathComponent())
        }

        let projectService = ProjectDocumentService()
        let region = TimecodedNote(kind: .region, time: 0.25, duration: 0.5, title: "Region")
        let project = JammLabProject(
            audioBookmarkData: try projectService.bookmarkData(for: audioURL),
            audioDisplayName: audioURL.lastPathComponent,
            audioDuration: 2,
            notes: [region],
            loopStart: 0,
            loopEnd: 2,
            isLoopEnabled: false,
            playbackRate: AppSliderDefaults.playbackRate,
            pitchShiftSemitones: AppSliderDefaults.pitchShiftSemitones,
            tempoBPM: AppDefaults.defaultTempoBPM,
            beatGridSettings: BeatGridSettings(bpm: AppDefaults.defaultTempoBPM)
        )
        try projectService.save(project, to: projectURL)
        let entry = RecentProjectEntry(
            displayName: "selection",
            bookmarkData: try projectService.bookmarkData(for: projectURL)
        )
        let viewModel = AudioPlayerViewModel(
            analyzer: MockAnalyzer(),
            peakformProvider: MockPeakformProvider(),
            playbackEngine: MockPlaybackEngine(),
            projectService: projectService,
            recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()),
            isSandboxed: { false }
        )

        await viewModel.openRecentProject(entry)

        XCTAssertFalse(viewModel.isProjectModified)

        viewModel.focusRegion(id: region.id)

        XCTAssertEqual(viewModel.selectedRegionID, region.id)
        XCTAssertFalse(viewModel.isProjectModified)
    }

    @MainActor
    func testLocateRegionStartSelectsRegionAndMovesPlaybackMarkerWithoutActivatingLoop() throws {
        let audioURL = try temporaryAudioFile(duration: 6)
        defer { try? FileManager.default.removeItem(at: audioURL) }
        let engine = MockPlaybackEngine()
        let viewModel = AudioPlayerViewModel(
            analyzer: MockAnalyzer(),
            peakformProvider: MockPeakformProvider(),
            playbackEngine: engine
        )
        let media = ImportedAudioFile(url: audioURL, displayName: "region.wav", duration: 6)
        try viewModel.loadImportedAudio(media)
        viewModel.isSnapEnabled = true
        viewModel.beatGridSettings = BeatGridSettings(bpm: 120, firstBeatTime: 0, timeSignature: .fourFour)
        let region = TimecodedNote(kind: .region, time: 2.3, duration: 1.4, title: "Region")
        viewModel.notes = [region]
        viewModel.loopRegion = LoopRegion(start: 0, end: 6)
        viewModel.activeLoopRegionID = nil
        viewModel.markProjectClean()

        viewModel.locateRegionStart(id: region.id)

        XCTAssertEqual(viewModel.selectedRegionID, region.id)
        XCTAssertNil(viewModel.activeLoopRegionID)
        XCTAssertEqual(viewModel.loopRegion.start, 0, accuracy: 0.0001)
        XCTAssertEqual(viewModel.loopRegion.end, 6, accuracy: 0.0001)
        XCTAssertEqual(viewModel.playbackMarkerTime, 2.3, accuracy: 0.0001)
        XCTAssertEqual(viewModel.currentTime, 2.3, accuracy: 0.0001)
        XCTAssertEqual(engine.currentTime, 2.3, accuracy: 0.0001)
        XCTAssertTrue(viewModel.isProjectModified)
    }

    @MainActor
    func testActivateInspectorItemMovesMarkerForRegionsAndKeepsMarkerSeek() throws {
        let audioURL = try temporaryAudioFile(duration: 6)
        defer { try? FileManager.default.removeItem(at: audioURL) }
        let engine = MockPlaybackEngine()
        let viewModel = AudioPlayerViewModel(
            analyzer: MockAnalyzer(),
            peakformProvider: MockPeakformProvider(),
            playbackEngine: engine
        )
        let media = ImportedAudioFile(url: audioURL, displayName: "inspector.wav", duration: 6)
        try viewModel.loadImportedAudio(media)
        let marker = TimecodedNote(time: 4.2, title: "Marker")
        let region = TimecodedNote(kind: .region, time: 2.3, duration: 1.4, title: "Region")
        viewModel.notes = [marker, region]
        viewModel.setPlaybackMarkerExactly(to: 1.1)
        let seekCountAfterInitialPosition = engine.seekCount

        viewModel.activateInspectorItem(region)

        XCTAssertEqual(viewModel.selectedRegionID, region.id)
        XCTAssertEqual(viewModel.activeLoopRegionID, region.id)
        XCTAssertEqual(viewModel.loopRegion.start, 2.3, accuracy: 0.0001)
        XCTAssertEqual(viewModel.loopRegion.end, 3.7, accuracy: 0.0001)
        XCTAssertEqual(viewModel.playbackMarkerTime, 2.3, accuracy: 0.0001)
        XCTAssertEqual(viewModel.currentTime, 2.3, accuracy: 0.0001)
        XCTAssertEqual(engine.currentTime, 2.3, accuracy: 0.0001)
        XCTAssertEqual(engine.seekCount, seekCountAfterInitialPosition + 1)

        viewModel.activateInspectorItem(marker)

        XCTAssertEqual(viewModel.currentTime, 4.2, accuracy: 0.0001)
        XCTAssertEqual(engine.currentTime, 4.2, accuracy: 0.0001)
        XCTAssertEqual(engine.seekCount, seekCountAfterInitialPosition + 2)
    }

    @MainActor
    func testEditingActiveRegionDetachesLoopWithoutMovingLoopRange() throws {
        let audioURL = try temporaryAudioFile(duration: 6)
        defer { try? FileManager.default.removeItem(at: audioURL) }
        let engine = MockPlaybackEngine()
        let viewModel = AudioPlayerViewModel(
            analyzer: MockAnalyzer(),
            peakformProvider: MockPeakformProvider(),
            playbackEngine: engine
        )
        let media = ImportedAudioFile(url: audioURL, displayName: "region.wav", duration: 6)
        try viewModel.loadImportedAudio(media)
        let region = TimecodedNote(kind: .region, time: 2, duration: 1, title: "Region")
        viewModel.notes = [region]
        viewModel.activateRegionAsLoop(id: region.id)
        viewModel.markProjectClean()

        viewModel.updateRegionRange(id: region.id, start: 3, end: 4)

        XCTAssertNil(viewModel.activeLoopRegionID)
        XCTAssertEqual(viewModel.loopRegion.start, 2, accuracy: 0.0001)
        XCTAssertEqual(viewModel.loopRegion.end, 3, accuracy: 0.0001)
        XCTAssertEqual(engine.loopRegion.start, 2, accuracy: 0.0001)
        XCTAssertEqual(engine.loopRegion.end, 3, accuracy: 0.0001)
        let updatedRegion = try XCTUnwrap(viewModel.notes.first { $0.id == region.id })
        XCTAssertEqual(updatedRegion.time, 3, accuracy: 0.0001)
        XCTAssertEqual(updatedRegion.regionEndTime, 4, accuracy: 0.0001)
        XCTAssertTrue(viewModel.isProjectModified)
    }
}
