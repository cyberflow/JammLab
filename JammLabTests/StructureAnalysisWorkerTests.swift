import XCTest
import AVFoundation
@testable import JammLab

final class StructureAnalysisWorkerTests: XCTestCase {
    func testMissingHelperIsActionable() async throws {
        let root = temporaryDirectory()
        let service = StructureAnalysisService(executableURL: root.appendingPathComponent("missing"), storageRoot: root)
        do { _ = try await service.analyze(audioURL: root.appendingPathComponent("audio.wav"), stems: nil, progress: { _ in }); XCTFail("missing worker accepted") }
        catch { XCTAssertTrue(error.localizedDescription.contains("bundled music structure worker")) }
    }

    func testNonzeroWorkerExitDoesNotPublishResultsAndCleansStaging() async throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = try temporaryFile(in: try makeDirectory(root), name: "worker", contents: "#!/bin/sh\necho failure >&2\nexit 3\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
        let audio = root.appendingPathComponent("audio.wav")
        try Data("audio".utf8).write(to: audio)
        let service = StructureAnalysisService(executableURL: URL(fileURLWithPath: "/bin/sh"), storageRoot: root, executableArguments: [helper.path])
        do { _ = try await service.analyze(audioURL: audio, stems: nil, progress: { _ in }); XCTFail("failed worker accepted") }
        catch { XCTAssertTrue(error.localizedDescription.contains("failure"), error.localizedDescription) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("StructureJobs/v2").path), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("StructureResults").path))
    }

    func testCancellationReapsOwnedWorkerAndCleansJob() async throws {
        let root = try makeDirectory(temporaryDirectory())
        defer { try? FileManager.default.removeItem(at: root) }
        // exec avoids a grandchild; cancellation must terminate exactly this owned worker.
        let helper = try temporaryFile(in: root, name: "worker", contents: "#!/bin/sh\njob=\"$2\"\nid=\"${job##*/}\"\necho '{\"protocolVersion\":2,\"jobID\":\"'\"$id\"'\",\"phase\":\"processing\",\"message\":\"running\"}' > \"$job/status.json\"\nexec /bin/sleep 60\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
        let audio = root.appendingPathComponent("audio.wav")
        try Data("audio".utf8).write(to: audio)
        let service = StructureAnalysisService(executableURL: URL(fileURLWithPath: "/bin/sh"), storageRoot: root, executableArguments: [helper.path])
        let ready = expectation(description: "worker running")
        let task = Task { try await service.analyze(audioURL: audio, stems: nil, progress: { if $0 == "running" { ready.fulfill() } }) }
        await fulfillment(of: [ready], timeout: 2)
        task.cancel()
        do { _ = try await task.value; XCTFail("cancelled worker completed") }
        catch { XCTAssertTrue(error is CancellationError, error.localizedDescription) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("StructureJobs/v2").path), [])
    }

    func testBundledWorkerInSignedAppSandbox() async throws {
        guard ProcessInfo.processInfo.environment["MUSIC_STRUCTURE_BUNDLED_SMOKE"] == "1" else {
            throw XCTSkip("Opt-in bundled ML inference: MUSIC_STRUCTURE_BUNDLED_SMOKE=1")
        }
        let root = try makeDirectory(temporaryDirectory())
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("audio.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        do {
            let audio = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100 * 20))
            buffer.frameLength = buffer.frameCapacity
            let samples = try XCTUnwrap(buffer.floatChannelData?[0])
            for frame in 0..<Int(buffer.frameLength) { samples[frame] = 0.1 * sin(Float(frame) * 2 * .pi * 220 / 44_100) }
            try audio.write(from: buffer)
        }
        let output = try await StructureAnalysisService(storageRoot: root).analyze(audioURL: url, stems: nil, progress: { _ in })
        let digest = try await StructureAudioIdentity.fingerprint(of: url)
        let imported = try StructureAnalysisResultImporter().importResult(output.resultData, audioDuration: 20, audioFingerprint: digest)
        XCTAssertFalse(try XCTUnwrap(imported.state.automaticStructure).sections.isEmpty)
        XCTAssertEqual(imported.identityVerification, .verified)
        XCTAssertNotNil(imported.state.analysisMetadata?.grouping)
        XCTAssertFalse(try XCTUnwrap(imported.state.automaticStructure).structuralGroups.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.artifactDirectory.appendingPathComponent("embeddings.npy").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.artifactDirectory.appendingPathComponent("metrics.json").path))
    }

    @MainActor
    func testAnalysisCreatesRegionsAndPersistsArtifactsAcrossSaveAs() async throws {
        let audio = try temporaryAudioFile()
        let root = try makeDirectory(temporaryDirectory())
        defer { try? FileManager.default.removeItem(at: audio); try? FileManager.default.removeItem(at: root) }
        let bundle = try makeDirectory(root.appendingPathComponent("worker-output"))
        let hash = try await StructureAudioIdentity.fingerprint(of: audio)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: structureResultData(duration: 0.5, fingerprint: hash)) as? [String: Any])
        json["artifacts"] = ["raw_result": "raw_result.json", "metadata": "artifacts.json", "metrics": "metrics.json"]
        let data = try JSONSerialization.data(withJSONObject: json)
        for name in ["result.json", "raw_result.json", "artifacts.json", "metrics.json"] {
            try data.write(to: bundle.appendingPathComponent(name))
        }
        let worker = ImmediateStructureWorker(output: StructureAnalysisOutput(resultData: data, artifactDirectory: bundle))
        let vm = AudioPlayerViewModel(analyzer: MockAnalyzer(), structureAnalyzer: worker, playbackEngine: MockPlaybackEngine(),
                                      recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()), isSandboxed: { false })
        try vm.loadImportedAudio(ImportedAudioFile(url: audio, displayName: "test.wav", duration: 0.5))
        let grid = vm.beatGridSettings
        let bpm = vm.tempoBPM
        let undo = UndoManager()
        undo.groupsByEvent = false
        vm.undoManager = undo
        undo.beginUndoGrouping()
        vm.startMusicStructureAnalysis()
        await vm.structureAnalysisTask?.value
        undo.endUndoGrouping()
        XCTAssertNil(vm.errorMessage)
        XCTAssertFalse(vm.isAnalyzingStructure)
        let automatic = try XCTUnwrap(vm.musicStructureState?.automaticStructure)
        XCTAssertEqual(vm.notes.filter { $0.structureSectionID != nil }.count, automatic.sections.count)
        XCTAssertEqual(vm.beatGridSettings, grid)
        XCTAssertEqual(vm.tempoBPM, bpm)
        vm.undoLastEdit()
        XCTAssertNil(vm.musicStructureState)
        XCTAssertNil(vm.structureArtifactSourceDirectory)
        vm.redoLastEdit()
        XCTAssertEqual(vm.musicStructureState?.automaticStructure, automatic)
        XCTAssertEqual(vm.structureArtifactSourceDirectory, bundle)
        let beforeFailure = vm.musicStructureState
        let invalidDocument = try makeDirectory(root.appendingPathComponent("failed/song.jammlab"))
        let failedSave = await vm.saveProject(to: invalidDocument)
        XCTAssertFalse(failedSave)
        XCTAssertEqual(vm.musicStructureState, beforeFailure)
        XCTAssertEqual(vm.structureArtifactSourceDirectory, bundle)
        let copied = invalidDocument.deletingLastPathComponent().appendingPathComponent("analysis/structure/" + automatic.id.uuidString.lowercased() + "/result.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: copied.path), "failure must happen after copying artifacts")
        for folder in ["first", "save-as"] {
            if folder == "save-as" {
                undo.beginUndoGrouping()
                vm.updateNoteTitle(id: try XCTUnwrap(vm.notes.first?.id), title: "Edited")
                undo.endUndoGrouping()
            }
            let project = root.appendingPathComponent(folder).appendingPathComponent("song.jammlab")
            let saved = await vm.saveProject(to: project)
            XCTAssertTrue(saved, vm.errorMessage ?? "save failed")
            let state = try XCTUnwrap(ProjectDocumentService().load(from: project).musicStructureState)
            XCTAssertEqual(state.automaticStructure, automatic)
            let references = try XCTUnwrap(state.artifacts)
            XCTAssertNotNil(ProjectArtifactStore().structureArtifactURL(named: "raw_result.json", references: references, projectURL: project))
            if folder == "save-as" {
                vm.undoLastEdit()
                let expectedDirectory = project.deletingLastPathComponent().appendingPathComponent(ProjectArtifactStore.structureArtifactRelativeDirectory(for: automatic.id))
                XCTAssertEqual(vm.structureArtifactSourceDirectory?.standardizedFileURL, expectedDirectory.standardizedFileURL)
                XCTAssertNil(vm.musicStructureState?.editedStructure)
            }
        }
    }

    @MainActor
    func testLateWorkerCannotApplyAfterAudioReplacement() async throws {
        let audio = try temporaryAudioFile()
        let root = try makeDirectory(temporaryDirectory())
        defer { try? FileManager.default.removeItem(at: audio); try? FileManager.default.removeItem(at: root) }
        let started = expectation(description: "worker started")
        let worker = SuspendedStructureWorker(started: { started.fulfill() })
        let vm = AudioPlayerViewModel(analyzer: MockAnalyzer(), structureAnalyzer: worker,
                                      peakformProvider: MockPeakformProvider(), playbackEngine: MockPlaybackEngine(),
                                      recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()), isSandboxed: { false })
        let file = ImportedAudioFile(url: audio, displayName: "test.wav", duration: 0.5)
        try vm.loadImportedAudio(file)
        vm.startMusicStructureAnalysis()
        let pending = vm.structureAnalysisTask
        await fulfillment(of: [started], timeout: 2)
        vm.cancelMusicStructureAnalysis()
        XCTAssertTrue(vm.isAnalyzingStructure)
        XCTAssertFalse(vm.canAnalyzeMusicStructure)
        XCTAssertNotNil(vm.structureAnalysisTask)
        vm.startMusicStructureAnalysis()
        XCTAssertTrue(vm.structureAnalysisTask?.isCancelled == true)
        try vm.loadImportedAudio(file)
        await vm.analysisTask?.value
        await worker.finish(StructureAnalysisOutput(resultData: try structureResultData(duration: 0.5), artifactDirectory: root))
        await pending?.value
        XCTAssertNil(vm.musicStructureState)
        XCTAssertNil(vm.errorMessage)
        XCTAssertFalse(vm.isAnalyzingStructure)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    func testSuccessfulExitWithoutCompletionIsRejected() async throws {
        let root = try makeDirectory(temporaryDirectory())
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = try temporaryFile(in: root, name: "audio.wav", contents: "audio")
        let service = StructureAnalysisService(executableURL: URL(fileURLWithPath: "/usr/bin/true"), storageRoot: root)
        do { _ = try await service.analyze(audioURL: audio, stems: nil, progress: { _ in }); XCTFail("incomplete success accepted") }
        catch { XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("StructureResults").path)) }
    }

    func testArtifactSaveRejectsEscapingSymlinkBeforeWriting() throws {
        let root = try makeDirectory(temporaryDirectory())
        defer { try? FileManager.default.removeItem(at: root) }
        let projectRoot = try makeDirectory(root.appendingPathComponent("project"))
        let outside = try makeDirectory(root.appendingPathComponent("outside"))
        let source = try makeDirectory(root.appendingPathComponent("source"))
        try FileManager.default.createSymbolicLink(at: projectRoot.appendingPathComponent("analysis"), withDestinationURL: outside)
        var state = try StructureAnalysisResultImporter().importResult(structureResultData(), audioDuration: 10).state
        state.artifacts = StructureArtifactReferences(projectRelativeDirectory: "analysis", rawResult: "raw_result.json")
        XCTAssertNil(ProjectArtifactStore().structureArtifactDirectory(references: try XCTUnwrap(state.artifacts), projectURL: projectRoot.appendingPathComponent("song.jammlab")))
        XCTAssertThrowsError(try ProjectArtifactStore().persistStructureArtifacts(state, sourceDirectory: source,
                                                                                   projectURL: projectRoot.appendingPathComponent("song.jammlab")))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path), [])
    }

    @MainActor
    func testEditedStructurePreventsWorkerLaunch() async throws {
        let audio = try temporaryAudioFile()
        defer { try? FileManager.default.removeItem(at: audio) }
        let worker = SuspendedStructureWorker(started: { XCTFail("worker started for edited structure") })
        let vm = AudioPlayerViewModel(analyzer: MockAnalyzer(), structureAnalyzer: worker, playbackEngine: MockPlaybackEngine(),
                                      recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()), isSandboxed: { false })
        try vm.loadImportedAudio(ImportedAudioFile(url: audio, displayName: "test.wav", duration: 0.5))
        _ = try await vm.importMusicStructure(from: structureResultData(duration: 0.5))
        vm.musicStructureState?.editedStructure = MusicStructure(sections: [])
        let before = vm.musicStructureState
        vm.startMusicStructureAnalysis()
        XCTAssertNil(vm.structureAnalysisTask)
        XCTAssertEqual(vm.musicStructureState, before)
        XCTAssertTrue(vm.errorMessage?.contains("edited structure") == true)
    }

    func testStemsRequireMatchingSourceAndFourStemModel() async throws {
        let root = try makeDirectory(temporaryDirectory())
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = try temporaryFile(in: root, name: "source.wav", contents: "audio")
        let attributes = try FileManager.default.attributesOfItem(atPath: audio.path)
        let date = try XCTUnwrap(attributes[.modificationDate] as? Date)
        let stems = try [StemType.vocals, .drums, .bass, .other].map { type in
            StemFile(type: type, url: try temporaryFile(in: root, name: type.canonicalStemFilename, contents: "stem"), displayName: type.title)
        }
        let metadata = StemCacheMetadata(cacheKey: "test",
            sourceFingerprint: StemSourceFingerprint(path: audio.path, fileSize: 5, modificationTime: date.timeIntervalSince1970),
            backendIdentifier: "test", modelName: "htdemucs.yaml", settingsVersion: 1, createdAt: Date(), stems: stems)
        XCTAssertTrue(try StructureAnalysisService.canReuse(metadata, for: audio))
        let stagedCheck = """
        job="$2"
        if /usr/bin/grep -q '"stemsRelativeDirectory":"stems"' "$job/request.json"; then
          for name in vocals drums bass other; do
            test -f "$job/stems/$name.wav" || exit 4
          done
          test -f "$job/stems/metadata.json" || exit 5
          echo staged-stems-confirmed
        else
          test ! -d "$job/stems" || exit 6
          echo native-mode-confirmed
        fi
        exit 7
        """
        let script = try temporaryFile(in: root, name: "check.sh", contents: stagedCheck)
        let service = StructureAnalysisService(executableURL: URL(fileURLWithPath: "/bin/sh"), storageRoot: root, executableArguments: [script.path])
        for compatible in [true, false] {
            var candidate = metadata
            if !compatible { candidate.modelName = "htdemucs_6s.yaml" }
            do { _ = try await service.analyze(audioURL: audio, stems: candidate, progress: { _ in }); XCTFail("stub must exit 7") }
            catch { XCTAssertTrue(error.localizedDescription.contains(compatible ? "staged-stems-confirmed" : "native-mode-confirmed"), error.localizedDescription) }
        }
        var changed = metadata
        changed.sourceFingerprint.path += ".other"
        XCTAssertFalse(try StructureAnalysisService.canReuse(changed, for: audio))
        changed = metadata; changed.sourceFingerprint.fileSize += 1
        XCTAssertFalse(try StructureAnalysisService.canReuse(changed, for: audio))
        changed = metadata; changed.sourceFingerprint.modificationTime += 1
        XCTAssertFalse(try StructureAnalysisService.canReuse(changed, for: audio))
        changed = metadata; changed.modelName = "htdemucs_6s.yaml"
        XCTAssertFalse(try StructureAnalysisService.canReuse(changed, for: audio))
        changed = metadata; changed.stems.removeLast()
        XCTAssertFalse(try StructureAnalysisService.canReuse(changed, for: audio))
        try FileManager.default.removeItem(at: stems[0].url)
        XCTAssertFalse(try StructureAnalysisService.canReuse(metadata, for: audio))
    }

    func testCompletionEnvelopeAndMandatoryArtifactValidation() async throws {
        for variant in ["valid", "wrong-job", "wrong-protocol", "legacy-protocol", "pending", "symlink", "missing-embeddings", "missing-grouping", "null-grouping"] {
            let root = try makeDirectory(temporaryDirectory())
            defer { try? FileManager.default.removeItem(at: root) }
            let payload = variant == "missing-grouping" ? "{}" :
                (variant == "null-grouping" ? "{\"structural_grouping\":null}" : "{\"structural_grouping\":{\"schema_version\":1}}")
            let script = """
            job="$2"
            id="\(variant == "wrong-job" ? "wrong" : "${job##*/}")"
            mkdir "$job/output"
            for file in result.json raw_result.json artifacts.json metrics.json embeddings.npy; do
              echo '{}' > "$job/output/$file"
            done
            echo '\(payload)' > "$job/output/result.json"
            echo '{"protocolVersion":\(variant == "wrong-protocol" ? 99 : (variant == "legacy-protocol" ? 1 : 2)),"jobID":"'"$id"'","phase":"\(variant == "pending" ? "processing" : "completed")","message":"done"}' > "$job/status.json"
            echo '{"protocolVersion":2,"jobID":"'"$id"'","resultRelativePath":"output/result.json"}' > "$job/result.json"
            \(variant == "missing-embeddings" ? "rm \"$job/output/embeddings.npy\"" : "")
            \(variant == "symlink" ? "rm \"$job/output/metrics.json\"; ln -s /etc/hosts \"$job/output/metrics.json\"" : "")
            """
            let helper = try temporaryFile(in: root, name: "worker.sh", contents: script)
            let audio = try temporaryFile(in: root, name: "audio.wav", contents: "audio")
            let service = StructureAnalysisService(executableURL: URL(fileURLWithPath: "/bin/sh"), storageRoot: root, executableArguments: [helper.path])
            do {
                let output = try await service.analyze(audioURL: audio, stems: nil, progress: { _ in })
                XCTAssertEqual(variant, "valid")
                XCTAssertEqual(String(data: output.resultData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), payload)
            } catch {
                XCTAssertNotEqual(variant, "valid", error.localizedDescription)
                XCTAssertTrue(error is StructureWorkerError, error.localizedDescription)
                XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("StructureResults").path))
            }
        }
    }

    @MainActor
    func testAnalysisFinishingDuringSaveCleanupRemainsDirtyAndPreventsClose() async throws {
        let audio = try temporaryAudioFile()
        let root = try makeDirectory(temporaryDirectory())
        defer { try? FileManager.default.removeItem(at: audio); try? FileManager.default.removeItem(at: root) }
        let workerStarted = expectation(description: "worker started")
        let cleanupStarted = expectation(description: "save cleanup started")
        let worker = SuspendedStructureWorker(started: { workerStarted.fulfill() })
        let peaks = SuspendedCleanupPeakformProvider(started: { cleanupStarted.fulfill() })
        let vm = AudioPlayerViewModel(analyzer: MockAnalyzer(), structureAnalyzer: worker, peakformProvider: peaks, playbackEngine: MockPlaybackEngine(),
                                      recentProjectsStore: RecentProjectsStore(defaults: try temporaryUserDefaults()), isSandboxed: { false })
        try vm.loadImportedAudio(ImportedAudioFile(url: audio, displayName: "test.wav", duration: 0.5))
        await vm.waveformTask?.value
        vm.peakformData = MockPeakformProvider().peakform
        let destination = root.appendingPathComponent("song.jammlab")
        vm.currentProjectURL = destination
        vm.startMusicStructureAnalysis()
        let analysis = vm.structureAnalysisTask
        await fulfillment(of: [workerStarted], timeout: 2)
        let saving = Task { @MainActor in await vm.saveProjectForClose() }
        await fulfillment(of: [cleanupStarted], timeout: 2)
        let bundle = try makeDirectory(root.appendingPathComponent("worker-output"))
        await worker.finish(StructureAnalysisOutput(resultData: try structureResultData(duration: 0.5), artifactDirectory: bundle))
        await analysis?.value
        XCTAssertNotNil(vm.musicStructureState)
        XCTAssertTrue(vm.isProjectModified)
        await peaks.finishCleanup()
        let mayClose = await saving.value
        XCTAssertFalse(mayClose, "new unsaved analysis must prevent closing")
        XCTAssertTrue(vm.isProjectModified)
        XCTAssertNil(try ProjectDocumentService().load(from: destination).musicStructureState)
    }

    private func makeDirectory(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}


