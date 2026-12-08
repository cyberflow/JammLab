import Foundation

struct ProjectArtifactStore {
    static let stemsDirectoryName = "stems"
    static let peaksDirectoryName = "peaks"
    static let mediaDirectoryName = "media"
    static let mainPeakformFilename = "main.peakform"
    static let metadataFilename = "metadata.json"
    static let extractedVideoAudioFilename = "audio.m4a"

    private let fileManager: FileManager
    private let peakformCache = PeakformBinaryCache()

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    func artifactRoot(for projectURL: URL) -> URL {
        projectURL.deletingLastPathComponent()
    }

    func ensureArtifactRoot(for projectURL: URL) throws {
        try fileManager.createDirectory(at: artifactRoot(for: projectURL), withIntermediateDirectories: true)
    }

    func ensureArtifactDirectories(for projectURL: URL) throws {
        try ensureArtifactRoot(for: projectURL)
        try fileManager.createDirectory(at: stemsDirectory(for: projectURL), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: peaksDirectory(for: projectURL), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: mediaDirectory(for: projectURL), withIntermediateDirectories: true)
    }

    func stemsDirectory(for projectURL: URL) -> URL {
        artifactRoot(for: projectURL).appendingPathComponent(Self.stemsDirectoryName, isDirectory: true)
    }

    func peaksDirectory(for projectURL: URL) -> URL {
        artifactRoot(for: projectURL).appendingPathComponent(Self.peaksDirectoryName, isDirectory: true)
    }

    func mediaDirectory(for projectURL: URL) -> URL {
        artifactRoot(for: projectURL).appendingPathComponent(Self.mediaDirectoryName, isDirectory: true)
    }

    func writeMainPeakform(_ peakform: PeakformData, projectURL: URL) throws {
        try fileManager.createDirectory(at: peaksDirectory(for: projectURL), withIntermediateDirectories: true)
        try peakformCache.write(peakform, to: mainPeakformURL(for: projectURL))
    }

    func readMainPeakform(projectURL: URL) throws -> PeakformData? {
        let url = mainPeakformURL(for: projectURL)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return try peakformCache.read(from: url)
    }

    func writeStemPeakforms(_ peakforms: [StemType: PeakformData], projectURL: URL) throws {
        guard !peakforms.isEmpty else { return }
        try fileManager.createDirectory(at: peaksDirectory(for: projectURL), withIntermediateDirectories: true)
        for (type, peakform) in peakforms {
            try peakformCache.write(peakform, to: stemPeakformURL(for: type, projectURL: projectURL))
        }
    }

    func readStemPeakform(type: StemType, projectURL: URL) throws -> PeakformData? {
        let url = stemPeakformURL(for: type, projectURL: projectURL)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return try peakformCache.read(from: url)
    }

