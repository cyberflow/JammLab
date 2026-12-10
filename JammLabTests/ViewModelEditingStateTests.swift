import XCTest
@testable import JammLab

final class ViewModelEditingStateTests: XCTestCase {
    @MainActor
    func testTempoFieldFollowsPlayheadAndEditsOriginatingMarkerAcrossMeterChanges() async throws {
        let audioURL = try temporaryAudioFile(duration: 20)
        let directory = audioURL.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = AudioPlayerViewModel(
            analyzer: MockAnalyzer(), peakformProvider: MockPeakformProvider(),
            playbackEngine: MockPlaybackEngine(),
            recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()),
            isSandboxed: { false }
        )
        try model.loadImportedAudio(ImportedAudioFile(url: audioURL, displayName: "tempo.caf", duration: 20))
        model.setTempoBPM(100)
        model.addTempoTimeSignatureMarker(at: 4, bpm: 120, beatsPerBar: 4)
        model.addTempoTimeSignatureMarker(at: 8, bpm: 120, beatsPerBar: 3)
        model.addTempoTimeSignatureMarker(at: 12, bpm: 90, beatsPerBar: 3)
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.undoManager = undo

        for (time, bpm) in [(3.99, 100.0), (4, 120), (12, 90), (9, 120)] {
            model.currentTime = time
            XCTAssertEqual(model.indicatedTempo, bpm)
        }
        let original = model.notes
        model.setTempoEditing(true)
        model.currentTime = 13
        model.setTempoBPM(125)
        XCTAssertEqual(model.tempoMap.settings(at: 9).bpm, 125)
        undo.beginUndoGrouping()
        model.setTempoEditing(false)
        undo.endUndoGrouping()

        XCTAssertEqual(model.indicatedTempo, 90)
        XCTAssertEqual(model.tempoBPM, 100)
        XCTAssertEqual(model.notes[0].tempoTimeSignaturePayload?.bpm, 125)
        XCTAssertEqual(model.notes.dropFirst(), original.dropFirst())
        model.undoLastEdit()
        XCTAssertEqual(model.notes, original)
        model.redoLastEdit()
        model.currentTime = 4
        XCTAssertEqual(model.indicatedTempo, 125)

