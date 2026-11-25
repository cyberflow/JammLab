import Foundation

extension AudioPlayerViewModel {
    /// Application boundary for a future file action; no UI, subprocess or ML execution.
    @discardableResult
    func importMusicStructure(
        from data: Data,
        fingerprint: (URL) async throws -> String = StructureAudioIdentity.fingerprint(of:)
    ) async throws -> StructureAnalysisImportResult {
        guard let file = importedFile, !isImporting else { throw StructureAnalysisImportError.noAudio }
        guard musicStructureState?.editedStructure == nil else { throw StructureAnalysisImportError.editedStructureExists }
        let operationID = UUID()
        structureImportRunID = operationID
        defer { if structureImportRunID == operationID { structureImportRunID = nil } }
        let generation = structureLifecycleID
        let targetDuration = duration
        let digest = try await fingerprint(file.url)
        try Task.checkCancellation()
        guard generation == structureLifecycleID, structureImportRunID == operationID, !isImporting else { throw StructureAnalysisImportError.staleOperation }
        guard musicStructureState?.editedStructure == nil else { throw StructureAnalysisImportError.editedStructureExists }
        let result = try StructureAnalysisResultImporter().importResult(data, audioDuration: targetDuration, audioFingerprint: digest)
        musicStructureState = result.state
        structureIdentityVerification = result.identityVerification
        refreshProjectModifiedState()
        return result
    }
}
