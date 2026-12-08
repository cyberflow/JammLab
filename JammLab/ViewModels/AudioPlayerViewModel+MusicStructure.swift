import Foundation

extension AudioPlayerViewModel {
    var canImportMusicStructure: Bool {
        importedFile != nil && !isImporting && structureImportRunID == nil && !isAnalyzingStructure
    }

    var structureWarning: String? {
        guard musicStructureState != nil, structureIdentityVerification != .verified else { return nil }
        return "Music structure: audio identity could not be fully verified."
    }

    func chooseAndImportMusicStructure() async {
        let generation = structureLifecycleID
        guard let url = StructureAnalysisDocumentService().chooseResultURL() else { return }
        guard generation == structureLifecycleID else { return }
        do {
            _ = try await importMusicStructureFile(from: url)
        } catch {
            guard generation == structureLifecycleID else { return }
            errorMessage = "Music structure import failed: \(error.localizedDescription)"
        }
    }

    @discardableResult
    func importMusicStructureFile(
        from url: URL,
        read: ((URL) async throws -> Data)? = nil
    ) async throws -> StructureAnalysisImportResult {
        let request = try beginStructureImport()
        defer { finishStructureImport(request) }
        let data: Data
        if let read { data = try await read(url) }
        else { data = try await StructureAnalysisDocumentService.read(url, requiresAccess: isSandboxed()) }
        try validateStructureImport(request)
        return try await applyStructureImport(data, request: request, fingerprint: StructureAudioIdentity.fingerprint(of:))
    }

    @discardableResult
    func importMusicStructure(
        from data: Data,
        artifactDirectory: URL? = nil,
        analysisRunID: UUID? = nil,
        fingerprint: (URL) async throws -> String = StructureAudioIdentity.fingerprint(of:)
    ) async throws -> StructureAnalysisImportResult {
        let request = try beginStructureImport(analysisRunID: analysisRunID)
        defer { finishStructureImport(request) }
        return try await applyStructureImport(data, request: request, artifactDirectory: artifactDirectory, fingerprint: fingerprint)
    }

    private struct StructureImportRequest {
        let id: UUID
        let lifecycle: UUID
        let file: ImportedAudioFile
        let duration: TimeInterval
    }

    private func beginStructureImport(analysisRunID: UUID? = nil) throws -> StructureImportRequest {
        if let analysisRunID {
            guard analysisRunID == structureAnalysisRunID else { throw StructureAnalysisImportError.staleOperation }
        } else {
            cancelMusicStructureAnalysis()
        }
        guard let file = importedFile, !isImporting else { throw StructureAnalysisImportError.noAudio }
        guard musicStructureState?.editedStructure == nil else { throw StructureAnalysisImportError.editedStructureExists }
        let request = StructureImportRequest(id: UUID(), lifecycle: structureLifecycleID, file: file, duration: duration)
        structureImportRunID = request.id
        return request
    }

    private func finishStructureImport(_ request: StructureImportRequest) {
        if structureImportRunID == request.id { structureImportRunID = nil }
    }

    private func validateStructureImport(_ request: StructureImportRequest) throws {
        try Task.checkCancellation()
        guard request.lifecycle == structureLifecycleID, request.id == structureImportRunID, !isImporting else {
            throw StructureAnalysisImportError.staleOperation
        }
        guard musicStructureState?.editedStructure == nil else { throw StructureAnalysisImportError.editedStructureExists }
    }

    private func applyStructureImport(
        _ data: Data, request: StructureImportRequest, artifactDirectory: URL? = nil, fingerprint: (URL) async throws -> String
    ) async throws -> StructureAnalysisImportResult {
        try validateStructureImport(request)
        let digest = try await fingerprint(request.file.url)
        try validateStructureImport(request)
        let result = try StructureAnalysisResultImporter().importResult(data, audioDuration: request.duration, audioFingerprint: digest)
        let rhythmSettings = try resolveStructureRhythm(result.state.detectedRhythm)
        try validateStructureImport(request)
        let projected = try MusicStructureRegions.projectedNotes(
            notes.filter { $0.structureSectionID == nil }, state: result.state, duration: duration
        )
        performUndoableEdit("Import Music Structure") {
            musicStructureState = result.state
            structureArtifactSourceDirectory = artifactDirectory
            structureIdentityVerification = result.identityVerification
            notes = projected
            if result.state.detectedRhythm?.gridSettings(replacing: beatGridSettings, duration: duration) != nil {
                shouldAcceptAnalyzedTempo = false
            }
            if let rhythmSettings { applyStructureRhythmSettings(rhythmSettings) }
            selectedRegionID = availableRegionID(selectedRegionID)
            activeLoopRegionID = availableRegionID(activeLoopRegionID)
        }
        return result
    }

    /// Called inside the existing region's undo transaction, before changing notes or loop state.
    func prepareLinkedStructureEdit(noteID: UUID, edit: MusicStructureRegions.Edit) -> Bool {
        guard let sectionID = notes.first(where: { $0.id == noteID })?.structureSectionID else { return true }
        do {
            guard let state = musicStructureState else {
                try MusicStructureValidation.fail(.groupReference, "region", "music structure is unavailable.")
            }
            musicStructureState = try MusicStructureRegions.applying(edit, sectionID: sectionID, to: state, duration: duration)
            return true
        } catch let error as MusicStructureValidationError where error.code == .overlap {
            // A drag into another section stops at its last valid position, without a dialog.
            if case .range = edit { return false }
            errorMessage = "Region edit failed: \(error.localizedDescription)"
            return false
        } catch {
            errorMessage = "Region edit failed: \(error.localizedDescription)"
            return false
        }
    }
}

extension AudioPlayerViewModel {
    var canRefineMusicStructureBoundaries: Bool {
        canImportMusicStructure
            && musicStructureState?.effectiveStructure?.sections.contains { $0.origin == .automatic } == true
            && tempoMap.segments.contains { ($0.settings.beatDuration ?? 0) > 0 }
    }

    func refineMusicStructureBoundaries() {
        guard canRefineMusicStructureBoundaries, let current = musicStructureState else { return }
        do {
            let refined = try MusicStructureBoundaryRefinement.refine(current, tempoMap: tempoMap)
            guard refined != current else { return }
            let projected = try MusicStructureRegions.projectedNotes(notes, state: refined, duration: duration)
            let activeBefore = notes.first { $0.id == activeLoopRegionID }
            let activeAfter = projected.first { $0.id == activeLoopRegionID }
            performUndoableEdit("Refine Structure Boundaries") {
                musicStructureState = refined
                notes = projected
                if activeBefore?.time != activeAfter?.time || activeBefore?.duration != activeAfter?.duration {
                    activeLoopRegionID = nil
                }
            }
        } catch {
            errorMessage = "Structure refinement failed: \(error.localizedDescription)"
        }
    }
}
