import CryptoKit
import Foundation

/// Scoped byte identity for structure attachment. Stem cache fingerprints are not content hashes.
enum StructureAudioIdentity {
    static func fingerprint(of url: URL) async throws -> String {
        let task = Task.detached(priority: .utility) {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            var hash = SHA256()
            while true {
                try Task.checkCancellation()
                let chunk = try file.read(upToCount: 1_048_576) ?? Data()
                if chunk.isEmpty { break }
                hash.update(data: chunk)
            }
            return "sha256:" + hash.finalize().lowercaseHexString
        }
        return try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
    }

    static func verify(_ state: MusicStructureState, url: URL, duration: TimeInterval) async throws -> StructureIdentityVerification {
        try MusicStructureValidation.validate(state, duration: duration)
        let decodedDuration = try await Task.detached(priority: .utility) {
            try AudioFileImporter.decodedDuration(for: url)
        }.value
        try Task.checkCancellation()
        try MusicStructureValidation.validate(state, duration: decodedDuration)
        let sourceFingerprint = state.analysisMetadata?.audioFingerprint
        let expected = [state.audio.fingerprint, sourceFingerprint].compactMap { $0 }
        guard !expected.isEmpty else { return .unverified }
        let actual = try await fingerprint(of: url)
        guard expected.allSatisfy({ $0 == actual }) else { throw StructureAnalysisImportError.fingerprintMismatch }
        // Binding to current audio does not prove the origin of an unverified automatic result.
        return state.automaticStructure != nil && sourceFingerprint == nil ? .unverified : .verified
    }
}