        let projectURL = directory.appendingPathComponent("tempo.jammlab")
        let saved = await model.saveProject(to: projectURL)
        XCTAssertTrue(saved)
        await model.openProject(at: projectURL)
        XCTAssertEqual(model.tempoBPM, 100)
        model.currentTime = 9
        XCTAssertEqual(model.indicatedTempo, 125)
        model.currentTime = 12
        XCTAssertEqual(model.indicatedTempo, 90)
    }

    @MainActor
    func testImportedAudioStartsCleanAndPersistedEditMarksProjectModified() throws {
        let audioURL = try temporaryAudioFile()
        defer { try? FileManager.default.removeItem(at: audioURL) }
        let viewModel = AudioPlayerViewModel(
            analyzer: MockAnalyzer(),
            peakformProvider: MockPeakformProvider(),
            playbackEngine: MockPlaybackEngine()
        )
        let media = ImportedAudioFile(url: audioURL, displayName: "loop.wav", duration: 0.5)

        try viewModel.loadImportedAudio(media)

        XCTAssertFalse(viewModel.isProjectModified)
        XCTAssertEqual(viewModel.windowTitle, "loop.wav - JammLab")

        viewModel.setMainTrackVolume(0.2)

        XCTAssertTrue(viewModel.isProjectModified)
        XCTAssertEqual(viewModel.windowTitle, "loop.wav [modified] - JammLab")
    }

    @MainActor
    func testUndoRedoLoopingUpdatesModifiedState() throws {
        let audioURL = try temporaryAudioFile()
        defer { try? FileManager.default.removeItem(at: audioURL) }
        let undoManager = UndoManager()
        let viewModel = AudioPlayerViewModel(
            analyzer: MockAnalyzer(),
            peakformProvider: MockPeakformProvider(),
            playbackEngine: MockPlaybackEngine()
        )
        let media = ImportedAudioFile(url: audioURL, displayName: "loop.wav", duration: 0.5)
        try viewModel.loadImportedAudio(media)
        viewModel.undoManager = undoManager

        viewModel.setLooping(true)

        XCTAssertTrue(viewModel.isLooping)
        XCTAssertTrue(viewModel.isProjectModified)

        viewModel.undoLastEdit()

        XCTAssertFalse(viewModel.isLooping)
        XCTAssertFalse(viewModel.isProjectModified)

        viewModel.redoLastEdit()

        XCTAssertTrue(viewModel.isLooping)
        XCTAssertTrue(viewModel.isProjectModified)
    }

    @MainActor
    func testTimeSignatureChangeUpdatesClickSettingsModifiedStateAndUndo() throws {
        let audioURL = try temporaryAudioFile()
        defer { try? FileManager.default.removeItem(at: audioURL) }
        let undoManager = UndoManager()
        let engine = MockPlaybackEngine()
        let viewModel = AudioPlayerViewModel(
            analyzer: MockAnalyzer(),
            peakformProvider: MockPeakformProvider(),
            playbackEngine: engine
        )
        let media = ImportedAudioFile(url: audioURL, displayName: "meter.wav", duration: 2)
        try viewModel.loadImportedAudio(media)
        viewModel.undoManager = undoManager

        viewModel.setTimeSignature(beatsPerBar: 3, beatUnit: 4)

        XCTAssertEqual(viewModel.beatGridSettings.timeSignature, TimeSignature(beatsPerBar: 3, beatUnit: 4))
        XCTAssertEqual(engine.clickSettings.timeSignature, TimeSignature(beatsPerBar: 3, beatUnit: 4))
        XCTAssertTrue(viewModel.isProjectModified)

        viewModel.undoLastEdit()

        XCTAssertEqual(viewModel.beatGridSettings.timeSignature, .fourFour)
        XCTAssertEqual(engine.clickSettings.timeSignature, .fourFour)
        XCTAssertFalse(viewModel.isProjectModified)

        viewModel.redoLastEdit()

        XCTAssertEqual(viewModel.beatGridSettings.timeSignature, TimeSignature(beatsPerBar: 3, beatUnit: 4))
        XCTAssertTrue(viewModel.isProjectModified)
    }

    @MainActor
    func testTempoDragCommitsOnceAndRoundTripPreservesRedo() {
        let engine = MockPlaybackEngine()
        let model = AudioPlayerViewModel(playbackEngine: engine)
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.setTempoBPM(60)
        model.markProjectClean()
        model.undoManager = undo

        for target in [120.0, 100.0] {
            model.setTempoEditing(true)
            model.setTempoBPM(90)
            XCTAssertEqual(model.beatGridSettings.bpm, 90)
            XCTAssertEqual(engine.clickSettings.bpm, 90)
            model.setTempoBPM(target)
            undo.beginUndoGrouping()
            model.setTempoEditing(false)
            undo.endUndoGrouping()
        }
        model.undoLastEdit()
        XCTAssertEqual(model.tempoBPM, 120)
        model.undoLastEdit()
        XCTAssertEqual(model.tempoBPM, 60)
        XCTAssertFalse(undo.canUndo)

        let original = model.editableState
        model.setTempoEditing(true)
        model.setTempoBPM(90)
        model.setTempoBPM(60)
        model.setTempoEditing(false)
        XCTAssertEqual(model.editableState, original)
        XCTAssertFalse(model.isProjectModified)
        model.redoLastEdit()
        XCTAssertEqual(model.tempoBPM, 120)
        model.redoLastEdit()
        XCTAssertEqual(model.tempoBPM, 100)
    }

    @MainActor
    func testTempoChangeKeepsBeatGridInSyncAcrossUndoAndRedo() throws {
        let audioURL = try temporaryAudioFile(duration: 2)
        defer { try? FileManager.default.removeItem(at: audioURL) }
        let undoManager = UndoManager()
        let viewModel = AudioPlayerViewModel(
            analyzer: MockAnalyzer(),
            peakformProvider: MockPeakformProvider(),
            playbackEngine: MockPlaybackEngine()
        )
        try viewModel.loadImportedAudio(
            ImportedAudioFile(url: audioURL, displayName: "tempo.wav", duration: 2)
        )
        viewModel.undoManager = undoManager

        viewModel.setTempoBPM(137.5)

        XCTAssertEqual(try XCTUnwrap(viewModel.tempoBPM), 137.5, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(viewModel.beatGridSettings.bpm), 137.5, accuracy: 0.0001)

        viewModel.undoLastEdit()

        XCTAssertEqual(try XCTUnwrap(viewModel.tempoBPM), AppDefaults.defaultTempoBPM, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(viewModel.beatGridSettings.bpm), AppDefaults.defaultTempoBPM, accuracy: 0.0001)

        viewModel.redoLastEdit()

        XCTAssertEqual(try XCTUnwrap(viewModel.tempoBPM), 137.5, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(viewModel.beatGridSettings.bpm), 137.5, accuracy: 0.0001)
    }

    @MainActor
    func testProjectEditableStateRestoreAppliesEngineBackedSettings() {
        let engine = MockPlaybackEngine()
        engine.isLoaded = true
        let viewModel = AudioPlayerViewModel(playbackEngine: engine)
        let noteID = TimecodedNote.ID()
        let regionID = TimecodedNote.ID()
        let notes = [
            TimecodedNote(id: noteID, time: 1, title: "Marker A"),
            TimecodedNote(id: regionID, kind: .region, time: 2, duration: 3, title: "Region A", color: .regionGreen)
        ]
        var mix = StemMixState()
        mix.update(.vocals) {
            $0.volume = 0.2
            $0.isMuted = true
        }
        let beatGrid = BeatGridSettings(bpm: 140, firstBeatTime: 0.5, timeSignature: .fourFour)
        let state = ProjectEditableState(
            notes: notes,
            selectedRegionID: regionID,
            activeLoopRegionID: regionID,
            loopRegion: LoopRegion(start: 2, end: 5),
            isLooping: true,
            tempoBPM: 140,
            beatGridSettings: beatGrid,
            playbackRate: 0.5,
            pitchShiftSemitones: -3,
            mainTrackVolume: 0.4,
            stemMixState: mix,
            playbackMode: .original,
            isClickEnabled: true,
            clickVolume: 0.25,
            isSnapEnabled: true
        )

        viewModel.restoreEditableState(state)

        XCTAssertEqual(viewModel.notes.count, 2)
        XCTAssertEqual(viewModel.selectedRegionID, regionID)
        XCTAssertEqual(viewModel.activeLoopRegionID, regionID)
        XCTAssertTrue(viewModel.isLooping)
        XCTAssertEqual(viewModel.playbackRate, 0.5, accuracy: 0.0001)
        XCTAssertEqual(viewModel.pitchShiftSemitones, -3, accuracy: 0.0001)
        XCTAssertEqual(viewModel.mainTrackVolume, 0.4, accuracy: 0.0001)
        XCTAssertEqual(viewModel.clickVolume, 0.25, accuracy: 0.0001)
        XCTAssertTrue(viewModel.isClickEnabled)
        XCTAssertTrue(viewModel.isSnapEnabled)
        XCTAssertEqual(engine.playbackRate, 0.5, accuracy: 0.0001)
        XCTAssertEqual(engine.pitchShiftSemitones, -3, accuracy: 0.0001)
        XCTAssertEqual(engine.mainVolume, 0.4, accuracy: 0.0001)
        XCTAssertEqual(engine.clickVolume, 0.25, accuracy: 0.0001)
        XCTAssertTrue(engine.clickEnabled)
        XCTAssertEqual(try XCTUnwrap(engine.clickSettings.bpm), 140, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(viewModel.tempoBPM), 140, accuracy: 0.0001)
        XCTAssertEqual(viewModel.tempoBPM, viewModel.beatGridSettings.bpm)
        XCTAssertTrue(viewModel.stemMixState.item(for: .vocals).isMuted)
    }

    @MainActor
    func testUndoRestoresStemMuteAndRedoReappliesIt() {
        let undoManager = UndoManager()
        let viewModel = AudioPlayerViewModel(playbackEngine: MockPlaybackEngine())
        viewModel.undoManager = undoManager

        viewModel.toggleStemMute(.vocals)

        XCTAssertTrue(viewModel.stemMixState.item(for: .vocals).isMuted)
        XCTAssertTrue(viewModel.canUndo)

        viewModel.undoLastEdit()

        XCTAssertFalse(viewModel.stemMixState.item(for: .vocals).isMuted)
        XCTAssertTrue(viewModel.canRedo)

        viewModel.redoLastEdit()

        XCTAssertTrue(viewModel.stemMixState.item(for: .vocals).isMuted)
    }

}
