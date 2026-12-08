import XCTest
@testable import JammLab

final class ViewModelMusicStructureTests: XCTestCase {
    @MainActor
    func testImportKeepsRhythmAndMarksDirtyThenReplacementClears() async throws {
        let url = try temporaryAudioFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let vm = AudioPlayerViewModel(analyzer: MockAnalyzer(), playbackEngine: MockPlaybackEngine(), recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()), isSandboxed: { false })
        try vm.loadImportedAudio(ImportedAudioFile(url: url, displayName: "test.wav", duration: 0.5))
        vm.markProjectClean()
        let grid = vm.beatGridSettings
        let bpm = vm.tempoBPM
        let digest = try await StructureAudioIdentity.fingerprint(of: url)
        let result = try await vm.importMusicStructure(from: structureResultData(duration: 0.5, fingerprint: digest))
        XCTAssertEqual(result.identityVerification, .verified)
        XCTAssertTrue(vm.isProjectModified)
        XCTAssertEqual(vm.beatGridSettings, grid)
        XCTAssertEqual(vm.tempoBPM, bpm)
        try vm.loadImportedAudio(ImportedAudioFile(url: url, displayName: "same.wav", duration: 0.5))
        XCTAssertNil(vm.musicStructureState)
        XCTAssertNil(vm.structureIdentityVerification)
    }

    @MainActor
    func testSameFileReplacementInvalidatesSuspendedImport() async throws {
        let url = try temporaryAudioFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let vm = AudioPlayerViewModel(analyzer: MockAnalyzer(), playbackEngine: MockPlaybackEngine(), recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()), isSandboxed: { false })
        let file = ImportedAudioFile(url: url, displayName: "test.wav", duration: 0.5)
        try vm.loadImportedAudio(file)
        let started = expectation(description: "hash started")
        var continuation: CheckedContinuation<String, Never>?
        let data = try structureResultData(duration: 0.5)
        let pending = Task { @MainActor in
            try await vm.importMusicStructure(from: data, fingerprint: { _ in
                await withCheckedContinuation { continuation = $0; started.fulfill() }
            })
        }
        await fulfillment(of: [started], timeout: 2)
        try vm.loadImportedAudio(file)
        continuation?.resume(returning: "sha256:" + String(repeating: "a", count: 64))
        do { _ = try await pending.value; XCTFail("stale import applied") }
        catch { XCTAssertEqual(error as? StructureAnalysisImportError, .staleOperation) }
        XCTAssertNil(vm.musicStructureState)
    }

    @MainActor
    func testProjectOpenVerifiesAudioAndFailurePreservesPreviousStructure() async throws {
        let url = try temporaryAudioFile()
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: directory) }
        let service = ProjectDocumentService()
        let vm = AudioPlayerViewModel(analyzer: MockAnalyzer(), playbackEngine: MockPlaybackEngine(), projectService: service, recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()), isSandboxed: { false })
        let digest = try await StructureAudioIdentity.fingerprint(of: url)
        let state = try StructureAnalysisResultImporter().importResult(structureResultData(duration: 0.5, fingerprint: digest), audioDuration: 0.5, audioFingerprint: digest).state
        var project = JammLabProject(audioBookmarkData: try service.bookmarkData(for: url), audioDisplayName: "test.wav", audioDuration: 0.5, notes: [], loopStart: 0, loopEnd: 0.5, playbackRate: 1, pitchShiftSemitones: 0, tempoBPM: 120, musicStructureState: state)
        let projectURL = directory.appendingPathComponent("structure.jammlab")
        try service.save(project, to: projectURL)
        await vm.openProject(at: projectURL)
        XCTAssertEqual(vm.musicStructureState, state, vm.errorMessage ?? "no error")
        XCTAssertEqual(vm.structureIdentityVerification, .verified)
        project.musicStructureState?.audio.fingerprint = "sha256:" + String(repeating: "b", count: 64)
        try service.save(project, to: projectURL)
        await vm.openProject(at: projectURL)
        XCTAssertEqual(vm.musicStructureState, state, vm.errorMessage ?? "no error")
        XCTAssertTrue(vm.errorMessage?.contains("different audio") == true)
        vm.newProject()
        XCTAssertNil(vm.musicStructureState)
    }

    @MainActor
    func testViewModelSaveRoundTripPreservesBothStructuresAndUnverifiedProvenance() async throws {
        let url = try temporaryAudioFile()
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: directory) }
        let service = ProjectDocumentService()
        let vm = AudioPlayerViewModel(analyzer: MockAnalyzer(), playbackEngine: MockPlaybackEngine(), projectService: service, recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()), isSandboxed: { false })
        try vm.loadImportedAudio(ImportedAudioFile(url: url, displayName: "test.wav", duration: 0.5))
        let imported = try await vm.importMusicStructure(from: structureResultData(duration: 0.5))
        XCTAssertEqual(imported.identityVerification, .unverified)
        XCTAssertNil(imported.state.analysisMetadata?.audioFingerprint)
        let group = StructuralGroup(label: "A")
        var edited = try XCTUnwrap(imported.state.automaticStructure)
        edited.sections[0].structuralGroupID = group.id
        edited.sections[0].customName = "Edited verse"
        edited.structuralGroups = [group]
        vm.musicStructureState?.editedStructure = edited
        let expected = vm.musicStructureState
        let grid = vm.beatGridSettings
        let bpm = vm.tempoBPM
        let destination = directory.appendingPathComponent("saved.jammlab")
        let saved = await vm.saveProject(to: destination)
        XCTAssertTrue(saved, vm.errorMessage ?? "save failed")
        XCTAssertFalse(vm.isProjectModified)
        XCTAssertEqual(try service.load(from: destination).musicStructureState, expected)
        await vm.openProject(at: destination)
        XCTAssertEqual(vm.musicStructureState, expected, vm.errorMessage ?? "open failed")
        XCTAssertEqual(vm.structureIdentityVerification, .unverified)
        XCTAssertEqual(vm.beatGridSettings, grid)
        XCTAssertEqual(vm.tempoBPM, bpm)
        XCTAssertFalse(vm.isProjectModified)
        XCTAssertEqual(vm.musicStructureState?.effectiveStructure, edited)
    }

    @MainActor
    func testLatestRequestedImportWinsWhenHashingCompletesInReverseOrder() async throws {
        let url = try temporaryAudioFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let vm = AudioPlayerViewModel(analyzer: MockAnalyzer(), playbackEngine: MockPlaybackEngine(), recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()), isSandboxed: { false })
        try vm.loadImportedAudio(ImportedAudioFile(url: url, displayName: "test.wav", duration: 0.5))
        let started = expectation(description: "first hash started")
        var continuation: CheckedContinuation<String, Never>?
        let data = try structureResultData(duration: 0.5)
        let first = Task { @MainActor in
            try await vm.importMusicStructure(from: data, fingerprint: { _ in
                await withCheckedContinuation { continuation = $0; started.fulfill() }
            })
        }
        await fulfillment(of: [started], timeout: 2)
        let second = try await vm.importMusicStructure(from: data)
        continuation?.resume(returning: "sha256:" + String(repeating: "a", count: 64))
        do { _ = try await first.value; XCTFail("older request applied") }
        catch { XCTAssertEqual(error as? StructureAnalysisImportError, .staleOperation) }
        XCTAssertEqual(vm.musicStructureState, second.state)
    }

    @MainActor
    func testEditedStructureBlocksAutomaticReplacement() async throws {
        let url = try temporaryAudioFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let vm = AudioPlayerViewModel(analyzer: MockAnalyzer(), playbackEngine: MockPlaybackEngine(), recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()), isSandboxed: { false })
        try vm.loadImportedAudio(ImportedAudioFile(url: url, displayName: "test.wav", duration: 0.5))
        vm.musicStructureState = MusicStructureState(audio: StructureAudioReference(duration: 0.5), editedStructure: MusicStructure())
        do { _ = try await vm.importMusicStructure(from: structureResultData(duration: 0.5)); XCTFail("edited structure replaced") }
        catch { XCTAssertEqual(error as? StructureAnalysisImportError, .editedStructureExists) }
    }
}
