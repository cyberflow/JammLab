import XCTest
@testable import JammLab

final class StructureRhythmTests: XCTestCase {
    func testImporterPreservesRhythmAndUsesDownbeatInsteadOfFirstBeat() throws {
        let result = try StructureAnalysisResultImporter().importResult(data(), audioDuration: 10)
        let rhythm = try XCTUnwrap(result.state.detectedRhythm)
        XCTAssertEqual(rhythm.beats?.first, 0.2)
        XCTAssertEqual(rhythm.gridSettings(replacing: BeatGridSettings(bpm: 80), duration: 10)?.firstBeatTime, 1.2)
        let restored = try JSONDecoder().decode(MusicStructureState.self, from: JSONEncoder().encode(result.state))
        XCTAssertEqual(restored, result.state)
    }

    func testInvalidRhythmIsRejectedAndMissingRhythmRemainsCompatible() throws {
        for rhythm: [String: Any] in [
            ["bpm": -1], ["beats": [1, 0]], ["downbeats": [1, 1]],
            ["downbeats": [11]], ["beats": [-0.1]], ["bpm": "fast"]
        ] {
            XCTAssertThrowsError(try StructureAnalysisResultImporter().importResult(data(rhythm), audioDuration: 10))
        }
        let old = try StructureAnalysisResultImporter().importResult(structureResultData(), audioDuration: 10)
        XCTAssertNil(old.state.detectedRhythm)
        let grid = BeatGridSettings(bpm: 120)
        XCTAssertNil(try JSONDecoder().decode(BeatGridSettings.self, from: JSONEncoder().encode(grid)).rhythmSource)
        var future = grid
        future.rhythmSource = BeatGridRhythmSource(rawValue: "future-provider")
        XCTAssertEqual(try JSONDecoder().decode(BeatGridSettings.self, from: JSONEncoder().encode(future)), future)
    }

    func testPartialRhythmAndUnsupportedConvertedBPMDoNotCreateGrid() throws {
        let current = BeatGridSettings(bpm: 80)
        for rhythm in [StructureRhythm(bpm: 120, beats: [0.2], downbeats: []),
                       StructureRhythm(bpm: nil, beats: nil, downbeats: [1]),
                       StructureRhythm(bpm: 1000, beats: nil, downbeats: [1])] {
            XCTAssertNil(rhythm.gridSettings(replacing: current, duration: 10))
        }
        let eighths = BeatGridSettings(bpm: 80, timeSignature: TimeSignature(beatsPerBar: 6, beatUnit: 8))
        let converted = try XCTUnwrap(StructureRhythm(bpm: 120, downbeats: [1.2]).gridSettings(replacing: eighths, duration: 10))
        XCTAssertEqual(converted.bpm, 60)
        XCTAssertEqual(converted.beatDuration, 0.5)
        XCTAssertEqual(converted.timeSignature, eighths.timeSignature)
    }

    @MainActor
    func testAutomaticGridAppliesAndMetronomeUsesSameSettings() async throws {
        let (vm, audio, player) = try makeVM { _ in XCTFail("automatic grid should not prompt"); return false }
        defer { try? FileManager.default.removeItem(at: audio) }
        _ = try await vm.importMusicStructure(from: data())
        XCTAssertEqual(vm.tempoBPM, 120)
        XCTAssertEqual(vm.beatGridSettings.firstBeatTime, 1.2)
        XCTAssertEqual(vm.beatGridSettings.automaticFirstBeatTime, 1.2)
        XCTAssertEqual(vm.beatGridSettings.rhythmSource, .structureAnalysis)
        XCTAssertEqual(player.clickSettings, vm.beatGridSettings)
        XCTAssertEqual(player.tempoMap, vm.tempoMap)
        XCTAssertFalse(vm.shouldAcceptAnalyzedTempo)
        XCTAssertTrue(vm.structureRhythmSummary?.contains("matches") == true)
    }

    @MainActor
    func testKeepImportsStructureWithoutChangingManualGridOrMarkers() async throws {
        var prompts = 0
        let (vm, audio, _) = try makeVM { detail in
            prompts += 1
            XCTAssertTrue(detail.contains("removes all 1"))
            return false
        }
        defer { try? FileManager.default.removeItem(at: audio) }
        vm.setTempoBPM(80)
        vm.addTempoTimeSignatureMarker(at: 4, bpm: 90, beatsPerBar: 3)
        let before = vm.beatGridSettings
        let markers = vm.notes
        _ = try await vm.importMusicStructure(from: data())
        XCTAssertEqual(prompts, 1)
        XCTAssertEqual(vm.beatGridSettings, before)
        XCTAssertTrue(vm.notes.contains(markers[0]))
        XCTAssertNotNil(vm.musicStructureState?.detectedRhythm)
        XCTAssertNotNil(vm.musicStructureState?.automaticStructure)
        XCTAssertTrue(vm.structureRhythmSummary?.contains("differs") == true)
    }