    func writeStemMetadata(_ metadata: StemCacheMetadata, projectURL: URL) throws -> StemCacheMetadata {
        let directory = stemsDirectory(for: projectURL)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        var localMetadata = metadata
        localMetadata.stems = try metadata.stems.map { stem in
            let destination = directory.appendingPathComponent(stem.type.canonicalStemFilename, isDirectory: false)
            if stem.url.standardizedFileURL != destination.standardizedFileURL {
                if fileManager.fileExists(atPath: destination.path) {
                    try fileManager.removeItem(at: destination)
                }
                try fileManager.copyItem(at: stem.url, to: destination)
            }
            return StemFile(type: stem.type, url: destination, displayName: stem.displayName)
        }
        let activeTypes = Set(localMetadata.stems.map(\.type))
        for type in StemType.allCases where !activeTypes.contains(type) {
            let staleURL = directory.appendingPathComponent(type.canonicalStemFilename, isDirectory: false)
            if fileManager.fileExists(atPath: staleURL.path) {
                try fileManager.removeItem(at: staleURL)
            }
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(localMetadata)
            .write(to: directory.appendingPathComponent(Self.metadataFilename), options: .atomic)
        return localMetadata
    }

    func readStemMetadata(
        projectURL: URL,
        expectedFingerprint: StemSourceFingerprint?,
        fallbackFingerprint: StemSourceFingerprint? = nil
    ) throws -> StemCacheMetadata? {
        let directory = stemsDirectory(for: projectURL)
        let metadataURL = directory.appendingPathComponent(Self.metadataFilename)
        guard fileManager.fileExists(atPath: metadataURL.path) else { return nil }

        let data = try Data(contentsOf: metadataURL)
        var metadata = try JSONDecoder().decode(StemCacheMetadata.self, from: data)

        if let expectedFingerprint {
            let matchesExpected = metadata.sourceFingerprint == expectedFingerprint
                || metadata.sourceFingerprint.hasSameFileIdentity(as: expectedFingerprint)
            let matchesFallback = fallbackFingerprint.map { metadata.sourceFingerprint == $0 } ?? false
            guard matchesExpected || matchesFallback else { return nil }
        }

        let stems = try discoverStems(in: directory, expectedTypes: metadata.expectedStemTypes)
        guard stems.count == metadata.expectedStemTypes.count else { return nil }
        metadata.stems = stems
        return metadata
    }

    func persistVideoAudioIfNeeded(_ file: ImportedAudioFile, projectURL: URL) throws -> ImportedAudioFile {
        guard file.mediaKind == .video else { return file }
        let destination = videoAudioURL(for: projectURL)
        try fileManager.createDirectory(at: mediaDirectory(for: projectURL), withIntermediateDirectories: true)

        if file.url.standardizedFileURL != destination.standardizedFileURL {
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: file.url, to: destination)
        }

        return ImportedAudioFile(
            url: destination,
            sourceMediaURL: file.sourceMediaURL,
            displayName: file.displayName,
            duration: file.duration,
            mediaKind: .video
        )
    }

    func videoAudioURL(for projectURL: URL) -> URL {
        mediaDirectory(for: projectURL).appendingPathComponent(Self.extractedVideoAudioFilename, isDirectory: false)
    }

    func existingVideoAudioURL(for projectURL: URL) -> URL? {
        let url = videoAudioURL(for: projectURL)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    private func mainPeakformURL(for projectURL: URL) -> URL {
        peaksDirectory(for: projectURL).appendingPathComponent(Self.mainPeakformFilename, isDirectory: false)
    }

    private func stemPeakformURL(for type: StemType, projectURL: URL) -> URL {
        peaksDirectory(for: projectURL)
            .appendingPathComponent("\(type.rawValue).peakform", isDirectory: false)
    }

    private func discoverStems(in directory: URL, expectedTypes: [StemType]) throws -> [StemFile] {
        let files = (fileManager.enumerator(at: directory, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }) ?? []

        return expectedTypes.compactMap { type in
            guard let url = files.first(where: { $0.lastPathComponent.lowercased() == type.canonicalStemFilename }) else {
                return nil
            }
            return StemFile(type: type, url: url, displayName: type.title)
        }
    }
}

extension ProjectArtifactStore {
    static func structureArtifactRelativeDirectory(for analysisID: UUID) -> String {
        "analysis/structure/\(analysisID.uuidString.lowercased())"
    }

