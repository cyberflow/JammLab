import Foundation

extension AudioPlayerViewModel {
    var canAnalyzeMusicStructure: Bool {
        canImportMusicStructure && !isAnalyzingStructure && !stemSeparationState.isProcessing
            && stemTranscriptionTasks.isEmpty
    }

    func startMusicStructureAnalysis() {
        guard canAnalyzeMusicStructure, let file = importedFile else { return }
        guard musicStructureState?.editedStructure == nil else {
            errorMessage = StructureAnalysisImportError.editedStructureExists.localizedDescription
            return
        }
        let id = UUID()
        let lifecycle = structureLifecycleID
        structureAnalysisRunID = id
        isAnalyzingStructure = true
        structureAnalysisStatus = "Preparing audio"
        errorMessage = nil
        let stems = stemCacheMetadata
        structureAnalysisTask = Task { [weak self] in
            guard let self else { return }
            var output: StructureAnalysisOutput?
            do {
                let value = try await structureAnalyzer.analyze(audioURL: file.url, stems: stems) { [weak self] status in
                    Task { @MainActor in
                        guard let self, self.structureAnalysisRunID == id, self.structureAnalysisTask?.isCancelled == false else { return }
                        self.structureAnalysisStatus = status
                    }
                }
                output = value
                try Task.checkCancellation()
                guard structureAnalysisRunID == id, structureLifecycleID == lifecycle else { throw StructureAnalysisImportError.staleOperation }
                _ = try await importMusicStructure(from: value.resultData, artifactDirectory: value.artifactDirectory, analysisRunID: id)
                output = nil // Successful bundles remain alive for Undo and Save As.
                structureAnalysisStatus = "Music structure ready"
            } catch {
                if let output { try? FileManager.default.removeItem(at: output.artifactDirectory) }
                if structureAnalysisRunID == id, structureLifecycleID == lifecycle, !Task.isCancelled {
                    errorMessage = "Music structure analysis failed: \(error.localizedDescription)"
                }
            }
            guard structureAnalysisRunID == id else { return }
            isAnalyzingStructure = false
            structureAnalysisTask = nil
            structureAnalysisRunID = nil
            structureAnalysisStatus = nil
        }
    }

    func cancelMusicStructureAnalysis() {
        guard let task = structureAnalysisTask else { return }
        task.cancel()
        // Keep ownership/busy state until the service has reaped its child.
        // Quit can still await this task, and Analyze cannot race its cleanup.
        structureAnalysisStatus = "Cancelling music structure analysis"
    }
}