    @MainActor
    func testApplyAndMarkerRemovalAreOneUndoAndPersistTogether() async throws {
        let (vm, audio, _) = try makeVM { _ in true }
        let folder = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: audio); try? FileManager.default.removeItem(at: folder) }
        await vm.waveformTask?.value
        vm.setTempoBPM(80)
        vm.addTempoTimeSignatureMarker(at: 4, bpm: 90, beatsPerBar: 3)
        let before = vm.editableState
        let undo = UndoManager()
        undo.groupsByEvent = false
        vm.undoManager = undo
        undo.beginUndoGrouping()
        _ = try await vm.importMusicStructure(from: data())
        undo.endUndoGrouping()
        let after = vm.editableState
        XCTAssertFalse(vm.notes.contains(where: \.isTempoTimeSignatureMarker))
        XCTAssertEqual(vm.tempoBPM, 120)
        vm.undoLastEdit()
        XCTAssertEqual(vm.editableState, before)
        vm.redoLastEdit()
        XCTAssertEqual(vm.editableState, after)
        let projectURL = folder.appendingPathComponent("rhythm.jammlab")
        let saved = await vm.saveProject(to: projectURL)
        XCTAssertTrue(saved, vm.errorMessage ?? "")
        let project = try ProjectDocumentService().load(from: projectURL)
        XCTAssertEqual(project.musicStructureState?.detectedRhythm, vm.musicStructureState?.detectedRhythm)
        XCTAssertEqual(project.beatGridSettings?.rhythmSource, .structureAnalysis)
        await vm.openProject(at: projectURL)
        XCTAssertEqual(vm.beatGridSettings.firstBeatTime, 1.2)
        XCTAssertEqual(vm.tempoBPM, 120)
    }

    @MainActor
    func testManualChangeDuringHashRequiresDecision() async throws {
        var prompts = 0
        let (vm, audio, _) = try makeVM { _ in prompts += 1; return false }
        defer { try? FileManager.default.removeItem(at: audio) }
        let digest = try await StructureAudioIdentity.fingerprint(of: audio)
        _ = try await vm.importMusicStructure(from: data(), fingerprint: { _ in
            vm.setTempoBPM(90)
            return digest
        })
        XCTAssertEqual(prompts, 1)
        XCTAssertEqual(vm.tempoBPM, 90)
    }

    @MainActor
    func testUnknownAndPreviousStructureSourcesRequireConfirmation() async throws {
        for source in [nil, BeatGridRhythmSource.structureAnalysis, BeatGridRhythmSource(rawValue: "future")] {
            var prompts = 0
            let (vm, audio, _) = try makeVM { _ in prompts += 1; return false }
            defer { try? FileManager.default.removeItem(at: audio) }
            vm.beatGridSettings.rhythmSource = source
            _ = try await vm.importMusicStructure(from: data())
            XCTAssertEqual(prompts, 1)
            XCTAssertNotEqual(vm.beatGridSettings.firstBeatTime, 1.2)
        }
    }

    @MainActor
    func testLaterApplyRejectsStaleStructureDuringConfirmation() async throws {
        weak var target: AudioPlayerViewModel?
        let (vm, audio, _) = try makeVM { _ in target?.musicStructureState = nil; return true }
        target = vm
        defer { try? FileManager.default.removeItem(at: audio) }
        _ = try await vm.importMusicStructure(from: data())
        vm.setTempoBPM(80)
        vm.applyDetectedStructureRhythm()
        XCTAssertEqual(vm.tempoBPM, 80)
        XCTAssertTrue(vm.errorMessage?.contains("changed during confirmation") == true)
    }

    @MainActor
    func testLateApproximateResultCannotOverwriteApplyKeepOrMarkerAction() async throws {
        for action in ["apply", "keep", "marker", "delete-marker", "move-marker", "edit-marker"] {
            let ready = expectation(description: "analyzer started")
            let analyzer = SuspendedRhythmAnalyzer { ready.fulfill() }
            let audio = try temporaryAudioFile(duration: 10)
            defer { try? FileManager.default.removeItem(at: audio) }
            let vm = AudioPlayerViewModel(analyzer: analyzer, confirmStructureRhythmReplacement: { _ in false },
                playbackEngine: MockPlaybackEngine(), recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()), isSandboxed: { false })
            let file = ImportedAudioFile(url: audio, displayName: "test", duration: 10)
            try vm.loadImportedAudio(file)
            await fulfillment(of: [ready], timeout: 2)
            if action == "keep" { vm.setTempoBPM(80) }
            if action == "marker" {
                vm.addTempoTimeSignatureMarker(at: 4, bpm: 90, beatsPerBar: 3)
            } else if action.hasSuffix("-marker") {
                // A fixture marker does not itself call markBeatGridManual; the
                // tested edit/move/delete must establish priority on its own.
                let marker = TimecodedNote(time: 4, title: "tempo", metadata: TempoTimeSignatureMarkerPayload(bpm: 90).metadata)
                vm.notes.append(marker)
                switch action {
                case "delete-marker": vm.deleteNote(id: marker.id)
                case "move-marker": vm.updateMarkerTime(id: marker.id, time: 5)
                default: vm.updateTempoTimeSignatureMarker(id: marker.id, bpm: 100, beatsPerBar: 3)
                }
                XCTAssertEqual(vm.beatGridSettings.rhythmSource, .manual)
                XCTAssertFalse(vm.shouldAcceptAnalyzedTempo)
            } else { _ = try await vm.importMusicStructure(from: data()) }
            let expected = vm.beatGridSettings
            await analyzer.finish()
            await vm.analysisTask?.value
            XCTAssertEqual(vm.beatGridSettings, expected)
        }
    }

    @MainActor
    func testLaterApplyPreservesEditedSectionsAndSupportsUndoAndNoOp() async throws {
        var accept = false
        let (vm, audio, _) = try makeVM { _ in accept }
        defer { try? FileManager.default.removeItem(at: audio) }
        vm.setTempoBPM(80)
        _ = try await vm.importMusicStructure(from: data())
        vm.updateNoteTitle(id: try XCTUnwrap(vm.regionNotes.first?.id), title: "My section")
        vm.addTempoTimeSignatureMarker(at: 4, bpm: 90, beatsPerBar: 3)
        let before = vm.editableState
        let undo = UndoManager()
        undo.groupsByEvent = false
        vm.undoManager = undo
        accept = true
        undo.beginUndoGrouping()
        vm.applyDetectedStructureRhythm()
        undo.endUndoGrouping()
        XCTAssertEqual(vm.tempoBPM, 120)
        XCTAssertFalse(vm.notes.contains(where: \.isTempoTimeSignatureMarker))
        XCTAssertEqual(vm.musicStructureState, before.musicStructureState)
        XCTAssertEqual(vm.regionNotes, before.notes.filter(\.isRegion))
        vm.undoLastEdit()
        XCTAssertEqual(vm.editableState, before)
        vm.redoLastEdit()
        undo.removeAllActions()
        vm.markProjectClean()
        vm.applyDetectedStructureRhythm()
        XCTAssertFalse(undo.canUndo)
        XCTAssertFalse(vm.isProjectModified)
    }

    @MainActor
    func testIncompleteRhythmImportsWithoutChangingGrid() async throws {
        let (vm, audio, _) = try makeVM { _ in XCTFail("incomplete rhythm must not prompt"); return true }
        defer { try? FileManager.default.removeItem(at: audio) }
        await vm.analysisTask?.value
        let original = vm.beatGridSettings
        _ = try await vm.importMusicStructure(from: data(["bpm": 120, "beats": [0.2, 0.7]]))
        XCTAssertEqual(vm.beatGridSettings, original)
        XCTAssertNotNil(vm.musicStructureState)
        XCTAssertFalse(vm.canApplyStructureRhythm)
        XCTAssertTrue(vm.structureRhythmSummary?.contains("unavailable") == true)
    }

    @MainActor
    func testGridChangeDuringConfirmationDoesNotPartiallyImport() async throws {
        weak var target: AudioPlayerViewModel?
        let (vm, audio, _) = try makeVM { _ in target?.setTempoBPM(91); return true }
        target = vm
        defer { try? FileManager.default.removeItem(at: audio) }
        vm.setTempoBPM(80)
        do { _ = try await vm.importMusicStructure(from: data()); XCTFail("stale confirmation applied") }
        catch { XCTAssertEqual(error as? StructureAnalysisImportError, .rhythmDecisionStale) }
        XCTAssertEqual(vm.tempoBPM, 91)
        XCTAssertNil(vm.musicStructureState)
        XCTAssertTrue(vm.regionNotes.isEmpty)
    }

    @MainActor
    private func makeVM(confirm: @escaping @MainActor (String) -> Bool) throws -> (AudioPlayerViewModel, URL, MockPlaybackEngine) {
        let audio = try temporaryAudioFile(duration: 10)
        let player = MockPlaybackEngine()
        let vm = AudioPlayerViewModel(analyzer: MockAnalyzer(), confirmStructureRhythmReplacement: confirm, playbackEngine: player,
            recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()), isSandboxed: { false })
        try vm.loadImportedAudio(ImportedAudioFile(url: audio, displayName: "test", duration: 10))
        return (vm, audio, player)
    }

    private func data(_ rhythm: [String: Any] = ["bpm": 120, "beats": [0.2, 0.7, 1.2], "downbeats": [1.2, 3.2]]) throws -> Data {
        var value = try XCTUnwrap(JSONSerialization.jsonObject(with: structureResultData()) as? [String: Any])
        value["rhythm"] = rhythm
        return try JSONSerialization.data(withJSONObject: value)
    }
}

private actor SuspendedRhythmAnalyzer: AudioAnalyzing {
    let ready: @Sendable () -> Void
    var continuation: CheckedContinuation<AnalysisResult, Never>?
    init(ready: @escaping @Sendable () -> Void) { self.ready = ready }
    func analyze(url: URL, includesTempo: Bool, includesKey: Bool) async throws -> AnalysisResult {
        await withCheckedContinuation { continuation = $0; ready() }
    }
    func finish() { continuation?.resume(returning: AnalysisResult(bpm: 77, keyName: nil, keyConfidence: 0)); continuation = nil }
}