    /// Resolve only existing project-contained optional bundle directories.
    func structureArtifactDirectory(references: StructureArtifactReferences, projectURL: URL) -> URL? {
        guard let relative = references.projectRelativeDirectory,
              MusicStructureValidation.isSafeRelativePath(relative) else { return nil }
        let root = artifactRoot(for: projectURL).standardizedFileURL.resolvingSymlinksInPath()
        let candidate = root.appendingPathComponent(relative).resolvingSymlinksInPath()
        guard candidate.path.hasPrefix(root.path + "/"),
              (try? candidate.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
        return candidate
    }

    /// Optional research bundles are never loaded during document decoding.
    /// Missing optional artifacts do not affect the persisted musical structure.
    func structureArtifactURL(named name: String, references: StructureArtifactReferences, projectURL: URL) -> URL? {
        guard let directory = references.projectRelativeDirectory,
              MusicStructureValidation.isSafeRelativePath(directory),
              MusicStructureValidation.isSafeRelativePath(name) else { return nil }
        let root = artifactRoot(for: projectURL).standardizedFileURL.resolvingSymlinksInPath()
        let candidate = root.appendingPathComponent(directory).appendingPathComponent(name)
            .standardizedFileURL.resolvingSymlinksInPath()
        guard candidate.path.hasPrefix(root.path + "/"),
              (try? candidate.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        return candidate
    }
}

extension ProjectArtifactStore {
    /// Publish an immutable analysis bundle before publishing the project document.
    /// Optional missing artifacts never prevent musical structure from being saved.
    func persistStructureArtifacts(
        _ state: MusicStructureState?, sourceDirectory: URL?, projectURL: URL
    ) throws -> (state: MusicStructureState?, directory: URL?) {
        guard var state, var references = state.artifacts, let sourceDirectory,
              let analysisID = state.automaticStructure?.id,
              fileManager.fileExists(atPath: sourceDirectory.path) else { return (state, sourceDirectory) }
        try MusicStructureValidation.validate(state, duration: state.audio.duration)
        let source = sourceDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let root = artifactRoot(for: projectURL).standardizedFileURL.resolvingSymlinksInPath()
        let relative = Self.structureArtifactRelativeDirectory(for: analysisID)
        let destination = root.appendingPathComponent(relative, isDirectory: true)
        let parent = destination.deletingLastPathComponent()
        // URL resolution can leave a nonexistent suffix unresolved: inspect each
        // existing ancestor before creating anything below a project-relative path.
        var ancestor = root
        for component in relative.split(separator: "/") {
            ancestor.appendPathComponent(String(component), isDirectory: true)
            if (try? ancestor.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                throw ProjectDocumentError.invalidProjectData("Structure artifact directory contains a symbolic link.")
            }
        }
        guard parent.resolvingSymlinksInPath().path.hasPrefix(root.path + "/"),
              destination.resolvingSymlinksInPath().path.hasPrefix(root.path + "/") else {
            throw ProjectDocumentError.invalidProjectData("Structure artifact directory escapes the project folder.")
        }
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        let names = Set(["result.json", references.rawResult, references.embeddings, references.activations,
                         references.metadata, references.metrics].compactMap { $0 })
        var files: [String] = []
        for name in names {
            guard MusicStructureValidation.isSafeRelativePath(name) else { throw ProjectDocumentError.invalidProjectData("Invalid structure artifact name.") }
            let candidate = source.appendingPathComponent(name)
            guard fileManager.fileExists(atPath: candidate.path) else { continue }
            let values = try candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  candidate.resolvingSymlinksInPath().path.hasPrefix(source.path + "/") else {
                throw ProjectDocumentError.invalidProjectData("Unsafe structure artifact: \(name)")
            }
            files.append(name)
        }
        if source != destination {
            if fileManager.fileExists(atPath: destination.path) {
                guard files.allSatisfy({ name in
                    let target = destination.appendingPathComponent(name)
                    return target.resolvingSymlinksInPath().path.hasPrefix(destination.path + "/")
                        && fileManager.contentsEqual(atPath: source.appendingPathComponent(name).path, andPath: target.path)
                }) else { throw ProjectDocumentError.invalidProjectData("An incompatible structure artifact bundle already exists at the destination.") }
            } else {
                let staging = parent.appendingPathComponent(".structure-\(UUID().uuidString)", isDirectory: true)
                try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
                defer { try? fileManager.removeItem(at: staging) }
                for name in files {
                    let target = staging.appendingPathComponent(name)
                    try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fileManager.copyItem(at: source.appendingPathComponent(name), to: target)
                }
                try fileManager.moveItem(at: staging, to: destination)
            }
        }
        references.projectRelativeDirectory = relative
        state.artifacts = references
        return (state, destination)
    }
}