private struct ImmediateStructureWorker: StructureAnalyzing {
    let output: StructureAnalysisOutput
    func analyze(audioURL: URL, stems: StemCacheMetadata?, progress: @escaping @Sendable (String) -> Void) async throws -> StructureAnalysisOutput {
        progress("Processing music structure")
        return output
    }
}

private actor SuspendedStructureWorker: StructureAnalyzing {
    let started: @Sendable () -> Void
    var continuation: CheckedContinuation<StructureAnalysisOutput, Never>?
    init(started: @escaping @Sendable () -> Void) { self.started = started }
    func analyze(audioURL: URL, stems: StemCacheMetadata?, progress: @escaping @Sendable (String) -> Void) async throws -> StructureAnalysisOutput {
        await withCheckedContinuation { continuation = $0; started() }
    }
    func finish(_ output: StructureAnalysisOutput) { continuation?.resume(returning: output); continuation = nil }
}


private actor SuspendedCleanupPeakformProvider: PeakformProvider {
    nonisolated let samplesPerPeakLevels = PeakformData.defaultSamplesPerPeakLevels
    let started: @Sendable () -> Void
    var continuation: CheckedContinuation<Void, Never>?
    init(started: @escaping @Sendable () -> Void) { self.started = started }
    func peakform(for url: URL) async throws -> PeakformData { MockPeakformProvider().peakform }
    func removeCachedPeakform(for url: URL) async {
        await withCheckedContinuation { continuation = $0; started() }
    }
    func finishCleanup() { continuation?.resume(); continuation = nil }
}
